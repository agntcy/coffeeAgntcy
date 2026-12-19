---
name: recording-prompt-responses
description: >-
  Records real model samples of one suggested prompt with task llm:record
  and checks that the prompt is stable with task llm:calibrate. Use when
  adding a suggested prompt test, changing a suggested prompt or the agent
  behind it, or when a recording is stale or a prompt is suspected flaky.
---

# Recording prompt responses

## What this skill does

Runs `task llm:record` (wrapping
[scripts/llm/record_prompt.bash](../../../../scripts/llm/record_prompt.bash))
to send one suggested prompt through the real backend N times (default 100)
with the real model, inside one test run so the agents start once, and `task llm:calibrate` (wrapping
[scripts/llm/calibrate_prompt.bash](../../../../scripts/llm/calibrate_prompt.bash))
to score the recorded samples against the prompt's expectations. A prompt is
stable only when at least 95 percent of its samples pass. See the rule
[suggested-prompt-tests](../../../rules/quality/suggested-prompt-tests.md).

This operation is generative, not a standing check, so it is deliberately
not part of `task check:all` and never runs in CI: it costs real model calls
and needs credentials.

## Workflow

```
- [ ] 1. Ask the user before recording: it spends real model calls. Say the prompt, the sample count and the env file.
- [ ] 2. Try a handful first: task llm:record -- <project> <prompt id> --samples 5 --env-file <env file>
- [ ] 3. Check the recording under <project>/tests/recordings/<prompt id>.json: distinct responses, probabilities, no credentials or proxy URLs
- [ ] 4. Record the full set: task llm:record -- <project> <prompt id> --env-file <env file>
- [ ] 5. Calibrate: task llm:calibrate -- <project> <prompt id>
- [ ] 6. Flaky (exit 1): fix the prompt or the agent in a separate commit, then record and calibrate again
```

## Notes

- The env file holds `LITELLM_PROXY_BASE_URL` and `LITELLM_PROXY_API_KEY` of
  the real model proxy (for example the `.env` of another clone). Pass it
  with `--env-file`. Never copy it into the repository and never print it.
- A new recording replaces the old file as a whole, it is never merged.
- A recording is keyed by the exact model requests, so any change to a system prompt, a classifier, a tool schema or the messages an agent sends makes the recordings of every prompt that reaches it stale. Record those prompts again (the auction router fix needed all seven auction prompts re-recorded).
- Recordings are committed, so review the file before committing it.
- A sequence of prompts (the recruiter's `seq:1..5`) is recorded in one run, through its last prompt, which records every step and writes one recording per prompt. Never record a middle prompt alone: the harness skips it and names the last prompt. A prompt whose stack runs in Docker (the recruiter) reaches the proxy at `host.docker.internal`: the lungo `tests/conftest.py` binds the proxy beyond loopback for that, so no variable is needed in front of the command.
- The test must call `llm_recorder.begin(prompt_id)` before the pipeline
  runs, then loop `llm_samples` times and call `llm_recorder.add_final(answer)`
  after each run, see
  [llm_testkit/README.md](../../../../coffeeAGNTCY/coffee_agents/llm_testkit/README.md).
