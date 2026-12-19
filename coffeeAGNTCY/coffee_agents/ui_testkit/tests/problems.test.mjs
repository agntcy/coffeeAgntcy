import assert from "node:assert/strict"
import { EventEmitter } from "node:events"
import { test } from "node:test"

import { collectPageProblems } from "../src/problems.mjs"

const SERVED = "http://127.0.0.1:5000"

/** A page that emits the events the helper listens to. */
const fakePage = () => new EventEmitter()

const request = (url, errorText) => ({
  method: () => "GET",
  url: () => url,
  failure: () => ({ errorText }),
})

test("a failed request to a served backend is a problem", () => {
  const page = fakePage()
  const problems = collectPageProblems(page, [SERVED])

  page.emit("requestfailed", request(`${SERVED}/x`, "net::ERR_CONNECTION_REFUSED"))

  assert.equal(problems.length, 1)
  assert.match(problems[0], /request failed: GET .*\/x/)
})

test("a request the page cancelled itself is not a problem", () => {
  const page = fakePage()
  const problems = collectPageProblems(page, [SERVED])

  page.emit("requestfailed", request(`${SERVED}/x`, "net::ERR_ABORTED"))

  assert.deepEqual(problems, [])
})

test("a backend that was not started is not judged", () => {
  const page = fakePage()
  const problems = collectPageProblems(page, [SERVED])

  page.emit("requestfailed", request("http://127.0.0.1:9090/x", "net::ERR_CONNECTION_REFUSED"))
  page.emit("console", {
    type: () => "error",
    text: () => "boom",
    location: () => ({ url: "http://127.0.0.1:9090/x" }),
  })

  assert.deepEqual(problems, [])
})

test("an error answer, a console error and a page error are problems", () => {
  const page = fakePage()
  const problems = collectPageProblems(page, [SERVED])

  page.emit("response", {
    status: () => 500,
    url: () => `${SERVED}/y`,
    request: () => ({ method: () => "POST" }),
  })
  page.emit("console", {
    type: () => "error",
    text: () => "boom",
    location: () => ({ url: `${SERVED}/y` }),
  })
  page.emit("pageerror", new Error("bad"))

  assert.equal(problems.length, 3)
})

test("a success answer and a console warning are fine", () => {
  const page = fakePage()
  const problems = collectPageProblems(page, [SERVED])

  page.emit("response", {
    status: () => 200,
    url: () => `${SERVED}/z`,
    request: () => ({ method: () => "GET" }),
  })
  page.emit("console", {
    type: () => "warning",
    text: () => "hm",
    location: () => ({ url: SERVED }),
  })

  assert.deepEqual(problems, [])
})

test("an answer the prompt is designed to get is not a problem", () => {
  const page = fakePage()
  const problems = collectPageProblems(page, [SERVED], [500])

  page.emit("response", {
    status: () => 500,
    url: () => `${SERVED}/y`,
    request: () => ({ method: () => "POST" }),
  })
  page.emit("console", {
    type: () => "error",
    text: () =>
      "Failed to load resource: the server responded with a status of 500 (Internal Server Error)",
    location: () => ({ url: `${SERVED}/y` }),
  })
  page.emit("response", {
    status: () => 404,
    url: () => `${SERVED}/z`,
    request: () => ({ method: () => "GET" }),
  })

  assert.equal(problems.length, 1)
  assert.match(problems[0], /^404/)
})
