// @ts-check
// Copyright AGNTCY Contributors (https://github.com/agntcy)
// SPDX-License-Identifier: Apache-2.0

/**
 * Tell the replay proxy of a serve run which recording the browser test is
 * about to replay, and optionally start a new conversation. A browser test
 * cannot call the recorder, so the proxy is asked over HTTP. Does nothing when
 * the run uses the real model (the manifest has no `replay_proxy`).
 *
 * @param {{ replay_proxy?: { url: string, key: string } }} manifest
 * @param {string | null} prompt the id of the prompt (its recording), or null for none
 * @param {boolean} [reset] forget which recorded samples were followed
 */
export async function scopeReplay(manifest, prompt, reset = false) {
  const control = manifest.replay_proxy
  if (!control) return
  const response = await fetch(`${control.url}/llm_testkit/scope`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: `Bearer ${control.key}`,
    },
    body: JSON.stringify({ prompt, reset }),
  })
  if (!response.ok) {
    throw new Error(`the replay proxy refused the scope: ${response.status}`)
  }
}
