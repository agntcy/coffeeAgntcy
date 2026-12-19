// @ts-check
// Copyright AGNTCY Contributors (https://github.com/agntcy)
// SPDX-License-Identifier: Apache-2.0
import { existsSync, rmSync, writeFileSync } from "node:fs"

import { loadManifest } from "./manifest.mjs"
import { killGroup, logTail, sleep, spawnLogged } from "./process.mjs"

/**
 * Start a pytest run in serve mode and wait until it is ready. The protocol is
 * the one of `llm_testkit/serve.py`: the run writes the ready file (URLs of the
 * backends and the manifest of the prompts), stops when `<ready file>.stop`
 * exists, and ends by itself if this process dies (`UI_SERVE_PARENT_PID`).
 *
 * @param {object} options
 * @param {string} options.command
 * @param {string[]} [options.args]
 * @param {string} [options.cwd]
 * @param {Record<string, string>} [options.env]
 * @param {string} options.readyFile
 * @param {number} [options.timeoutMs] how long the stack may take to come up
 * @param {number} [options.stopTimeoutMs] how long a stop may take before the run is killed
 * @param {(child: import("node:child_process").ChildProcess) => void} [options.onSpawn]
 * @returns {Promise<{ manifest: import("./manifest.mjs").Manifest, readyFile: string, stop: () => Promise<number | null> }>}
 */
export async function startServe({
  command, args = [], cwd, env = {}, readyFile, timeoutMs = 10 * 60 * 1000, stopTimeoutMs = 2 * 60 * 1000, onSpawn,
}) {
  const stopFile = `${readyFile}.stop`
  const logFile = `${readyFile}.log`
  // Files of an earlier run must not be taken for this one.
  for (const file of [readyFile, stopFile]) rmSync(file, { force: true })

  const child = spawnLogged({
    command, args, cwd, logFile,
    env: { ...env, UI_SERVE_READY_FILE: readyFile, UI_SERVE_PARENT_PID: String(process.pid) },
  })
  onSpawn?.(child)

  const deadline = Date.now() + timeoutMs
  while (!existsSync(readyFile)) {
    if (child.exitCode !== null) {
      throw new Error(`serve exited with code ${child.exitCode} before it was ready:\n${logTail(logFile)}`)
    }
    if (Date.now() > deadline) {
      await killGroup(child, 2000)
      rmSync(readyFile, { force: true })
      throw new Error(`serve was not ready within ${timeoutMs} ms:\n${logTail(logFile)}`)
    }
    await sleep(250)
  }

  let stopping = null
  const stop = () => {
    stopping ??= (async () => {
      writeFileSync(stopFile, "")
      const winner = await Promise.race([child.exit, sleep(stopTimeoutMs).then(() => "late")])
      if (winner === "late") {
        await killGroup(child, 2000)
        return null
      }
      return /** @type {number | null} */ (winner)
    })()
    return stopping
  }
  return { manifest: loadManifest(readyFile), readyFile, stop }
}
