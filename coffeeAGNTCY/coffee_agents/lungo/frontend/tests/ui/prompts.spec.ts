import { checkAnswer } from "../../../../ui_testkit/src/expectations.mjs"
import { loadManifest } from "../../../../ui_testkit/src/manifest.mjs"
import { expect, test } from "./fixtures"
import { ChatPage } from "./pages/ChatPage"

// One test per suggested prompt of the served group, made from the manifest of
// the backend that serves it: the prompt text, the answers it may get and what
// its answer must satisfy are never written here. Real model: the answer is
// judged by the terms of its case.
const manifest = loadManifest(process.env.UI_MANIFEST as string)

// The left-hand menu entry of the page that serves the group.
const PAGES: Record<string, { workflow: string; transport: string }> = {
  auction: { workflow: "Publish Subscribe", transport: "A2A SLIM" },
}
const page = PAGES[process.env.UI_SERVE_GROUP ?? "auction"]

for (const prompt of manifest.prompts.filter((entry) => entry.covered)) {
  test.describe(prompt.id, () => {
    // A prompt that is refused by design gets a status of 400 or more.
    test.use({ allowedStatuses: prompt.statuses ?? [] })

    test("gives an answer that satisfies its case", async ({
      page: browser,
    }) => {
      const chat = new ChatPage(browser)
      await chat.openWorkflow(page.workflow, page.transport)

      await chat.selectPrompt(prompt.text)
      await chat.send()
      const answer = await chat.answer()

      expect(checkAnswer(answer, prompt.expectations), answer).toBeNull()
    })
  })
}
