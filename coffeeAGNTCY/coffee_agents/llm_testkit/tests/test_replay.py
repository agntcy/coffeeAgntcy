"""ReplaySet: modal and sampled answers, merged recordings, the unknown-request error."""

import collections
import json
import random

import pytest

from llm_testkit.recording import Recording
from llm_testkit.replay import ReplaySession, ReplaySet, UnknownRequest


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


# -- coherent replay: a later request contains the earlier answers of its sample ----

def farm(name):
    return request(f"yield of {name}?")


def aggregate(*answers):
    return request("summarize", extra=[{"role": "tool", "content": " | ".join(answers)}])


def tagged_recording(tag=True):
    """Six samples of two farms and an aggregator that reads both answers.
    Farm A said 1 in samples 0-2 and 2 in samples 3-4; farm B said 8 in samples
    0-1 and 7 in samples 3-5. The most probable answer of each farm alone is
    1 and 7, which were never given together."""
    rec = Recording("p")
    runs = {0: ("1", "8"), 1: ("1", "8"), 2: ("1", "9"), 3: ("2", "7"), 4: ("2", "7"), 5: ("3", "7")}
    for sample, (a, b) in runs.items():
        tag_sample = sample if tag else None
        rec.add(farm("a"), answer(a), tag_sample)
        rec.add(farm("b"), answer(b), tag_sample)
        rec.add(aggregate(a, b), answer(f"total {a}+{b}"), tag_sample)
    return rec


def serve(replay, session, *requests, mode="modal", rng=None):
    return [content(replay.respond(r, mode, rng, session)) for r in requests]


def test_untagged_answers_build_a_combination_that_was_never_recorded():
    replay = ReplaySet([tagged_recording(tag=False)])

    a, b = serve(replay, ReplaySession(), farm("a"), farm("b"))

    assert (a, b) == ("1", "7")
    # The aggregator of that combination was never recorded: the shape answers
    # with the most probable of the aggregators, which read another one.
    assert content(replay.respond(aggregate(a, b))) == "total 1+8"


def test_a_session_keeps_the_answers_inside_one_recorded_sample():
    replay = ReplaySet([tagged_recording()])
    session = ReplaySession()

    a, b = serve(replay, session, farm("a"), farm("b"))
    (total,) = serve(replay, session, aggregate(a, b))

    assert (a, b) == ("1", "8")  # B's most probable answer among samples 0-2
    assert total == "total 1+8"


def test_the_order_of_the_agents_does_not_matter():
    replay = ReplaySet([tagged_recording()])
    session = ReplaySession()

    b, a = serve(replay, session, farm("b"), farm("a"))

    assert (a, b) == ("2", "7")  # B alone is 7 (samples 3-5), so A follows it


def test_a_session_resets_when_nothing_recorded_fits():
    replay = ReplaySet([tagged_recording()])
    session = ReplaySession()
    session.remaining = frozenset({("p", 42)})  # a sample that has no response here

    assert serve(replay, session, farm("a")) == ["1"]
    assert session.remaining == frozenset(("p", n) for n in (0, 1, 2))


def test_reset_starts_a_new_conversation():
    replay = ReplaySet([tagged_recording()])
    session = ReplaySession()
    serve(replay, session, farm("a"), farm("b"))

    session.reset()

    assert session.remaining is None


def test_sampling_stays_coherent_for_every_seed():
    replay = ReplaySet([tagged_recording()])
    for seed in range(40):
        session = ReplaySession()
        rng = random.Random(seed)
        a, b = serve(replay, session, farm("a"), farm("b"), mode="sample", rng=rng)
        (total,) = serve(replay, session, aggregate(a, b), mode="sample", rng=rng)
        assert total == f"total {a}+{b}"


def test_a_recording_without_tags_falls_back_to_the_most_probable_answer_of_each_request():
    untagged = Recording("p")
    untagged.add(farm("a"), answer("10"))
    untagged.add(farm("a"), answer("10"))
    untagged.add(farm("a"), answer("99"))
    session = ReplaySession()

    assert serve(ReplaySet([untagged]), session, farm("a")) == ["10"]
    assert session.remaining is None


def test_samples_are_saved_and_loaded(tmp_path):
    tagged_recording().save(tmp_path / "p.json")

    data = json.loads((tmp_path / "p.json").read_text())
    entry = next(e for e in data["entries"] if "yield of a" in e["request_summary"])
    assert sorted(
        (r["body"]["choices"][0]["message"]["content"], r["samples"]) for r in entry["responses"]
    ) == [("1", [0, 1, 2]), ("2", [3, 4]), ("3", [5])]
    session = ReplaySession()
    assert serve(ReplaySet.from_directory(tmp_path), session, farm("a"), farm("b")) == ["1", "8"]


# -- shape: agent answers that arrived in another order ---------------------------


def tool_answers(*texts):
    return [{"role": "tool", "tool_call_id": f"c{i}", "content": t} for i, t in enumerate(texts)]


