"""Request normalization: the key must ignore volatile parts and nothing else."""

from llm_testkit.normalize import normalize_request, request_key

BASE = {
    "model": "azure/gpt-4o",
    "messages": [
        {"role": "system", "content": "You are helpful."},
        {"role": "user", "content": "What is the flavor of coffee from Brazil?"},
    ],
}


def test_same_request_gives_same_key():
    assert request_key(BASE) == request_key(dict(BASE))


def test_key_ignores_stream_flags_and_user_metadata():
    other = {**BASE, "stream": True, "stream_options": {"include_usage": True},
             "user": "someone", "metadata": {"run": 1}}

    assert request_key(other) == request_key(BASE)


def test_key_changes_with_model_message_tools_and_format():
    keys = {
        request_key(BASE),
        request_key({**BASE, "model": "other"}),
        request_key({**BASE, "messages": BASE["messages"][:1]}),
        request_key({**BASE, "tools": [{"type": "function", "function": {"name": "a"}}]}),
        request_key({**BASE, "response_format": {"type": "json_object"}}),
    }

    assert len(keys) == 5


def test_uuids_and_timestamps_in_text_are_scrubbed():
    a = {**BASE, "messages": [{"role": "user",
         "content": "run 123e4567-e89b-12d3-a456-426614174000 at 2026-12-02T10:24:07.088Z"}]}
    b = {**BASE, "messages": [{"role": "user",
         "content": "run 00000000-0000-0000-0000-000000000001 at 2027-01-01T00:00:00+01:00"}]}

    assert request_key(a) == request_key(b)


def test_tool_call_ids_are_replaced_by_their_position():
    def conv(first, second):
        return {**BASE, "messages": [
            {"role": "user", "content": "go"},
            {"role": "assistant", "content": None, "tool_calls": [
                {"id": first, "type": "function", "function": {"name": "a", "arguments": "{}"}},
                {"id": second, "type": "function", "function": {"name": "b", "arguments": "{}"}},
            ]},
            {"role": "tool", "tool_call_id": first, "content": "r1"},
            {"role": "tool", "tool_call_id": second, "content": "r2"},
        ]}

    assert request_key(conv("call_a", "call_b")) == request_key(conv("call_x", "call_y"))


def test_swapped_tool_results_change_the_key():
    def conv(order):
        calls = [{"id": i, "type": "function", "function": {"name": i, "arguments": "{}"}}
                 for i in ("c1", "c2")]
        return {**BASE, "messages": [
            {"role": "assistant", "content": None, "tool_calls": calls},
            *[{"role": "tool", "tool_call_id": i, "content": i} for i in order],
        ]}

    assert request_key(conv(["c1", "c2"])) != request_key(conv(["c2", "c1"]))


def test_content_parts_are_scrubbed_too():
    msg = {"role": "user", "content": [{"type": "text",
           "text": "id 123e4567-e89b-12d3-a456-426614174000"}]}

    assert "123e4567" not in str(normalize_request({**BASE, "messages": [msg]}))


def test_normalized_form_keeps_only_identity_fields():
    out = normalize_request({**BASE, "stream": True, "temperature": 0.2})

    assert set(out) == {"model", "messages"}
