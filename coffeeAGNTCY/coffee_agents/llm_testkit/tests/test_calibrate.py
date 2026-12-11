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


# -- expectation files and the per-answer check, shared with the prompt tests --

import json  # noqa: E402

from llm_testkit.calibrate import check_answer, load_expectations  # noqa: E402


def test_load_expectations_reads_terms_similarity_and_references(tmp_path):
    path = tmp_path / "case.json"
    path.write_text(json.dumps({
        "required_terms": ["a"], "forbidden_terms": ["b"],
        "min_similarity": 0.7, "similarity_references": ["r1", "r2"],
    }))

    expectations, references = load_expectations(path)

    assert expectations == Expectations(["a"], ["b"], 0.7)
    assert references == ["r1", "r2"]


def test_load_expectations_defaults_to_nothing_required(tmp_path):
    path = tmp_path / "case.json"
    path.write_text("{}")

    expectations, references = load_expectations(path)

    assert expectations == Expectations()
    assert references == []


def test_load_expectations_rejects_unknown_keys(tmp_path):
    path = tmp_path / "case.json"
    path.write_text(json.dumps({"required_term": ["typo"]}))

    with pytest.raises(ValueError, match="required_term"):
        load_expectations(path)


def test_check_answer_returns_none_when_satisfied():
    assert check_answer("chocolate", EXPECT) is None


def test_check_answer_names_the_first_problem():
    assert "chocolate" in check_answer("nothing", EXPECT)
    assert "error" in check_answer("chocolate error", EXPECT)


def test_check_answer_applies_the_similarity_floor():
    low = check_answer("x", Expectations(min_similarity=0.5), score=0.2)

    assert "similarity" in low
    assert check_answer("x", Expectations(min_similarity=0.5), score=0.8) is None


def test_the_lowest_observed_similarity_is_reported():
    scores = {"a": 0.9, "b": 0.77, "c": 0.8}

    result = calibrate(list(scores), Expectations(), similarity=lambda t: scores[t])

    assert result.similarity_min == 0.77


def test_no_lowest_similarity_without_a_scorer():
    assert calibrate(["a"], Expectations()).similarity_min is None


@pytest.mark.parametrize(
    "lowest, floor",
    [(0.77, 0.70), (0.81, 0.75), (0.80, 0.75), (0.76, 0.70), (0.91, 0.85), (0.55, 0.50)],
)
def test_the_suggested_floor_leaves_a_margin_below_the_lowest_similarity(lowest, floor):
    # lowest minus 0.05, rounded down to the nearest 0.05: tails beyond 100 samples exist.
    result = calibrate(["a"], Expectations(), similarity=lambda t: lowest)

    assert result.suggested_floor == pytest.approx(floor)


def test_no_suggested_floor_without_a_scorer():
    assert calibrate(["a"], Expectations()).suggested_floor is None


# -- case metadata: the agents a case needs and the prompts to run before it --

from llm_testkit.calibrate import load_case_meta  # noqa: E402


def test_case_meta_reads_agents_and_the_prompts_to_run_first(tmp_path):
    path = tmp_path / "case.json"
    path.write_text(json.dumps({"agents": ["brazil-farm"], "after": ["lungo-x-0-abc12345"],
                                "required_terms": ["a"]}))

    meta = load_case_meta(path)

    assert meta.agents == ["brazil-farm"]
    assert meta.after == ["lungo-x-0-abc12345"]


def test_case_meta_defaults_to_nothing(tmp_path):
    path = tmp_path / "case.json"
    path.write_text("{}")

    meta = load_case_meta(path)

    assert meta.agents == [] and meta.after == []


def test_expectations_loading_accepts_the_case_metadata_keys(tmp_path):
    path = tmp_path / "case.json"
    path.write_text(json.dumps({"agents": ["a"], "after": [], "required_terms": ["t"]}))

    expectations, _ = load_expectations(path)

    assert expectations.required_terms == ["t"]


def test_case_meta_rejects_agents_that_are_not_a_list_of_names(tmp_path):
    path = tmp_path / "case.json"
    path.write_text(json.dumps({"agents": "brazil-farm"}))

    with pytest.raises(ValueError, match="agents"):
        load_case_meta(path)


# -- required patterns: an amount with a unit, an order id, things terms cannot say --

AMOUNT = r"\b[\d,]+(?:\.\d+)?\s*(pounds|lbs\.?|kg)\b"


def test_a_required_pattern_must_match_somewhere_in_the_answer():
    expectations = Expectations(required_patterns=[AMOUNT])

    assert check_answer("inventory is 47,320 pounds", expectations) is None
    assert check_answer("inventory is 47,320 lbs.", expectations) is None
    assert "pattern" in check_answer("inventory is large", expectations)


def test_patterns_match_case_insensitively():
    assert check_answer("47,320 POUNDS", Expectations(required_patterns=[AMOUNT])) is None


def test_every_required_pattern_must_match():
    expectations = Expectations(required_patterns=[AMOUNT, r"vietnam"])

    assert check_answer("47 lbs in Vietnam", expectations) is None
    assert "vietnam" in check_answer("47 lbs in Brazil", expectations)


def test_an_invalid_pattern_is_reported_when_the_case_is_loaded(tmp_path):
    path = tmp_path / "case.json"
    path.write_text(json.dumps({"required_patterns": ["(unclosed"]}))

    with pytest.raises(ValueError, match="required_patterns"):
        load_expectations(path)


