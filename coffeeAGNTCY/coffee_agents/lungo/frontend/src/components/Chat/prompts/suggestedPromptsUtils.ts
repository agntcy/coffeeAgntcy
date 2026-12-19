/**
 * Copyright AGNTCY Contributors (https://github.com/agntcy)
 * SPDX-License-Identifier: Apache-2.0
 **/

import type { ReactNode } from "react"
import type { MenuProps } from "@open-ui-kit/core"
import type { ButtonProps, TooltipProps } from "@open-ui-kit/core"
import type { DropdownOption } from "@/types/dropdownOption"
import type { GraphCanvasLayoutMetrics } from "@/contexts/graphCanvasLayout"
import {
  SUGGESTED_PROMPTS_RETRY_BASE_DELAY_MS,
  SUGGESTED_PROMPTS_RETRY_MAX_DELAY_MS,
} from "@/config/requestRetryPolicy"
import {
  EXPECTED_OUTCOME_KINDS,
  type ExpectedOutcome,
  type PromptCategory,
  type SuggestedPromptsResponse,
} from "./PromptTypes"

export const SUGGESTED_PROMPTS_LABEL = "Suggested Prompts"

const PROMPTS_MENU_ANCHOR_GAP_PX = 8
const PROMPTS_MENU_VIEWPORT_MARGIN_PX = 16

/** The wire may carry anything: keep only a known kind with a non empty text. */
export function parseExpectedOutcome(
  value: unknown,
): ExpectedOutcome | undefined {
  if (value === null || typeof value !== "object") return undefined
  const { kind, text } = value as Record<string, unknown>
  if (
    typeof kind !== "string" ||
    !(EXPECTED_OUTCOME_KINDS as readonly string[]).includes(kind) ||
    typeof text !== "string" ||
    text.trim().length === 0
  ) {
    return undefined
  }
  return { kind: kind as ExpectedOutcome["kind"], text }
}

export function parsePromptCategories(
  data: SuggestedPromptsResponse | unknown,
): PromptCategory[] {
  if (data === null || typeof data !== "object" || Array.isArray(data)) {
    return []
  }

  return Object.entries(data as SuggestedPromptsResponse).map(
    ([name, value]) => ({
      name,
      prompts: Array.isArray(value)
        ? value.map((entry) => ({
            prompt: String(entry?.prompt ?? ""),
            description: String(entry?.description ?? ""),
            expectedOutcome: parseExpectedOutcome(entry?.expected_outcome),
          }))
        : [],
    }),
  )
}

export function getRetryDelayMs(retryCount: number): number {
  return Math.min(
    SUGGESTED_PROMPTS_RETRY_BASE_DELAY_MS * 2 ** retryCount,
    SUGGESTED_PROMPTS_RETRY_MAX_DELAY_MS,
  )
}

export function categoriesToMenuOptions(
  categories: PromptCategory[],
  renderItem: (
    prompt: string,
    description: string,
    expectedOutcome?: ExpectedOutcome,
  ) => ReactNode,
): DropdownOption<string>[] {
  return categories
    .flatMap((category) =>
      category.prompts.map((entry) => ({
        category: category.name,
        prompt: String(entry?.prompt ?? ""),
        description: String(entry?.description ?? ""),
        expectedOutcome: entry?.expectedOutcome,
      })),
    )
    .filter((row) => row.prompt.trim().length > 0)
    .map((row) => ({
      label: "",
      value: row.prompt,
      customElement: renderItem(
        row.prompt,
        row.description,
        row.expectedOutcome,
      ),
      menuItemTooltipProps: row.category
        ? { title: row.category.toUpperCase() }
        : undefined,
    }))
}

export function computePromptsMenuMaxWidth(
  triggerRect: Pick<DOMRectReadOnly, "left">,
  layout: GraphCanvasLayoutMetrics,
): number | undefined {
  const { graphCanvasWidth, mainContentLeft, mainContentWidth } = layout
  const candidates: number[] = []

  if (mainContentLeft !== undefined && mainContentWidth !== undefined) {
    const mainRight = mainContentLeft + mainContentWidth
    const availableFromTrigger =
      mainRight - triggerRect.left - PROMPTS_MENU_VIEWPORT_MARGIN_PX
    if (availableFromTrigger > 0) {
      candidates.push(availableFromTrigger)
    }
  }

  if (graphCanvasWidth !== undefined && graphCanvasWidth > 0) {
    candidates.push(graphCanvasWidth)
  }

  return candidates.length > 0 ? Math.floor(Math.min(...candidates)) : undefined
}

export function getPromptsMenuProps(menuMaxWidth?: number): Partial<MenuProps> {
  return {
    anchorOrigin: {
      vertical: -PROMPTS_MENU_ANCHOR_GAP_PX,
      horizontal: "left",
    },
    transformOrigin: {
      vertical: "bottom",
      horizontal: "left",
    },
    sx: { marginTop: 0 },
    slotProps: {
      paper: {
        sx: {
          ...(menuMaxWidth !== undefined ? { maxWidth: menuMaxWidth } : {}),
        },
      },
    },
  }
}

/**
 * The trigger stays interactive while unavailable so the menu can explain the
 * failure, unless the composer disables it outright.
 */
export function isPromptsTriggerInactive(
  isLoading: boolean,
  optionCount: number,
  isUnavailable: boolean,
  disabled = false,
): boolean {
  if (disabled) return true
  if (isUnavailable) return false
  return isLoading || optionCount === 0
}

export function getPromptsTriggerButtonProps(
  isLoading: boolean,
  optionCount: number,
  isUnavailable = false,
  disabled = false,
): ButtonProps {
  const base: ButtonProps = { size: "medium", variant: "primary" }

  if (
    !isPromptsTriggerInactive(isLoading, optionCount, isUnavailable, disabled)
  ) {
    return base
  }

  return {
    ...base,
    "aria-disabled": true,
    tabIndex: -1,
  }
}

export function getPromptsTriggerTooltipProps(
  isLoading: boolean,
  optionCount: number,
  isUnavailable = false,
): Partial<TooltipProps> | undefined {
  if (isLoading) {
    return { title: "Loading prompts..." }
  }
  if (isUnavailable) {
    return { title: "Suggested prompts could not be loaded" }
  }
  if (optionCount === 0) {
    return { title: "No prompts available" }
  }
  return undefined
}
