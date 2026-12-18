"""Retrying a failed sample: the recorder keeps only the attempt that succeeded."""

import pytest

from llm_testkit.recorder import NullRecorder, Recorder
from llm_testkit.retry import (
    DEFAULT_MAX_RETRY_RATE,
    DEFAULT_RETRIES,
    configured_max_retry_rate,
    configured_retries,
    retry_budget_problem,
    run_sample_with_retries,
)


def answer(text):
    return {"choices": [{"message": {"role": "assistant", "content": text}, "finish_reason": "stop"}]}


def request(text):
    return {"model": "m", "messages": [{"role": "user", "content": text}]}


def entries(recorder, prompt_id):
    return recorder._recordings[prompt_id].to_dict()


def test_a_sample_that_succeeds_at_once_is_one_attempt(tmp_path):
    recorder = Recorder(tmp_path, [])
    recorder.begin("p")

    def attempt():
        recorder.sink(request("q"), answer("ok"))
        recorder.add_final("ok")
        return []

    problems, attempts = run_sample_with_retries(recorder, attempt, 3)

    assert (problems, attempts) == ([], 1)
    assert entries(recorder, "p")["samples"] == 1


def test_a_failed_attempt_leaves_nothing_in_the_recording(tmp_path):
    recorder = Recorder(tmp_path, [])
    recorder.begin("p")
    outcomes = iter(["bad", "good"])

    def attempt():
        text = next(outcomes)
        recorder.sink(request("q"), answer(text))
        if text == "bad":
            return ["missing term"]
        recorder.add_final(text)
        return []

    problems, attempts = run_sample_with_retries(recorder, attempt, 3)

    recorded = entries(recorder, "p")
    assert (problems, attempts) == ([], 2)
    assert recorded["samples"] == 1
    assert [r["body"]["choices"][0]["message"]["content"] for r in recorded["entries"][0]["responses"]] == ["good"]


def test_a_sample_that_fails_every_attempt_reports_the_last_problems_and_records_nothing(tmp_path):
    recorder = Recorder(tmp_path, [])
    recorder.begin("p")
    calls = []

    def attempt():
        calls.append(1)
        recorder.sink(request("q"), answer("bad"))
        return [f"failure {len(calls)}"]

    problems, attempts = run_sample_with_retries(recorder, attempt, 3)

    assert (problems, attempts) == (["failure 4"], 4)
    assert entries(recorder, "p")["entries"] == []


def test_traffic_of_a_sequence_is_kept_under_the_prompt_it_belonged_to(tmp_path):
    recorder = Recorder(tmp_path, [])

    def attempt():
        recorder.begin("first")
        recorder.sink(request("one"), answer("a"))
        recorder.add_final("a")
        recorder.begin("second")
        recorder.sink(request("two"), answer("b"))
        recorder.add_final("b")
        return []

    run_sample_with_retries(recorder, attempt, 0)

    assert entries(recorder, "first")["samples"] == 1
    assert entries(recorder, "second")["samples"] == 1


def test_without_an_open_attempt_traffic_is_recorded_at_once(tmp_path):
    recorder = Recorder(tmp_path, [])
    recorder.begin("p")

    recorder.sink(request("q"), answer("ok"))

    assert len(entries(recorder, "p")["entries"]) == 1


def test_the_null_recorder_takes_attempts_without_effect():
    recorder = NullRecorder()

    problems, attempts = run_sample_with_retries(recorder, lambda: ["x"], 2)

    assert (problems, attempts) == (["x"], 3)


def test_a_replay_never_retries_and_the_real_model_does_by_default(monkeypatch):
    monkeypatch.delenv("LLM_SAMPLE_RETRIES", raising=False)

    assert configured_retries(replaying=True) == 0
    assert configured_retries(replaying=False) == DEFAULT_RETRIES == 1
    monkeypatch.setenv("LLM_SAMPLE_RETRIES", "2")
    assert configured_retries(replaying=False) == 2
    assert configured_retries(replaying=True) == 0


def test_the_retry_rate_has_a_default_and_a_variable(monkeypatch):
    monkeypatch.delenv("LLM_MAX_RETRY_RATE", raising=False)
    assert configured_max_retry_rate() == DEFAULT_MAX_RETRY_RATE == 0.10
    monkeypatch.setenv("LLM_MAX_RETRY_RATE", "0.2")
    assert configured_max_retry_rate() == 0.2


@pytest.mark.parametrize(
    ("retried", "samples", "ok"),
    [(0, 100, True), (10, 100, True), (11, 100, False), (1, 1, True), (1, 5, True), (2, 5, False), (0, 0, True)],
)
def test_the_run_fails_when_more_than_the_allowed_share_of_samples_retried(retried, samples, ok):
    problem = retry_budget_problem(retried, samples, 0.10)

    assert (problem is None) is ok
    if not ok:
        assert f"{retried} of {samples}" in problem


def test_a_failed_attempt_that_will_be_retried_is_logged(caplog):
    results = iter([["bad answer"], []])

    with caplog.at_level("WARNING", logger="llm_testkit.retry"):
        problems, attempts = run_sample_with_retries(NullRecorder(), lambda: next(results), 1)

    assert (problems, attempts) == ([], 2)
    assert "attempt 1 of 2 failed, trying again: bad answer" in caplog.text
