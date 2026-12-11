"""Prompt sources: every suggested prompt is read from the file that serves it."""

import json
from pathlib import Path

import pytest

from llm_testkit.prompts import (
    SuggestedPrompt,
    discover_prompts,
    load_prompt_file,
    prompt_id,
    uncovered,
)

# llm_testkit/tests/test_prompts.py -> coffee_agents
AGENTS_ROOT = Path(__file__).resolve().parents[2]


def write_json(path: Path, data) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data), encoding="utf-8")
    return path


def test_load_flat_string_list(tmp_path):
    path = write_json(tmp_path / "p.json", ["First?", "Second?"])

    prompts = load_prompt_file(path, project="corto", group="exchange")

    assert [p.text for p in prompts] == ["First?", "Second?"]
    assert [p.index for p in prompts] == [0, 1]
    assert {p.project for p in prompts} == {"corto"}
    assert {p.group for p in prompts} == {"exchange"}
    assert prompts[0].description is None


def test_load_dict_of_lists_of_objects_keeps_description_and_category(tmp_path):
    path = write_json(
        tmp_path / "p.json",
        {
            "buyer": [{"prompt": "Buy?", "description": "d1"}],
            "purchaser": [{"prompt": "Order?", "description": "d2"}],
        },
    )

    prompts = load_prompt_file(path, project="lungo", group="auction")

    assert [(p.category, p.index, p.text, p.description) for p in prompts] == [
        ("buyer", 0, "Buy?", "d1"),
        ("purchaser", 0, "Order?", "d2"),
    ]


def test_load_rejects_entry_without_prompt_text(tmp_path):
    path = write_json(tmp_path / "p.json", {"x": [{"description": "no text"}]})

    with pytest.raises(ValueError, match="prompt"):
        load_prompt_file(path, project="lungo", group="g")


def test_prompt_id_is_stable_and_changes_with_text():
    first = prompt_id("lungo", "auction", "buyer", 0, "What yield?")
    again = prompt_id("lungo", "auction", "buyer", 0, "What yield?")
    edited = prompt_id("lungo", "auction", "buyer", 0, "What yield now?")

    assert first == again
    assert first != edited
    assert first.startswith("lungo-auction-buyer-0-")


def test_prompt_id_without_category_has_no_empty_segment():
    assert prompt_id("corto", "exchange", None, 2, "Q").startswith("corto-exchange-2-")


def test_uncovered_lists_prompts_without_case():
    a = SuggestedPrompt("corto", "exchange", None, 0, "A", None)
    b = SuggestedPrompt("corto", "exchange", None, 1, "B", None)

    assert uncovered([a, b], {a.prompt_id}) == [b]


def test_discover_corto_reads_the_served_file():
    prompts = discover_prompts("corto", AGENTS_ROOT)

    served = json.loads(
        (AGENTS_ROOT / "corto/exchange/suggested_prompts.json").read_text("utf-8")
    )
    assert [p.text for p in prompts] == served
    assert len(prompts) == 3


def test_discover_lungo_reads_every_supervisor_file():
    prompts = discover_prompts("lungo", AGENTS_ROOT)

    by_group = {}
    for p in prompts:
        by_group[p.group] = by_group.get(p.group, 0) + 1
    assert by_group == {"auction": 7, "logistics": 1, "recruiter": 6, "supply_chain": 4}
    assert len({p.prompt_id for p in prompts}) == len(prompts)


def test_discover_unknown_project_is_an_error():
    with pytest.raises(ValueError, match="project"):
        discover_prompts("nope", AGENTS_ROOT)


# -- extra fields of an entry (supply chain prompts carry case and configuration) --


def test_extra_fields_of_an_entry_are_kept(tmp_path):
    path = write_json(tmp_path / "p.json", {"supply_chain_prompts": [
        {"goal": "DR-1", "case": "ambiguous", "configuration": "baseline",
         "prompt": "Deliver?", "description": "d"}]})

    (prompt,) = load_prompt_file(path, project="lungo", group="supply_chain")

    assert prompt.extra == {"goal": "DR-1", "case": "ambiguous", "configuration": "baseline"}
    assert prompt.text == "Deliver?" and prompt.description == "d"


def test_a_plain_string_entry_has_no_extra_fields(tmp_path):
    path = write_json(tmp_path / "p.json", ["Q"])

    (prompt,) = load_prompt_file(path, project="corto", group="exchange")

    assert prompt.extra == {}


def test_extra_fields_do_not_change_the_prompt_id():
    a = SuggestedPrompt("lungo", "g", None, 0, "Q", None, {"case": "x"})
    b = SuggestedPrompt("lungo", "g", None, 0, "Q", None, {"case": "y"})

    assert a.prompt_id == b.prompt_id


def test_a_case_prompt_has_the_id_of_its_file():
    from llm_testkit.prompts import case_prompt

    prompt = case_prompt("lungo", "auction", "lungo-auction-case-x", "Hello?")

    assert prompt.prompt_id == "lungo-auction-case-x"
    assert (prompt.group, prompt.text) == ("auction", "Hello?")


def entry_file(tmp_path, outcome):
    return write_json(
        tmp_path / "p.json",
        {"buyer": [{"prompt": "Buy?", "description": "d", "expected_outcome": outcome}]},
    )


def test_expected_outcome_is_read_from_the_entry(tmp_path):
    path = entry_file(tmp_path, {"kind": "refusal", "text": "It is refused."})

    (prompt,) = load_prompt_file(path, project="lungo", group="auction")

    assert prompt.expected_outcome == {"kind": "refusal", "text": "It is refused."}


def test_a_prompt_without_an_expected_outcome_has_none(tmp_path):
    path = write_json(tmp_path / "p.json", [{"prompt": "Buy?", "description": "d"}])

    (prompt,) = load_prompt_file(path, project="lungo", group="auction")

    assert prompt.expected_outcome is None


@pytest.mark.parametrize(
    "outcome",
    [
        "refused",
        {"kind": "refusal"},
        {"text": "It is refused."},
        {"kind": "surprise", "text": "It is refused."},
        {"kind": "refusal", "text": "  "},
        {"kind": "refusal", "text": 3},
        {"kind": "refusal", "text": "ok", "rate": 0.7},
    ],
)
def test_an_invalid_expected_outcome_is_an_error(tmp_path, outcome):
    path = entry_file(tmp_path, outcome)

    with pytest.raises(ValueError, match="expected_outcome"):
        load_prompt_file(path, project="lungo", group="auction")


def test_the_expected_outcome_does_not_change_the_prompt_id(tmp_path):
    with_outcome = entry_file(tmp_path, {"kind": "refusal", "text": "x"})
    (a,) = load_prompt_file(with_outcome, project="lungo", group="auction")
    plain = write_json(tmp_path / "q.json", {"buyer": [{"prompt": "Buy?"}]})
    (b,) = load_prompt_file(plain, project="lungo", group="auction")

    assert a.prompt_id == b.prompt_id
