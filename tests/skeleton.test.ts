import { describe, expect, test } from "bun:test";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { readJson, readText, repoRoot, run } from "./helpers";

const STANDARD_RECIPES = [
  "bootstrap",
  "test",
  "test-all",
  "golden",
  "e2e",
  "mutants",
  "lint",
  "ci",
  "sync-spec",
];

interface Workflow {
  on: Record<string, unknown>;
  jobs: Record<string, { steps: { uses?: string; run?: string; with?: Record<string, unknown> }[] }>;
}

async function loadWorkflow(): Promise<Workflow> {
  return Bun.YAML.parse(await readText(".github/workflows/ci.yml")) as Workflow;
}

describe("justfile", () => {
  test("justfile_defines_every_standard_recipe", () => {
    const result = run(["just", "--summary"]);
    expect(result.exitCode).toBe(0);
    const recipes = result.stdout.trim().split(/\s+/);
    for (const recipe of STANDARD_RECIPES) {
      expect(recipes).toContain(recipe);
    }
  });

  test.each(["e2e", "mutants"])("placeholder_recipe_%s_prints_reason_and_exits_zero", (recipe) => {
    const result = run(["just", recipe]);
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toMatch(/nothing to do yet/);
  });
});

describe("ci workflow", () => {
  test("ci_workflow_has_job_ci_running_just_ci_on_pr_and_push_to_main", async () => {
    const wf = await loadWorkflow();
    expect(Object.keys(wf.on).sort()).toEqual(["pull_request", "push"]);
    expect(wf.on.push).toEqual({ branches: ["main"] });
    expect(Object.keys(wf.jobs)).toEqual(["ci"]);
    const steps = wf.jobs.ci?.steps ?? [];
    expect(steps.some((s) => s.run?.trim() === "just ci")).toBe(true);
    const setupNode = steps.find((s) => s.uses?.startsWith("actions/setup-node@"));
    expect(setupNode?.with?.["node-version-file"]).toBe(".node-version");
    expect(steps.some((s) => s.uses?.startsWith("oven-sh/setup-bun@"))).toBe(true);
  });

  test("ci_workflow_pins_every_third_party_action_to_a_full_sha", async () => {
    const lines = (await readText(".github/workflows/ci.yml"))
      .split("\n")
      .filter((line) => /^\s*(-\s+)?uses:/.test(line));
    expect(lines.length).toBeGreaterThan(0);
    for (const line of lines) {
      expect(line).toMatch(/uses:\s+[\w.-]+\/[\w.-]+@[0-9a-f]{40}\s+#\s+v\d+\.\d+\.\d+\s*$/);
    }
  });
});

describe("package metadata", () => {
  test("package_declares_node_22", async () => {
    const pkg = (await readJson("package.json")) as { engines?: { node?: string } };
    const range = pkg.engines?.node ?? "";
    expect(Bun.semver.satisfies("22.13.0", range)).toBe(true);
    expect(Bun.semver.satisfies("24.0.0", range)).toBe(false);
    expect((await readText(".node-version")).trim()).toBe("22");
  });

  test("package_metadata_matches_adrs", async () => {
    const pkg = (await readJson("package.json")) as {
      name: string;
      license: string;
      jsii?: { outdir?: string; targets?: Record<string, unknown> };
      scripts?: Record<string, string>;
    };
    expect(pkg.name).toBe("pipeline-dev-kit");
    expect(pkg.license).toBe("Apache-2.0");
    expect(pkg.jsii).toBeDefined();
    // Other-language targets and publishing arrive in WP-20/WP-26.
    expect(pkg.jsii?.targets ?? {}).toEqual({});
    expect(Object.keys(pkg.scripts ?? {}).some((s) => /publish/.test(s))).toBe(false);
  });

  test("licence_is_apache_2_0", async () => {
    const licence = await readText("LICENSE");
    expect(licence).toContain("Apache License");
    expect(licence).toContain("Version 2.0, January 2004");
    expect(licence).toContain("http://www.apache.org/licenses/");
  });

  test("bun_lock_is_committed", () => {
    expect(existsSync(join(repoRoot, "bun.lock"))).toBe(true);
    const tracked = run(["git", "ls-files", "--error-unmatch", "bun.lock"]);
    expect(tracked.exitCode).toBe(0);
  });
});
