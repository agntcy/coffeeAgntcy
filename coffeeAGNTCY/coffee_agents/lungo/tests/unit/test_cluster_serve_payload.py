"""The ready file that the serve run of a kind cluster writes for the UI tests."""

import pytest

from tests.integration._cluster_serve import cluster_payload, in_cluster_mode

URLS = {"agentic_workflows": "http://127.0.0.1:41000", "auction": "http://127.0.0.1:41001"}


def test_the_frontend_finds_the_supervisor_and_the_workflows_api():
    payload = cluster_payload("auction", URLS, "key-1", None, [])
    assert payload["project"] == "lungo"
    assert payload["group"] == "auction"
    assert payload["urls"] == URLS
    assert payload["frontend_env"] == {
        "VITE_EXCHANGE_APP_API_URL": "http://127.0.0.1:41001",
        "VITE_AGENTIC_WORKFLOWS_API_URL": "http://127.0.0.1:41000",
        "VITE_AGENTIC_WORKFLOWS_API_KEY": "key-1",
    }


def test_the_replay_control_is_only_present_when_there_is_one():
    assert "replay_proxy" not in cluster_payload("auction", URLS, "k", None, [])
    control = {"url": "http://127.0.0.1:4000", "key": "kind-test"}
    assert cluster_payload("auction", URLS, "k", control, [])["replay_proxy"] == control


def test_an_unknown_group_is_an_error():
    with pytest.raises(KeyError):
        cluster_payload("nonsense", URLS, "k", None, [])


def test_the_cluster_mode_is_on_when_the_services_are_forwarded(monkeypatch):
    monkeypatch.delenv("UI_CLUSTER_URLS", raising=False)
    assert not in_cluster_mode()
    monkeypatch.setenv("UI_CLUSTER_URLS", "{}")
    assert in_cluster_mode()
