# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0
"""The harness of the suggested prompt tests: groups, sequences, case lookup."""

import json

import pytest
from llm_testkit.prompts import SuggestedPrompt

from tests.integration import _prompt_support as support


class FakeClient:
    def __init__(self, status=200, body=None):
        self.posts = []
        self.status = status
        self.body = {"response": "the answer"} if body is None else body

    def post(self, path, json):
        self.posts.append((path, json))
        return FakeResponse(self.status, self.body)


class FakeResponse:
    def __init__(self, status, body):
        self.status_code = status
        self._body = body
        self.text = json.dumps(body)

    def json(self):
        return self._body


def prompt(group="auction", category="buyer", index=0, text="What yield?", extra=None):
    return SuggestedPrompt("lungo", group, category, index, text, None, extra or {})


# -- groups --------------------------------------------------------------------


@pytest.mark.parametrize("group", ["auction", "logistics"])
def test_prompt_endpoint_groups_post_the_prompt_text_and_return_the_response(group):
    client = FakeClient()

    answer = support.GROUPS[group].run(client, prompt(group=group))

    assert client.posts == [("/agent/prompt", {"prompt": "What yield?"})]
    assert answer.text == "the answer"
    assert answer.problems == []


def test_a_non_200_status_is_a_problem_not_an_exception():
    answer = support.GROUPS["auction"].run(FakeClient(status=500), prompt())

    assert answer.text == ""
    assert any("500" in p for p in answer.problems)


def test_a_body_without_response_is_a_problem():
    answer = support.GROUPS["auction"].run(FakeClient(body={"detail": "x"}), prompt())

    assert any("response" in p for p in answer.problems)


def test_every_group_names_the_fixture_that_gives_its_client():
    assert support.GROUPS["auction"].client_fixture == "auction_supervisor_client"
    assert support.GROUPS["logistics"].client_fixture == "logistics_supervisor_client"


def test_auction_runs_over_both_transports_and_logistics_over_slim_only():
    assert [p.id for p in support.GROUPS["auction"].transports] == ["SLIM", "NATS"]
    assert [p.id for p in support.GROUPS["logistics"].transports] == ["SLIM"]


def test_recording_uses_the_first_transport_of_the_group():
    assert support.GROUPS["auction"].record_transport == "SLIM"


# -- prompts, cases and sequences ------------------------------------------------


def test_all_eighteen_served_prompts_are_discovered_with_unique_ids():
    assert len(support.ALL_PROMPTS) == 18
    assert len(support.BY_ID) == 18


def test_a_prompt_is_covered_only_with_a_case_file_and_a_registered_group(
    tmp_path, monkeypatch
):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    auction = prompt()
    recruiter = prompt(
        group="recruiter", category="recruiter_prompts", text="Find Brazil"
    )
    for p in (auction, recruiter):
        (tmp_path / f"{p.prompt_id}.json").write_text("{}")
    monkeypatch.setattr(support, "ALL_PROMPTS", [auction, recruiter])

    assert support.covered_prompts() == [auction]


def test_prompts_without_a_case_file_are_not_covered(tmp_path, monkeypatch):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    monkeypatch.setattr(support, "ALL_PROMPTS", [prompt()])

    assert support.covered_prompts() == []


def test_the_sequence_of_a_case_resolves_earlier_prompts_in_order(
    tmp_path, monkeypatch
):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    first = prompt(index=0, text="one")
    second = prompt(index=1, text="two")
    third = prompt(index=2, text="three")
    monkeypatch.setattr(
        support, "BY_ID", {p.prompt_id: p for p in (first, second, third)}
    )
    (tmp_path / f"{first.prompt_id}.json").write_text("{}")
    (tmp_path / f"{third.prompt_id}.json").write_text(
        json.dumps({"after": [first.prompt_id, second.prompt_id]})
    )

    assert support.sequence_before(third) == [first, second]
    assert support.sequence_before(first) == []


