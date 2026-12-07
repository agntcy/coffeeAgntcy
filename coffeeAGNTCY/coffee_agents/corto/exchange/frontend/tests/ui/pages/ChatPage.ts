import { expect, type Locator, type Page } from "@playwright/test"

/**
 * The chat of the exchange page: the suggested prompts dropdown, the input
 * and the answer. Tests talk to the page only through this class, so a change
 * of markup is fixed in one place.
 */
export class ChatPage {
  readonly page: Page
  readonly dropdownButton: Locator
  readonly menuItems: Locator
  readonly input: Locator
  readonly sendButton: Locator
  readonly messages: Locator

  constructor(page: Page) {
    this.page = page
    this.dropdownButton = page.getByRole("button", {
      name: "Suggested Prompts",
    })
    this.menuItems = page.getByRole("menuitem")
    this.input = page.getByRole("textbox", { name: "Message to agents" })
    this.sendButton = page.getByRole("button", { name: "Send", exact: true })
    this.messages = page.getByRole("region", { name: "Chat messages" })
  }

  async open(): Promise<void> {
    await this.page.goto("/")
    await expect(this.dropdownButton).toBeEnabled()
  }

  async openDropdown(): Promise<void> {
    await this.dropdownButton.click()
    await expect(this.menuItems.first()).toBeVisible()
  }

  /**
   * Picks a prompt from the dropdown. On this page that sends it at once, as
   * the text of the entry, and shows it as the user message.
   */
  async selectPrompt(text: string): Promise<void> {
    await this.openDropdown()
    await this.menuItems.filter({ hasText: text }).first().click()
    await expect(this.messages).toContainText(text)
  }

  /** Types a prompt and sends it. */
  async type(text: string): Promise<void> {
    await this.input.fill(text)
    await this.sendButton.click()
  }

  /** The text of the agent answer once it has arrived. */
  async answer(timeoutMs = 240_000): Promise<string> {
    const loading = this.messages.getByText("Agent is responding")
    await expect(loading).toBeVisible()
    await expect(loading).toBeHidden({ timeout: timeoutMs })
    const bodies = this.messages.locator(".MuiTypography-body1")
    await expect(bodies).toHaveCount(2)
    return (await bodies.nth(1).innerText()).trim()
  }
}
