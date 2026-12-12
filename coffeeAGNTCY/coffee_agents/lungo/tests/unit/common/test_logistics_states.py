# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Unit tests for the logistics transition messages."""

import pytest

from common.logistics_states import LogisticsStatus, build_transition_message


def test_specialized_state_uses_its_own_narrative() -> None:
    message = build_transition_message(
        order_id="ORD-1",
        sender="Shipper",
        receiver="Accountant",
        to_state=LogisticsStatus.DELIVERED.value,
    )

    assert message == (
        "DELIVERED | Shipper -> Accountant: Order ORD-1 delivered successfully; "
        "closing shipment cycle."
    )


def test_details_are_appended_to_the_specialized_narrative() -> None:
    message = build_transition_message(
        order_id="ORD-1",
        sender="Shipper",
        receiver="Accountant",
        to_state=LogisticsStatus.DELIVERED.value,
        details="Final handoff completed",
    )

    assert message == (
        "DELIVERED | Shipper -> Accountant: Order ORD-1 delivered successfully; "
        "closing shipment cycle. Final handoff completed."
    )


@pytest.mark.parametrize(
    "to_state",
    [
        # A state of the module's own enum that has no specialized narrative.
        LogisticsStatus.STATUS_UNKNOWN.value,
        # A state the module does not know: still a parsable transition message.
        "RETURNED_TO_SENDER",
        # The same state in another case, as a config value may spell it.
        "delivered",
    ],
)
def test_state_without_a_specialized_narrative_uses_the_generic_one(to_state: str) -> None:
    message = build_transition_message(
        order_id="ORD-1",
        sender="Shipper",
        receiver="Accountant",
        to_state=to_state,
        details="No specialized template for this state",
    )

    assert isinstance(message, str)
    assert message == (
        f"{to_state} | Shipper -> Accountant: Order ORD-1 advanced to {to_state}. "
        "No specialized template for this state."
    )


def test_generic_narrative_without_details() -> None:
    message = build_transition_message(
        order_id="ORD-1",
        sender="Farm",
        receiver="Shipper",
        to_state="RETURNED_TO_SENDER",
    )

    assert message == "RETURNED_TO_SENDER | Farm -> Shipper: Order ORD-1 advanced to RETURNED_TO_SENDER."


def test_transition_message_keeps_the_state_token_first_for_parsers() -> None:
    """``extract_status`` reads the state token from the message the shipper sends."""

    message = build_transition_message(
        order_id="ORD-1",
        sender="Shipper",
        receiver="Accountant",
        to_state=LogisticsStatus.STATUS_UNKNOWN.value,
    )

    assert message.startswith(f"{LogisticsStatus.STATUS_UNKNOWN.value} ")
