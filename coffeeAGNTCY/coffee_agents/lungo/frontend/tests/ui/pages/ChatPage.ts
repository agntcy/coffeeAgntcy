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
    this.conversation = page
      .getByTestId("chat")
      .getByRole("region", { name: "Conversation", exact: true })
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

  /**
   * Sends the prompt. Before it does, an observer starts to note every text the
   * conversation shows, so that a stream that arrives faster than the test
   * polls (a replay has no model latency) still counts all its updates.
   */
  async send(): Promise<void> {
    await this.page.evaluate(() => {
      const seen: string[] = []
      const note = () => {
        const chat = document.querySelector('[data-testid="chat"]')
        const text = (chat?.textContent ?? "").replace(/\s+/g, " ").trim()
        if (text && seen[seen.length - 1] !== text) seen.push(text)
      }
      const holder = window as unknown as { __chatStates?: string[] }
      holder.__chatStates = seen
      new MutationObserver(note).observe(document.body, {
        subtree: true,
        childList: true,
        characterData: true,
      })
    })
    await this.sendButton.click()
  }

  /** How many different texts the conversation showed since the last send. */
  private async observedUpdates(): Promise<number> {
    return this.page.evaluate(
      () =>
        (window as unknown as { __chatStates?: string[] }).__chatStates
          ?.length ?? 0,
    )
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

  /**
   * The answer of a streaming page, which grows in the conversation while the
   * backend streams: its steps, then a final response. Polls the text until
   * the final marker shows (or the backend refused the request and a banner
   * shows), and counts the distinct states it saw, so a test can check that
   * the answer arrived in more than one update.
   */
  async streamedAnswer(
    prompt: string,
    finalMarker = "Final response",
    timeoutMs = 240_000,
  ): Promise<{ answer: string; updates: number }> {
    const banner = this.conversation.getByRole("alert")
    const states: string[] = []
    const deadline = Date.now() + timeoutMs
    let text = ""
    while (Date.now() < deadline) {
      if ((await banner.count()) > 0) {
        return {
          answer: (await banner.first().innerText()).trim(),
          updates: Math.max(states.length, await this.observedUpdates()),
        }
      }
      text = (await this.conversation.innerText()).replace(/\s+/g, " ").trim()
      if (text && states[states.length - 1] !== text) states.push(text)
      if (text.includes(finalMarker)) break
      await this.page.waitForTimeout(200)
    }
    expect(text, "the final response of the stream").toContain(finalMarker)
    return {
      answer: text.replace(prompt, "").trim(),
      updates: Math.max(states.length, await this.observedUpdates()),
    }
  }

  /**
   * The answer of a page that shows a progress feed of the agents first: the
   * answer is the last paragraph, once the feed has finished.
   */
  async feedAnswer(timeoutMs = 240_000): Promise<string> {
    const banner = this.conversation.getByRole("alert")
    const paragraph = this.conversation.locator("p").last()
    await expect(this.conversation.getByText("Processing Request")).toBeHidden({
      timeout: timeoutMs,
    })
    await expect(banner.or(paragraph).first()).toBeVisible({
      timeout: timeoutMs,
    })
    const shown = (await banner.count()) > 0 ? banner.first() : paragraph
    return (await shown.innerText()).trim()
  }

  /**
   * The answer of the recruiter page: a feed of the recruiter steps that ends
   * with "Recruiter completed", then the answer as one message (its
   * paragraphs and lists together).
   */
  async recruiterAnswer(timeoutMs = 240_000): Promise<string> {
    const banner = this.conversation.getByRole("alert")
    const completed = this.conversation.getByText("Recruiter completed")
    await expect(banner.or(completed).first()).toBeVisible({
      timeout: timeoutMs,
    })
    if ((await banner.count()) > 0)
      return (await banner.first().innerText()).trim()
    const bodies = this.conversation.locator(".MuiTypography-body1")
    // The answer is the last message, after the one that holds the feed.
    await expect
      .poll(
        async () =>
          (await bodies.last().innerText()).includes("Recruiter completed"),
        {
          timeout: timeoutMs,
        },
      )
      .toBe(false)
    return (await bodies.last().innerText()).trim()
  }

  /**
   * The answer of the supply chain page: the rounds of messages of the run,
   * then the checker verdict (PASS, FAIL or INVALID) with the failure codes.
   * The answer is the text from the verdict on. The run is designed to fail
   * in some share of the runs, so a test judges that a verdict exists, not
   * which one.
   */
  async verdictAnswer(timeoutMs = 240_000): Promise<string> {
    const banner = this.conversation.getByRole("alert")
    const verdict = this.conversation.getByText(/Checker verdict: \w+/)
    await expect(banner.or(verdict).first()).toBeVisible({
      timeout: timeoutMs,
    })
    if ((await banner.count()) > 0)
      return (await banner.first().innerText()).trim()
    const text = (await this.conversation.innerText()).replace(/\s+/g, " ")
    return text.slice(text.indexOf("Checker verdict")).trim()
  }
}
