// @ts-check
// Copyright AGNTCY Contributors (https://github.com/agntcy)
// SPDX-License-Identifier: Apache-2.0
import { readFileSync } from "node:fs"

/**
 * @typedef {object} ManifestPrompt
 * @property {string} id stable identifier of the prompt (llm_testkit.prompts.prompt_id)
 * @property {string} text
 * @property {string | null} description
 * @property {string} group
 * @property {string | null} category
 * @property {number} index
 * @property {Record<string, any>} extra the other fields of the served entry (`expected_outcome`, the supply chain `case`)
 * @property {boolean} covered a case file with expectations exists
 * @property {import("./expectations.mjs").Expectations | null} expectations
 * @property {string[]} agents
 * @property {string[]} after
 * @property {number[]} statuses HTTP statuses the prompt may get (a designed refusal has 400 or more)
 */

/**
 * @typedef {object} Manifest
 * @property {string} project
 * @property {Record<string, string>} urls URLs of the backends the serve run started
 * @property {Record<string, string>} frontend_env VITE_* variables with which the frontend finds the backends
 * @property {ManifestPrompt[]} prompts
 * @property {{ url: string, key: string }} [replay_proxy] where a test puts a recording in scope (only when the run replays)
 */

/**
 * Read the ready file that a serve run of pytest writes.
 *
 * @param {string} file
 * @returns {Manifest}
 */
export function loadManifest(file) {
  const data = JSON.parse(readFileSync(file, "utf8"))
  if (!data.urls || !Array.isArray(data.prompts)) {
    throw new Error(`${file} is not a manifest: it needs 'urls' and 'prompts'`)
  }
  return { frontend_env: {}, ...data }
}

/**
 * @param {Manifest} manifest
 * @returns {ManifestPrompt[]}
 */
export function coveredPrompts(manifest) {
  return manifest.prompts.filter((prompt) => prompt.covered)
}
