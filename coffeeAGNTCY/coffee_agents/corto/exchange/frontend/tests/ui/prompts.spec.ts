import { checkAnswer } from "../../../../../ui_testkit/src/expectations.mjs"
import { loadManifest } from "../../../../../ui_testkit/src/manifest.mjs"
import { expect, test } from "./fixtures"
import { ChatPage } from "./pages/ChatPage"

// One test per suggested prompt, made from the manifest of the backend that
// serves it: the prompt text and what its answer must satisfy are never
// written here. Real model: the answer is judged by the terms of its case.
const manifest = loadManifest(process.env.UI_MANIFEST as string)

for (const prompt of manifest.prompts.filter((entry) => entry.covered)) {
  test(`suggested prompt ${prompt.id} gives an answer that satisfies its case`, async ({
    page,
    replayScope,
  }) => {
    const chat = new ChatPage(page)
    await chat.open()

    await replayScope(prompt.id)
    await chat.selectPrompt(prompt.text)
    const answer = await chat.answer()

    expect(checkAnswer(answer, prompt.expectations), answer).toBeNull()
  })
}
