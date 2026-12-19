// @ts-check
// Copyright AGNTCY Contributors (https://github.com/agntcy)
// SPDX-License-Identifier: Apache-2.0
import { closeSync, openSync, readFileSync } from "node:fs"
import { spawn } from "node:child_process"

/** @param {number} ms */
export const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

/**
 * Spawn a process whose output goes to a log file, in a process group of its
 * own so that stopping it stops what it started (npm, uv and pytest all start
 * children).
 *
 * @param {object} options
 * @param {string} options.command
 * @param {string[]} [options.args]
 * @param {string} [options.cwd]
 * @param {Record<string, string>} [options.env]
 * @param {string} options.logFile
 * @returns {import("node:child_process").ChildProcess & { exit: Promise<number | null> }}
 */
export function spawnLogged({ command, args = [], cwd, env = {}, logFile }) {
  const log = openSync(logFile, "w")
  const child = spawn(command, args, {
    cwd,
    env: { ...process.env, ...env },
    stdio: ["ignore", log, log],
    detached: true,
  })
  closeSync(log)
  const exit = new Promise((resolve) => {
    child.once("exit", (code) => resolve(code))
    child.once("error", () => resolve(null))
  })
  return Object.assign(child, { exit })
}

/**
 * The last lines of a log, for an error message.
 *
 * @param {string} file
 * @param {number} [lines]
 */
export function logTail(file, lines = 15) {
  try {
    return readFileSync(file, "utf8").split("\n").slice(-lines).join("\n").trim()
  } catch {
    return "(no log)"
  }
}

/**
 * Stop a process group: SIGTERM, then SIGKILL after a grace period.
 *
 * @param {import("node:child_process").ChildProcess & { exit: Promise<number | null> }} child
 * @param {number} [graceMs]
 */
export async function killGroup(child, graceMs = 8000) {
  if (child.pid === undefined || child.exitCode !== null) return
  const signal = (/** @type {NodeJS.Signals} */ name) => {
    try {
      process.kill(-/** @type {number} */ (child.pid), name)
    } catch {
      // the group is already gone
    }
  }
  signal("SIGTERM")
  const winner = await Promise.race([child.exit.then(() => "exited"), sleep(graceMs).then(() => "late")])
  if (winner === "late") {
    signal("SIGKILL")
    await child.exit
  }
}
