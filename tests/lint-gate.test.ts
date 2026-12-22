import { describe, expect, test } from "bun:test";
import { join, relative } from "node:path";
import { repoRoot, run } from "./helpers";

const eslint = (...args: string[]) =>
  run(["node", join(repoRoot, "node_modules/.bin/eslint"), ...args]);

describe("eslint gate", () => {
  test("eslint_passes_on_repository_sources", () => {
    const result = eslint("--max-warnings=0", "src", "tests");
    expect(result.stdout + result.stderr).toBe("");
    expect(result.exitCode).toBe(0);
  }, 60_000);

  test("eslint_rejects_a_known_violation", () => {
    // The fixture is ignored by the normal lint run, so lint it explicitly.
    const result = eslint("--no-ignore", "--max-warnings=0", "tests/fixtures/lint/violation.ts");
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout).toContain("@typescript-eslint/no-explicit-any");
  }, 60_000);
});

// The pinned TypeScript 6.0.3 compiler, invoked by path: node_modules/.bin/tsc
// resolves to jsii's bundled TypeScript 7 (@typescript/native) instead.
const tsc = (...args: string[]) =>
  run(["node", join(repoRoot, "node_modules/typescript/bin/tsc"), ...args]);

describe("type-check gate", () => {
  test("type_check_covers_every_src_and_tests_file", async () => {
    const result = tsc("--listFilesOnly", "-p", "tsconfig.dev.json");
    expect(result.exitCode).toBe(0);
    const listed = new Set(
      result.stdout
        .split("\n")
        .map((line) => line.trim())
        .filter((line) => line.startsWith(repoRoot + "/"))
        .map((line) => relative(repoRoot, line)),
    );
    const expected: string[] = [];
    for (const pattern of ["src/**/*.ts", "tests/**/*.ts"]) {
      for await (const file of new Bun.Glob(pattern).scan({ cwd: repoRoot })) {
        // Fixtures fail on purpose and are excluded from the type check.
        if (!file.startsWith("tests/fixtures/")) {
          expected.push(file);
        }
      }
    }
    expect(expected.length).toBeGreaterThan(0);
    for (const file of expected.sort()) {
      expect(listed.has(file) ? file : `missing: ${file}`).toBe(file);
    }
  }, 60_000);

  test("type_check_passes_on_src_and_tests", () => {
    const result = tsc("--noEmit", "-p", "tsconfig.dev.json");
    expect(result.stdout + result.stderr).toBe("");
    expect(result.exitCode).toBe(0);
  }, 60_000);

  test("type_check_rejects_a_known_type_error", () => {
    const result = tsc("--noEmit", "--strict", "--ignoreConfig", "tests/fixtures/typecheck/type-error.ts");
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout).toContain("TS2322");
  }, 60_000);
});
