"""Record mode of the proxy, against a stub upstream. No real model is called."""

import json
import urllib.error
import urllib.request

import pytest

from llm_testkit.proxy import ModelProxy, sse_events
from stub_upstream import Upstream

REQ = {"model": "m", "messages": [{"role": "user", "content": "hi"}]}


def post(url, path, body, key="app-key"):
    request = urllib.request.Request(
        url + path,
        data=json.dumps(body).encode(),
        headers={"content-type": "application/json", "authorization": f"Bearer {key}"},
    )
    with urllib.request.urlopen(request) as response:
        return response.status, response.read().decode()


@pytest.fixture
def recorded():
    return []


@pytest.fixture
def proxy(recorded):
    with Upstream() as upstream:
        p = ModelProxy(
            upstream_base_url=upstream.url,
            upstream_api_key="real-key",
            sink=lambda request, response: recorded.append((request, response)),
        )
        with p:
            p.upstream = upstream
            yield p


@pytest.mark.parametrize("path", ["/chat/completions", "/v1/chat/completions"])
def test_both_paths_are_served_and_forwarded_with_the_upstream_key(proxy, recorded, path):
    status, text = post(proxy.url, path, REQ)

    assert status == 200
    assert "nutty" in json.loads(text)["choices"][0]["message"]["content"]
    upstream_path, auth, _ = proxy.upstream.seen[-1]
    assert upstream_path == "/chat/completions"
    assert auth == "Bearer real-key"


def test_the_clients_own_key_never_reaches_the_upstream(proxy):
    post(proxy.url, "/chat/completions", REQ, key="client-key")

    assert "client-key" not in str(proxy.upstream.seen)


def test_request_and_response_go_to_the_sink(proxy, recorded):
    post(proxy.url, "/chat/completions", REQ)

    ((request, response),) = recorded
    assert request["messages"] == REQ["messages"]
    assert response["choices"][0]["message"]["content"].startswith("Brazilian")


def test_a_streaming_client_gets_several_events_and_done(proxy, recorded):
    status, text = post(proxy.url, "/chat/completions", {**REQ, "stream": True})

    events = [line[6:] for line in text.splitlines() if line.startswith("data: ")]
    assert events[-1] == "[DONE]"
    chunks = [json.loads(e) for e in events[:-1]]
    assert len(chunks) >= 3
    assert all(c["object"] == "chat.completion.chunk" for c in chunks)
    joined = "".join(c["choices"][0]["delta"].get("content") or "" for c in chunks)
    assert joined.startswith("Brazilian coffee is nutty")
    assert chunks[-1]["choices"][0]["finish_reason"] == "stop"
    assert recorded  # the final message was recorded once


def test_upstream_is_asked_without_streaming(proxy):
    post(proxy.url, "/chat/completions", {**REQ, "stream": True, "stream_options": {"include_usage": True}})

    _, _, sent = proxy.upstream.seen[-1]
    assert not sent.get("stream")
    assert "stream_options" not in sent


def test_upstream_errors_pass_through_and_are_not_recorded(recorded):
    with Upstream(reply=lambda b: {"error": {"message": "rate limited"}}, status=429) as up:
        with ModelProxy(up.url, "k", sink=lambda *a: recorded.append(a)) as p:
            with pytest.raises(urllib.error.HTTPError) as error:
                post(p.url, "/chat/completions", REQ)

    assert error.value.code == 429
    error.value.close()
    assert recorded == []


def test_unknown_path_is_404(proxy):
    with pytest.raises(urllib.error.HTTPError) as error:
        post(proxy.url, "/other", REQ)

    assert error.value.code == 404
    error.value.close()


