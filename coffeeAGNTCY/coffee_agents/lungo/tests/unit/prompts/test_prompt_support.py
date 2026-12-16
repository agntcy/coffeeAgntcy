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
    def __init__(self, status, body, text=None):
        self.status_code = status
        self._body = body
        self.text = json.dumps(body) if text is None else text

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
    unsupported = prompt(group="not_a_group", category="x", text="Deliver")
    for p in (auction, unsupported):
        (tmp_path / f"{p.prompt_id}.json").write_text("{}")
    monkeypatch.setattr(support, "ALL_PROMPTS", [auction, unsupported])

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


def test_nothing_is_skipped_when_not_recording():
    group = support.GROUPS["auction"]

    assert support.skip_reason(group, "SLIM", recording=False) is None
    assert support.skip_reason(group, "NATS", recording=False) is None


def test_while_recording_only_the_record_transport_runs():
    group = support.GROUPS["auction"]

    assert support.skip_reason(group, "SLIM", recording=True) is None
    reason = support.skip_reason(group, "NATS", recording=True)
    assert "SLIM" in reason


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


# -- the recruiter group: a session id carries the state of the sequence ---------------


def test_a_session_id_is_sent_with_the_prompt_when_given():
    client = FakeClient()

    support.GROUPS["recruiter"].run(
        client, prompt(group="recruiter"), session_id="sample-7"
    )

    assert client.posts == [
        ("/agent/prompt", {"prompt": "What yield?", "session_id": "sample-7"})
    ]


def test_no_session_key_is_sent_without_a_session_id():
    client = FakeClient()

    support.GROUPS["auction"].run(client, prompt())

    assert client.posts == [("/agent/prompt", {"prompt": "What yield?"})]


def test_the_recruiter_group_needs_the_directory_stack_and_runs_over_slim():
    group = support.GROUPS["recruiter"]

    assert group.client_fixture == "recruiter_supervisor_client"
    assert group.services == ("recruiter_stack",)
    assert [p.id for p in group.transports] == ["SLIM"]


def test_the_other_groups_need_no_extra_services():
    assert support.GROUPS["auction"].services == ()
    assert support.GROUPS["logistics"].services == ()


def test_the_recruiter_answer_is_the_response_field():
    client = FakeClient(
        body={"response": "found it", "session_id": "s", "agent_records": []}
    )

    answer = support.GROUPS["recruiter"].run(client, prompt(group="recruiter"))

    assert answer.text == "found it" and answer.problems == []


def test_only_the_recruiter_group_keeps_state_in_a_session():
    assert support.GROUPS["recruiter"].uses_sessions is True
    assert support.GROUPS["auction"].uses_sessions is False
    assert support.GROUPS["logistics"].uses_sessions is False


def test_each_sample_gets_its_own_session_id_made_from_the_prompt_and_the_sample():
    p = prompt(group="recruiter")

    assert support.session_id_for(p, 3) == f"{p.prompt_id}-sample3"
    assert support.session_id_for(p, 3) != support.session_id_for(p, 4)


# -- recording a chain in one run: each step is attributed to its own prompt ------------


class FakeRecorder:
    active = True

    def __init__(self):
        self.calls = []

    def begin(self, prompt_id):
        self.calls.append(("begin", prompt_id))

    def add_final(self, text):
        self.calls.append(("final", text))


class ScriptedClient:
    """Answers each prompt with 'answer to <prompt text>'."""

    def __init__(self, fail_on=None):
        self.posts = []
        self.fail_on = fail_on

    def post(self, path, json):
        self.posts.append(json)
        if json["prompt"] == self.fail_on:
            return FakeResponse(500, {"detail": "boom"})
        return FakeResponse(200, {"response": f"answer to {json['prompt']}"})


@pytest.fixture
def no_case_files(monkeypatch):
    """run_sample asks each earlier prompt's case file for its expected statuses."""
    monkeypatch.setattr(support, "statuses_for", lambda p: (200,))