def test_answers_that_arrived_in_another_order_find_the_request_of_the_same_shape():
    rec = Recording("p")
    rec.add(request("yields?", extra=tool_answers("colombia 5", "brazil 7")), answer("both"), sample=0)
    replay = ReplaySet([rec])

    swapped = request("yields?", extra=tool_answers("brazil 7", "colombia 5"))

    assert content(replay.respond(swapped)) == "both"


def test_the_shape_still_notices_a_changed_user_message_system_prompt_or_tools():
    rec = Recording("p")
    rec.add(request("yields?", extra=tool_answers("a")), answer("x"))
    replay = ReplaySet([rec])

    with pytest.raises(UnknownRequest):
        replay.respond(request("prices?", extra=tool_answers("a")))
    changed = request("yields?", extra=tool_answers("a"))
    changed["messages"][0]["content"] = "be verbose"
    with pytest.raises(UnknownRequest):
        replay.respond(changed)
    with pytest.raises(UnknownRequest):
        replay.respond({**request("yields?", extra=tool_answers("a")), "tools": [{"type": "function"}]})
    with pytest.raises(UnknownRequest):
        replay.respond(request("yields?", extra=tool_answers("a", "b")))


def test_an_exact_recording_wins_over_the_shape():
    rec = Recording("p")
    rec.add(request("q", extra=tool_answers("a")), answer("exact"))
    rec.add(request("q", extra=tool_answers("b")), answer("other"))
    replay = ReplaySet([rec])

    assert content(replay.respond(request("q", extra=tool_answers("a")))) == "exact"


def test_the_shape_fallback_stays_inside_the_recorded_sample():
    rec = Recording("p")
    for sample, text in enumerate(["red", "blue"]):
        rec.add(request("pick"), answer(text), sample=sample)
        rec.add(request("sum", extra=tool_answers(text)), answer(f"{text} sum"), sample=sample)
    replay = ReplaySet([rec])
    session = ReplaySession()

    first = content(replay.respond(request("pick"), session=session))
    # An answer text that was never recorded: only the shape can match it.
    second = content(replay.respond(request("sum", extra=tool_answers("???")), session=session))

    assert second == f"{first} sum"


def test_shapes_are_saved_and_loaded(tmp_path):
    rec = Recording("p")
    rec.add(request("q", extra=tool_answers("a")), answer("x"))
    rec.save(tmp_path / "p.json")

    replay = ReplaySet([Recording.load(tmp_path / "p.json")])

    assert content(replay.respond(request("q", extra=tool_answers("zzz")))) == "x"


def test_sample_numbers_of_two_recordings_are_not_the_same_sample():
    """Two prompts share the request of an agent that ignores their difference.
    The test in scope of one prompt is answered from that prompt's recording, so
    the next answer cannot come from another prompt's sample with the same number."""
    shared = farm("shared")
    follow = request("decide")
    first, second = Recording("first"), Recording("second")
    for sample in range(3):  # "x" is the most probable answer over both recordings
        first.add(shared, answer("x"), sample)
    first.add(follow, answer("first decision"), 0)
    second.add(shared, answer("y"), 0)
    second.add(follow, answer("second decision"), 0)
    replay = ReplaySet([first, second])
    session = ReplaySession()
    session.scope = "second"

    assert serve(replay, session, shared) == ["y"]
    assert serve(replay, session, follow) == ["second decision"]


def test_without_a_scope_the_recordings_are_merged():
    first, second = Recording("first"), Recording("second")
    first.add(farm("a"), answer("x"), 0)
    second.add(farm("a"), answer("y"), 0)
    second.add(farm("a"), answer("y"), 1)

    assert serve(ReplaySet([first, second]), ReplaySession(), farm("a")) == ["y"]


def test_without_a_scope_the_samples_of_two_recordings_stay_apart():
    """A UI run names no prompt. Sample 0 of one recording and sample 0 of
    another are still two samples, so the answers served together come from one."""
    shared, follow = farm("shared"), request("decide")
    first, second = Recording("first"), Recording("second")
    first.add(shared, answer("x"), 0)
    first.add(follow, answer("first decision"), 0)
    second.add(shared, answer("y"), 0)
    second.add(shared, answer("y"), 1)
    second.add(follow, answer("second decision"), 0)
    replay = ReplaySet([first, second])

    for _ in range(2):
        session = ReplaySession()
        got = serve(replay, session, shared, follow)
        assert got in (["x", "first decision"], ["y", "second decision"])
        assert got[0] == "y"  # the answer given in more samples wins


def test_an_unknown_request_shows_its_normalized_form_when_asked(monkeypatch):
    recorded = request("same question")
    changed = {**recorded, "messages": [{"role": "system", "content": "be verbose"}, *recorded["messages"][1:]]}
    replay = ReplaySet([recording("p", (recorded, "x"))])

    monkeypatch.delenv("LLM_REPLAY_SHOW_REQUEST", raising=False)
    with pytest.raises(UnknownRequest) as quiet:
        replay.respond(changed)
    monkeypatch.setenv("LLM_REPLAY_SHOW_REQUEST", "1")
    with pytest.raises(UnknownRequest) as shown:
        replay.respond(changed)

    assert "be verbose" not in str(quiet.value)
    assert "the request as the replay normalized it:" in str(shown.value)
    assert "be verbose" in str(shown.value)
