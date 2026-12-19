import { expect, test } from "./fixtures"
import { ChatPage } from "./pages/ChatPage"

test("selecting a suggested prompt sends it as is and an answer arrives", async ({
  page,
  manifest,
  replayScope,
}) => {
  const chat = new ChatPage(page)
  await chat.open()

  const [prompt] = manifest.prompts
  await replayScope(prompt.id)
  await chat.selectPrompt(prompt.text)

  expect((await chat.answer()).length).toBeGreaterThan(0)
})

test("the chat controls are visible on screen", async ({ page }) => {
  const chat = new ChatPage(page)
  await chat.open()

  await expect(chat.input).toBeInViewport()
  await expect(chat.sendButton).toBeInViewport()
  await expect(chat.dropdownButton).toBeInViewport()
})

test("every dropdown entry shows its prompt and its description", async ({
  page,
  manifest,
}) => {
  const chat = new ChatPage(page)
  await chat.open()
  await chat.openDropdown()

  await expect(chat.menuItems).toHaveCount(manifest.prompts.length)
  for (const prompt of manifest.prompts) {
    const entry = chat.menuItems.filter({ hasText: prompt.text })
    await expect(entry).toBeVisible()
    if (prompt.description) {
      await expect(entry).toContainText(prompt.description)
    }
  }
})
