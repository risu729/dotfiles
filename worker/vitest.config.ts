import { exec } from "node:child_process";
import process from "node:process";
import { promisify } from "node:util";

import { cloudflareTest } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

const execAsync = promisify(exec);

const { stdout } = await execAsync("git rev-parse HEAD");
const latestCommitHash: string = stdout.trim();
if (!latestCommitHash) {
  throw new Error("Could not determine latest commit hash from git.");
}

// Ref: https://vitest.dev/config/
export default defineConfig({
  plugins: [
    cloudflareTest({
      config: true,
    }),
  ],
  test: {
    env: {
      // Pin fetches to the checked-out commit so raw.githubusercontent.com stays consistent.
      DEFAULT_BRANCH: latestCommitHash,

      // Define in vite.config.ts does not work in vitest, so define here
      GITHUB_TOKEN: process.env["GITHUB_TOKEN"],
    },
  },
});
