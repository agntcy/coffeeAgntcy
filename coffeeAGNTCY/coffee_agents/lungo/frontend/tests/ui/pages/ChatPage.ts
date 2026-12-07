import { expect, type Locator, type Page } from "@playwright/test"

/**
 * The chat of a lungo workflow page: the left-hand menu entry, the suggested
 * prompts dropdown, the input and the answer. Tests talk to the page only
 * through this class, so a change of markup is fixed in one place.
 */
export class ChatPage {
  readonly page: Page
  readonly dropdownButton: Locator
  readonly menuItems: Locator
  readonly input: Locator
  readonly sendButton: Locator
  readonly conversation: Locator

  constructor(page: Page) {
    this.page = page
    this.dropdownButton = page.getByRole("button", {
      name: "Suggested Prompts",
    })
    this.menuItems = page.getByRole("menuitem")
    this.input = page.getByRole("textbox", { name: "Message to agents" })
    this.sendButton = page.getByRole("button", { name: "Send", exact: true })
    this.conversation = page.getByRole("region", { name: "Conversation" })
  }

  /** Opens a menu entry: the workflow region and one of its transports. */
  async openWorkflow(workflow: string, transport: string): Promise<void> {
    await this.page.goto("/")
    await this.page
      .getByRole("region", { name: workflow, exact: true })
      .getByRole("button", { name: transport })
      .click()
    await expect(this.dropdownButton).toBeEnabled()
  }

  async openDropdown(): Promise<void> {
    await this.dropdownButton.click()
    await expect(this.menuItems.first()).toBeVisible()
  }

  /** Picks a prompt from the dropdown. On this page that only fills the input. */
  async selectPrompt(text: string): Promise<void> {
    await this.openDropdown()
    await this.menuItems.filter({ hasText: text }).first().click()
    await expect(this.input).toHaveValue(text)
  }

  async send(): Promise<void> {
    await this.sendButton.click()
  }

  /**
   * The text of the agent answer once it has arrived. A request the backend
   * refused shows as an error banner instead, and its text is the answer.
   */
  async answer(timeoutMs = 240_000): Promise<string> {
    const loading = this.conversation.getByText("Agent is responding")
    await expect(loading).toBeHidden({ timeout: timeoutMs })
    const banner = this.conversation.getByRole("alert")
    const body = this.conversation.locator(".MuiTypography-body1").last()
    await expect(banner.or(body).first()).not.toBeEmpty({ timeout: timeoutMs })
    const shown = (await banner.count()) > 0 ? banner.first() : body
    return (await shown.innerText()).trim()
  }
}