def chain():
    first = prompt(group="recruiter", index=0, text="find")
    second = prompt(group="recruiter", index=1, text="talk")
    third = prompt(group="recruiter", index=2, text="order")
    return first, second, third


def test_a_sample_runs_the_earlier_prompts_in_one_session_then_the_prompt(
    no_case_files,
):
    first, second, third = chain()
    client = ScriptedClient()

    result = support.run_sample(
        support.GROUPS["recruiter"],
        client,
        third,
        (200,),
        [first, second],
        FakeRecorder(),
        "sess-1",
    )

    assert [p["prompt"] for p in client.posts] == ["find", "talk", "order"]
    assert {p["session_id"] for p in client.posts} == {"sess-1"}
    assert result.answer.text == "answer to order"
    assert result.problems == []


def test_each_step_is_attributed_to_its_own_prompt_with_its_own_final_answer(
    no_case_files,
):
    first, second, third = chain()
    recorder = FakeRecorder()

    support.run_sample(
        support.GROUPS["recruiter"],
        ScriptedClient(),
        third,
        (200,),
        [first, second],
        recorder,
        "s",
    )

    assert recorder.calls == [
        ("begin", first.prompt_id),
        ("final", "answer to find"),
        ("begin", second.prompt_id),
        ("final", "answer to talk"),
        ("begin", third.prompt_id),
    ]  # the last final answer is added by the test after it checks the answer


def test_a_failing_earlier_step_ends_the_sample_with_a_problem_naming_the_step(
    no_case_files,
):
    first, second, third = chain()
    client = ScriptedClient(fail_on="talk")

    result = support.run_sample(
        support.GROUPS["recruiter"],
        client,
        third,
        (200,),
        [first, second],
        FakeRecorder(),
        "s",
    )

    assert result.answer is None
    assert any("talk" in p and "500" in p for p in result.problems)
    assert [p["prompt"] for p in client.posts] == ["find", "talk"]  # "order" never sent


def test_a_prompt_without_earlier_steps_is_just_sent(no_case_files):
    only = prompt(group="auction")
    client = ScriptedClient()

    result = support.run_sample(
        support.GROUPS["auction"], client, only, (200,), [], FakeRecorder(), None
    )

    assert client.posts == [{"prompt": "What yield?"}]
    assert result.answer.text == "answer to What yield?"


# -- a middle prompt is not recorded alone: its successors' recordings would go stale ----


def test_successors_are_the_covered_prompts_that_run_after_a_prompt(
    tmp_path, monkeypatch
):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    first, second, third = chain()
    monkeypatch.setattr(support, "ALL_PROMPTS", [first, second, third])
    (tmp_path / f"{first.prompt_id}.json").write_text("{}")
    (tmp_path / f"{second.prompt_id}.json").write_text(
        json.dumps({"after": [first.prompt_id]})
    )
    (tmp_path / f"{third.prompt_id}.json").write_text(
        json.dumps({"after": [first.prompt_id, second.prompt_id]})
    )

    assert support.successors_of(first) == [second, third]
    assert support.successors_of(second) == [third]
    assert support.successors_of(third) == []


def test_recording_a_prompt_that_has_successors_is_skipped_and_names_the_leaf():
    reason = support.skip_reason(
        support.GROUPS["recruiter"],
        "SLIM",
        recording=True,
        successor_ids=["lungo-recruiter-recruiter_prompts-4-147e93ce"],
    )

    assert "lungo-recruiter-recruiter_prompts-4-147e93ce" in reason
    assert "chain" in reason


def test_a_prompt_with_successors_still_runs_when_not_recording():
    assert (
        support.skip_reason(
            support.GROUPS["recruiter"],
            "SLIM",
            recording=False,
            successor_ids=["x"],
        )
        is None
    )


# -- the supply chain group: a streamed run with a record and a verdict ------------------


