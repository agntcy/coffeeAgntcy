# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""The session a recruiter prompt runs in when the caller names none.

The default is one shared ``default_session`` (a page that sends no session id
joins the same conversation as every earlier page). A UI run keeps the
supervisor alive for many page loads, so it asks for a new session per page
with ``RECRUITER_SESSION_WHEN_MISSING=new``.
"""

import pytest

from agents.supervisors.recruiter.main import (
    SESSION_WHEN_MISSING_VARIABLE,
    session_id_for,
)


def test_a_session_the_caller_names_is_kept(monkeypatch):
    monkeypatch.setenv(SESSION_WHEN_MISSING_VARIABLE, "new")

    assert session_id_for("mine") == "mine"


def test_without_a_session_every_caller_shares_one_by_default(monkeypatch):
    monkeypatch.delenv(SESSION_WHEN_MISSING_VARIABLE, raising=False)

    assert session_id_for(None) == session_id_for("") == "default_session"


def test_without_a_session_each_caller_gets_a_new_one_when_asked(monkeypatch):
    monkeypatch.setenv(SESSION_WHEN_MISSING_VARIABLE, "new")

    first, second = session_id_for(None), session_id_for(None)

    assert first != second
    assert "default_session" not in (first, second)


@pytest.mark.parametrize("value", ["", "shared", "old"])
def test_any_other_value_keeps_the_shared_session(monkeypatch, value):
    monkeypatch.setenv(SESSION_WHEN_MISSING_VARIABLE, value)

    assert session_id_for(None) == "default_session"
