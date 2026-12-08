"""ReplaySet: modal and sampled answers, merged recordings, the unknown-request error."""

import collections
import random

import pytest

from llm_testkit.recording import Recording
from llm_testkit.replay import ReplaySet, UnknownRequest


def request(text, model="m", extra=None):
    messages = [{"role": "system", "content": "be brief"}, {"role": "user", "content": text}]
    return {"model": model, "messages": messages + (extra or [])}


def answer(text):
    return {"choices": [{"message": {"role": "assistant", "content": text}, "finish_reason": "stop"}]}


def recording(prompt_id, *samples):
    """samples: (request, answer text) pairs, one per recorded exchange."""
    rec = Recording(prompt_id)
    for asked, text in samples:
        rec.add(asked, answer(text))
    return rec


def content(body):
    return body["choices"][0]["message"]["content"]


def test_modal_answers_with_the_most_probable_response():
    asked = request("flavors?")
    rec = recording("p", (asked, "nutty"), (asked, "floral"), (asked, "floral"))

    assert content(ReplaySet([rec]).respond(asked)) == "floral"


def test_modal_breaks_a_tie_by_first_seen():
    asked = request("flavors?")
    rec = recording("p", (asked, "nutty"), (asked, "floral"))

    assert content(ReplaySet([rec]).respond(asked)) == "nutty"


def test_sampling_follows_the_probabilities_and_the_seed():
    asked = request("flavors?")
    rec = recording("p", *[(asked, "floral")] * 3, (asked, "nutty"))
    replay = ReplaySet([rec])

    rng = random.Random(7)
    drawn = collections.Counter(content(replay.respond(asked, "sample", rng)) for _ in range(400))
    again = random.Random(7)
    repeat = collections.Counter(content(replay.respond(asked, "sample", again)) for _ in range(400))

    assert drawn == repeat
    assert 250 < drawn["floral"] < 340
    assert drawn["nutty"] > 60


def test_a_request_is_matched_by_its_normalized_form():
    asked = request("order 123e4567-e89b-12d3-a456-426614174000 now")
    rec = recording("p", (asked, "ok"))
    other_id = request("order 00000000-0000-0000-0000-000000000000 now")

    assert content(ReplaySet([rec]).respond(other_id)) == "ok"


def test_recordings_are_merged_so_a_chain_is_found_across_prompts():
    first, second = request("step one"), request("step two")
    replay = ReplaySet([recording("a", (first, "one")), recording("b", (second, "two"))])

    assert content(replay.respond(first)) == "one"
    assert content(replay.respond(second)) == "two"
    assert len(replay) == 2


def test_the_same_request_in_two_recordings_adds_up():
    asked = request("same")
    replay = ReplaySet(
        [recording("a", (asked, "x"), (asked, "y")), recording("b", (asked, "y"))]
    )

    assert content(replay.respond(asked)) == "y"


def test_an_unknown_request_names_the_nearest_recorded_one_and_the_difference():
    replay = ReplaySet([recording("p", (request("What are the flavors of Ethiopian coffee?"), "x"))])

    with pytest.raises(UnknownRequest) as error:
        replay.respond(request("What are the flavors of Kenyan coffee?"))

    message = str(error.value)
    assert "no recording for this request" in message
    assert "nearest recorded request" in message
    assert "Ethiopian" in message
    assert "last user message differs" in message


def test_the_difference_is_in_an_earlier_message_when_the_summary_matches():
    recorded = request("same question")
    changed = {**recorded, "messages": [{"role": "system", "content": "be verbose"}, *recorded["messages"][1:]]}
    replay = ReplaySet([recording("p", (recorded, "x"))])

    with pytest.raises(UnknownRequest) as error:
        replay.respond(changed)

    assert "difference is in an earlier message" in str(error.value)


def test_an_unrecorded_model_name_is_named_as_the_likely_cause():
    asked = request("hi", model="azure/gpt-4o")
    replay = ReplaySet([recording("p", (asked, "x"))])

    with pytest.raises(UnknownRequest) as error:
        replay.respond(request("hi", model="other"))

    assert "set LLM_MODEL" in str(error.value)
    assert "azure/gpt-4o" in str(error.value)


def test_from_directory_reads_every_recording(tmp_path):
    asked = request("hi")
    recording("p1", (asked, "x")).save(tmp_path / "p1.json")
    recording("p2", (request("bye"), "y")).save(tmp_path / "p2.json")

    replay = ReplaySet.from_directory(tmp_path)

    assert len(replay) == 2
    assert replay.models == {"m"}


def test_an_empty_replay_set_reports_every_request_as_unknown():
    with pytest.raises(UnknownRequest):
        ReplaySet().respond(request("hi"))
