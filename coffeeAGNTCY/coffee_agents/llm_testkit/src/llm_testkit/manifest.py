"""The manifest of the served prompts, for tests that run in another language.

A UI test (Node Playwright) must know which prompts a page serves and what an
answer has to satisfy, but the prompts, their identifiers and the case files
are read here. The serve mode writes this manifest next to the URLs of the
running backends, so the UI test never re-implements the identifier or the
case format.
"""

from __future__ import annotations

from pathlib import Path
from typing import Any

from llm_testkit.calibrate import load_case_meta, load_expectations
from llm_testkit.prompts import SuggestedPrompt


def build_manifest(prompts: list[SuggestedPrompt], case_dir: Path) -> list[dict[str, Any]]:
    """One JSON-serializable entry per served prompt, in served order."""
    entries = []
    for prompt in prompts:
        entry: dict[str, Any] = {
            "id": prompt.prompt_id,
            "text": prompt.text,
            "description": prompt.description,
            "group": prompt.group,
            "category": prompt.category,
            "index": prompt.index,
            "extra": prompt.extra,
            "covered": False,
            "expectations": None,
            "agents": [],
            "after": [],
            "statuses": [200],
        }
        case_file = Path(case_dir) / f"{prompt.prompt_id}.json"
        if case_file.exists():
            expectations, references = load_expectations(case_file)
            meta = load_case_meta(case_file)
            entry["covered"] = True
            entry["expectations"] = {
                "required_terms": expectations.required_terms,
                "required_patterns": expectations.required_patterns,
                "forbidden_terms": expectations.forbidden_terms,
                "min_similarity": expectations.min_similarity,
                "similarity_references": references,
            }
            entry["agents"] = meta.agents
            entry["after"] = meta.after
            entry["statuses"] = meta.statuses
        entries.append(entry)
    return entries
