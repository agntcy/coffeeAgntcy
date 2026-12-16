---
name: suggested-prompt-tests
description: >-
  Tests of the suggested prompts read each prompt from the file that serves
  it, never from a copy, and a test that needs real model credentials
  carries the llm marker, which CI never runs. Apply when adding or
  changing a test that sends a suggested prompt to the backend or the UI,
  or when adding or changing a suggested prompt.
---

# Suggested prompt tests

## Rule

- A test never keeps a copy of a suggested prompt's text. It loads the prompt through `llm_testkit.prompts` from the file the product serves (corto: `exchange/suggested_prompts.json`; lungo: `agents/supervisors/*/suggested_prompts.json`). Only expectations are stored next to a test, keyed by the prompt identifier.
- A test that needs real model credentials carries the `llm` marker, registered in the project's `pyproject.toml`. A prompt test that runs in both modes carries `prompt_e2e` and gets `llm` in real mode.
- CI runs `-m "not llm"` and never receives model credentials. The same prompts run in CI against the fake proxy.
- Which model a run uses is decided only by `llm_testkit.backend` (`LLM_TEST_BACKEND`, then CI, then credentials). A test never reads credentials to decide that itself.

## Why

A copied prompt drifts from the product: the test keeps passing for text nobody serves any more. A real-model test in CI either fails for lack of keys or needs secrets in the workflow. One place that decides the model keeps local and CI runs comparable.

## How to apply

- Add or change a prompt in the served file, then add its case. The coverage test names any served prompt without one.
- See [`llm_testkit/README.md`](../../../coffeeAGNTCY/coffee_agents/llm_testkit/README.md) for the choice rules and the plugin.
- Design and task list: [`openspec/changes/archive/2026-12-16-suggested-prompt-e2e-tests/`](../../../openspec/changes/archive/2026-12-16-suggested-prompt-e2e-tests/design.md).

## Recording

Recordings of real model answers are made with `task llm:record` and judged with `task llm:calibrate`, as the skill [recording-prompt-responses](../../skills/repo-tooling/recording-prompt-responses/SKILL.md) describes. Recording spends real model calls, so it is a deliberate action, never part of CI or of `task check:all`. A prompt is stable when at least 95 percent of its samples satisfy its expectations, and a flaky prompt is fixed in a separate commit.

## Enforcement

Strict markers fail a test that uses an unregistered marker, and CI passes `-m "not llm"` (see `.github/workflows/test.yaml`). Whether a test copies a prompt is judgment.
