# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0
"""Every suggested prompt the exchange serves has a case and a recording.

A prompt added to ``exchange/suggested_prompts.json`` fails here until it has
its expectations (``tests/prompt_cases/<prompt id>.json``) and its recorded
samples (``tests/recordings/<prompt id>.json``). A case or recording whose
prompt is no longer served is flagged too, so a changed prompt text does not
leave a stale file behind. No model is called.
"""

from pathlib import Path

import pytest
from llm_testkit.calibrate import load_expectations
from llm_testkit.prompts import discover_prompts
from llm_testkit.recording import Recording

# corto/tests/unit/<this file> -> coffee_agents
AGENTS_ROOT = Path(__file__).resolve().parents[3]
TESTS_DIR = Path(__file__).resolve().parents[1]
CASE_DIR = TESTS_DIR / "prompt_cases"
RECORDING_DIR = TESTS_DIR / "recordings"

PROMPTS = discover_prompts("corto", AGENTS_ROOT)
IDS = [p.prompt_id for p in PROMPTS]


def test_the_served_prompts_are_found():
    assert len(PROMPTS) >= 1


@pytest.mark.parametrize("prompt", PROMPTS, ids=IDS)
def test_prompt_has_a_case(prompt):
    path = CASE_DIR / f"{prompt.prompt_id}.json"

    assert path.exists(), (
        f"no case for {prompt.prompt_id} ({prompt.text!r}): add {path.relative_to(TESTS_DIR.parent)}"
    )
    expectations, _ = load_expectations(path)
    assert expectations.required_terms or expectations.required_patterns, (
        "a case needs at least one required term or pattern"
    )


@pytest.mark.parametrize("prompt", PROMPTS, ids=IDS)
def test_prompt_has_a_recording_of_100_samples(prompt):
    path = RECORDING_DIR / f"{prompt.prompt_id}.json"

    assert path.exists(), (
        f"no recording for {prompt.prompt_id}: run task llm:record -- corto {prompt.prompt_id}"
    )
    recording = Recording.load(path)
    assert recording.prompt_id == prompt.prompt_id
    assert len(recording.finals) == 100


def test_no_case_or_recording_is_left_without_a_served_prompt():
    served = set(IDS)
    stale = sorted(
        f"{directory.name}/{path.name}"
        for directory in (CASE_DIR, RECORDING_DIR)
        for path in directory.glob("*.json")
        if path.stem not in served
    )

    assert not stale, f"files for prompts that are not served any more: {stale}"
