"""The recording driver: --llm-record N runs a prompt test N times through the
recording proxy and saves one recording per prompt. A stub plays the real model."""

import json

import pytest
from stub_upstream import Upstream

pytest_plugins = ["pytester"]

CONFTEST = 'pytest_plugins = ["llm_testkit.pytest_plugin"]'
INI = """
[pytest]
addopts = --strict-markers
markers =
    llm: needs real model credentials
"""

# The "pipeline": one model call through whatever proxy the environment names,
# exactly as the applications do it.
TEST = """
import json, os, urllib.request
import pytest

@pytest.mark.prompt_e2e
def test_prompt(llm_recorder, llm_sample):
    llm_recorder.begin("corto-exchange-0-abc12345")
    request = urllib.request.Request(
        os.environ["LITELLM_PROXY_BASE_URL"] + "/chat/completions",
        data=json.dumps({"model": "m", "messages": [{"role": "user", "content": "hi"}]}).encode(),
        headers={"content-type": "application/json",
                 "authorization": "Bearer " + os.environ["LITELLM_PROXY_API_KEY"]},
    )
    with urllib.request.urlopen(request) as response:
        text = json.loads(response.read())["choices"][0]["message"]["content"]
    llm_recorder.add_final(text)
"""


@pytest.fixture
def env_file(tmp_path):
    def make(upstream_url, key="real-key"):
        path = tmp_path / "record.env"
        path.write_text(
            f"LITELLM_PROXY_BASE_URL={upstream_url}\nLITELLM_PROXY_API_KEY={key}\n"
        )
        return path

    return make


def project(pytester, monkeypatch, env_path=None):
    for name in ("LLM_TEST_BACKEND", "LITELLM_PROXY_BASE_URL", "LITELLM_PROXY_API_KEY",
                 "LLM_MODEL", "OPENAI_API_KEY", "CI", "LLM_RECORD_ENV_FILE"):
        monkeypatch.delenv(name, raising=False)
    if env_path:
        monkeypatch.setenv("LLM_RECORD_ENV_FILE", str(env_path))
    pytester.makeini(INI)
    pytester.makeconftest(CONFTEST)
    pytester.makepyfile(test_sample=TEST)


def saved(pytester):
    return json.loads((pytester.path / "tests/recordings/corto-exchange-0-abc12345.json").read_text())


def test_n_samples_run_the_test_n_times_and_save_one_recording(pytester, monkeypatch, env_file):
    with Upstream() as up:
        project(pytester, monkeypatch, env_file(up.url))

        result = pytester.runpytest("--llm-record=5", "-p", "no:cacheprovider")

        result.assert_outcomes(passed=5)
    data = saved(pytester)
    assert data["samples"] == 5
    assert len(data["finals"]) == 5
    (entry,) = data["entries"]
    assert entry["responses"][0]["count"] == 5
    assert entry["responses"][0]["probability"] == 1.0


def test_the_applications_see_the_recorder_not_the_real_proxy(pytester, monkeypatch, env_file):
    with Upstream() as up:
        project(pytester, monkeypatch, env_file(up.url, key="real-key"))

        pytester.runpytest("--llm-record=1", "-p", "no:cacheprovider")

        (_, auth, _), = up.seen
        assert auth == "Bearer real-key"


def test_the_real_key_and_url_are_not_written_to_the_recording(pytester, monkeypatch, env_file):
    with Upstream(reply=lambda b: {**Upstream.default_reply(b), "choices": [{
            "index": 0, "finish_reason": "stop",
            "message": {"role": "assistant", "content": "key is real-key"}}]}) as up:
        project(pytester, monkeypatch, env_file(up.url))

        pytester.runpytest("--llm-record=1", "-p", "no:cacheprovider")

    text = (pytester.path / "tests/recordings/corto-exchange-0-abc12345.json").read_text()
    assert "real-key" not in text
    assert "127.0.0.1" not in text


def test_a_rerecording_replaces_the_old_file(pytester, monkeypatch, env_file):
    recordings = pytester.path / "tests/recordings"
    recordings.mkdir(parents=True)
    (recordings / "corto-exchange-0-abc12345.json").write_text(json.dumps(
        {"prompt_id": "x", "samples": 99, "finals": ["old"] * 99, "entries": []}))
    with Upstream() as up:
        project(pytester, monkeypatch, env_file(up.url))

        pytester.runpytest("--llm-record=2", "-p", "no:cacheprovider")

    assert saved(pytester)["samples"] == 2


def test_recording_without_upstream_credentials_stops_the_run(pytester, monkeypatch, tmp_path):
    empty = tmp_path / "empty.env"
    empty.write_text("")
    project(pytester, monkeypatch, empty)

    result = pytester.runpytest("--llm-record=1", "-p", "no:cacheprovider")

    assert result.ret != 0
    assert "LITELLM_PROXY_BASE_URL" in result.stdout.str() + result.stderr.str()


def test_without_the_option_the_recorder_does_nothing(pytester, monkeypatch):
    project(pytester, monkeypatch)
    pytester.makepyfile(test_sample="""
import pytest

@pytest.mark.prompt_e2e
def test_prompt(llm_recorder, llm_sample):
    assert not llm_recorder.active
    llm_recorder.begin("x")
    llm_recorder.add_final("y")
    assert llm_sample == 0
""")

    result = pytester.runpytest("-p", "no:cacheprovider")

    result.assert_outcomes(passed=1)
    assert not (pytester.path / "tests/recordings").exists()


def test_the_recordings_directory_is_configurable(pytester, monkeypatch, env_file):
    with Upstream() as up:
        project(pytester, monkeypatch, env_file(up.url))

        pytester.runpytest("--llm-record=1", "--llm-recordings-dir=out", "-p", "no:cacheprovider")

    assert (pytester.path / "out/corto-exchange-0-abc12345.json").exists()
