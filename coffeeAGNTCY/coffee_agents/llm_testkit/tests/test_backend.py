"""Choice between the fake and the real model for a test run."""

import pytest

from llm_testkit.backend import choose_backend, has_real_credentials

PROXY = {"LITELLM_PROXY_BASE_URL": "http://proxy", "LITELLM_PROXY_API_KEY": "k"}
PROVIDER = {"LLM_MODEL": "gpt-4o", "OPENAI_API_KEY": "sk-x"}


def test_no_credentials_means_fake():
    assert choose_backend({}, {}).mode == "fake"


def test_proxy_pair_in_environment_means_real():
    assert choose_backend(PROXY, {}).mode == "real"


def test_proxy_pair_only_in_dotenv_means_real():
    assert choose_backend({}, PROXY).mode == "real"


def test_half_a_proxy_pair_is_not_a_credential():
    assert not has_real_credentials({"LITELLM_PROXY_BASE_URL": "http://proxy"})
    assert not has_real_credentials({"LITELLM_PROXY_API_KEY": "k"})


def test_provider_variables_with_a_model_count_as_real():
    assert choose_backend(PROVIDER, {}).mode == "real"


def test_provider_key_without_a_model_is_not_a_credential():
    assert not has_real_credentials({"OPENAI_API_KEY": "sk-x"})


def test_empty_values_are_not_credentials():
    assert not has_real_credentials(
        {"LITELLM_PROXY_BASE_URL": "", "LITELLM_PROXY_API_KEY": ""}
    )


def test_environment_wins_over_dotenv_for_the_same_name():
    env = {"LITELLM_PROXY_BASE_URL": "", "LITELLM_PROXY_API_KEY": ""}
    assert choose_backend(env, PROXY).mode == "fake"


@pytest.mark.parametrize("ci", ["true", "1", "True"])
def test_ci_always_means_fake_even_with_credentials(ci):
    assert choose_backend({**PROXY, "CI": ci}, {}).mode == "fake"


def test_ci_false_is_not_ci():
    assert choose_backend({**PROXY, "CI": "false"}, {}).mode == "real"


def test_override_fake_wins_over_credentials():
    assert choose_backend({**PROXY, "LLM_TEST_BACKEND": "fake"}, {}).mode == "fake"


def test_override_real_wins_over_ci():
    env = {**PROXY, "CI": "true", "LLM_TEST_BACKEND": "real"}
    assert choose_backend(env, {}).mode == "real"


def test_override_real_without_credentials_is_an_error():
    with pytest.raises(ValueError, match="credentials"):
        choose_backend({"LLM_TEST_BACKEND": "real"}, {})


def test_unknown_override_is_an_error():
    with pytest.raises(ValueError, match="LLM_TEST_BACKEND"):
        choose_backend({"LLM_TEST_BACKEND": "maybe"}, {})


def test_choice_carries_a_reason_for_the_report():
    assert "CI" in choose_backend({"CI": "true"}, {}).reason
