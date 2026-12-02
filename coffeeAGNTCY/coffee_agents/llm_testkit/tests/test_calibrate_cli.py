"""The calibration command: a recording plus expectations in, a verdict out."""

import json

from llm_testkit.calibrate_cli import main
from llm_testkit.recording import Recording


def write(tmp_path, finals, expectations):
    rec = Recording("p")
    for text in finals:
        rec.add_final(text)
    recording = tmp_path / "p.json"
    rec.save(recording)
    exp = tmp_path / "exp.json"
    exp.write_text(json.dumps(expectations))
    return ["--recording", str(recording), "--expectations", str(exp)]


def test_stable_prompt_exits_zero_and_reports_the_rate(tmp_path, capsys):
    args = write(tmp_path, ["chocolate"] * 100, {"required_terms": ["chocolate"]})

    code = main(args)

    out = capsys.readouterr().out
    assert code == 0
    assert "100/100" in out and "stable" in out


def test_flaky_prompt_exits_one_and_names_the_failing_samples(tmp_path, capsys):
    args = write(tmp_path, ["chocolate"] * 90 + ["x"] * 10, {"required_terms": ["chocolate"]})

    code = main(args)

    out = capsys.readouterr().out
    assert code == 1
    assert "flaky" in out and "90/100" in out
    assert "sample 90" in out


def test_similarity_threshold_is_printed_when_a_scorer_is_available(tmp_path, capsys):
    args = write(tmp_path, ["a", "b"] * 50,
                 {"similarity_references": ["ref"], "required_terms": []})

    main(args, similarity_factory=lambda refs: (lambda text: 0.8 if text == "a" else 0.9))

    assert "similarity threshold: 0.80" in capsys.readouterr().out


def test_missing_scorer_is_said_not_silently_skipped(tmp_path, capsys):
    args = write(tmp_path, ["a"] * 10, {"similarity_references": ["ref"]})

    main(args, similarity_factory=lambda refs: None)

    assert "similarity not computed" in capsys.readouterr().out


def test_a_recording_without_samples_is_an_error(tmp_path, capsys):
    args = write(tmp_path, [], {})

    code = main(args)

    assert code == 2
    assert "samples" in capsys.readouterr().err


def test_bar_can_be_changed(tmp_path):
    args = write(tmp_path, ["chocolate"] * 90 + ["x"] * 10, {"required_terms": ["chocolate"]})

    assert main(args + ["--min-pass-rate", "0.9"]) == 0
