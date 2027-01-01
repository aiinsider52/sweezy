"""Hides e-mail addresses and long numbers from the AI and puts them back into its answer.

Dates, times, years and amounts stay readable: an interview is about exactly those.
"""
from __future__ import annotations

import re

_GAP = r"[ \t\u00a0\u2009\u202f]"
_DASH = r"[-\u2010-\u2015]"

_PRIVATE = re.compile(
    r"(?P<email>[\w.+-]{1,64}@[\w-]+(?:\.[\w-]+)+)"
    rf"|(?P<iban>\b[A-Z]{{2}}{_GAP}?\d{{2}}(?:[ \u00a0-]?[A-Z0-9]{{2,4}}){{2,7}}(?:[ \u00a0-]?[A-Z0-9]{{1,3}})?\b)"
    # Seven or more digits, also with spaces, dots, slashes, brackets or dashes between them.
    r"|(?P<digits>\+?\(?\d(?:[ \t\u00a0\u2009\u202f./()\-\u2010-\u2015]{0,3}\d){6,})"
)

_DAY = r"(?:0?[1-9]|[12]\d|3[01])"
_MONTH = r"(?:0?[1-9]|1[0-2])"
_YEAR = r"(?:19[3-9]\d|20[0-4]\d)"
_FACT = "(?:" + "|".join((
    rf"{_DAY}\.{_GAP}?{_MONTH}\.{_GAP}?(?:{_YEAR}|\d{{2}})",  # 01.02.2027
    rf"{_DAY}/{_MONTH}/{_YEAR}",
    rf"{_DAY}-{_MONTH}-{_YEAR}",
    rf"{_YEAR}-{_MONTH}-{_DAY}",
    rf"{_DAY}\.{_GAP}?{_MONTH}\.",  # 31.12. - 05.01.2027
    rf"{_MONTH}[./]{_YEAR}",  # 03.2019
    rf"{_YEAR}(?:/\d{{2}})?",
    r"(?:[01]?\d|2[0-4])\.[0-5]\d",  # 08.00
)) + ")"
_BETWEEN = rf"(?:{_GAP}*(?:{_DASH}|/){_GAP}*|{_GAP}+)"
_FACTS = re.compile(rf"{_FACT}(?:{_BETWEEN}{_FACT})*")

_PRICE = r"(?:\d{1,2}|[1-9]\d{2})\.\d{2}"
_PRICES = re.compile(rf"{_PRICE}{_GAP}*{_DASH}{_GAP}*{_PRICE}")  # 25.50 - 28.50
_AMOUNT = r"(?:[1-9]\d{0,5}|[1-9]\d{0,2}(?:[ .\u00a0\u202f]\d{3})+)(?:\.\d{2})?"
_AMOUNTS = re.compile(rf"{_AMOUNT}(?:{_GAP}*(?:{_DASH}|/){_GAP}*{_AMOUNT})?")
_CURRENCY = r"(?:CHF|EUR|Euro|€|S?Fr\.|Franken|франк\w*|євро)"
_CURRENCY_BEFORE = re.compile(rf"{_CURRENCY}{_GAP}*$", re.IGNORECASE)
_CURRENCY_AFTER = re.compile(rf"(?:\.{_DASH})?{_GAP}*{_CURRENCY}", re.IGNORECASE)
_PERCENT_AFTER = re.compile(rf"{_GAP}*%")
_PERCENT = re.compile(rf"{_GAP}+\d{{1,3}}(?:{_GAP}*{_DASH}{_GAP}*\d{{1,3}})?$")  # 2027 80 - 100 (%)

MARK = re.compile(r"\[\s*(\d+)\s*\]")


def _is_plain_fact(text: str, start: int, end: int) -> bool:
    run = text[start:end]
    if _FACTS.fullmatch(run) or _PRICES.fullmatch(run):
        return True
    before, after = text[max(0, start - 12):start], text[end:end + 12]
    if _AMOUNTS.fullmatch(run) and (_CURRENCY_BEFORE.search(before) or _CURRENCY_AFTER.match(after)):
        return True
    return bool(_PERCENT_AFTER.match(after)) and bool(_FACTS.fullmatch(_PERCENT.sub("", run)))


class Masker:
    """Numbered marks for one request. The originals live only as long as this object."""

    def __init__(self) -> None:
        self._originals: list[str] = []

    def hide(self, text: str) -> str:
        # A mark that was in the text already must not be mistaken for one of ours.
        return _PRIVATE.sub(self._replace, MARK.sub(r"(\1)", text))

    def _replace(self, match: re.Match[str]) -> str:
        original = match.group()
        if match.lastgroup == "digits" and _is_plain_fact(match.string, match.start(), match.end()):
            return original
        if match.lastgroup == "iban" and not 15 <= sum(map(str.isalnum, original)) <= 34:
            return original[:2] + _PRIVATE.sub(self._replace, original[2:])  # not an IBAN, but maybe a long number
        if original not in self._originals:
            self._originals.append(original)
        return f"[{self._originals.index(original) + 1}]"

    def restore(self, text: str) -> str:
        """Put the originals back. A mark the AI made up becomes "…"."""

        def original(match: re.Match[str]) -> str:
            number = int(match.group(1))
            return self._originals[number - 1] if 1 <= number <= len(self._originals) else "…"

        return MARK.sub(original, text)