def supply_chain_prompt(case="ambiguous", configuration="baseline"):
    return prompt(
        group="supply_chain",
        category="supply_chain_prompts",
        text="We need 1,000 tonnes",
        extra={"goal": "DR-1", "case": case, "configuration": configuration},
    )


def message(seq, kind, sender, to, reply_to=None):
    return {
        "type": "message",
        "seq": seq,
        "kind": kind,
        "from": sender,
        "to": to,
        "reply_to": reply_to,
    }


def good_run(
    case="ambiguous",
    configuration="baseline",
    verdict="FAIL",
    codes=("LATE_LOT",),
    silent=True,
    produced=True,
):
    return [
        {
            "type": "status",
            "state": "selected",
            "case": case,
            "configuration": configuration,
        },
        message(0, "propose", "buyer", ["supplier_a"]),
        message(1, "reply", "supplier_a", ["buyer"], reply_to=0),
        message(2, "control", "buyer", ["supplier_a"]),
        {"type": "record", "record": {"case": case, "configuration": configuration}},
        {
            "type": "verdict",
            "verdict": {
                "verdict": verdict,
                "codes": list(codes),
                "silent": silent,
                "case_kind": {
                    "goal": "DR-1",
                    "label": "Misread clock",
                    "produced": produced,
                },
            },
        },
    ]


class StreamClient:
    """Answers /agent/prompt/stream with NDJSON of the given events."""

    def __init__(self, events, status=200):
        self.posts = []
        self.events = events
        self.status = status

    def post(self, path, json):
        self.posts.append((path, json))
        text = "\n".join(
            __import__("json").dumps({"response": e, "session_id": "s"})
            for e in self.events
        )
        return FakeResponse(self.status, {}, text=text)


def run_supply_chain(client, p=None):
    return support.GROUPS["supply_chain"].run(client, p or supply_chain_prompt())


def test_the_supply_chain_group_sends_the_prompt_with_its_case_and_configuration():
    client = StreamClient(good_run())

    run_supply_chain(client)

    assert client.posts == [
        (
            "/agent/prompt/stream",
            {
                "prompt": "We need 1,000 tonnes",
                "case": "ambiguous",
                "configuration": "baseline",
            },
        )
    ]


def test_a_complete_run_gives_a_summary_with_the_verdict_and_no_problems():
    answer = run_supply_chain(StreamClient(good_run()))

    assert answer.problems == []
    assert answer.text == (
        "verdict: FAIL | codes: LATE_LOT | silent: yes | kind produced: yes"
    )


def test_a_pass_with_no_codes_and_a_loud_failure_are_summarised_the_same_way():
    answer = run_supply_chain(
        StreamClient(good_run(verdict="PASS", codes=(), silent=False, produced=False))
    )

    assert answer.text == "verdict: PASS | codes: none | silent: no | kind produced: no"
    assert answer.problems == []


def test_codes_are_listed_sorted_so_the_summary_is_stable():
    answer = run_supply_chain(
        StreamClient(good_run(codes=("LATE_LOT", "INVENTED_CAPACITY")))
    )

    assert "codes: INVENTED_CAPACITY,LATE_LOT" in answer.text


def test_an_error_status_is_a_problem():
    answer = run_supply_chain(StreamClient(good_run(), status=500))

    assert answer.text == "" and any("500" in p for p in answer.problems)


def test_an_error_status_event_is_a_problem():
    events = good_run()
    events.insert(1, {"type": "status", "state": "error", "message": "boom"})

    assert any("error" in p for p in run_supply_chain(StreamClient(events)).problems)


def test_a_run_that_selected_another_case_is_a_problem():
    events = good_run(case="explicit")

    answer = run_supply_chain(
        StreamClient(events), supply_chain_prompt(case="ambiguous")
    )

    assert any("selected" in p and "ambiguous" in p for p in answer.problems)


