/**
 * Copyright AGNTCY Contributors (https://github.com/agntcy)
 * SPDX-License-Identifier: Apache-2.0
 */

import { describe, expect, it, vi } from "vitest"
import {
  categoriesToMenuOptions,
  parsePromptCategories,
} from "./suggestedPromptsUtils"

const refusal = { kind: "refusal", text: "The order is refused." }

describe("parsePromptCategories expected outcome", () => {
  it("keeps a valid expected outcome", () => {
    const [category] = parsePromptCategories({
      purchaser: [
        { prompt: "Buy", description: "d", expected_outcome: refusal },
      ],
    })

    expect(category.prompts[0].expectedOutcome).toEqual(refusal)
  })

  it("has no expected outcome when the entry states none", () => {
    const [category] = parsePromptCategories({
      buyer: [{ prompt: "Ask", description: "d" }],
    })

    expect(category.prompts[0].expectedOutcome).toBeUndefined()
  })

  it.each([
    ["a string", "refused"],
    ["an unknown kind", { kind: "surprise", text: "x" }],
    ["an empty text", { kind: "refusal", text: " " }],
    ["a missing text", { kind: "refusal" }],
  ])("ignores %s", (_name, expected_outcome) => {
    const [category] = parsePromptCategories({
      buyer: [{ prompt: "Ask", expected_outcome }],
    })

    expect(category.prompts[0].expectedOutcome).toBeUndefined()
  })
})

describe("categoriesToMenuOptions expected outcome", () => {
  it("hands the expected outcome to the item renderer and keeps the prompt as the value", () => {
    const renderItem = vi.fn(() => null)
    const categories = parsePromptCategories({
      purchaser: [
        { prompt: "Buy", description: "d", expected_outcome: refusal },
      ],
    })

    const [option] = categoriesToMenuOptions(categories, renderItem)

    expect(option.value).toBe("Buy")
    expect(renderItem).toHaveBeenCalledWith("Buy", "d", refusal)
  })
})
