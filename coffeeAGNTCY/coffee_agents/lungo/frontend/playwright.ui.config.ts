import { defineConfig, devices } from "@playwright/test"

// UI tests of the suggested prompts against the real backends of one group
// (UI_SERVE_GROUP, default auction). The global setup starts them (pytest in
// serve mode) and the dev server of the frontend, so this config has no
// webServer. Run it with `npm run test:ui`.
export default defineConfig({
  testDir: "tests/ui",
  globalSetup: "./tests/ui/global-setup.ts",
  fullyParallel: false,
  workers: 1,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 1 : 0,
  // A real model answer can take a while.
  timeout: 5 * 60 * 1000,
  expect: { timeout: 15_000 },
  reporter: [
    ["list"],
    ["html", { open: "never", outputFolder: "playwright-report-ui" }],
  ],
  use: { trace: "on-first-retry" },
  projects: [
    {
      name: "chromium",
      use: {
        ...devices["Desktop Chrome"],
        viewport: { width: 1280, height: 800 },
      },
    },
  ],
})
