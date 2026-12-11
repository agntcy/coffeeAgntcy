# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Unit tests for the cache configuration read from the environment (no Docker, no LLM)."""

import pytest

from agent_recruiter.plugins.cache_config import CacheMode, load_cache_config

VARIABLES = (
    "CACHE_ENABLED",
    "CACHE_MODE",
    "TOOL_CACHE_TTL",
    "TOOL_CACHE_MAX_ENTRIES",
    "TOOL_CACHE_EXCLUDE",
)


@pytest.fixture(autouse=True)
def clean_environment(monkeypatch):
    for name in VARIABLES:
        monkeypatch.delenv(name, raising=False)


def test_default_mode_caches_tools():
    config = load_cache_config()

    assert config.mode is CacheMode.TOOL
    assert config.tool_cache_enabled


def test_mode_none_disables_the_tool_cache(monkeypatch):
    monkeypatch.setenv("CACHE_MODE", "none")

    assert not load_cache_config().tool_cache_enabled


def test_mode_tool_enables_the_tool_cache(monkeypatch):
    monkeypatch.setenv("CACHE_MODE", "tool")

    assert load_cache_config().tool_cache_enabled


def test_excluded_tools_are_a_comma_separated_list(monkeypatch):
    monkeypatch.setenv("TOOL_CACHE_EXCLUDE", "tool_a,tool_b,tool_c")

    assert load_cache_config().tool.excluded_tools == {"tool_a", "tool_b", "tool_c"}


def test_no_tool_is_excluded_by_default():
    assert load_cache_config().tool.excluded_tools == set()
