"""The pytest plugin: backend choice per session and the llm marker."""

import pytest

pytest_plugins = ["pytester"]

REAL = {
    "LLM_TEST_BACKEND": "real",
    "LITELLM_PROXY_BASE_URL": "http://proxy",
    "LITELLM_PROXY_API_KEY": "k",
}

TEST_FILE = """
import pytest

@pytest.mark.prompt_e2e
def test_prompt(llm_backend):
    pass

@pytest.mark.llm
def test_direct(llm_backend):
    pass

def test_plain():
    pass
"""

CONFTEST = 'pytest_plugins = ["llm_testkit.pytest_plugin"]'

MARKERS = """
[pytest]
addopts = --strict-markers
markers =
    llm: needs real model credentials
"""


def make_project(pytester, monkeypatch, env):
    for name in (
        "LLM_TEST_BACKEND",
        "LITELLM_PROXY_BASE_URL",
        "LITELLM_PROXY_API_KEY",
        "LLM_MODEL",
        "OPENAI_API_KEY",
        "CI",
    ):
        monkeypatch.delenv(name, raising=False)
    for name, value in env.items():
        monkeypatch.setenv(name, value)
    pytester.makeini(MARKERS)
    pytester.makeconftest(CONFTEST)
    pytester.makepyfile(test_sample=TEST_FILE)


def test_prompt_tests_get_the_llm_marker_in_real_mode(pytester, monkeypatch):
    make_project(pytester, monkeypatch, REAL)

    result = pytester.runpytest("-m", "llm", "--collect-only", "-q")

    result.stdout.fnmatch_lines(["*test_prompt*", "*test_direct*"])
    assert "test_plain" not in result.stdout.str()


def test_prompt_tests_have_no_llm_marker_in_fake_mode(pytester, monkeypatch):
    make_project(pytester, monkeypatch, {})

    result = pytester.runpytest("-m", "not llm", "--collect-only", "-q")

    result.stdout.fnmatch_lines(["*test_prompt*", "*test_plain*"])
    assert "test_direct" not in result.stdout.str()


def test_fixture_reports_the_chosen_backend(pytester, monkeypatch):
    make_project(pytester, monkeypatch, {})
    pytester.makepyfile(
        test_mode="""
def test_mode(llm_backend):
    assert llm_backend.mode == "fake"
"""
    )

    result = pytester.runpytest("test_mode.py")

    result.assert_outcomes(passed=1)


def test_header_names_the_backend_and_why(pytester, monkeypatch):
    make_project(pytester, monkeypatch, {"CI": "true"})

    result = pytester.runpytest("--collect-only")

    result.stdout.fnmatch_lines(["*llm backend: fake*CI*"])


def test_real_without_credentials_stops_the_run(pytester, monkeypatch):
    make_project(pytester, monkeypatch, {"LLM_TEST_BACKEND": "real"})

    result = pytester.runpytest()

    assert result.ret != 0
    assert "credentials" in result.stdout.str() + result.stderr.str()


def test_marker_is_known_to_strict_markers_when_registered(pytester, monkeypatch):
    make_project(pytester, monkeypatch, {})

    result = pytester.runpytest("--collect-only", "-q")

    assert result.ret == 0
    assert "PytestUnknownMarkWarning" not in result.stdout.str()


@pytest.mark.parametrize("unknown", ["bogus"])
def test_unknown_override_stops_the_run(pytester, monkeypatch, unknown):
    make_project(pytester, monkeypatch, {"LLM_TEST_BACKEND": unknown})

    result = pytester.runpytest()

    assert result.ret != 0
