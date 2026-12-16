"""Fake mode of the plugin: the applications are pointed at a replay proxy that
answers from the project's recordings. No model, no network."""

import json

import pytest

from llm_testkit.recording import Recording

pytest_plugins = ["pytester"]

CONFTEST = 'pytest_plugins = ["llm_testkit.pytest_plugin"]'
INI = """
[pytest]
addopts = --strict-markers
markers =
    llm: needs real model credentials
"""

# The "pipeline": one model call through whatever proxy the environment names,
# as the applications do, with the model name from LLM_MODEL.
TEST = """
import json, os, urllib.error, urllib.request
import pytest

def ask(text):
    request = urllib.request.Request(
        os.environ["LITELLM_PROXY_BASE_URL"] + "/chat/completions",
        data=json.dumps({"model": os.environ["LLM_MODEL"],
                         "messages": [{"role": "user", "content": text}]}).encode(),
        headers={"content-type": "application/json",
                 "authorization": "Bearer " + os.environ["LITELLM_PROXY_API_KEY"]},
    )
    with urllib.request.urlopen(request) as response:
        return json.loads(response.read())["choices"][0]["message"]["content"]

@pytest.mark.prompt_e2e
def test_known():
    assert ask("hi") == "recorded hello"

def test_unknown_but_swallowed():
    try:
        ask("never recorded")
    except urllib.error.HTTPError:
        pass  # an application that hides the error must still fail the session
"""


def project(pytester, monkeypatch, with_recording=True, model="azure/gpt-4o", **env):
    for name in ("LLM_TEST_BACKEND", "LITELLM_PROXY_BASE_URL", "LITELLM_PROXY_API_KEY",
                 "LLM_MODEL", "OPENAI_API_KEY", "CI", "LLM_REPLAY_MODE", "LLM_REPLAY_SEED"):
        monkeypatch.delenv(name, raising=False)
    for name, value in env.items():
        monkeypatch.setenv(name, value)
    pytester.makeini(INI)
    pytester.makeconftest(CONFTEST)
    pytester.makepyfile(test_sample=TEST)
    if with_recording:
        rec = Recording("corto-exchange-0-abc12345")
        rec.add(
            {"model": model, "messages": [{"role": "user", "content": "hi"}]},
            {"choices": [{"message": {"role": "assistant", "content": "recorded hello"},
                          "finish_reason": "stop"}]},
        )
        rec.save(pytester.path / "tests/recordings/corto-exchange-0-abc12345.json")


def test_a_prompt_test_passes_against_its_recording_without_any_model(pytester, monkeypatch):
    project(pytester, monkeypatch)

    result = pytester.runpytest("-k", "test_known", "-p", "no:cacheprovider")

    result.assert_outcomes(passed=1)
    result.stdout.fnmatch_lines(["*llm backend: fake*replaying 1 recorded requests (modal)*"])


def test_the_recorded_model_name_is_exported_so_request_keys_match(pytester, monkeypatch):
    project(pytester, monkeypatch, model="some/recorded-model", LLM_MODEL="other/model")

    result = pytester.runpytest("-k", "test_known", "-p", "no:cacheprovider")

    result.assert_outcomes(passed=1)


def test_a_request_without_a_recording_fails_the_session_even_when_swallowed(pytester, monkeypatch):
    project(pytester, monkeypatch)

    result = pytester.runpytest("-p", "no:cacheprovider")

    result.assert_outcomes(passed=2)
    assert result.ret == 1
    result.stdout.fnmatch_lines(
        ["*llm replay: requests without a recording*", "*nearest recorded request*"]
    )


def test_real_mode_starts_no_replay(pytester, monkeypatch):
    project(
        pytester, monkeypatch,
        LLM_TEST_BACKEND="real", LITELLM_PROXY_BASE_URL="http://real.invalid",
        LITELLM_PROXY_API_KEY="k", LLM_MODEL="m",
    )

    result = pytester.runpytest("--collect-only", "-q", "-p", "no:cacheprovider")

    assert "replaying" not in result.stdout.str()


def test_a_project_without_recordings_starts_no_replay(pytester, monkeypatch):
    project(pytester, monkeypatch, with_recording=False)

    result = pytester.runpytest("--collect-only", "-q", "-p", "no:cacheprovider")

    assert "replaying" not in result.stdout.str()


def test_an_unknown_replay_mode_is_a_usage_error(pytester, monkeypatch):
    project(pytester, monkeypatch, LLM_REPLAY_MODE="nearest")

    result = pytester.runpytest("-p", "no:cacheprovider")

    assert result.ret != 0
    assert "LLM_REPLAY_MODE" in result.stderr.str() + result.stdout.str()


CONTROL_TEST = """
import os

def test_control(llm_replay_control):
    assert llm_replay_control is not None
    assert llm_replay_control["url"] == os.environ["LITELLM_PROXY_BASE_URL"]
    assert llm_replay_control["key"] == os.environ["LITELLM_PROXY_API_KEY"]
"""


def test_a_fake_run_hands_the_proxy_control_to_a_serve_run(pytester, monkeypatch):
    project(pytester, monkeypatch)
    pytester.makepyfile(test_control=CONTROL_TEST)

    result = pytester.runpytest("-k", "test_control", "-p", "no:cacheprovider")

    result.assert_outcomes(passed=1)


def test_a_real_run_has_no_replay_control(pytester, monkeypatch):
    project(
        pytester, monkeypatch,
        LLM_TEST_BACKEND="real", LITELLM_PROXY_BASE_URL="http://real.invalid",
        LITELLM_PROXY_API_KEY="k", LLM_MODEL="m",
    )
    pytester.makepyfile(
        test_control="def test_control(llm_replay_control):\n    assert llm_replay_control is None\n"
    )

    result = pytester.runpytest("-k", "test_control", "-p", "no:cacheprovider")

    result.assert_outcomes(passed=1)