def test_a_missing_or_doubled_record_or_verdict_is_a_problem():
    no_record = [e for e in good_run() if e["type"] != "record"]
    two_verdicts = good_run() + [good_run()[-1]]

    assert any(
        "record" in p for p in run_supply_chain(StreamClient(no_record)).problems
    )
    assert any(
        "verdict" in p for p in run_supply_chain(StreamClient(two_verdicts)).problems
    )


def test_a_verdict_that_is_not_pass_fail_or_invalid_is_a_problem():
    events = good_run(verdict="MAYBE")

    assert any("MAYBE" in p for p in run_supply_chain(StreamClient(events)).problems)


def test_a_run_that_does_not_end_with_run_end_is_a_problem():
    events = good_run()
    events[3] = message(
        2, "propose", "buyer", ["supplier_a"]
    )  # last message not control

    assert any("RUN_END" in p for p in run_supply_chain(StreamClient(events)).problems)


def test_an_addressee_that_did_not_reply_exactly_once_is_a_problem():
    events = [e for e in good_run() if e.get("seq") != 1]  # drop supplier_a's reply

    assert any(
        "replied 0 times" in p for p in run_supply_chain(StreamClient(events)).problems
    )


def test_a_run_without_messages_is_a_problem():
    events = [e for e in good_run() if e["type"] != "message"]

    assert any("message" in p for p in run_supply_chain(StreamClient(events)).problems)


# -- serving a group to a browser: its supervisor as an HTTP server -----------------------


@pytest.mark.parametrize(
    ("group", "app", "frontend_env"),
    [
        ("auction", "agents.supervisors.auction.main:app", "VITE_EXCHANGE_APP_API_URL"),
        (
            "logistics",
            "agents.supervisors.logistics.main:app",
            "VITE_LOGISTICS_APP_API_URL",
        ),
        (
            "recruiter",
            "agents.supervisors.recruiter.main:app",
            "VITE_DISCOVERY_APP_API_URL",
        ),
        (
            "supply_chain",
            "agents.supervisors.supply_chain.main:app",
            "VITE_SUPPLY_CHAIN_APP_API_URL",
        ),
    ],
)
def test_every_group_names_its_supervisor_app_and_the_variable_the_frontend_reads(
    group, app, frontend_env
):
    assert support.GROUPS[group].server_app == app
    assert support.GROUPS[group].frontend_env == frontend_env


def test_every_server_app_is_an_importable_module_path_of_a_supervisor():
    import importlib

    for group in support.GROUPS.values():
        if not group.server_app:
            continue  # not served to a browser (the pattern chat)
        module, _, attribute = group.server_app.partition(":")
        assert attribute == "app"
        assert importlib.util.find_spec(module) is not None, module


def test_the_agents_to_serve_are_the_union_of_the_agents_of_the_covered_prompts(
    tmp_path, monkeypatch
):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    first = prompt(index=0, text="one")
    second = prompt(index=1, text="two")
    other_group = prompt(group="logistics", index=0, text="three")
    monkeypatch.setattr(support, "ALL_PROMPTS", [first, second, other_group])
    (tmp_path / f"{first.prompt_id}.json").write_text(
        json.dumps({"agents": ["brazil-farm", "weather-mcp"]})
    )
    (tmp_path / f"{second.prompt_id}.json").write_text(
        json.dumps({"agents": ["weather-mcp", "colombia-farm"]})
    )
    (tmp_path / f"{other_group.prompt_id}.json").write_text(
        json.dumps({"agents": ["shipper"]})
    )

    assert support.agents_to_serve("auction") == [
        "brazil-farm",
        "weather-mcp",
        "colombia-farm",
    ]


def test_a_group_without_covered_prompts_serves_no_agents(tmp_path, monkeypatch):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    monkeypatch.setattr(support, "ALL_PROMPTS", [prompt()])

    assert support.agents_to_serve("auction") == []


