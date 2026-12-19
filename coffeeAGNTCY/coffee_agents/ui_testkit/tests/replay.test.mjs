import assert from "node:assert/strict"
import { createServer } from "node:http"
import { test } from "node:test"

import { scopeReplay } from "../src/replay.mjs"

function proxy(status = 200) {
  const calls = []
  const server = createServer((request, response) => {
    let body = ""
    request.on("data", (chunk) => (body += chunk))
    request.on("end", () => {
      calls.push({ path: request.url, auth: request.headers.authorization, body: JSON.parse(body) })
      response.writeHead(status, { "content-type": "application/json" })
      response.end("{}")
    })
  })
  return new Promise((resolve) =>
    server.listen(0, "127.0.0.1", () =>
      resolve({ calls, server, url: `http://127.0.0.1:${server.address().port}` }),
    ),
  )
}

test("scopeReplay posts the prompt and the reset flag with the session key", async () => {
  const { calls, server, url } = await proxy()
  try {
    await scopeReplay({ replay_proxy: { url, key: "k1" } }, "prompt-a", true)

    assert.deepEqual(calls, [
      { path: "/llm_testkit/scope", auth: "Bearer k1", body: { prompt: "prompt-a", reset: true } },
    ])
  } finally {
    server.close()
  }
})

test("scopeReplay does nothing when the run does not replay", async () => {
  await scopeReplay({}, "prompt-a", true)
})

test("scopeReplay fails loudly when the proxy refuses", async () => {
  const { server, url } = await proxy(401)
  try {
    await assert.rejects(scopeReplay({ replay_proxy: { url, key: "bad" } }, null, true), /401/)
  } finally {
    server.close()
  }
})
