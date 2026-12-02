"""pytest plugin: picks the model backend once per session.

Enable it in a project with ``pytest_plugins = ["llm_testkit.pytest_plugin"]``
in the top conftest. The project registers the ``llm`` marker itself in
``pyproject.toml`` (strict markers stay on).

- ``prompt_e2e`` marks a prompt test that runs in both modes. In real mode
  the plugin adds ``llm`` to it, so it falls under the CI exclusion.
- ``llm_backend`` is the session fixture with the chosen mode.
"""

from __future__ import annotations

import os

import pytest
from dotenv import dotenv_values

from llm_testkit.backend import BackendChoice, choose_backend

_CHOICE_KEY = pytest.StashKey[BackendChoice]()


def pytest_configure(config: pytest.Config) -> None:
    config.addinivalue_line(
        "markers",
        "prompt_e2e: suggested prompt test that runs against the fake or the "
        "real model, and gets the llm marker in real mode",
    )
    dotenv = {
        k: v
        for k, v in dotenv_values(config.rootpath / ".env").items()
        if v is not None
    }
    try:
        config.stash[_CHOICE_KEY] = choose_backend(os.environ, dotenv)
    except ValueError as error:
        raise pytest.UsageError(str(error)) from error


def pytest_report_header(config: pytest.Config) -> str:
    choice = config.stash[_CHOICE_KEY]
    return f"llm backend: {choice.mode} ({choice.reason})"


def pytest_collection_modifyitems(
    config: pytest.Config, items: list[pytest.Item]
) -> None:
    if config.stash[_CHOICE_KEY].mode != "real":
        return
    for item in items:
        if item.get_closest_marker("prompt_e2e"):
            item.add_marker(pytest.mark.llm)


@pytest.fixture(scope="session")
def llm_backend(pytestconfig: pytest.Config) -> BackendChoice:
    return pytestconfig.stash[_CHOICE_KEY]
