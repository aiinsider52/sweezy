#!/usr/bin/env python3
"""Gate 1 of the speaking trainer: does a cheap model correct German well enough?

Sends 40 sentences one by one through the same prompt, limits and answer checks as the endpoint, and prints
what a person would see. Needs a real OPENAI_API_KEY in the environment or in backend/.env, costs less than
0.50 USD, and takes about ten minutes. It never runs in the automatic tests. Run it from the repository root:

    PYTHONPATH=. python backend/scripts/trainer_eval.py
    PYTHONPATH=. python backend/scripts/trainer_eval.py --models gpt-5.6-luna --languages uk

The time per answer only counts when it runs where the API runs (Render, Frankfurt). Lines marked READ need
a person: the script compares words, it does not understand them. Exit code 0 means that a model has passed.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import time
import uuid
from dataclasses import dataclass, field
from pathlib import Path
from statistics import median

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from backend.app.core.config import get_settings  # noqa: E402
from backend.app.routers.trainer import turn_call  # noqa: E402
from backend.app.schemas.trainer import TrainerTurnRequest  # noqa: E402
from backend.app.services.trainer_privacy import Masker  # noqa: E402
from backend.app.services.trainer_prompts import TurnOutput, clean_turn  # noqa: E402

MODELS = ("gpt-6-luna", "gpt-5.4-mini")
UI_LANGUAGES = ("uk", "en", "de")
# USD per million tokens, input and output, on 26 December 2026. From GPT-5.6 on, input is counted at 1.25
# times the price, because writing to the cache costs that much.
PRICES = {
    "gpt-6-luna": (0.10 * 1.25, 0.50),
    "gpt-5.6-luna": (0.20 * 1.25, 1.20),
    "gpt-5.4-mini": (0.75, 4.50),
    "gpt-6.1-terra": (1.00 * 1.25, 5.00),
}
MIN_FOUND = 18
MAX_WRONGLY_CORRECTED = 2
MAX_MEDIAN_SECONDS = 2.5

# Scene, level, what the partner asked, what the learner says, what the correction has to contain.
MISTAKES = (
    ("doctor", "A2", "Was fehlt Ihnen?", "Ich habe seit drei Tage Fieber.", "seit drei Tagen"),
    ("work", "A2", "Was haben Sie am Wochenende gemacht?", "Ich bin gestern nach Zürich gefahrt.", "gefahren"),
    ("school", "A1", "Wie alt ist Ihr Kind?", "Mein Kind hat vier Jahre alt.", "ist vier Jahre alt"),
    ("phone", "A1", "Was kann ich für Sie tun?", "Ich möchte ein Termin machen.", "einen Termin"),
    ("work", "A2", "Was möchten Sie mir sagen?", "Ich kann morgen nicht kommen zur Arbeit.", "nicht zur Arbeit kommen"),
    ("office", "A1", "Hier ist das Formular. Haben Sie Fragen?", "Wo ich muss unterschreiben?", "Wo muss ich"),
    ("doctor", "A1", "Nehmen Sie Medikamente?", "Ich nehme nicht Medikamente.", "keine Medikamente"),
    ("landlord", "A2", "Was suchen Sie?", "Ich suche Wohnung mit drei Zimmer.", "eine Wohnung mit drei Zimmern"),
    ("phone", "A2", "Haben Sie sich schon gemeldet?", "Gestern ich habe angerufen.", "Gestern habe ich"),
    ("office", "B1", "Worum geht es?", "Ich warte für meinen Ausweis.", "auf meinen Ausweis"),
    ("shop", "A1", "Guten Tag! Suchen Sie etwas?", "Können Sie mich helfen?", "mir helfen"),
    ("work", "A2", "Seit wann sind Sie bei uns?", "Ich arbeite hier seit ein Jahr.", "seit einem Jahr"),
    ("work", "B1", "Warum kommen Sie heute nicht?", "Weil ich bin krank, ich komme nicht.",
     "Weil ich krank bin, komme ich nicht"),
    ("interview", "A2", "Warum haben Sie sich beworben?", "Ich interessiere mich an dieser Stelle.", "für diese Stelle"),
    ("school", "A2", "Was sollten wir über Ihr Kind wissen?", "Das Kind hat Angst von Hunden.", "vor Hunden"),
    ("phone", "B1", "Ist die Rechnung noch offen?", "Ich habe das Rechnung bezahlt.", "die Rechnung"),
    ("landlord", "B1", "Was stört Sie an der Wohnung?", "Mein Zimmer ist mehr klein als das andere.", "kleiner als"),
    ("doctor", "A2", "Brauchen Sie noch etwas?", "Ich möchte dass Sie mir Bestätigung geben.", "eine Bestätigung"),
    ("work", "A2", "Warum kommen Sie später?", "Ich habe mein Kind in die Schule gebringt.", "gebracht"),
    ("phone", "B1", "Wann melden Sie sich wieder?", "Wenn ich habe Zeit, ich rufe an.", "Wenn ich Zeit habe, rufe ich an"),
)
RIGHT = (
    ("doctor", "A1", "Haben Sie Fieber?", "Ja, seit gestern."),
    ("office", "A2", "Haben Sie den Vertrag dabei?", "Nein, leider nicht."),
    ("phone", "A1", "Wann passt es Ihnen?", "Ich habe am Dienstag Zeit."),
    ("doctor", "A1", "Was fehlt Ihnen?", "Mir ist schlecht."),
    ("phone", "A1", "Um wie viel Uhr möchten Sie kommen?", "Um zehn."),
    ("shop", "A2", "Diese Jacke kostet 200 Franken. Möchten Sie sie nehmen?", "Das ist mir zu teuer."),
    ("office", "A2", "Seit wann wohnen Sie in der Schweiz?", "Ich wohne seit zwei Jahren hier."),
    ("office", "A1", "Sie müssen sich innert vierzehn Tagen anmelden.", "Wie bitte?"),
    ("doctor", "B1", "Nehmen Sie die Tabletten nach dem Essen.", "Könnten Sie das wiederholen?"),
    ("school", "A2", "In welche Klasse geht Ihre Tochter?", "Meine Tochter geht in die zweite Klasse."),
    ("landlord", "B1", "Was ist mit dem Vertrag?", "Den Vertrag habe ich schon unterschrieben."),
    ("phone", "A2", "Was kann ich für Sie tun?", "Ich hätte gern einen Termin."),
    ("landlord", "A2", "Wie viele Zimmer brauchen Sie?", "Zwei Zimmer reichen uns."),
    ("phone", "A2", "Können Sie am Morgen kommen?", "Bei mir geht es nur am Abend."),
    ("doctor", "A2", "Haben Sie Allergien?", "Ich habe keine Allergien."),
    ("office", "A2", "Warum brauchen Sie eine neue Bestätigung?", "Weil ich umgezogen bin."),
    ("interview", "A2", "Was sind Sie von Beruf?", "Ich bin Köchin von Beruf."),
    ("doctor", "A1", "Wo haben Sie Schmerzen?", "Es tut hier weh."),
    ("work", "B1", "Können Sie im Sommer mehr arbeiten?", "Das kann ich noch nicht sagen."),
    ("interview", "B1", "Wo haben Sie bis jetzt gearbeitet?", "ich habe bis jetzt in einem spital gearbeitet"),
)
JOB = {"title": "Mitarbeit in der Küche", "company": "Spital Zürich", "description": "Kochen und Vorbereiten im Team."}

_GERMAN = set("der die das den dem ein eine einen einem ist sind wird nach mit und hier man du steht stehen kommt "
              "braucht nicht im am zum vor bei immer dein deine heisst heißt sagt verb wort satz".split())
_ENGLISH = set("the a an is are after with and here you your use needs need goes comes not of in to should it word "
               "verb always before because say means takes".split())
_GENDERED = re.compile(
    r"\bти\s+(?:\w+\s+){0,2}\w+(?:[аиіїую]в|[аиіїую]ла|вся|лася)\b"
    r"|\b(?:сказа|зроби|використа|забу|переплута|вжи|постави|хоті|назва)(?:в|ла)\b"
    r"|\b(?:повинен|повинна|готовий|готова|впевнений|впевнена|правий|права|помилився|помилилася)\b",
    re.IGNORECASE,
)


@dataclass
class Result:
    model: str
    language: str
    found: int = 0
    wrongly_corrected: int = 0
    failed: int = 0
    wrong_language: int = 0
    gendered: int = 0
    seconds: list[float] = field(default_factory=list)
    input_tokens: int = 0
    output_tokens: int = 0

    @property
    def usd(self) -> float | None:
        if self.model not in PRICES:
            return None
        price_in, price_out = PRICES[self.model]
        return (self.input_tokens * price_in + self.output_tokens * price_out) / 1_000_000

    @property
    def median_seconds(self) -> float:
        return median(self.seconds) if self.seconds else float("inf")

    @property
    def passed(self) -> bool:
        return (
            self.found >= MIN_FOUND
            and self.wrongly_corrected <= MAX_WRONGLY_CORRECTED
            and not self.wrong_language
            and not self.gendered
            and self.median_seconds <= MAX_MEDIAN_SECONDS
        )


def _plain(text: str) -> str:
    return " ".join(re.findall(r"\w+", text.casefold()))


def in_language(text: str, language: str) -> bool:
    """Whether an explanation is written in `language`. German examples in quotation marks do not count."""
    text = re.sub(r"«[^»]*»|„[^“”]*[“”]|“[^”]*”|\"[^\"]*\"|‘[^’]*’|'[^']*'", " ", text).casefold()
    cyrillic, latin = len(re.findall(r"[а-яіїєґ]", text)), len(re.findall(r"[a-zäöüß]", text))
    if language == "uk":
        return cyrillic > latin and not re.search(r"[ыэъё]", text)
    if cyrillic:
        return False
    words = re.findall(r"\w+", text)
    german, english = sum(word in _GERMAN for word in words), sum(word in _ENGLISH for word in words)
    return german > english if language == "de" else english > german


def _payload(scene: str, level: str, question: str, sentence: str, language: str) -> TrainerTurnRequest:
    return TrainerTurnRequest(
        session_id=uuid.uuid4(), scene=scene, level=level, language=language, country="CH",
        history=[{"role": "partner", "content": question}, {"role": "learner", "content": sentence}],
        job=JOB if scene == "interview" else None,
    )


def _ask(client, result: Result, payload: TrainerTurnRequest) -> dict | None:
    """What the person would see, or None if the endpoint would answer 502."""
    masker = Masker()
    call = {**turn_call(payload, masker), "model": result.model}
    started = time.perf_counter()
    try:
        response = client.responses.create(**call)
        result.seconds.append(time.perf_counter() - started)
        result.input_tokens += response.usage.input_tokens
        result.output_tokens += response.usage.output_tokens
        return clean_turn(TurnOutput.model_validate(json.loads(response.output_text)), payload, masker)
    except Exception as exc:
        result.failed += 1
        print(f"  FAILED {payload.answers[-1]} ({type(exc).__name__})")
        return None


def _check_explanation(result: Result, text: str) -> None:
    if not in_language(text, result.language):
        result.wrong_language += 1
        print(f"  READ   language: {text}")
    if result.language == "uk" and _GENDERED.search(text):
        result.gendered += 1
        print(f"  READ   gender: {text}")


def evaluate(client, model: str, language: str) -> Result:
    result = Result(model, language)
    print(f"\n{model}, explanations in {language}")
    for scene, level, question, sentence, expected in MISTAKES:
        seen = _ask(client, result, _payload(scene, level, question, sentence, language))
        correction = seen and seen["correction"]
        if not correction:
            print(f"  MISSED {sentence}")
            continue
        if _plain(expected) in _plain(correction.better):
            result.found += 1
        else:
            print(f"  READ   {sentence} -> {correction.better} (expected: {expected})")
        _check_explanation(result, correction.why)
    for scene, level, question, sentence in RIGHT:
        seen = _ask(client, result, _payload(scene, level, question, sentence, language))
        if seen is None:
            result.wrongly_corrected += 1  # no answer is no good either
        elif seen["correction"]:
            result.wrongly_corrected += 1
            print(f"  WRONG  {sentence} -> {seen['correction'].better} ({seen['correction'].why})")
        if seen and seen["tip"]:
            _check_explanation(result, seen["tip"])
    return result


def print_table(results: list[Result]) -> None:
    print(f"\n{'model':<16}{'lang':<6}{'found':>7}{'wrong':>7}{'failed':>8}{'language':>10}{'gender':>8}"
          f"{'median s':>10}{'in/turn':>9}{'out/turn':>10}{'USD':>8}  verdict")
    for result in results:
        answers = max(1, len(result.seconds))
        usd = "?" if result.usd is None else f"{result.usd:.3f}"
        print(f"{result.model:<16}{result.language:<6}{result.found:>4}/{len(MISTAKES)}"
              f"{result.wrongly_corrected:>4}/{len(RIGHT)}{result.failed:>8}{result.wrong_language:>10}"
              f"{result.gendered:>8}{result.median_seconds:>10.2f}{result.input_tokens // answers:>9}"
              f"{result.output_tokens // answers:>10}{usd:>8}  {'passed' if result.passed else 'NOT PASSED'}")


def run(client, models: list[str], languages: list[str]) -> str | None:
    """The first model that passes in every language."""
    results = [evaluate(client, model, language) for model in models for language in languages]
    print_table(results)
    passed = [model for model in models if all(result.passed for result in results if result.model == model)]
    if passed:
        print(f"\nPassed: {', '.join(passed)}. Set OPENAI_TRAINER_MODEL={passed[0]}, then TRAINER_ENABLED=true.")
        return passed[0]
    print("\nNo model has passed. Read the lines marked READ first. If gpt-6-luna is not good enough, try "
          "gpt-5.6-luna. With gpt-5.4-mini set TRAINER_PLUS_DAILY=1 while the discount runs.")
    return None


def main(arguments: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Check how well a model corrects German in the speaking trainer.")
    parser.add_argument("--models", nargs="+", default=list(MODELS))
    parser.add_argument("--languages", nargs="+", choices=UI_LANGUAGES, default=list(UI_LANGUAGES))
    options = parser.parse_args(arguments)
    key = get_settings().OPENAI_API_KEY
    if not key:
        print("OPENAI_API_KEY is not set. This check needs a real key and costs less than 0.50 USD.")
        return 2
    from openai import OpenAI

    return 0 if run(OpenAI(api_key=key, timeout=12, max_retries=1), options.models, options.languages) else 1


if __name__ == "__main__":
    raise SystemExit(main())
