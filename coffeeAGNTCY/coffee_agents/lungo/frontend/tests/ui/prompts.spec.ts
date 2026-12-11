import { checkAnswer } from "../../../../ui_testkit/src/expectations.mjs"
import { loadManifest } from "../../../../ui_testkit/src/manifest.mjs"
import { expect, test } from "./fixtures"
import { ChatPage } from "./pages/ChatPage"
import { pages } from "./pages/workflows"

// One test per suggested prompt of the served group that ends a sequence (a
// prompt that no other prompt follows), made from the manifest of the backend
// that serves it: the prompt text, the sequence, the answers it may get and
// what each answer must satisfy are never written here. A prompt that follows
// others (the recruiter's seq:1..5) is run after them in the same page, and
// every step is judged by its own case. Real model.
const manifest = loadManifest(process.env.UI_MANIFEST as string)
const covered = manifest.prompts.filter((item) => item.covered)
const byId = new Map(covered.map((item) => [item.id, item]))
const followed = new Set(covered.flatMap((item) => item.after))
const ends = covered.filter((item) => !followed.has(item.id))

for (const entry of pages) {
  test.describe(entry.workflow, () => {
    for (const end of ends) {
      const steps = [...end.after.map((id) => byId.get(id)!), end]
      test.describe(end.id, () => {
        // A prompt that is refused by design gets a status of 400 or more.
        test.use({
          allowedStatuses: steps.flatMap((step) => step.statuses ?? []),
        })

        test("gives answers that satisfy their cases", async ({
          page,
          replayScope,
        }) => {
          const chat = new ChatPage(page)
          const sent: string[] = []
          page.on("request", (request) => {
            if (request.method() === "POST") {
              sent.push(request.postData() ?? "")
            }
          })
          await chat.openWorkflow(entry.workflow, entry.transport)

          for (const prompt of steps) {
            await replayScope(prompt.id)
            await chat.selectPrompt(prompt.text)
            sent.length = 0
            await chat.send()
            // The page shows the new prompt before it waits for the answer.
            await expect(chat.conversation).toContainText(prompt.text)

            // What the page shows about the designed outcome stays out of the
            // request: only the prompt is sent.
            const outcome = prompt.extra.expected_outcome
            if (outcome) {
              const body = sent.join("\n")
              expect(body, `${prompt.id} request`).toContain(
                JSON.stringify(prompt.text).slice(1, 41),
              )
              expect(body, `${prompt.id} request`).not.toContain(outcome.text)
            }

            const refused = prompt.statuses?.some((status) => status >= 400)
            if (entry.kind === "stream") {
              const streamed = await chat.streamedAnswer(prompt.text)
              if (refused) {
                // The stream masks the reason of a failure on purpose (a fixed
                // generic error, the detail only in the server log), so a
                // prompt refused by design only has to show an error.
                expect(streamed.answer, "a refusal shows an error").toMatch(
                  /error/i,
                )
                continue
              }
              expect(streamed.updates, "updates seen").toBeGreaterThan(1)
              expect(
                checkAnswer(streamed.answer, prompt.expectations),
                streamed.answer,
              ).toBeNull()
              continue
            }

            const answer =
              entry.kind === "feed"
                ? await chat.feedAnswer()
                : entry.kind === "recruiter"
                  ? await chat.recruiterAnswer()
                  : entry.kind === "verdict"
                    ? await chat.verdictAnswer()
                    : await chat.answer()
            expect(
              checkAnswer(answer, prompt.expectations),
              `${prompt.id}: ${answer}`,
            ).toBeNull()
          }
        })
      })
    }
  })
}
