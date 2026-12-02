# llm_testkit

Shared test tooling for the suggested prompt tests of corto and lungo. Corto and lungo import it through pytest's `pythonpath` and load its plugin from `tests/conftest.py`. It is deliberately not a locked dependency: the Docker images build from the project directory alone, and a path dependency on a sibling directory breaks `uv sync --locked` there. It holds code only. Recordings live in each project under `tests/recordings/`.

Design: [`openspec/changes/suggested-prompt-e2e-tests/design.md`](../../../openspec/changes/suggested-prompt-e2e-tests/design.md).

## What is in it

| Module | Purpose |
|--------|---------|
| `llm_testkit.backend` | Chooses the fake or the real model for a test run |
| `llm_testkit.prompts` | Reads every suggested prompt from the file that serves it, gives each a stable identifier, and lists prompts that have no case yet |
| `llm_testkit.pytest_plugin` | Applies the choice once per session, reports it in the header and adds the `llm` marker to prompt tests in real mode |

<!-- alphabetize-exempt: modules follow the order a test run uses them -->

## Which model a run uses

Rules, first match wins:

1. `LLM_TEST_BACKEND=fake` or `LLM_TEST_BACKEND=real` wins. `real` without credentials stops the run.
2. In CI (`CI=true` or `CI=1`) the fake proxy is used, even if credentials are present.
3. Real model credentials that the applications already use select the real model: `LITELLM_PROXY_BASE_URL` with `LITELLM_PROXY_API_KEY`, or `LLM_MODEL` with a provider key. They are read from the environment and from the project's `.env`, and the environment wins.
4. Otherwise the fake proxy is used.

The pytest header names the choice and the reason, for example `llm backend: fake (no real model credentials are configured)`.

## Markers

- `llm`: the test needs real model credentials. Each project registers it in `pyproject.toml`, and CI runs `-m "not llm"`.
- `prompt_e2e`: a suggested prompt test that runs in both modes. In real mode the plugin adds `llm` to it.

## Enabling it in a project

Put the package on the pythonpath and register the `llm` marker in the project's `pyproject.toml`:

```toml
[tool.pytest.ini_options]
pythonpath = [".", "../llm_testkit/src"]
markers = [
    "llm: needs real model credentials",
]
```

Then load the plugin in `tests/conftest.py`:

```python
pytest_plugins = ["llm_testkit.pytest_plugin"]
```

The project already depends on `pytest` and `python-dotenv`, which the plugin needs.

## Running its own tests

```bash
cd coffeeAGNTCY/coffee_agents/llm_testkit
uv sync
uv run pytest
```