def test_tool_calls_are_streamed_in_one_delta():
    body = {
        "id": "x", "object": "chat.completion", "created": 1, "model": "m",
        "choices": [{"index": 0, "finish_reason": "tool_calls", "message": {
            "role": "assistant", "content": None,
            "tool_calls": [{"id": "c1", "type": "function",
                            "function": {"name": "f", "arguments": "{\"a\":1}"}}]}}],
    }

    chunks = [json.loads(e) for e in sse_events(body) if e != "[DONE]"]

    calls = [c["choices"][0]["delta"].get("tool_calls") for c in chunks]
    (delta,) = [c for c in calls if c]
    assert delta[0]["index"] == 0 and delta[0]["function"]["name"] == "f"
    assert chunks[-1]["choices"][0]["finish_reason"] == "tool_calls"


def test_short_content_still_streams_in_more_than_one_update():
    body = {"id": "x", "object": "chat.completion", "created": 1, "model": "m",
            "choices": [{"index": 0, "finish_reason": "stop",
                         "message": {"role": "assistant", "content": "ok"}}]}

    chunks = [e for e in sse_events(body) if e != "[DONE]"]

    assert len(chunks) >= 3  # role, content, finish


def test_upstream_is_asked_to_bypass_its_response_cache(proxy):
    # A caching proxy would answer every sample with the first answer, and the
    # recording would show no variance at all.
    post(proxy.url, "/chat/completions", REQ)

    _, _, sent = proxy.upstream.seen[-1]
    assert sent["cache"] == {"no-cache": True}


def test_the_cache_control_is_not_part_of_the_recorded_request(proxy, recorded):
    post(proxy.url, "/chat/completions", REQ)

    ((request, _),) = recorded
    assert "cache" not in request


def test_no_cache_is_also_sent_as_a_header():
    seen_headers = []

    with Upstream() as up:
        original = up.server.RequestHandlerClass.do_POST

        def spy(handler):
            seen_headers.append(handler.headers.get("cache-control"))
            return original(handler)

        up.server.RequestHandlerClass.do_POST = spy
        with ModelProxy(up.url, "k", sink=lambda *a: None) as p:
            post(p.url, "/chat/completions", REQ)

    assert seen_headers == ["no-cache"]


# -- exposure to containers: a bind address and a required bearer token ---------------


def test_without_a_token_any_client_key_is_accepted(proxy):
    status, _ = post(proxy.url, "/chat/completions", REQ, key="anything")

    assert status == 200


def test_with_a_token_the_wrong_key_is_rejected_and_nothing_is_forwarded():
    with Upstream() as up:
        with ModelProxy(up.url, "real-key", sink=lambda *a: None, token="s3cret") as p:
            with pytest.raises(urllib.error.HTTPError) as error:
                post(p.url, "/chat/completions", REQ, key="wrong")

    assert error.value.code == 401
    error.value.close()
    assert up.seen == []


def test_with_a_token_a_request_without_authorization_is_rejected():
    with Upstream() as up:
        with ModelProxy(up.url, "real-key", sink=lambda *a: None, token="s3cret") as p:
            request = urllib.request.Request(
                p.url + "/chat/completions",
                data=json.dumps(REQ).encode(),
                headers={"content-type": "application/json"},
            )
            with pytest.raises(urllib.error.HTTPError) as error:
                urllib.request.urlopen(request)

    assert error.value.code == 401
    error.value.close()


def test_with_a_token_the_right_key_is_forwarded_with_the_upstream_key():
    with Upstream() as up:
        with ModelProxy(up.url, "real-key", sink=lambda *a: None, token="s3cret") as p:
            status, _ = post(p.url, "/chat/completions", REQ, key="s3cret")

    assert status == 200
    assert up.seen[-1][1] == "Bearer real-key"


def test_the_proxy_can_bind_to_all_interfaces_and_reports_a_loopback_url():
    with Upstream() as up:
        with ModelProxy(up.url, "k", sink=lambda *a: None, host="0.0.0.0") as p:
            assert p.url.startswith("http://127.0.0.1:")
            assert p.bound_host == "0.0.0.0"
            status, _ = post(p.url, "/chat/completions", REQ)

    assert status == 200


def test_the_default_bind_is_loopback_only():
    with Upstream() as up:
        with ModelProxy(up.url, "k", sink=lambda *a: None) as p:
            assert p.bound_host == "127.0.0.1"
