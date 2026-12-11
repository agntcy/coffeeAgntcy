/**
 * Copyright AGNTCY Contributors (https://github.com/agntcy)
 * SPDX-License-Identifier: Apache-2.0
 **/

import React from "react"
import { Stack, Typography } from "@open-ui-kit/core"
import type { ExpectedOutcome, ExpectedOutcomeKind } from "./PromptTypes"

const EXPECTED_OUTCOME_LABELS: Record<ExpectedOutcomeKind, string> = {
  answer_only: "Expected: answer only",
  designed_failure: "Expected: designed failure",
  refusal: "Expected: refusal",
}

const dropdownItemTextSx = {
  whiteSpace: "normal" as const,
  overflowWrap: "anywhere" as const,
  wordBreak: "break-word" as const,
}

export interface CustomDropdownListItemContentProps {
  prompt: string
  description?: string
  expectedOutcome?: ExpectedOutcome
}

export const CustomDropdownListItemContent: React.FC<
  CustomDropdownListItemContentProps
> = ({ prompt, description, expectedOutcome }) => {
  return (
    <Stack direction="column" sx={{ minWidth: 0, width: "100%" }}>
      <Typography variant="body1Semibold" sx={dropdownItemTextSx}>
        {prompt}
      </Typography>
      {description ? (
        <Typography variant="body1" sx={dropdownItemTextSx}>
          {description}
        </Typography>
      ) : null}
      {expectedOutcome ? (
        <Typography
          variant="body1"
          data-testid="expected-outcome"
          sx={dropdownItemTextSx}
        >
          <strong>{EXPECTED_OUTCOME_LABELS[expectedOutcome.kind]}</strong>{" "}
          {expectedOutcome.text}
        </Typography>
      ) : null}
    </Stack>
  )
}
