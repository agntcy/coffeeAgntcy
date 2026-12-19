/**
 * Copyright AGNTCY Contributors (https://github.com/agntcy)
 * SPDX-License-Identifier: Apache-2.0
 **/

/** What a prompt is designed to produce, when its text does not show it. */
export const EXPECTED_OUTCOME_KINDS = [
  "answer_only",
  "designed_failure",
  "refusal",
] as const

export type ExpectedOutcomeKind = (typeof EXPECTED_OUTCOME_KINDS)[number]

export interface ExpectedOutcome {
  kind: ExpectedOutcomeKind
  text: string
}

export interface Prompt {
  prompt: string
  description: string
  /** Shown next to the prompt, never sent to the agent. */
  expectedOutcome?: ExpectedOutcome
}

/** Single entry in a suggested-prompts category list (wire may omit fields). */
export type SuggestedPromptsPromptWire = {
  prompt?: string
  description?: string
  expected_outcome?: unknown
}

/** GET /suggested-prompts JSON body: category name → prompt entries. */
export type SuggestedPromptsResponse = Record<
  string,
  SuggestedPromptsPromptWire[]
>

export interface PromptCategory {
  name: string
  prompts: Prompt[]
}
