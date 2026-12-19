// @ts-check
// Copyright AGNTCY Contributors (https://github.com/agntcy)
// SPDX-License-Identifier: Apache-2.0

/**
 * @typedef {object} Expectations
 * @property {string[]} [required_terms]
 * @property {string[]} [required_patterns]
 * @property {string[]} [forbidden_terms]
 */

/**
 * Why an answer fails the expectations of its prompt, or null when it
 * satisfies them. Same rules and messages as `check_answer` of llm_testkit
 * (terms and patterns match without regard to case, the first problem wins),
 * so a UI test and a backend test judge an answer the same way. The
 * similarity floor is not checked here: it needs the embedding model, which
 * only the Python side has.
 *
 * @param {string} text
 * @param {Expectations | null} expectations
 * @returns {string | null}
 */
export function checkAnswer(text, expectations) {
  if (!expectations) {
    throw new Error("no expectations: the prompt has no case file yet")
  }
  const lowered = text.toLowerCase()
  for (const term of expectations.required_terms ?? []) {
    if (!lowered.includes(term.toLowerCase())) return `missing required term '${term}'`
  }
  for (const pattern of expectations.required_patterns ?? []) {
    if (!new RegExp(pattern, "i").test(text)) return `no match for required pattern '${pattern}'`
  }
  for (const term of expectations.forbidden_terms ?? []) {
    if (lowered.includes(term.toLowerCase())) return `contains forbidden term '${term}'`
  }
  return null
}
