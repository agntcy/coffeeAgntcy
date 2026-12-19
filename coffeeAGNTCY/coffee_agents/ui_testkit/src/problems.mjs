// @ts-check
// Copyright AGNTCY Contributors (https://github.com/agntcy)
// SPDX-License-Identifier: Apache-2.0

/**
 * Collect what a page does wrong while a test runs: an uncaught error, a
 * console error, a request that failed, or an answer of 400 or more. A
 * UI test fails when the list is not empty, so a broken page cannot pass
 * silently.
 *
 * Only the backends the serve run started are judged (`servedOrigins`): the
 * page of one lungo group also calls the backends of the other groups,
 * which are not running, and that is not a defect of the group under test.
 * A request the page cancelled itself (ERR_ABORTED, such as a refetch) is
 * not a failure either.
 *
 * @param {import("@playwright/test").Page} page
 * @param {string[]} servedOrigins URLs of the started backends
 * @param {number[]} [allowedStatuses] answers of 400 or more that the prompt under test is designed
 *   to get (the `statuses` of its case), so a designed refusal is not a problem
 * @returns {string[]} the live list of problems
 */
export function collectPageProblems(page, servedOrigins, allowedStatuses = []) {
  const origins = servedOrigins.map((url) => new URL(url).origin)
  /** @type {string[]} */
  const problems = []
  const served = (/** @type {string} */ url) => {
    try {
      return origins.includes(new URL(url).origin)
    } catch {
      return false
    }
  }

  page.on("pageerror", (error) => problems.push(`page error: ${error.message}`))
  page.on("console", (message) => {
    const designed = allowedStatuses.some((status) =>
      message.text().includes(`status of ${status}`),
    )
    if (message.type() === "error" && served(message.location().url) && !designed) {
      problems.push(`console error: ${message.text()}`)
    }
  })
  page.on("requestfailed", (request) => {
    const reason = request.failure()?.errorText ?? ""
    if (served(request.url()) && !reason.includes("ERR_ABORTED")) {
      problems.push(`request failed: ${request.method()} ${request.url()} (${reason})`)
    }
  })
  page.on("response", (response) => {
    if (
      response.status() >= 400 &&
      served(response.url()) &&
      !allowedStatuses.includes(response.status())
    ) {
      problems.push(`${response.status()}: ${response.request().method()} ${response.url()}`)
    }
  })
  return problems
}
