import { test as base, expect } from "@playwright/test"

import { loadManifest } from "../../../../../ui_testkit/src/manifest.mjs"

// The global setup puts the URL of the frontend and the manifest file in the
// environment, so both are read when a test runs and not when a file loads.
// (The fixture callback is called provide, not use: the linter takes use for a
// React hook.)
export const test = base.extend<{ manifest: ReturnType<typeof loadManifest> }>({
  // eslint-disable-next-line no-empty-pattern
  baseURL: async ({}, provide) => {
    await provide(process.env.UI_BASE_URL)
  },
  // eslint-disable-next-line no-empty-pattern
  manifest: async ({}, provide) => {
    await provide(loadManifest(process.env.UI_MANIFEST as string))
  },
})

export { expect }
