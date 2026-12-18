"""Recording store: weighted responses per request, secret scrubbing, file format."""

import json
import random

import pytest

from llm_testkit.recording import Recording, scrub_secrets

REQ = {"model": "m", "messages": [{"role": "user", "content": "hi"}]}
OTHER = {"model": "m", "messages": [{"role": "user", "content": "bye"}]}


def completion(text, *, id="chatcmpl-1", tool_calls=None):
    message = {"role": "assistant", "content": text}
    if tool_calls:
        message["tool_calls"] = tool_calls
    return {
        "id": id, "object": "chat.completion", "created": 1, "model": "m",
        "choices": [{"index": 0, "message": message, "finish_reason": "stop"}],
        "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
    }


def test_identical_responses_are_counted_not_repeated():
    rec = Recording("p")
    for i in range(3):
        rec.add(REQ, completion("same", id=f"id-{i}"))

    data = rec.to_dict()

    (entry,) = data["entries"]
    (resp,) = entry["responses"]
    assert resp["count"] == 3
    assert resp["probability"] == 1.0


def test_probabilities_sum_to_one_over_distinct_responses():
    rec = Recording("p")
    for text in ["a", "a", "a", "b"]:
        rec.add(REQ, completion(text))

    (entry,) = rec.to_dict()["entries"]

    probabilities = {r["body"]["choices"][0]["message"]["content"]: r["probability"]
                     for r in entry["responses"]}
    assert probabilities == {"a": 0.75, "b": 0.25}
    assert sum(probabilities.values()) == pytest.approx(1)


def test_volatile_response_fields_are_not_stored():
    rec = Recording("p")
    rec.add(REQ, completion("a", id="chatcmpl-unique"))

    (entry,) = rec.to_dict()["entries"]

    body = entry["responses"][0]["body"]
    assert "id" not in body and "created" not in body


def test_entries_are_keyed_by_normalized_request():
    rec = Recording("p")
    rec.add(REQ, completion("a"))
    rec.add({**REQ, "stream": True}, completion("a"))
    rec.add(OTHER, completion("b"))

    assert len(rec.to_dict()["entries"]) == 2


def test_modal_returns_the_most_probable_response():
    rec = Recording("p")
    for text in ["a", "b", "b"]:
        rec.add(REQ, completion(text))

    assert rec.modal(REQ)["choices"][0]["message"]["content"] == "b"


def test_modal_ties_break_by_first_seen():
    rec = Recording("p")
    for text in ["a", "b"]:
        rec.add(REQ, completion(text))

    assert rec.modal(REQ)["choices"][0]["message"]["content"] == "a"


def test_sample_follows_probabilities_with_a_seed():
    rec = Recording("p")
    for text in ["a"] * 9 + ["b"]:
        rec.add(REQ, completion(text))
    rng = random.Random(7)

    drawn = [rec.sample(REQ, rng)["choices"][0]["message"]["content"] for _ in range(400)]

    assert 0.8 < drawn.count("a") / 400 < 0.97
    again = random.Random(7)
    assert drawn[:20] == [rec.sample(REQ, again)["choices"][0]["message"]["content"]
                          for _ in range(20)]


def test_unknown_request_returns_none():
    assert Recording("p").modal(REQ) is None


def test_save_and_load_round_trip_is_stable(tmp_path):
    rec = Recording("p")
    rec.add(REQ, completion("a"))
    rec.add_final("final answer")
    path = tmp_path / "p.json"

    rec.save(path)
    first = path.read_text()
    loaded = Recording.load(path)
    loaded.save(path)

    assert path.read_text() == first
    assert loaded.finals == ["final answer"]
    assert loaded.modal(REQ)["choices"][0]["message"]["content"] == "a"


def test_saved_file_is_sorted_and_reviewable(tmp_path):
    rec = Recording("p")
    rec.add(OTHER, completion("b"))
    rec.add(REQ, completion("a"))
    path = tmp_path / "p.json"

    rec.save(path)

    data = json.loads(path.read_text())
    keys = [e["request_key"] for e in data["entries"]]
    assert keys == sorted(keys)
    assert path.read_text().endswith("\n")


def test_summary_names_the_last_user_message():
    rec = Recording("p")
    rec.add(REQ, completion("a"))

    (entry,) = rec.to_dict()["entries"]

    assert "hi" in entry["request_summary"]


def test_scrub_secrets_replaces_known_values_everywhere():
    data = {"a": "key sk-abc123 here", "b": ["https://proxy.example/v1", {"c": "sk-abc123"}]}

    out = scrub_secrets(data, ["sk-abc123", "https://proxy.example/v1"])

    assert "sk-abc123" not in json.dumps(out)
    assert "proxy.example" not in json.dumps(out)
    assert "<redacted>" in json.dumps(out)


def test_scrub_secrets_ignores_empty_values():
    assert scrub_secrets({"a": "x"}, ["", None]) == {"a": "x"}


def test_save_scrubs_registered_secrets(tmp_path):
    rec = Recording("p", secrets=["sk-secret-1"])
    rec.add(REQ, completion("echo sk-secret-1"))
    path = tmp_path / "p.json"

    rec.save(path)

    assert "sk-secret-1" not in path.read_text()


def test_save_scrubs_bearer_tokens_and_key_shapes(tmp_path):
    rec = Recording("p")
    rec.add(REQ, completion("Authorization: Bearer abc.def-123 and sk-AAAAAAAAAAAAAAAAAAAA"))
    path = tmp_path / "p.json"

    rec.save(path)

    text = path.read_text()
    assert "abc.def-123" not in text
    assert "sk-AAAAAAAAAAAAAAAAAAAA" not in text


def test_identical_final_answers_are_stored_once_with_a_count(tmp_path):
    rec = Recording("p")
    for text in ["same"] * 98 + ["other"] * 2:
        rec.add_final(text)
    path = tmp_path / "p.json"

    rec.save(path)

    data = json.loads(path.read_text())
    assert data["samples"] == 100
    assert data["finals"] == [{"text": "same", "count": 98}, {"text": "other", "count": 2}]
    assert Recording.load(path).finals.count("same") == 98
    assert len(Recording.load(path).finals) == 100


EM = chr(0x2014)  # built from code points: the repository forbids literal dashes in files
EN = chr(0x2013)


def test_dashes_in_answers_are_escaped_in_the_file_and_round_trip(tmp_path):
    # Models write em and en dashes, and the repository forbids them in files.
    rec = Recording("p")
    rec.add(REQ, completion(f"light {EM} floral {EN} bright"))
    rec.add_final(f"light {EM} floral")
    path = tmp_path / "p.json"

    rec.save(path)

    text = path.read_text(encoding="utf-8")
    assert EM not in text and EN not in text
    loaded = Recording.load(path)
    assert loaded.modal(REQ)["choices"][0]["message"]["content"] == f"light {EM} floral {EN} bright"
    assert loaded.finals == [f"light {EM} floral"]


def test_the_model_name_is_kept_in_the_file_and_loaded_back(tmp_path):
    rec = Recording("p")
    rec.add({"model": "azure/gpt-4o", "messages": [{"role": "user", "content": "hi"}]}, {"choices": []})
    path = tmp_path / "p.json"
    rec.save(path)

    assert json.loads(path.read_text())["model"] == "azure/gpt-4o"
    assert Recording.load(path).model == "azure/gpt-4o"


def test_a_recording_that_mixes_models_is_refused():
    rec = Recording("p")
    rec.add({"model": "a", "messages": []}, {"choices": []})

    with pytest.raises(ValueError, match="mixes models"):
        rec.add({"model": "b", "messages": []}, {"choices": []})
