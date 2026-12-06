import assert from "node:assert/strict"
import { mkdtempSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { test } from "node:test"

import { coveredPrompts, loadManifest } from "../src/manifest.mjs"

function readyFile(prompts) {
  const file = join(mkdtempSync(join(tmpdir(), "manifest-")), "ready.json")
  writeFileSync(file, JSON.stringify({ project: "corto", urls: { exchange: "http://127.0.0.1:1" }, prompts }))
  return file
}

test("loadManifest returns the project, the urls and the prompts of the ready file", () => {
  const manifest = loadManifest(readyFile([{ id: "a", text: "A", covered: true }]))

  assert.equal(manifest.project, "corto")
  assert.equal(manifest.urls.exchange, "http://127.0.0.1:1")
  assert.deepEqual(manifest.prompts.map((p) => p.id), ["a"])
})

test("coveredPrompts keeps the prompts that have a case, in served order", () => {
  const manifest = loadManifest(readyFile([
    { id: "a", covered: true }, { id: "b", covered: false }, { id: "c", covered: true },
  ]))

  assert.deepEqual(coveredPrompts(manifest).map((p) => p.id), ["a", "c"])
})

test("a ready file that is not a manifest is an error that names the file", () => {
  const file = join(mkdtempSync(join(tmpdir(), "manifest-")), "bad.json")
  writeFileSync(file, JSON.stringify({ nothing: true }))

  assert.throws(() => loadManifest(file), /bad\.json.*urls/)
})
