---
name: replaying-prompt-responses
description: >-
  Runs the suggested prompt tests against the recorded model responses (the
  fake model proxy) instead of a real model, and serves the recordings by hand
  with task llm:proxy. Use when a prompt test fails in fake mode with "no
  recording for this request", when running the suites without credentials, or
  when you need a model stand-in for a manual run.
---

# Replaying prompt responses

## What this skill does

In fake mode (no real model credentials in the environment or `.env`, or
`CI=true`, or `LLM_TEST_BACKEND=fake`) the pytest plugin of
[llm_testkit](../../../../coffeeAGNTCY/coffee_agents/llm_testkit/README.md) starts a
replay proxy over the project's `tests/recordings/` and points the
applications at it, so a prompt test runs with no model. `task llm:proxy`
(wrapping
[scripts/llm/serve_proxy.bash](../../../../scripts/llm/serve_proxy.bash))
serves the same replay by hand. Recordings are made with
[recording-prompt-responses](../recording-prompt-responses/SKILL.md).

## Workflow

```
- [ ] 1. Run the prompt tests with no credentials: LLM_TEST_BACKEND=fake uv run pytest tests/integration/llm (in corto or lungo)
- [ ] 2. A failure "no recording for this request" is a request that changed since it was recorded: read the nearest request and the differences in the message
- [ ] 3. Wrong model name ("set LLM_MODEL"): the recordings were made with another model, do not set LLM_MODEL in fake mode, the plugin sets the recorded one
- [ ] 4. A request that changed on purpose (system prompt, tool schema, router rule): record the prompt again, with the whole chain for a sequence
- [ ] 5. Vary the answers: LLM_REPLAY_MODE=sample LLM_REPLAY_SEED=4 (default is the most probable response)
- [ ] 6. By hand: task llm:proxy -- <corto|lungo>, then export the three lines it prints
```

## Notes

- The session fails when any request had no recording, even if an agent hid
  the error from the test, and the terminal summary lists each one.
- Replay never calls a model, so it needs no credentials and no network, but
  the similarity checks of a case still load their embedding model.
- A model name change makes every recording stale, because the name is part of
  the request key.
