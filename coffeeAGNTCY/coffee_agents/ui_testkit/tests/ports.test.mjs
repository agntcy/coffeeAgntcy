import assert from "node:assert/strict"
import { createServer } from "node:net"
import { test } from "node:test"

import { freePort } from "../src/ports.mjs"

test("freePort returns a port that can be bound right away", async () => {
  const port = await freePort()

  assert.ok(port >= 1024 && port <= 65535)
  await new Promise((resolve, reject) => {
    const server = createServer()
    server.once("error", reject)
    server.listen(port, "127.0.0.1", () => server.close(resolve))
  })
})

test("two calls do not give the same port while the first is in use", async () => {
  const first = await freePort()
  const holder = createServer()
  await new Promise((resolve) => holder.listen(first, "127.0.0.1", resolve))
  const second = await freePort()
  holder.close()

  assert.notEqual(first, second)
})
