"""The standalone fake proxy: it prints the environment and answers from the recordings."""

import json
import re
import urllib.error
import urllib.request

from llm_testkit.proxy_cli import main
from llm_testkit.recording import Recording

ASKED = {"model": "azure/gpt-4o", "messages": [{"role": "user", "content": "hi"}]}


def write_recording(directory):
    rec = Recording("p")
    rec.add(ASKED, {"choices": [{"message": {"role": "assistant", "content": "hello"},
                                 "finish_reason": "stop"}]})
    rec.save(directory / "p.json")


def test_it_prints_the_environment_and_serves_until_it_is_told_to_stop(tmp_path, capsys):
    write_recording(tmp_path)
    answered = {}

    def wait():
        out = capsys.readouterr().out
        url = re.search(r"LITELLM_PROXY_BASE_URL=(\S+)", out).group(1)
        key = re.search(r"LITELLM_PROXY_API_KEY=(\S+)", out).group(1)
        assert "LLM_MODEL=azure/gpt-4o" in out
        request = urllib.request.Request(
            url + "/chat/completions",
            data=json.dumps(ASKED).encode(),
            headers={"content-type": "application/json", "authorization": f"Bearer {key}"},
        )
        with urllib.request.urlopen(request) as response:
            answered["text"] = json.loads(response.read())["choices"][0]["message"]["content"]

    assert main([str(tmp_path)], wait=wait) == 0
    assert answered["text"] == "hello"


def test_a_directory_without_recordings_is_unusable(tmp_path, capsys):
    assert main([str(tmp_path)], wait=lambda: None) == 2
    assert "no recordings" in capsys.readouterr().err


def test_a_token_given_on_the_command_line_is_the_key_it_accepts(tmp_path, capsys):
    write_recording(tmp_path)

    def wait():
        out = capsys.readouterr().out
        assert "LITELLM_PROXY_API_KEY=fixed-key" in out
        url = re.search(r"LITELLM_PROXY_BASE_URL=(\S+)", out).group(1)
        request = urllib.request.Request(
            url + "/chat/completions",
            data=json.dumps(ASKED).encode(),
            headers={"content-type": "application/json", "authorization": "Bearer fixed-key"},
        )
        with urllib.request.urlopen(request) as response:
            assert response.status == 200

    assert main([str(tmp_path), "--token", "fixed-key"], wait=wait) == 0


def test_log_requests_prints_each_request_with_its_status(tmp_path, capsys):
    write_recording(tmp_path)

    def wait():
        out = capsys.readouterr().out
        url = re.search(r"LITELLM_PROXY_BASE_URL=(\S+)", out).group(1)
        key = re.search(r"LITELLM_PROXY_API_KEY=(\S+)", out).group(1)
        unknown = {"model": "azure/gpt-4o", "messages": [{"role": "user", "content": "other"}]}
        for body in (ASKED, unknown):
            request = urllib.request.Request(
                url + "/chat/completions",
                data=json.dumps(body).encode(),
                headers={"content-type": "application/json", "authorization": f"Bearer {key}"},
            )
            try:
                urllib.request.urlopen(request).read()
            except urllib.error.HTTPError:
                pass

    assert main([str(tmp_path), "--log-requests"], wait=wait) == 0
    out = capsys.readouterr().out
    assert '"POST /chat/completions HTTP/1.1" 200' in out
    assert '"POST /chat/completions HTTP/1.1" 422' in out


def test_requests_are_not_logged_by_default(tmp_path, capsys):
    write_recording(tmp_path)

    assert main([str(tmp_path)], wait=lambda: capsys.readouterr()) == 0
    assert "POST" not in capsys.readouterr().out
