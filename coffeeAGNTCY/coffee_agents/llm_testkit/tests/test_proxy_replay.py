"""Replay mode of the proxy over HTTP, with no upstream at all."""

import json
import urllib.error
import urllib.request

import pytest

from llm_testkit.proxy import ReplayProxy, sse_events
from llm_testkit.recording import Recording
from llm_testkit.replay import ReplaySet

ASKED = {"model": "m", "messages": [{"role": "user", "content": "hi"}]}
BODY = {
    "model": "m",
    "choices": [
        {"message": {"role": "assistant", "content": "Brazilian beans taste nutty and sweet."},
         "finish_reason": "stop"}
    ],
}


def post(url, path, body, key="k"):
    request = urllib.request.Request(
        url + path,
        data=json.dumps(body).encode(),
        headers={"content-type": "application/json", "authorization": f"Bearer {key}"},
    )
    try:
        with urllib.request.urlopen(request) as response:
            return response.status, response.read().decode()
    except urllib.error.HTTPError as error:
        try:
            return error.code, error.read().decode()
        finally:
            error.close()


@pytest.fixture
def replay_set():
    rec = Recording("p")
    rec.add(ASKED, BODY)
    return ReplaySet([rec])


@pytest.fixture
def proxy(replay_set):
    with ReplayProxy(replay_set) as running:
        yield running


@pytest.mark.parametrize("path", ["/chat/completions", "/v1/chat/completions"])
def test_both_paths_answer_from_the_recording(proxy, path):
    status, text = post(proxy.url, path, ASKED)

    assert status == 200
    assert json.loads(text)["choices"][0]["message"]["content"].startswith("Brazilian")


def test_a_streaming_client_gets_several_updates_and_done(proxy):
    status, text = post(proxy.url, "/chat/completions", {**ASKED, "stream": True})

    events = [line[len("data: "):] for line in text.splitlines() if line.startswith("data: ")]
    assert status == 200
    assert events[-1] == "[DONE]"
    assert len(events) >= 4
    streamed = "".join(
        json.loads(e)["choices"][0]["delta"].get("content") or "" for e in events[:-1]
    )
    assert streamed == BODY["choices"][0]["message"]["content"]
    assert events[:-1] == sse_events(BODY)[:-1]


def test_a_stream_flag_does_not_change_which_response_is_found(proxy):
    status, _ = post(proxy.url, "/chat/completions", {**ASKED, "stream": True, "user": "x"})

    assert status == 200


def test_an_unknown_request_is_a_422_with_the_nearest_request_and_is_kept(proxy):
    status, text = post(
        proxy.url, "/chat/completions", {"model": "m", "messages": [{"role": "user", "content": "hello"}]}
    )

    error = json.loads(text)["error"]
    assert status == 422
    assert error["type"] == "llm_testkit_unknown_request"
    assert "nearest recorded request" in error["message"]
    assert proxy.unknown == [error["message"]]


def test_the_session_key_is_required_when_one_is_set(replay_set):
    with ReplayProxy(replay_set, token="secret") as proxy:
        denied, _ = post(proxy.url, "/chat/completions", ASKED, key="other")
        allowed, _ = post(proxy.url, "/chat/completions", ASKED, key="secret")

    assert (denied, allowed) == (401, 200)


def test_sample_mode_is_seeded():
    rec = Recording("p")
    for text in ["floral"] * 3 + ["nutty"]:
        rec.add(ASKED, {"choices": [{"message": {"content": text}, "finish_reason": "stop"}]})

    def run(seed):
        with ReplayProxy(ReplaySet([rec]), mode="sample", seed=seed) as proxy:
            return [
                json.loads(post(proxy.url, "/chat/completions", ASKED)[1])["choices"][0]["message"]["content"]
                for _ in range(12)
            ]

    assert run(3) == run(3)
    assert set(run(3)) == {"floral", "nutty"}


def test_an_unknown_mode_is_refused(replay_set):
    with pytest.raises(ValueError):
        ReplayProxy(replay_set, mode="nearest")


def two_prompt_set():
    """Two prompts share a request but decide differently afterwards."""
    shared = {"model": "m", "messages": [{"role": "user", "content": "shared"}]}
    follow = {"model": "m", "messages": [{"role": "user", "content": "decide"}]}

    def answer(text):
        return {"choices": [{"message": {"role": "assistant", "content": text}, "finish_reason": "stop"}]}

    first, second = Recording("first"), Recording("second")
    for sample in range(3):
        first.add(shared, answer("x"), sample)
    first.add(follow, answer("first decision"), 0)
    second.add(shared, answer("y"), 0)
    second.add(follow, answer("second decision"), 0)
    return ReplaySet([first, second]), shared, follow


def content(text):
    return json.loads(text)["choices"][0]["message"]["content"]


def test_a_client_can_put_a_recording_in_scope_over_http():
    """A browser test cannot call the recorder, so it asks the proxy itself."""
    replay, shared, follow = two_prompt_set()
    with ReplayProxy(replay, token="k") as proxy:
        assert post(proxy.url, "/llm_testkit/scope", {"prompt": "second", "reset": True})[0] == 200

        assert content(post(proxy.url, "/chat/completions", shared)[1]) == "y"
        assert content(post(proxy.url, "/chat/completions", follow)[1]) == "second decision"


def test_the_scope_is_not_forgotten_by_a_request_and_reset_starts_over():
    replay, shared, follow = two_prompt_set()
    with ReplayProxy(replay, token="k") as proxy:
        post(proxy.url, "/llm_testkit/scope", {"prompt": "first", "reset": True})
        assert content(post(proxy.url, "/chat/completions", shared)[1]) == "x"
        post(proxy.url, "/llm_testkit/scope", {"prompt": "second", "reset": True})

        assert content(post(proxy.url, "/chat/completions", shared)[1]) == "y"


def test_the_scope_route_needs_the_session_key():
    replay, _, _ = two_prompt_set()
    with ReplayProxy(replay, token="k") as proxy:
        status, _ = post(proxy.url, "/llm_testkit/scope", {"prompt": "first"}, key="wrong")

        assert status == 401
