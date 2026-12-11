"""Suggested prompts, read from the files that serve them.

Tests never keep a copy of a prompt. They load it from the product's own
file, so a changed or added prompt shows up here without a second edit.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any


# What a served prompt may say about its designed outcome (``expected_outcome``).
# A kind is added here when a prompt needs one, and the frontend shows it as is.
EXPECTED_OUTCOME_KINDS = ("answer_only", "designed_failure", "refusal")


@dataclass(frozen=True)
class SuggestedPrompt:
    project: str
    group: str
    category: str | None
    index: int
    text: str
    description: str | None
    # Other fields of the entry (supply chain prompts carry case and configuration).
    extra: dict[str, Any] = field(default_factory=dict, compare=False, hash=False)
    # The id of a prompt that no supervisor serves: a case owns it, and its file
    # name is the id (see ``case_prompt``).
    fixed_id: str | None = None

    @property
    def expected_outcome(self) -> dict[str, str] | None:
        """The designed outcome the entry states for the user, if it states one."""
        return self.extra.get("expected_outcome")

    @property
    def prompt_id(self) -> str:
        if self.fixed_id:
            return self.fixed_id
        return prompt_id(
            self.project, self.group, self.category, self.index, self.text
        )


def prompt_id(
    project: str, group: str, category: str | None, index: int, text: str
) -> str:
    """Stable identifier: position plus a hash of the text.

    A changed prompt text changes the identifier, so a case written for the
    old text no longer matches and surfaces as a missing case.
    """
    digest = hashlib.sha256(text.encode("utf-8")).hexdigest()[:8]
    parts = [project, group]
    if category:
        parts.append(category)
    parts += [str(index), digest]
    return "-".join(parts)


def _check_expected_outcome(outcome: object, source: Path, text: str) -> None:
    """An ``expected_outcome`` is ``{"kind": <known kind>, "text": <sentence>}``."""
    where = f"{source}: expected_outcome of {text!r}"
    if not isinstance(outcome, dict) or set(outcome) != {"kind", "text"}:
        raise ValueError(f"{where} must be an object with exactly kind and text")
    if outcome["kind"] not in EXPECTED_OUTCOME_KINDS:
        raise ValueError(
            f"{where} has kind {outcome['kind']!r}, expected one of "
            f"{', '.join(EXPECTED_OUTCOME_KINDS)}"
        )
    if not isinstance(outcome["text"], str) or not outcome["text"].strip():
        raise ValueError(f"{where} needs a non empty text")


def _entry(raw: object, source: Path) -> tuple[str, str | None, dict[str, Any]]:
    if isinstance(raw, str):
        return raw, None, {}
    if isinstance(raw, dict) and isinstance(raw.get("prompt"), str):
        description = raw.get("description")
        extra = {k: v for k, v in raw.items() if k not in ("prompt", "description")}
        if "expected_outcome" in extra:
            _check_expected_outcome(extra["expected_outcome"], source, raw["prompt"])
        return (
            raw["prompt"],
            description if isinstance(description, str) else None,
            extra,
        )
    raise ValueError(f"{source}: entry without a 'prompt' text: {raw!r}")


def load_prompt_file(path: Path, project: str, group: str) -> list[SuggestedPrompt]:
    """Load one served prompt file.

    Accepted shapes: a list of entries, or an object of named lists of
    entries. An entry is a string or an object with a ``prompt`` text.
    """
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    if isinstance(data, list):
        lists: list[tuple[str | None, list]] = [(None, data)]
    elif isinstance(data, dict):
        lists = [(name, items) for name, items in data.items()]
    else:
        raise ValueError(f"{path}: expected a list or an object of lists")

    prompts: list[SuggestedPrompt] = []
    for category, items in lists:
        if not isinstance(items, list):
            raise ValueError(f"{path}: '{category}' is not a list")
        for index, raw in enumerate(items):
            text, description, extra = _entry(raw, Path(path))
            prompts.append(
                SuggestedPrompt(
                    project, group, category, index, text, description, extra
                )
            )
    return prompts


def case_prompt(project: str, group: str, case_id: str, text: str) -> SuggestedPrompt:
    """A prompt that a case file owns, under the id of the file."""
    return SuggestedPrompt(
        project, group, "case", 0, text, None, {}, fixed_id=case_id
    )


def discover_prompts(project: str, agents_root: Path) -> list[SuggestedPrompt]:
    """Every suggested prompt a project serves, read from its source files.

    ``agents_root`` is the ``coffee_agents`` directory.
    """
    root = Path(agents_root)
    if project == "corto":
        return load_prompt_file(
            root / "corto/exchange/suggested_prompts.json", "corto", "exchange"
        )
    if project == "lungo":
        prompts: list[SuggestedPrompt] = []
        files = sorted((root / "lungo/agents/supervisors").glob("*/suggested_prompts.json"))
        for file in files:
            prompts += load_prompt_file(file, "lungo", file.parent.name)
        return prompts
    raise ValueError(f"unknown project {project!r}, expected 'corto' or 'lungo'")


def uncovered(
    prompts: list[SuggestedPrompt], covered_ids: set[str]
) -> list[SuggestedPrompt]:
    """Prompts that have no case with expectations yet."""
    return [p for p in prompts if p.prompt_id not in covered_ids]