def test_an_unknown_prompt_in_a_sequence_is_an_error(tmp_path, monkeypatch):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    monkeypatch.setattr(support, "BY_ID", {})
    p = prompt()
    (tmp_path / f"{p.prompt_id}.json").write_text(
        json.dumps({"after": ["lungo-nope-0-00000000"]})
    )

    with pytest.raises(ValueError, match="lungo-nope-0-00000000"):
        support.sequence_before(p)


def test_the_agents_of_a_case_come_from_its_case_file(tmp_path, monkeypatch):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    p = prompt()
    (tmp_path / f"{p.prompt_id}.json").write_text(
        json.dumps({"agents": ["brazil-farm"]})
    )

    assert support.agents_for(p) == ["brazil-farm"]


# -- pending list ------------------------------------------------------------------


def test_pending_ids_ignore_comments_and_blank_lines(tmp_path, monkeypatch):
    pending = tmp_path / "PENDING.txt"
    pending.write_text("# why\n\nlungo-a-0-11111111\n  lungo-b-0-22222222  \n")
    monkeypatch.setattr(support, "PENDING_FILE", pending)

    assert support.pending_ids() == ["lungo-a-0-11111111", "lungo-b-0-22222222"]


def test_a_missing_pending_file_means_nothing_is_pending(tmp_path, monkeypatch):
    monkeypatch.setattr(support, "PENDING_FILE", tmp_path / "PENDING.txt")

    assert support.pending_ids() == []


def test_a_prompt_without_a_case_file_has_no_sequence_to_resolve(tmp_path, monkeypatch):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)

    with pytest.raises(FileNotFoundError):
        support.sequence_before(prompt())


def test_pending_ids_ignore_a_trailing_comment(tmp_path, monkeypatch):
    pending = tmp_path / "PENDING.txt"
    pending.write_text("lungo-a-0-11111111  # auction: What yield?\n")
    monkeypatch.setattr(support, "PENDING_FILE", pending)

    assert support.pending_ids() == ["lungo-a-0-11111111"]


# -- when a run skips a prompt test: decided before any agent is started --------


def test_nothing_is_skipped_in_a_real_run():
    group = support.GROUPS["auction"]

    assert (
        support.skip_reason(group, "SLIM", recording=False, backend_mode="real") is None
    )
    assert (
        support.skip_reason(group, "NATS", recording=False, backend_mode="real") is None
    )


def test_while_recording_only_the_record_transport_runs():
    group = support.GROUPS["auction"]

    assert (
        support.skip_reason(group, "SLIM", recording=True, backend_mode="real") is None
    )
    reason = support.skip_reason(group, "NATS", recording=True, backend_mode="real")
    assert "SLIM" in reason


def test_the_fake_backend_skips_until_replay_exists():
    reason = support.skip_reason(
        support.GROUPS["auction"], "SLIM", recording=False, backend_mode="fake"
    )

    assert "fake proxy" in reason


# -- expected statuses: a refused order answers with an error status ---------------


def test_an_expected_error_status_gives_its_detail_as_the_answer():
    client = FakeClient(
        status=500, body={"detail": "Identity verification failed for Brazil"}
    )

    answer = support.GROUPS["auction"].run(client, prompt(), statuses=(200, 500))

    assert answer.text == "Identity verification failed for Brazil"
    assert answer.problems == []


def test_an_expected_status_without_a_detail_gives_the_body_text():
    client = FakeClient(status=500, body={"message": "refused"})

    answer = support.GROUPS["auction"].run(client, prompt(), statuses=(200, 500))

    assert "refused" in answer.text
    assert answer.problems == []


def test_a_status_that_is_not_expected_is_still_a_problem():
    answer = support.GROUPS["auction"].run(
        FakeClient(status=502), prompt(), statuses=(200, 500)
    )

    assert any("502" in p for p in answer.problems)


def test_the_expected_statuses_of_a_case_come_from_its_case_file(tmp_path, monkeypatch):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    p = prompt()
    (tmp_path / f"{p.prompt_id}.json").write_text(json.dumps({"statuses": [200, 500]}))

    assert support.statuses_for(p) == (200, 500)