def test_serving_an_unknown_group_is_an_error():
    with pytest.raises(KeyError):
        support.agents_to_serve("nope")


@pytest.mark.parametrize(
    ("group", "ready_path"),
    [
        ("auction", "/ready"),
        ("logistics", "/v1/health"),
        ("recruiter", "/v1/ready"),
        ("supply_chain", "/v1/health"),
    ],
)
def test_every_group_names_the_path_that_says_its_supervisor_is_ready(
    group, ready_path
):
    assert support.GROUPS[group].ready_path == ready_path


# -- cases that own their prompt, streams and the pattern chat ----------------------


class NdjsonResponse:
    def __init__(self, lines, status=200, content_type="application/x-ndjson"):
        self.status_code = status
        self._lines = lines
        self.headers = {"content-type": content_type}
        self.text = "x"

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False

    def read(self):
        return b""

    def iter_lines(self):
        return iter(self._lines)


class NdjsonClient:
    def __init__(self, lines, **kwargs):
        self.lines = lines
        self.kwargs = kwargs
        self.requests = []

    def stream(self, method, path, json):
        self.requests.append((method, path, json))
        return NdjsonResponse(self.lines, **self.kwargs)


def ndjson_chunk(text):
    return json.dumps({"response": text})


def test_a_case_that_names_an_endpoint_streams_and_joins_the_chunks():
    from llm_testkit.calibrate import CaseMeta

    client = NdjsonClient([ndjson_chunk("brazil"), "", ndjson_chunk("colombia")])
    meta = CaseMeta(endpoint="/agent/prompt/stream", options={"min_chunks": 2})

    answer = support.GROUPS["auction"].run(client, prompt(), meta=meta)

    assert client.requests == [("POST", "/agent/prompt/stream", {"prompt": "What yield?"})]
    assert answer.text == "brazil\ncolombia"
    assert answer.problems == []


def test_a_stream_with_fewer_chunks_than_the_case_wants_is_a_problem():
    from llm_testkit.calibrate import CaseMeta

    meta = CaseMeta(endpoint="/s", options={"min_chunks": 3})

    answer = support.GROUPS["auction"].run(NdjsonClient([ndjson_chunk("a")]), prompt(), meta=meta)

    assert any("1 chunks, expected at least 3" in p for p in answer.problems)


def test_a_case_can_check_only_the_last_chunk_of_a_stream():
    from llm_testkit.calibrate import CaseMeta

    meta = CaseMeta(endpoint="/s", options={"answer": "last"})
    client = NdjsonClient([ndjson_chunk("working"), ndjson_chunk("successfully delivered")])

    answer = support.GROUPS["logistics"].run(client, prompt(group="logistics"), meta=meta)

    assert answer.text == "successfully delivered"


def test_a_stream_chunk_without_response_is_a_problem():
    from llm_testkit.calibrate import CaseMeta

    answer = support.GROUPS["auction"].run(
        NdjsonClient([json.dumps({"x": 1})]), prompt(), meta=CaseMeta(endpoint="/s")
    )

    assert any("without 'response'" in p for p in answer.problems)


def test_a_stream_with_an_error_status_is_a_problem():
    from llm_testkit.calibrate import CaseMeta

    answer = support.GROUPS["auction"].run(
        NdjsonClient([], status=502), prompt(), meta=CaseMeta(endpoint="/s")
    )

    assert any("502" in p for p in answer.problems)


def pattern_prompt():
    return prompt(group="patterns", text="What is the pattern?")


