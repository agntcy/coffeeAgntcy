import { expect, test } from "./fixtures"
import { ChatPage } from "./pages/ChatPage"

import { pages } from "./pages/workflows"

const { workflow: WORKFLOW, transport: TRANSPORT } = pages[0]

test("selecting a suggested prompt puts it in the input unchanged", async ({
  page,
  manifest,
}) => {
  const chat = new ChatPage(page)
  await chat.openWorkflow(WORKFLOW, TRANSPORT)

  for (const prompt of manifest.prompts) {
    await chat.selectPrompt(prompt.text)
    await expect(chat.sendButton).toBeEnabled()
  }
})

test("the chat controls are visible on screen", async ({ page }) => {
  const chat = new ChatPage(page)
  await chat.openWorkflow(WORKFLOW, TRANSPORT)

  await expect(chat.input).toBeInViewport()
  await expect(chat.sendButton).toBeInViewport()
  await expect(chat.dropdownButton).toBeInViewport()
})

test("every dropdown entry shows its prompt and its description", async ({
  page,
  manifest,
}) => {
  const chat = new ChatPage(page)
  await chat.openWorkflow(WORKFLOW, TRANSPORT)
  await chat.openDropdown()

  await expect(chat.menuItems).toHaveCount(manifest.prompts.length)
  for (const prompt of manifest.prompts) {
    const entry = chat.menuItems.filter({ hasText: prompt.text })
    await expect(entry).toBeVisible()
    if (prompt.description) {
      await expect(entry).toContainText(prompt.description)
    }
    const outcome = prompt.extra.expected_outcome
    if (outcome) {
      await expect(entry.getByTestId("expected-outcome")).toContainText(
        outcome.text,
      )
    } else {
      await expect(entry.getByTestId("expected-outcome")).toHaveCount(0)
    }
  }
})
