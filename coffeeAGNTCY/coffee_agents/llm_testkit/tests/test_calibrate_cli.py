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


# -- the embedding scorer: local cache first, so a certificate problem does not matter --

import sys  # noqa: E402
import types  # noqa: E402

import pytest  # noqa: E402

from llm_testkit.calibrate_cli import _embedding_scorer  # noqa: E402


class FakeTensor:
    def __init__(self, value):
        self.value = value

    def max(self):
        return self

    def __float__(self):
        return float(self.value)


def install_fake_sentence_transformers(monkeypatch, fail_local=False, fail_all=False):
    calls = []

    class Model:
        def __init__(self, name, **kwargs):
            calls.append(kwargs)
            if fail_all or (fail_local and kwargs.get("local_files_only")):
                raise OSError("not cached")

        def encode(self, text, convert_to_tensor=True):
            return text

    util = types.SimpleNamespace(cos_sim=lambda a, b: FakeTensor(0.5))
    module = types.SimpleNamespace(SentenceTransformer=Model, util=util)
    monkeypatch.setitem(sys.modules, "sentence_transformers", module)
    return calls


def test_the_model_is_loaded_from_the_local_cache_first(monkeypatch):
    calls = install_fake_sentence_transformers(monkeypatch)

    scorer = _embedding_scorer(["ref"])

    assert calls == [{"local_files_only": True}]
    assert scorer("text") == 0.5


def test_it_falls_back_to_the_network_when_the_model_is_not_cached(monkeypatch):
    calls = install_fake_sentence_transformers(monkeypatch, fail_local=True)

    scorer = _embedding_scorer(["ref"])

    assert calls == [{"local_files_only": True}, {}]
    assert scorer is not None


def test_it_returns_none_when_the_model_cannot_be_loaded_at_all(monkeypatch):
    install_fake_sentence_transformers(monkeypatch, fail_all=True)

    assert _embedding_scorer(["ref"]) is None


def test_it_returns_none_without_the_library(monkeypatch):
    monkeypatch.setitem(sys.modules, "sentence_transformers", None)

    assert _embedding_scorer(["ref"]) is None


def test_the_lowest_similarity_is_printed_to_help_choose_a_floor(tmp_path, capsys):
    args = write(tmp_path, ["a", "b"] * 50, {"similarity_references": ["ref"]})

    main(args, similarity_factory=lambda refs: (lambda text: 0.8 if text == "a" else 0.9))

    assert "lowest similarity: 0.80" in capsys.readouterr().out


def test_the_suggested_floor_is_printed(tmp_path, capsys):
    args = write(tmp_path, ["a", "b"] * 50, {"similarity_references": ["ref"]})

    main(args, similarity_factory=lambda refs: (lambda text: 0.77 if text == "a" else 0.9))

    assert "suggested floor: 0.70" in capsys.readouterr().out
