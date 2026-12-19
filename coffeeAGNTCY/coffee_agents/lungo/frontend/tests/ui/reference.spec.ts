import { expect, test } from "./fixtures"
import { ChatPage } from "./pages/ChatPage"

// The Reference Library entries are documentation only: they show the pattern
// (diagram, use case, scenario, workflow) and no backend serves a prompt for
// them, so the chat must offer none and must not be able to send one.
test("a documentation entry shows its pattern and offers no prompts", async ({
  page,
}) => {
  const chat = new ChatPage(page)
  await page.goto("/")
  const library = page.getByRole("region", {
    name: "Reference Library",
    exact: true,
  })
  // The categories are regions of the library; the entries are the buttons
  // inside them (the category rows themselves are buttons outside them).
  const entries = library.getByRole("region").getByRole("button")
  await expect(entries.first()).toBeVisible()
  const names = (await entries.allInnerTexts()).map((text) => text.trim())
  expect(names.length, "documentation entries").toBeGreaterThan(0)

  for (const name of names) {
    await library.getByRole("button", { name, exact: true }).click()

    await expect(
      page.getByRole("heading", { level: 1, name, exact: true }),
      `${name} shows its pattern`,
    ).toBeVisible()
    await expect(chat.dropdownButton, `${name} offers prompts`).toHaveCount(0)
    await expect(chat.sendButton, `${name} can send`).toBeDisabled()
  }
})
