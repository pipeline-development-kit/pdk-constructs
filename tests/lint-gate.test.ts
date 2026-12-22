import { describe, expect, test } from "bun:test";
import { join } from "node:path";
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
