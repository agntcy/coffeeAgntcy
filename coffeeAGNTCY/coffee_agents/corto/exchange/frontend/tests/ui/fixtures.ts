import { test as base, expect } from "@playwright/test"

import { collectPageProblems } from "../../../../../ui_testkit/src/problems.mjs"
import { loadManifest } from "../../../../../ui_testkit/src/manifest.mjs"

// The global setup puts the URL of the frontend and the manifest file in the
// environment, so both are read when a test runs and not when a file loads.
// (The fixture callback is called provide, not use: the linter takes use for a
// React hook.)
type Fixtures = {
  manifest: ReturnType<typeof loadManifest>
  pageProblems: string[]
  allowedStatuses: number[]
}

export const test = base.extend<Fixtures>({
  // Every test fails when the page logged an error, threw, or a request failed
  // (a 4xx or 5xx answer or no answer), so a broken page cannot pass silently.
  // Answers of 400 or more that a test expects (a designed refusal).
  allowedStatuses: [[], { option: true }],
  pageProblems: [
    async ({ page, manifest, allowedStatuses }, provide) => {
      const problems = collectPageProblems(
        page,
        Object.values(manifest.urls),
        allowedStatuses,
      )
      await provide(problems)
      expect(problems, "problems the page showed").toEqual([])
    },
    { auto: true },
  ],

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
