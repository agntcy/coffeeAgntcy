// @ts-check
// Copyright AGNTCY Contributors (https://github.com/agntcy)
// SPDX-License-Identifier: Apache-2.0
import { killGroup, logTail, sleep, spawnLogged } from "./process.mjs"

/**
 * Start a frontend dev server and wait until its URL answers.
 *
 * @param {object} options
 * @param {string} options.command
 * @param {string[]} [options.args]
 * @param {string} [options.cwd]
 * @param {Record<string, string>} [options.env]
 * @param {string} options.url
 * @param {string} options.logFile
 * @param {number} [options.timeoutMs]
 * @returns {Promise<{ stop: () => Promise<void> }>}
 */
export async function startDevServer({ command, args = [], cwd, env = {}, url, logFile, timeoutMs = 2 * 60 * 1000 }) {
  const child = spawnLogged({ command, args, cwd, env, logFile })
  const deadline = Date.now() + timeoutMs
  for (;;) {
    if (child.exitCode !== null) {
      throw new Error(`dev server exited with code ${child.exitCode}:\n${logTail(logFile)}`)
    }
    try {
      if ((await fetch(url)).ok) break
    } catch {
      // not listening yet
    }
    if (Date.now() > deadline) {
      await killGroup(child, 2000)
      throw new Error(`dev server did not answer within ${timeoutMs} ms at ${url}:\n${logTail(logFile)}`)
    }
    await sleep(250)
  }
  return { stop: () => killGroup(child) }
}