def test_required_patterns_are_read_from_the_case_file(tmp_path):
    path = tmp_path / "case.json"
    path.write_text(json.dumps({"required_patterns": [AMOUNT]}))

    expectations, _ = load_expectations(path)

    assert expectations.required_patterns == [AMOUNT]


def test_calibration_counts_a_missing_pattern_as_a_failure():
    result = calibrate(["47 lbs"] * 97 + ["a lot"] * 3, Expectations(required_patterns=[AMOUNT]))

    assert result.passed == 97
    assert "pattern" in result.failures[0].reason


# -- expected HTTP statuses: a refused order is an expected outcome, not a failure --


def test_case_meta_statuses_default_to_200(tmp_path):
    path = tmp_path / "case.json"
    path.write_text("{}")

    assert load_case_meta(path).statuses == [200]


def test_case_meta_reads_the_expected_statuses(tmp_path):
    path = tmp_path / "case.json"
    path.write_text(json.dumps({"statuses": [200, 500]}))

    assert load_case_meta(path).statuses == [200, 500]
    expectations, _ = load_expectations(path)  # the key is accepted
    assert expectations.required_terms == []


@pytest.mark.parametrize("bad", ["200", [200, "500"], [], [99], [600]])
def test_case_meta_rejects_statuses_that_are_not_http_status_codes(tmp_path, bad):
    path = tmp_path / "case.json"
    path.write_text(json.dumps({"statuses": bad}))

    with pytest.raises(ValueError, match="statuses"):
        load_case_meta(path)


# -- a case that owns its prompt ---------------------------------------------


def test_a_case_may_own_its_prompt_and_its_runner_options(tmp_path):
    path = tmp_path / "own.json"
    path.write_text(
        json.dumps(
            {
                "agents": ["a"],
                "prompt": "Hello?",
                "group": "auction",
                "endpoint": "/agent/prompt/stream",
                "markers": {"open_meteo_stub": "error"},
                "options": {"min_chunks": 2},
                "required_terms": ["hi"],
            }
        )
    )

    meta = load_case_meta(path)

    assert (meta.prompt, meta.group, meta.endpoint) == (
        "Hello?",
        "auction",
        "/agent/prompt/stream",
    )
    assert meta.markers == {"open_meteo_stub": "error"}
    assert meta.options == {"min_chunks": 2}
    load_expectations(path)  # the new keys are known keys


def test_a_served_case_owns_nothing(tmp_path):
    path = tmp_path / "served.json"
    path.write_text(json.dumps({"agents": ["a"], "required_terms": ["x"]}))

    meta = load_case_meta(path)

    assert (meta.prompt, meta.group, meta.endpoint) == (None, None, None)
    assert meta.markers == {} and meta.options == {}


@pytest.mark.parametrize(
    "raw",
    [
        {"prompt": "Hello?"},
        {"group": "auction"},
        {"prompt": " ", "group": "auction"},
        {"markers": {"a": 1}},
        {"markers": ["a"]},
        {"options": "x"},
    ],
)
def test_a_case_with_a_broken_ownership_or_option_is_rejected(tmp_path, raw):
    path = tmp_path / "bad.json"
    path.write_text(json.dumps({"agents": ["a"], **raw}))

    with pytest.raises(ValueError):
        load_case_meta(path)


# -- variants: the same prompt sent another way -------------------------------------


def variant_case(tmp_path, variants):
    path = tmp_path / "v.json"
    path.write_text(
        json.dumps(
            {"agents": ["a"], "options": {"min_chunks": 1, "x": 1}, "variants": variants}
        )
    )
    return load_case_meta(path)


def test_a_variant_changes_the_endpoint_and_adds_to_the_options(tmp_path):
    meta = variant_case(
        tmp_path, {"stream": {"endpoint": "/s", "options": {"min_chunks": 6}}}
    )

    streamed = meta.variant("stream")

    assert streamed.endpoint == "/s"
    assert streamed.options == {"min_chunks": 6, "x": 1}
    assert meta.endpoint is None and meta.options == {"min_chunks": 1, "x": 1}


def test_no_variant_is_the_case_itself(tmp_path):
    meta = variant_case(tmp_path, {"stream": {"endpoint": "/s"}})

    assert meta.variant(None) is meta
    assert list(meta.variants) == ["stream"]


@pytest.mark.parametrize(
    "variants",
    [["stream"], {"": {}}, {"s": "x"}, {"s": {"unknown": 1}}, {"s": {"endpoint": 1}}, {"s": {"options": []}}],
)
def test_a_broken_variant_is_rejected(tmp_path, variants):
    path = tmp_path / "bad.json"
    path.write_text(json.dumps({"agents": ["a"], "variants": variants}))

    with pytest.raises(ValueError):
        load_case_meta(path)


def test_a_variant_says_whether_it_has_a_recording_of_its_own(tmp_path):
    meta = variant_case(
        tmp_path,
        {"stream": {"endpoint": "/s", "recorded": True}, "other": {"endpoint": "/o"}},
    )

    assert meta.variant_is_recorded("stream") is True
    assert meta.variant_is_recorded("other") is False
    assert meta.variant_is_recorded(None) is False


def test_the_recorded_flag_of_a_variant_must_be_a_truth_value(tmp_path):
    path = tmp_path / "bad.json"
    path.write_text(json.dumps({"agents": ["a"], "variants": {"s": {"recorded": "yes"}}}))

    with pytest.raises(ValueError):
        load_case_meta(path)
