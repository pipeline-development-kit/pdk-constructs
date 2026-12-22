import { describe, expect, test } from "bun:test";
import { readJson, readText, run } from "./helpers";

// Pins the gates that `just ci` (and therefore CI) runs, so removing or
// reordering one fails a test.

interface Dependency {
  recipe: string;
}

interface Recipe {
  dependencies: Dependency[];
  body: unknown[][];
}

interface Dump {
  recipes: Record<string, Recipe>;
}

function dump(): Dump {
  const result = run(["just", "--dump", "--dump-format", "json"]);
  expect(result.exitCode).toBe(0);
  return JSON.parse(result.stdout) as Dump;
}

function recipe(name: string): Recipe {
  const found = dump().recipes[name];
  if (found === undefined) {
    throw new Error(`justfile has no recipe ${name}`);
  }
  return found;
}

// Render recipe body lines as text. Gate recipes must use literal commands
// (no {{variables}}) so these assertions see exactly what runs.
function bodyLines(name: string): string[] {
  return recipe(name).body.map((line) =>
    line
      .map((fragment) => {
        if (typeof fragment !== "string") {
          throw new Error(`recipe ${name} uses an interpolation; gate recipes must be literal`);
        }
        return fragment;
      })
      .join("")
      .trim(),
  );
}

function transitiveDependencies(name: string, recipes: Record<string, Recipe>): Set<string> {
  const seen = new Set<string>();
  const visit = (current: string) => {
    for (const dep of recipes[current]?.dependencies ?? []) {
      if (!seen.has(dep.recipe)) {
        seen.add(dep.recipe);
        visit(dep.recipe);
      }
    }
  };
  visit(name);
  return seen;
}

describe("just ci gates", () => {
  test("ci_runs_install_lint_build_test_all_in_order", () => {
    const ci = recipe("ci");
    expect(ci.dependencies.map((d) => d.recipe)).toEqual(["install", "lint", "build", "test-all"]);
    expect(ci.body).toEqual([]);
  });

  test("ci_never_runs_bootstrap", () => {
    const recipes = dump().recipes;
    const reachable = transitiveDependencies("ci", recipes);
    expect(reachable.has("bootstrap")).toBe(false);
    for (const name of ["ci", ...reachable]) {
      for (const line of bodyLines(name)) {
        expect(line).not.toMatch(/\bbootstrap\b/);
      }
    }
  });

  test("install_uses_the_frozen_lockfile", () => {
    expect(bodyLines("install")).toEqual(["bun install --frozen-lockfile"]);
  });

  test("lint_runs_eslint_and_the_type_check", () => {
    expect(bodyLines("lint")).toEqual([
      "node node_modules/.bin/eslint --max-warnings=0 src tests",
      "node node_modules/typescript/bin/tsc --noEmit -p tsconfig.dev.json",
    ]);
  });

  test("lint_type_check_runs_typescript_6_0_3", () => {
    // Run the lint recipe's own tsc invocation with --version, so the test
    // follows whatever compiler the gate actually uses.
    const line = bodyLines("lint").find((l) => /\btsc\b/.test(l));
    expect(line).toBeDefined();
    const invocation = (line ?? "").split(" ").filter((part) => part !== "");
    const tscIndex = invocation.findIndex((part) => /(^|\/)tsc$/.test(part));
    expect(tscIndex).toBeGreaterThan(0);
    const result = run([...invocation.slice(0, tscIndex + 1), "--version"]);
    expect(result.exitCode).toBe(0);
    expect(result.stdout.trim()).toBe("Version 6.0.3");
  });

  test("package_lint_script_matches_the_lint_recipe", async () => {
    const pkg = (await readJson("package.json")) as { scripts?: Record<string, string> };
    expect(pkg.scripts?.lint).toBe(bodyLines("lint").join(" && "));
  });

  test("build_fails_on_jsii_warnings", () => {
    expect(bodyLines("build")).toEqual(["node node_modules/.bin/jsii --fail-on-warnings"]);
  });

  test("test_all_runs_bun_coverage_in_ci_mode_and_the_sync_spec_suite", () => {
    expect(bodyLines("test-all")).toEqual([
      "CI=true bun test --coverage",
      "sh tests/sync-spec.test.sh",
    ]);
  });

  test("bunfig_excludes_test_helpers_from_coverage", async () => {
    const config = Bun.TOML.parse(await readText("bunfig.toml")) as {
      test?: { coveragePathIgnorePatterns?: string | string[] };
    };
    const patterns = [config.test?.coveragePathIgnorePatterns ?? []].flat();
    expect(patterns.some((p) => new Bun.Glob(p).match("tests/helpers.ts"))).toBe(true);
    expect(patterns.some((p) => new Bun.Glob(p).match("src/index.ts"))).toBe(false);
  });

  test("bunfig_coverage_threshold_is_at_least_90_percent_lines", async () => {
    const config = Bun.TOML.parse(await readText("bunfig.toml")) as {
      test?: { coverageThreshold?: number | { lines?: number } };
    };
    const threshold = config.test?.coverageThreshold;
    const lines = typeof threshold === "number" ? threshold : threshold?.lines;
    expect(lines).toBeGreaterThanOrEqual(0.9);
  });
});

describe("dependency pinning", () => {
  test("dev_dependencies_are_pinned_exactly", async () => {
    const pkg = (await readJson("package.json")) as { devDependencies?: Record<string, string> };
    const deps = pkg.devDependencies ?? {};
    expect(Object.keys(deps)).toContain("typescript");
    expect(Object.keys(deps)).toContain("@types/bun");
    for (const [name, version] of Object.entries(deps)) {
      expect(`${name}@${version}`).toMatch(/@\d+\.\d+\.\d+$/);
    }
  });
});
