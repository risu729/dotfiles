import { defineConfig } from "cf/config";

export default defineConfig({
  worker: {
    compatibilityDate: "2026-07-30",
    compatibilityFlags: ["nodejs_compat"],
    entrypoint: "src/index.ts",
    name: "dotfiles-worker",
    observability: {
      logs: {
        enabled: true,
      },
      traces: {
        enabled: true,
      },
    },
    placement: {
      mode: "smart",
    },
    previewUrls: true,
    // Without a route or domain in this file, cf turns workers.dev on by default.
    // The hostname is managed by risu729/infra.
    workersDev: false,
  },
});
