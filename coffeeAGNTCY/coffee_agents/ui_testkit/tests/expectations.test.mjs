import assert from "node:assert/strict"
import { test } from "node:test"

import { checkAnswer } from "../src/expectations.mjs"

const none = { required_terms: [], required_patterns: [], forbidden_terms: [] }

test("an answer that satisfies every expectation has no problem", () => {
  const expectations = { ...none, required_terms: ["brazil"], required_patterns: ["\\d+ lbs"], forbidden_terms: ["error"] }

  assert.equal(checkAnswer("Brazil has 47320 lbs", expectations), null)
})

test("a missing required term is named", () => {
  assert.equal(checkAnswer("nothing", { ...none, required_terms: ["chocolate"] }), "missing required term 'chocolate'")
})

test("terms match without regard to case", () => {
  assert.equal(checkAnswer("CHOCOLATE", { ...none, required_terms: ["chocolate"] }), null)
  assert.equal(checkAnswer("an ERROR", { ...none, forbidden_terms: ["error"] }), "contains forbidden term 'error'")
})

test("a required pattern must match somewhere, without regard to case", () => {
  const expectations = { ...none, required_patterns: ["(pounds|lbs)"] }

  assert.equal(checkAnswer("47 LBS", expectations), null)
  assert.equal(checkAnswer("a lot", expectations), "no match for required pattern '(pounds|lbs)'")
})

test("the first problem wins: required terms, then patterns, then forbidden terms", () => {
  const expectations = { required_terms: ["a"], required_patterns: ["b"], forbidden_terms: ["c"] }

  assert.equal(checkAnswer("c", expectations), "missing required term 'a'")
  assert.equal(checkAnswer("ac", expectations), "no match for required pattern 'b'")
  assert.equal(checkAnswer("abc", expectations), "contains forbidden term 'c'")
})

test("missing lists mean nothing is required", () => {
  assert.equal(checkAnswer("anything", {}), null)
})

test("an uncovered prompt has no expectations to check", () => {
  assert.throws(() => checkAnswer("x", null), /no expectations/)
})
