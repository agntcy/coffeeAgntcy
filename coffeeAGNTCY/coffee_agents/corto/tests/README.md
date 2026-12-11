# Corto Test Suite

## Scope

Tests cover Exchange ↔ Farm behavior across message transports (SLIM, NATS): unit tests with mocks, docker-backed integration tests, and LLM semantic validations.

## Directory layout

| Directory | Purpose |
|-----------|---------|
| `tests/unit/` | Mocks only |
| `tests/integration/` | Docker-compose session; no live webserver; no LLM |
| `tests/integration/llm/` | Docker + LLM credentials (needs `.env`), the suggested prompt tests |
| `tests/prompt_cases/` | Expectations of each suggested prompt, one `<prompt id>.json` per prompt |
| `tests/recordings/` | Recorded real model samples of each suggested prompt, one `<prompt id>.json` per prompt |
| `tests/integration/helpers/` | Docker/process helpers (not collected as tests) |

<!-- alphabetize-exempt: directories follow the test-tree hierarchy (parent before children) -->

Key files:

- Session / infra fixtures: [`tests/integration/conftest.py`](integration/conftest.py)
- Docker Compose helpers: [`tests/integration/helpers/docker_helpers.py`](integration/helpers/docker_helpers.py)
- Subprocess runner: [`tests/integration/helpers/process_helper.py`](integration/helpers/process_helper.py)
- Suggested prompt tests, one per prompt served by the exchange: [`tests/integration/llm/test_suggested_prompts.py`](integration/llm/test_suggested_prompts.py)

## Execution prerequisites

1. Install dependencies (corto package root):

```bash
uv sync --extra dev
```

2. For LLM tests only, configure environment:

```bash
cp coffeeAGNTCY/coffee_agents/corto/.env.example .env
# Set LLM settings required by agents
```

3. Integration and LLM suites require Docker. They run `docker compose`, which builds the images with the pinned versions from the Dockerfiles, so no version setup is needed.

## Running tests

From the corto package root:

```bash
uv run pytest -q
```

Run a subset by directory:

```bash
uv run pytest tests --ignore=tests/integration/llm -q
uv run pytest tests/integration/llm -q   # needs LLM settings in .env
```

Single suggested prompt (the prompt id is in the test id, see `tests/prompt_cases/`):

```bash
uv run pytest tests/integration/llm/test_suggested_prompts.py -k corto-exchange-0-816e7794 -s
```

## Real-model tests and the `llm` marker

Tests that need real model credentials carry the `llm` marker, and CI runs `-m "not llm"`. The pytest plugin of [`llm_testkit`](../../llm_testkit/README.md) chooses the fake or the real model once per session and prints the choice in the pytest header (`llm backend: ...`). Set `LLM_TEST_BACKEND=fake` or `LLM_TEST_BACKEND=real` to override it. See the rule [`suggested-prompt-tests`](../../../../.agents/rules/quality/suggested-prompt-tests.md).

## UI tests and CI

The browser (Playwright) tests of the page live in [`exchange/frontend/tests/ui`](../exchange/frontend/tests/ui) and choose the model like the tests above: `task test:ui -- corto --backend fake` replays the recordings, `--backend real --env-file <file>` calls the real model (see the skill [`running-ui-tests`](../../../../.agents/skills/repo-tooling/running-ui-tests/SKILL.md)).

CI runs everything that needs no secret: the unit and integration tests and the prompt tests of this project against the fake proxy (`-m "not llm"`, `LLM_TEST_BACKEND=fake`, workflow `test.yaml`), the `llm_testkit` unit tests, and the UI tests of each page against the fake proxy (workflow `fe-ci.yaml`), on pull requests, on pushes to main and on tag pushes. Only the real-model runs and the recording (`task llm:record`) stay out of CI.

## Suggested prompt tests

`test_suggested_prompts.py` reads every prompt from `exchange/suggested_prompts.json` (never a copy) and sends the ones that have a case file through the exchange supervisor and the farm, over SLIM and NATS. A case file `tests/prompt_cases/<prompt id>.json` holds only expectations: `required_terms`, `forbidden_terms`, `similarity_references` and `min_similarity`. The prompt id is printed in the test id.

Record samples and check that a prompt is stable (needs the real model proxy credentials in an env file, spends real model calls):

```bash
task llm:record -- corto <prompt id> --samples 5 --env-file <env file>
task llm:record -- corto <prompt id> --env-file <env file>
task llm:calibrate -- corto <prompt id>
```

The recorder sends the requests through a recording proxy that asks the upstream proxy to bypass its response cache, because a caching proxy would answer every sample with the first answer. Set `min_similarity` to the `suggested floor` that `llm:calibrate` prints: the lowest observed similarity minus 0.05, rounded down to 0.05. Answers beyond the 100 samples exist (one scored 0.7456 against an observed minimum of 0.77), so a floor at the minimum would make the real-model test flaky. Details: [`llm_testkit/README.md`](../../llm_testkit/README.md).

## Version overrides

CoffeeAGNTCY serves as a reference environment for multiple integrated components. To support continuous compatibility testing and faster integration validation, we've added functionality that allows remote triggering of CI pipelines with version overrides.

The reusable test workflow [`test.yaml`](../../../../.github/workflows/test.yaml) accepts three optional multiline inputs to test new dependency or container image versions **without changing the repo**:

- `pip_overrides` (exact PEP 508 specs, one per line)
- `pip_constraints` (constraint lines)
- `docker_overrides` (service=image[:tag] mappings applied to the demo docker-compose)

A line applies to every demo that declares the service (compose) or package (`pyproject.toml`). Prefix a line with `<project>:` (`corto`, `lungo`, `recruiter`) to apply it to one demo only. Each demo runs its own SLIM server, so scope SLIM overrides per demo.

Minimal invocation pattern:

```yaml
name: Custom Integration
on:
  workflow_dispatch: {}
jobs:
  integration:
    uses: agntcy/coffeeAgntcy/.github/workflows/test.yaml@<ref>
    with:
      pip_overrides: |
        httpx==0.27.2
      pip_constraints: |
        grpcio<1.65
      docker_overrides: |
        corto:slim=ghcr.io/agntcy/slim:3.4.6
        lungo:slim=ghcr.io/agntcy/slim:3.4.6
```
