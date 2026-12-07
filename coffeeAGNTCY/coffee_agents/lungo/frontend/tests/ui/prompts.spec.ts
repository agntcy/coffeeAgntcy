import { checkAnswer } from "../../../../ui_testkit/src/expectations.mjs"
import { loadManifest } from "../../../../ui_testkit/src/manifest.mjs"
import { expect, test } from "./fixtures"
import { ChatPage } from "./pages/ChatPage"

// One test per suggested prompt of the served group, made from the manifest of
// the backend that serves it: the prompt text, the answers it may get and what
// its answer must satisfy are never written here. Real model: the answer is
// judged by the terms of its case.
const manifest = loadManifest(process.env.UI_MANIFEST as string)

// The left-hand menu entries of the pages that serve the group. A streaming
// page shows the answer growing in more than one update.
const PAGES: Record<
  string,
  { workflow: string; transport: string; streaming: boolean }[]
> = {
  auction: [
    { workflow: "Publish Subscribe", transport: "A2A SLIM", streaming: false },
    {
      workflow: "Publish Subscribe Streaming",
      transport: "A2A SLIM",
      streaming: true,
    },
  ],
}
const pages = PAGES[process.env.UI_SERVE_GROUP ?? "auction"]

for (const entry of pages) {
  test.describe(entry.workflow, () => {
    for (const prompt of manifest.prompts.filter((item) => item.covered)) {
      test.describe(prompt.id, () => {
        // A prompt that is refused by design gets a status of 400 or more.
        test.use({ allowedStatuses: prompt.statuses ?? [] })

        test("gives an answer that satisfies its case", async ({ page }) => {
          const chat = new ChatPage(page)
          await chat.openWorkflow(entry.workflow, entry.transport)

          await chat.selectPrompt(prompt.text)
          await chat.send()

          const refused = prompt.statuses?.some((status) => status >= 400)
          if (entry.streaming) {
            const streamed = await chat.streamedAnswer(prompt.text)
            if (refused) {
              // The stream masks the reason of a failure on purpose (a fixed
              // generic error, the detail only in the server log), so a prompt
              // refused by design only has to show an error, not its reason.
              expect(streamed.answer, "a refusal shows an error").toMatch(
                /error/i,
              )
              return
            }
            expect(streamed.updates, "updates seen").toBeGreaterThan(1)
            expect(
              checkAnswer(streamed.answer, prompt.expectations),
              streamed.answer,
            ).toBeNull()
            return
          }

          const answer = await chat.answer()
          expect(checkAnswer(answer, prompt.expectations), answer).toBeNull()
        })
      })
    }
  })
}
