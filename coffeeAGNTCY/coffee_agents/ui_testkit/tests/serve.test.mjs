import assert from "node:assert/strict"
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { test } from "node:test"

import { startServe } from "../src/serve.mjs"

// A stand-in for the serving pytest run: it follows the protocol of llm_testkit/serve.py.
const FAKE = `
import { existsSync, writeFileSync } from "node:fs"
const ready = process.env.UI_SERVE_READY_FILE
const mode = process.argv[2]
console.log("fake serve starting, parent " + process.env.UI_SERVE_PARENT_PID)
if (mode === "exit") { console.error("boom from the fake"); process.exit(3) }
if (mode === "hang") { setInterval(() => {}, 1000) }
else {
  setTimeout(() => {
    writeFileSync(ready, JSON.stringify({ project: "fake", urls: { exchange: "http://127.0.0.1:1" }, prompts: [] }))
    const timer = setInterval(() => {
      if (existsSync(ready + ".stop")) {
        writeFileSync(ready + ".exited", "stopped")
        clearInterval(timer)
        process.exit(0)
      }
    }, 50)
  }, 200)
}
`

function setup() {
  const dir = mkdtempSync(join(tmpdir(), "serve-"))
  const script = join(dir, "fake.mjs")
  writeFileSync(script, FAKE)
  return { dir, script, readyFile: join(dir, "ready.json") }
}

function alive(pid) {
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

test("startServe waits for the ready file and returns the manifest", async () => {
  const { script, readyFile } = setup()
  const serve = await startServe({ command: process.execPath, args: [script], readyFile })
  try {
    assert.equal(serve.manifest.project, "fake")
    assert.equal(serve.manifest.urls.exchange, "http://127.0.0.1:1")
  } finally {
    await serve.stop()
  }
})

test("the child gets this process as its parent, so it ends when this one dies", async () => {
  const { script, readyFile } = setup()
  const serve = await startServe({ command: process.execPath, args: [script], readyFile })
  await serve.stop()

  assert.match(readFileSync(readyFile + ".log", "utf8"), new RegExp(`parent ${process.pid}`))
})

test("stop writes the stop file and waits until the child has ended by itself", async () => {
  const { script, readyFile } = setup()
  const serve = await startServe({ command: process.execPath, args: [script], readyFile })

  const code = await serve.stop()

  assert.equal(code, 0)
  assert.equal(readFileSync(readyFile + ".exited", "utf8"), "stopped")
})

test("stop can be called twice", async () => {
  const { script, readyFile } = setup()
  const serve = await startServe({ command: process.execPath, args: [script], readyFile })

  await serve.stop()

  await assert.doesNotReject(serve.stop())
})

test("a stale ready file of an earlier run is not mistaken for this run", async () => {
  const { script, readyFile } = setup()
  writeFileSync(readyFile, JSON.stringify({ project: "stale", urls: {}, prompts: [] }))
  const serve = await startServe({ command: process.execPath, args: [script], readyFile })
  try {
    assert.equal(serve.manifest.project, "fake")
  } finally {
    await serve.stop()
  }
})

test("a child that exits before it is ready is an error with the tail of its log", async () => {
  const { script, readyFile } = setup()

  await assert.rejects(
    startServe({ command: process.execPath, args: [script, "exit"], readyFile }),
    (error) => /exited with code 3/.test(error.message) && /boom from the fake/.test(error.message),
  )
})

test("a child that never gets ready is killed after the timeout", async () => {
  const { script, readyFile } = setup()
  let pid
  await assert.rejects(
    startServe({
      command: process.execPath, args: [script, "hang"], readyFile, timeoutMs: 600,
      onSpawn: (child) => { pid = child.pid },
    }),
    /not ready within 600 ms/,
  )

  await new Promise((resolve) => setTimeout(resolve, 300))
  assert.equal(alive(pid), false)
  assert.equal(existsSync(readyFile), false)
})
