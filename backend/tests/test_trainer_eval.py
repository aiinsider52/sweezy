"""The check of the trainer's model (gate 1), with a made-up AI. The real one needs the owner's key."""

import json
import re
import sys
import types

import pytest

from backend.app.core.config import get_settings
from backend.scripts import trainer_eval
from backend.scripts.trainer_eval import MISTAKES, RIGHT, in_language

WHY = {
    "uk": "Після «seit» слово змінюється.",
    "en": "After “seit” the word needs another ending.",
    "de": "Nach „seit“ steht das Wort im Dativ.",
}


class Model:
    """Corrects every sentence of the list as expected, except for what a test changes."""

    def __init__(self, missed=(), corrects_right=(), why=None, tip="", broken=False):
        self.missed, self.corrects_right, self.why, self.tip, self.broken = missed, corrects_right, why, tip, broken
        self.calls = []
        self.responses = types.SimpleNamespace(create=self.create)

    def create(self, **call):
        self.calls.append(call)
        if self.broken:
            raise TimeoutError
        said = re.search(r"LEARNER: (.*)", call["input"]).group(1)
        language = {"Ukrainian": "uk", "English": "en", "German": "de"}[
            re.search(r"reply_translation: reply in (\w+)", call["instructions"]).group(1)]
        expected = {sentence: fix for _, _, _, sentence, fix in MISTAKES}.get(said)
        better = expected if expected and said not in self.missed else ""
        if said in self.corrects_right:
            better = f"Anders: {said}"
        output = {
            "reply": "Gut. Und dann?", "reply_translation": "", "has_mistake": bool(better), "better": better,
            "why": (self.why or WHY[language]) if better else "", "kind": "grammar" if better else "none",
            "tip": self.tip, "hints": [], "notice": "none", "done": False,
        }
        return types.SimpleNamespace(
            output_text=json.dumps(output), usage=types.SimpleNamespace(input_tokens=1000, output_tokens=200))


def _sentences(rows, count):
    return [row[3] for row in rows[:count]]


def test_a_good_model_passes_and_is_named(capsys):
    model = Model()

    assert trainer_eval.run(model, ["gpt-6-luna", "gpt-5.4-mini"], ["uk", "en", "de"]) == "gpt-6-luna"

    assert len(MISTAKES) == len(RIGHT) == 20 and len(model.calls) == 40 * 2 * 3
    assert {call["model"] for call in model.calls} == {"gpt-6-luna", "gpt-5.4-mini"}
    assert all(call["store"] is False and call["text"]["format"]["strict"] for call in model.calls)
    printed = capsys.readouterr().out
    assert "OPENAI_TRAINER_MODEL=gpt-6-luna" in printed
    assert "NOT PASSED" not in printed and "MISSED" not in printed and "READ " not in printed
    # 40 answers with 1,000 and 200 tokens at 0.125 and 0.50 USD per million.
    assert re.search(r"gpt-6-luna +uk +20/20 +0/20 .* 1000 +200 +0\.009  passed", printed)


@pytest.mark.parametrize("changes, passes", [
    ({"missed": _sentences(MISTAKES, 2)}, True),
    ({"missed": _sentences(MISTAKES, 3)}, False),
    ({"corrects_right": _sentences(RIGHT, 2)}, True),
    ({"corrects_right": _sentences(RIGHT, 3)}, False),
    ({"why": "After “seit” the word needs another ending."}, False),
    ({"why": "Тут ти забув закінчення."}, False),
    ({"tip": "Скажи, що ти робила раніше."}, False),
    ({"broken": True}, False),
])
def test_the_limits_of_the_gate(capsys, changes, passes):
    assert (trainer_eval.run(Model(**changes), ["gpt-6-luna"], ["uk"]) is not None) is passes
    assert ("NOT PASSED" in capsys.readouterr().out) is not passes


def test_a_slow_model_does_not_pass(monkeypatch, capsys):
    clock = iter(range(0, 1000, 3))
    monkeypatch.setattr(trainer_eval.time, "perf_counter", lambda: next(clock))
    assert trainer_eval.run(Model(), ["gpt-6-luna"], ["uk"]) is None
    assert "3.00" in capsys.readouterr().out


@pytest.mark.parametrize("language", ["uk", "en", "de"])
def test_the_language_of_an_explanation(language):
    assert [name for name in WHY if in_language(WHY[name], language)] == [language]


def test_russian_is_not_ukrainian():
    assert not in_language("Здесь нужны другие слова.", "uk")


def test_without_a_key_nothing_is_sent(monkeypatch, capsys):
    monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", None)
    assert trainer_eval.main([]) == 2
    assert "OPENAI_API_KEY is not set" in capsys.readouterr().out


@pytest.mark.parametrize("model, code", [(Model(), 0), (Model(broken=True), 1)])
def test_the_command_reports_the_verdict_and_never_the_key(monkeypatch, capsys, model, code):
    monkeypatch.setattr(get_settings(), "OPENAI_API_KEY", "made-up-key")
    given = {}
    monkeypatch.setitem(sys.modules, "openai", types.SimpleNamespace(OpenAI=lambda **kw: given.update(kw) or model))
    assert trainer_eval.main(["--models", "gpt-6-luna", "--languages", "uk"]) == code
    assert given == {"api_key": "made-up-key", "timeout": 12, "max_retries": 1}
    assert len(model.calls) == 40 and "made-up-key" not in capsys.readouterr().out
