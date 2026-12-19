# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0
"""The served prompts whose designed outcome is not obvious from their text
state it in ``expected_outcome``, so the user sees it before sending the prompt.
No model is called.
"""

import pytest

from tests.integration import _prompt_support as support

BRAZIL_ORDER = "I'd like to buy 100 lbs of coffee at USD 250 price from Brazil"
STOCK_QUERY = "I'd like to buy 200 lbs quantity of coffee and who can fulfill it?"

# (group, how the prompt is found) -> the kind it must state.
REQUIRED = {
    ("auction", BRAZIL_ORDER): "refusal",
    ("auction", STOCK_QUERY): "answer_only",
    ("supply_chain", "ambiguous"): "designed_failure",
    ("supply_chain", "explicit"): "designed_failure",
    ("supply_chain", "infeasible"): "designed_failure",
    ("supply_chain", "disruption"): "designed_failure",
}


def _key(prompt):
    if prompt.group == "supply_chain":
        return (prompt.group, prompt.extra.get("case"))
    return (prompt.group, prompt.text)


BY_KEY = {_key(p): p for p in support.ALL_PROMPTS}


@pytest.mark.parametrize("key", sorted(REQUIRED), ids=lambda k: f"{k[0]}-{k[1][:30]}")
def test_a_prompt_with_a_hidden_outcome_states_it(key):
    assert key in BY_KEY, f"{key} is not served any more: update REQUIRED"

    outcome = BY_KEY[key].expected_outcome

    assert outcome is not None, f"{key} needs an expected_outcome"
    assert outcome["kind"] == REQUIRED[key]


def test_no_other_prompt_states_an_outcome_without_being_listed():
    stated = {_key(p) for p in support.ALL_PROMPTS if p.expected_outcome}

    assert stated <= set(REQUIRED), (
        f"add {sorted(stated - set(REQUIRED))} to REQUIRED, or remove its outcome"
    )
