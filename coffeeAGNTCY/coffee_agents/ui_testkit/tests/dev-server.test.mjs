import assert from "node:assert/strict"
import { mkdtempSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { test } from "node:test"

import { freePort } from "../src/ports.mjs"
import { startDevServer } from "../src/dev-server.mjs"

const FAKE = `
import { createServer } from "node:http"
const port = Number(process.env.PORT)
if (process.argv[2] === "exit") { console.error("no dev server today"); process.exit(4) }
createServer((req, res) => { res.end("ok") }).listen(port, "127.0.0.1")
`

function setup() {
  const dir = mkdtempSync(join(tmpdir(), "dev-"))
  const script = join(dir, "fake.mjs")
  writeFileSync(script, FAKE)
  return { dir, script }
}

async function reachable(url) {
  try {
    return (await fetch(url)).ok
  } catch {
    return false
  }
}

test("startDevServer waits until the url answers, and stop ends the server", async () => {
  const { dir, script } = setup()
  const port = await freePort()
  const url = `http://127.0.0.1:${port}/`
  const server = await startDevServer({
    command: process.execPath, args: [script], cwd: dir, env: { PORT: String(port) }, url,
    logFile: join(dir, "dev.log"),
  })
  assert.equal(await reachable(url), true)

  await server.stop()

  assert.equal(await reachable(url), false)
})

test("a server that exits early is an error with the tail of its log", async () => {
  const { dir, script } = setup()
  const port = await freePort()

  await assert.rejects(
    startDevServer({
      command: process.execPath, args: [script, "exit"], cwd: dir, env: { PORT: String(port) },
      url: `http://127.0.0.1:${port}/`, logFile: join(dir, "dev.log"),
    }),
    (error) => /exited with code 4/.test(error.message) && /no dev server today/.test(error.message),
  )
})

test("a server that never answers is killed after the timeout", async () => {
  const { dir, script } = setup()
  const port = await freePort()
  const other = await freePort() // the fake listens on `port`, the check asks `other`

  await assert.rejects(
    startDevServer({
      command: process.execPath, args: [script], cwd: dir, env: { PORT: String(port) },
      url: `http://127.0.0.1:${other}/`, logFile: join(dir, "dev.log"), timeoutMs: 700,
    }),
    /did not answer within 700 ms/,
  )

  await new Promise((resolve) => setTimeout(resolve, 300))
  assert.equal(await reachable(`http://127.0.0.1:${port}/`), false)
})
