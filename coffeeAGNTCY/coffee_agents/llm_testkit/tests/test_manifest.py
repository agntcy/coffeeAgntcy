"""The manifest of the served prompts that a UI test reads."""

import json
from pathlib import Path

from llm_testkit.manifest import build_manifest
from llm_testkit.prompts import SuggestedPrompt, discover_prompts

AGENTS_ROOT = Path(__file__).resolve().parents[2]


def prompt(index=0, text="What?", group="exchange", category=None, extra=None):
    return SuggestedPrompt("corto", group, category, index, text, "d", extra or {})


def write_case(directory, p, data):
    (directory / f"{p.prompt_id}.json").write_text(json.dumps(data))


def test_a_covered_prompt_carries_its_id_text_and_expectations(tmp_path):
    p = prompt()
    write_case(tmp_path, p, {
        "required_terms": ["a"], "required_patterns": ["b+"], "forbidden_terms": ["c"],
        "min_similarity": 0.7, "similarity_references": ["r"],
    })

    (entry,) = build_manifest([p], tmp_path)

    assert entry["id"] == p.prompt_id
    assert entry["text"] == "What?" and entry["description"] == "d"
    assert entry["covered"] is True
    assert entry["expectations"] == {
        "required_terms": ["a"], "required_patterns": ["b+"], "forbidden_terms": ["c"],
        "min_similarity": 0.7, "similarity_references": ["r"],
    }


def test_the_case_metadata_is_part_of_the_entry(tmp_path):
    p = prompt()
    write_case(tmp_path, p, {"agents": ["farm"], "after": ["x"], "statuses": [200, 500],
                             "required_terms": ["a"]})

    (entry,) = build_manifest([p], tmp_path)

    assert entry["agents"] == ["farm"]
    assert entry["after"] == ["x"]
    assert entry["statuses"] == [200, 500]


def test_a_prompt_without_a_case_is_listed_as_not_covered(tmp_path):
    p = prompt()

    (entry,) = build_manifest([p], tmp_path)

    assert entry["covered"] is False
    assert entry["expectations"] is None
    assert entry["id"] == p.prompt_id


def test_group_category_index_and_extra_fields_are_kept(tmp_path):
    p = prompt(index=2, group="supply_chain", category="supply_chain_prompts",
               extra={"case": "ambiguous"})

    (entry,) = build_manifest([p], tmp_path)

    assert (entry["group"], entry["category"], entry["index"]) == ("supply_chain", "supply_chain_prompts", 2)
    assert entry["extra"] == {"case": "ambiguous"}


def test_the_order_is_the_served_order(tmp_path):
    prompts = [prompt(index=i, text=f"q{i}") for i in range(3)]

    assert [e["text"] for e in build_manifest(prompts, tmp_path)] == ["q0", "q1", "q2"]


def test_the_manifest_is_json_serializable(tmp_path):
    p = prompt()
    write_case(tmp_path, p, {"required_terms": ["a"]})

    assert json.loads(json.dumps(build_manifest([p], tmp_path)))[0]["covered"] is True


def test_the_real_corto_prompts_are_all_covered_with_required_terms():
    prompts = discover_prompts("corto", AGENTS_ROOT)
    case_dir = AGENTS_ROOT / "corto/tests/prompt_cases"

    entries = build_manifest(prompts, case_dir)

    assert len(entries) == 3
    assert all(e["covered"] and e["expectations"]["required_terms"] for e in entries)
