# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""The conversation of the Vietnam farm agent.

By default every request joins one conversation (a fixed session id, on
purpose). Prompt tests need a request to look the same whoever asked before,
so ``VIETNAM_FARM_SESSION_PER_REQUEST`` gives each request its own session.
"""

from __future__ import annotations

import pytest

from agents.farms.vietnam.agent import SESSION_PER_REQUEST_VARIABLE, session_id_for_request


def test_requests_share_one_session_by_default(monkeypatch):
    monkeypatch.delenv(SESSION_PER_REQUEST_VARIABLE, raising=False)

    assert session_id_for_request() == session_id_for_request() == "main_session"


@pytest.mark.parametrize("value", ["1", "true", "TRUE", "yes"])
def test_each_request_gets_its_own_session_when_asked(monkeypatch, value):
    monkeypatch.setenv(SESSION_PER_REQUEST_VARIABLE, value)

    first, second = session_id_for_request(), session_id_for_request()

    assert first != second
    assert first != "main_session"


@pytest.mark.parametrize("value", ["", "0", "false", "no"])
def test_other_values_keep_the_shared_session(monkeypatch, value):
    monkeypatch.setenv(SESSION_PER_REQUEST_VARIABLE, value)

    assert session_id_for_request() == "main_session"
