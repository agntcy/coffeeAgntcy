# Proposal

Tracking issue: agntcy/coffeeAgntcy#892 ([link](https://github.com/agntcy/coffeeAgntcy/issues/892)).

## Why

The suggested prompts of corto and lungo have no automated end-to-end coverage. They are only checked by hand against a real LLM, so a flaky prompt or a poor answer goes unnoticed. The existing LLM tests hardcode a copy of the corto prompts, and CI cannot cover any prompt because it has no LLM keys and nothing can stand in for the model.

## What Changes

- Mark tests that need real LLM credentials with an `llm` pytest marker (registered in each project) and keep them out of CI test runs.
- Add a generic, reusable test environment for suggested-prompt tests. It reads every prompt from the file or endpoint that serves it today, never from a copy.
- Add real-LLM backend end-to-end tests that send each suggested prompt through the whole backend pipeline, corto first (3 prompts), then lungo (18 prompts across auction, logistics, recruiter and supply chain). One prompt per commit.
- Add recording infrastructure that records 100 samples per prompt through the real model and stores the distinct responses with their probabilities.
- Fix prompts that turn out flaky or give bad answers, each fix in its own commit.
- Add a fake model proxy: an OpenAI-compatible server that is a drop-in replacement for the real model proxy and replays the recorded responses.
- Add real-LLM UI end-to-end tests (Playwright) per UI page (left-hand menu entry) and per prompt, covering the visible result and not only that a response came back.
- Unify the suites: main pushes, tag pushes and PRs run the whole backend and UI suite against the fake proxy. Locally the fake proxy is the default, and real model proxy credentials in `.env` switch the suite to the real model.
- Refactor the existing tests onto the shared environment and proxy once the above exists.

## Capabilities

### New Capabilities

- `llm-record-replay-proxy`: recording of real model responses with probabilities, replay through a fake model proxy, and the choice between the fake and the real model for a test run.
- `suggested-prompt-e2e-tests`: backend end-to-end tests of every suggested prompt, their markers, prompt sources, stability gate and CI behavior.
- `ui-e2e-tests`: browser tests of every chat-enabled page and suggested prompt in both frontends.

### Modified Capabilities

None. The existing `ci-gate` and `development-iteration-loop` requirements do not change.

## Impact

- `coffeeAGNTCY/coffee_agents/corto` and `lungo`: new test helpers, case files, markers in `pyproject.toml`, new tests under `tests/integration/llm/`, recordings under a committed recordings directory.
- New shared package for the fake proxy and the recorder (location decided in `design.md`).
- `lungo/frontend`: Playwright added (corto's frontend already has it).
- `.github/workflows/test.yaml`, `test-reusable.yaml`, `fe-ci.yaml`: run the suite with the fake proxy on PRs, main and tags, and never the `llm` tests.
- Repository tooling: scripts and `task` entries for recording and running, with their skills, per the repository operation pipeline rule.
- Docs: test READMEs and `AGENTS.md` index entries.
- No change to product behavior. A prompt text change happens only where a prompt proves flaky or wrong, in its own commit.
