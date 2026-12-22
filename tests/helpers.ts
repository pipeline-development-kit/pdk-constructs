import { join } from "node:path";

export const repoRoot = join(import.meta.dir, "..");

export interface RunResult {
  exitCode: number;
  stdout: string;
  stderr: string;
}

export function run(cmd: string[], env: Record<string, string> = {}): RunResult {
  const proc = Bun.spawnSync(cmd, {
    cwd: repoRoot,
    env: { ...process.env, ...env },
    stdout: "pipe",
    stderr: "pipe",
  });
  return {
    exitCode: proc.exitCode ?? -1,
    stdout: proc.stdout.toString(),
    stderr: proc.stderr.toString(),
  };
}

export async function readText(relative: string): Promise<string> {
  return Bun.file(join(repoRoot, relative)).text();
}

export async function readJson(relative: string): Promise<unknown> {
  return JSON.parse(await readText(relative));
}