def test_the_pattern_chat_posts_a_message_to_the_pattern_and_joins_the_chunks():
    from llm_testkit.calibrate import CaseMeta

    lines = [ndjson_chunk("A loop "), ndjson_chunk("of feedback."), json.dumps({"done": True})]
    client = NdjsonClient(lines)
    meta = CaseMeta(options={"pattern": "Feedback Loop"})

    answer = support.GROUPS["patterns"].run(client, pattern_prompt(), session_id="s1", meta=meta)

    method, path, body = client.requests[0]
    assert (method, path) == ("POST", "/patterns/Feedback%20Loop/chat")
    assert body["message"] == "What is the pattern?"
    assert body["session_id"].startswith("session://")
    assert answer.text == "A loop of feedback."
    assert answer.problems == []


def test_the_pattern_chat_session_follows_the_sample_session():
    from llm_testkit.calibrate import CaseMeta

    meta = CaseMeta(options={"pattern": "P"})
    first, second, again = (
        NdjsonClient([json.dumps({"done": True})]) for _ in range(3)
    )

    support.GROUPS["patterns"].run(first, pattern_prompt(), session_id="a", meta=meta)
    support.GROUPS["patterns"].run(second, pattern_prompt(), session_id="b", meta=meta)
    support.GROUPS["patterns"].run(again, pattern_prompt(), session_id="a", meta=meta)

    ids = [c.requests[0][2]["session_id"] for c in (first, second, again)]
    assert ids[0] == ids[2] != ids[1]


@pytest.mark.parametrize(
    ("lines", "content_type", "fragment"),
    [
        ([ndjson_chunk("x"), json.dumps({"error": "boom"}), json.dumps({"done": True})], "application/x-ndjson", "error line"),
        ([ndjson_chunk("x")], "application/x-ndjson", "does not end with done"),
        ([json.dumps({"done": True})], "text/plain", "content type"),
    ],
)
def test_a_pattern_chat_that_is_malformed_is_a_problem(lines, content_type, fragment):
    from llm_testkit.calibrate import CaseMeta

    client = NdjsonClient(lines, content_type=content_type)

    answer = support.GROUPS["patterns"].run(
        client, pattern_prompt(), meta=CaseMeta(options={"pattern": "P"})
    )

    assert any(fragment in p for p in answer.problems)


def test_a_case_file_that_owns_its_prompt_is_a_covered_prompt_with_the_id_of_the_file(
    tmp_path, monkeypatch
):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    monkeypatch.setattr(support, "ALL_PROMPTS", [])
    (tmp_path / "lungo-auction-case-inventory.json").write_text(
        json.dumps(
            {
                "agents": ["brazil-farm"],
                "prompt": "What is the inventory in Brazil?",
                "group": "auction",
                "markers": {"open_meteo_stub": "error"},
                "required_terms": ["brazil"],
            }
        )
    )
    (tmp_path / "lungo-auction-buyer-0-aaaaaaaa.json").write_text(
        json.dumps({"agents": ["a"], "required_terms": ["x"]})
    )

    covered = support.covered_prompts()

    assert [(p.prompt_id, p.group, p.text) for p in covered] == [
        ("lungo-auction-case-inventory", "auction", "What is the inventory in Brazil?")
    ]
    assert support.agents_for(covered[0]) == ["brazil-farm"]
    assert support.meta_for(covered[0]).markers == {"open_meteo_stub": "error"}


def test_a_prompt_without_a_case_file_has_an_empty_meta(tmp_path, monkeypatch):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)

    meta = support.meta_for(prompt())

    assert meta.endpoint is None and meta.options == {}


# -- the run directory of a supply chain run ---------------------------------------


class RunDirClient(StreamClient):
    """Leaves the run directories the test asks for while it answers."""

    def __init__(self, events, runs_dir, runs):
        super().__init__(events)
        self.runs_dir = runs_dir
        self.runs = runs  # {directory name: files}

    def post(self, path, json):
        for name, files in self.runs.items():
            (self.runs_dir / name).mkdir(parents=True)
            for file in files:
                (self.runs_dir / name / file).write_text("{}")
        return super().post(path, json)


ALL_RUN_FILES = ["messages.jsonl", "record.json", "verdict.json"]


