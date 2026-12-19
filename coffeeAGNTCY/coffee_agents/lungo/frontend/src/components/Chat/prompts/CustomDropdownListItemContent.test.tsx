/**
 * Copyright AGNTCY Contributors (https://github.com/agntcy)
 * SPDX-License-Identifier: Apache-2.0
 */

import { describe, expect, it } from "vitest"
import { render, screen } from "@testing-library/react"
import { CustomDropdownListItemContent } from "./CustomDropdownListItemContent"

describe("CustomDropdownListItemContent", () => {
  it("shows the kind and the text of the expected outcome", () => {
    render(
      <CustomDropdownListItemContent
        prompt="Buy"
        description="d"
        expectedOutcome={{ kind: "refusal", text: "The order is refused." }}
      />,
    )

    expect(screen.getByText("Expected: refusal")).toBeInTheDocument()
    expect(screen.getByText("The order is refused.")).toBeInTheDocument()
  })

  it.each([
    ["answer_only", "Expected: answer only"],
    ["designed_failure", "Expected: designed failure"],
  ] as const)("labels the kind %s", (kind, label) => {
    render(
      <CustomDropdownListItemContent
        prompt="p"
        expectedOutcome={{ kind, text: "t" }}
      />,
    )

    expect(screen.getByText(label)).toBeInTheDocument()
  })

  it("shows no expectation line without an expected outcome", () => {
    render(<CustomDropdownListItemContent prompt="Ask" description="d" />)

    expect(screen.queryByText(/^Expected:/)).not.toBeInTheDocument()
  })
})
