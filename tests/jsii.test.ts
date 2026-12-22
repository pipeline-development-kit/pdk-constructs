import { beforeAll, describe, expect, test } from "bun:test";
import { rmSync } from "node:fs";
import { join } from "node:path";
import { readJson, repoRoot, run, type RunResult } from "./helpers";
import * as pdk from "../src";

// jsii's own compiler diagnostics look like "warning JSII1234: ..." (or
// TypeScript's "warning TS1234"). The Node runtime banner jsii prints on
// untested Node versions is not a compiler diagnostic and is not matched here;
// CI on Node 22 is the authority for the banner-free run.
const COMPILER_WARNING = /\bwarning\s+(JSII|TS)\d+/i;

interface Manifest {
  name: string;
  license: string;
  schema: string;
  types?: Record<string, unknown>;
  submodules?: Record<string, unknown>;
  [key: string]: unknown;
}

let compile: RunResult;

beforeAll(() => {
  // Never let a stale manifest from an earlier build satisfy these tests.
  rmSync(join(repoRoot, ".jsii"), { force: true });
  compile = run(["node", join(repoRoot, "node_modules/.bin/jsii"), "--fail-on-warnings"]);
}, 120_000);

describe("jsii", () => {
  test("jsii_compiles_with_zero_warnings", () => {
    const output = compile.stdout + compile.stderr;
    expect(output).not.toMatch(COMPILER_WARNING);
    expect(compile.exitCode).toBe(0);
  });

  test("jsii_manifest_declares_package_and_submodules", async () => {
    const manifest = (await readJson(".jsii")) as Manifest;
    expect(manifest.name).toBe("pipeline-dev-kit");
    expect(manifest.license).toBe("Apache-2.0");
    expect(Object.keys(manifest.submodules ?? {}).sort()).toEqual([
      "pipeline-dev-kit.github",
      "pipeline-dev-kit.patterns",
    ]);
  });

  test("jsii_manifest_surface_snapshot", async () => {
    const manifest = (await readJson(".jsii")) as Manifest;
    // Pin the API surface only; drop fields that change with tool or package
    // versions rather than with the public API.
    const surface = {
      schema: manifest.schema,
      name: manifest.name,
      license: manifest.license,
      submodules: manifest.submodules ?? {},
      types: manifest.types ?? {},
    };
    expect(surface).toMatchSnapshot();
  });
});

describe("package root", () => {
  test("package_root_exports_github_and_patterns_namespaces", () => {
    expect(Object.keys(pdk).sort()).toEqual(["github", "patterns"]);
    expect(typeof pdk.github).toBe("object");
    expect(typeof pdk.patterns).toBe("object");
  });
});