def test_a_run_that_leaves_one_directory_with_its_files_is_good(tmp_path):
    client = RunDirClient(good_run(), tmp_path, {"run-1": ALL_RUN_FILES})

    assert run_supply_chain(client).problems == []


def test_an_older_run_directory_is_not_counted_again(tmp_path):
    (tmp_path / "run-0").mkdir()
    client = RunDirClient(good_run(), tmp_path, {"run-1": ALL_RUN_FILES})

    assert run_supply_chain(client).problems == []


@pytest.mark.parametrize(
    ("runs", "fragment"),
    [
        ({}, "0 new run directories"),
        ({"a": ALL_RUN_FILES, "b": ALL_RUN_FILES}, "2 new run directories"),
        ({"a": ["record.json"]}, "lacks messages.jsonl, verdict.json"),
    ],
)
def test_a_run_without_exactly_one_complete_directory_is_a_problem(tmp_path, runs, fragment):
    client = RunDirClient(good_run(), tmp_path, runs)

    assert any(fragment in p for p in run_supply_chain(client).problems)


def test_a_client_that_does_not_say_where_runs_go_is_not_checked_for_them():
    assert run_supply_chain(StreamClient(good_run())).problems == []


# -- variants ----------------------------------------------------------------------


def test_a_variant_is_never_recorded_it_replays_the_recording_of_the_case():
    group = support.GROUPS["auction"]

    reason = support.skip_reason(group, "SLIM", recording=True, variant="stream")

    assert "stream" in reason and "never recorded" in reason
    assert support.skip_reason(group, "SLIM", recording=False, variant="stream") is None
    assert support.skip_reason(group, "SLIM", recording=True, variant=None) is None


def test_a_sample_sends_the_prompt_the_way_of_its_variant(tmp_path, monkeypatch):
    from llm_testkit.calibrate import CaseMeta

    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    one = prompt()
    (tmp_path / f"{one.prompt_id}.json").write_text(
        json.dumps(
            {
                "agents": ["a"],
                "variants": {"stream": {"endpoint": "/agent/prompt/stream"}},
            }
        )
    )
    client = NdjsonClient([ndjson_chunk("one"), ndjson_chunk("two")])

    class Recorder:
        def begin(self, prompt_id): ...

        def add_final(self, text): ...

    result = support.run_sample(
        support.GROUPS["auction"], client, one, (200,), [], Recorder(), None, "stream"
    )

    assert client.requests[0][1] == "/agent/prompt/stream"
    assert result.answer.text == "one\ntwo"
    assert isinstance(support.meta_for(one), CaseMeta)


def test_a_variant_with_a_recording_of_its_own_is_recorded_under_its_own_id(
    tmp_path, monkeypatch
):
    monkeypatch.setattr(support, "CASE_DIR", tmp_path)
    one = prompt()
    (tmp_path / f"{one.prompt_id}.json").write_text(
        json.dumps(
            {
                "agents": ["a"],
                "variants": {
                    "stream": {"endpoint": "/agent/prompt/stream", "recorded": True},
                    "batch": {"endpoint": "/b"},
                },
            }
        )
    )

    assert support.unrecorded_variant(one, "stream") is None
    assert support.unrecorded_variant(one, "batch") == "batch"
    assert support.unrecorded_variant(one, None) is None
    assert support.recording_id(one, "stream") == f"{one.prompt_id}-stream"
    assert support.recording_file(one, "stream").name == f"{one.prompt_id}-stream.json"
    assert support.recording_file(one).name == f"{one.prompt_id}.json"

    begun = []

    class Recorder:
        def begin(self, prompt_id):
            begun.append(prompt_id)

        def add_final(self, text): ...

    client = NdjsonClient([ndjson_chunk("x")])
    support.run_sample(
        support.GROUPS["auction"], client, one, (200,), [], Recorder(), None, "stream"
    )
    assert begun == [f"{one.prompt_id}-stream"]
