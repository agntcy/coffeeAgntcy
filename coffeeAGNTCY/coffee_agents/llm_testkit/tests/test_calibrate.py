"""Calibration and the stability gate of a prompt, from its recorded samples."""

import pytest

from llm_testkit.calibrate import Expectations, calibrate

EXPECT = Expectations(required_terms=["chocolate"], forbidden_terms=["error"])


def test_every_sample_passing_is_stable():
    result = calibrate(["chocolate notes"] * 100, EXPECT)

    assert result.pass_rate == 1.0
    assert result.stable


def test_missing_required_term_fails_the_sample():
    result = calibrate(["chocolate"] * 97 + ["nothing"] * 3, EXPECT)

    assert result.passed == 97
    assert result.pass_rate == pytest.approx(0.97)
    assert result.stable


def test_forbidden_term_fails_the_sample_case_insensitively():
    result = calibrate(["chocolate ERROR"], EXPECT)

    assert result.passed == 0


def test_terms_match_case_insensitively():
    assert calibrate(["CHOCOLATE"], EXPECT).passed == 1


def test_below_95_percent_is_flaky_and_names_the_failures():
    result = calibrate(["chocolate"] * 94 + ["nope"] * 6, EXPECT)

    assert not result.stable
    assert result.failures[0].index == 94
    assert "chocolate" in result.failures[0].reason


def test_the_bar_is_configurable():
    result = calibrate(["chocolate"] * 90 + ["x"] * 10, EXPECT, min_pass_rate=0.9)

    assert result.stable


def test_no_samples_is_an_error():
    with pytest.raises(ValueError, match="samples"):
        calibrate([], EXPECT)


def test_similarity_threshold_is_the_value_95_percent_of_samples_reach():
    scores = {f"s{i}": i / 100 for i in range(100)}
    samples = list(scores)

    result = calibrate(samples, Expectations(), similarity=lambda text: scores[text])

    reached = sum(1 for s in scores.values() if s >= result.similarity_threshold)
    assert reached >= 95
    assert result.similarity_threshold == pytest.approx(0.05, abs=0.011)


def test_samples_below_the_similarity_floor_fail():
    scores = {"close": 0.9, "far": 0.1}

    result = calibrate(
        ["close", "far"],
        Expectations(min_similarity=0.5),
        similarity=lambda text: scores[text],
    )

    assert result.passed == 1
    assert "similarity" in result.failures[0].reason


def test_similarity_is_not_computed_without_a_scorer():
    assert calibrate(["a"], Expectations()).similarity_threshold is None
