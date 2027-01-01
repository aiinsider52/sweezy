"""Reading a vacancy text: paragraphs, dates, place, profession, German level, requirements, e-mail.

Regular expressions make mistakes. So nothing is hidden from the list because of a guess, a level
that is only guessed is marked as such, and the rules carry a version: a higher DERIVED_VERSION
makes the worker read every stored vacancy again.
"""
from __future__ import annotations

import html
import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime
from functools import lru_cache
from typing import Any

from pydantic import EmailStr, TypeAdapter, ValidationError

from ...models.job import Job
from . import base
from .words import compile_words, fold, load, occupation, requirements

DERIVED_VERSION = 1
GERMAN_LEVELS = ("none", "a1", "a2", "b1", "b2", "c1", "c2")

# ---------------------------------------------------------------- text and dates

_TOKEN_RE = re.compile(r"(<[^<>]*>)")
_TAG_NAME_RE = re.compile(r"<\s*(/?)\s*([a-zA-Z0-9]+)")
_BLOCK_TAGS = {"p", "br", "div", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "tr", "section"}
_BLANK_RE = re.compile(r"[^\S\n]+")


def html_to_text(value: Any, limit: int = 30_000) -> str | None:
    """HTML or plain text to lines: lists become "• ", at most one empty line in a row."""
    raw = str(value or "").replace("\x00", "")[: limit * 10]
    if "<" not in raw and "&lt;" in raw:  # Greenhouse escapes its HTML once more
        raw = html.unescape(raw)
    output: list[str] = []
    is_html = bool(_TAG_NAME_RE.search(raw))
    skipping = ""
    for token in _TOKEN_RE.split(raw):
        tag = _TAG_NAME_RE.match(token) if token.startswith("<") and token.endswith(">") else None
        if tag is None:
            if not skipping:
                output.append(" ".join(token.split("\n")) if is_html else token)
            continue
        closing, name = bool(tag.group(1)), tag.group(2).lower()
        if skipping:
            skipping = "" if closing and name == skipping else skipping
        elif name in {"script", "style"}:
            skipping = "" if closing else name
        elif name == "li":
            while closing and output and not output[-1].strip():
                output.pop()
            if closing and output and output[-1] == "\n• ":
                output.pop()  # an empty bullet
            output.append("\n" if closing else "\n• ")
        elif name in _BLOCK_TAGS:
            output.append("\n")
        elif name in {"td", "th"}:
            output.append(" ")
    text = html.unescape("".join(output)).replace("\r", "\n")
    text = re.sub(r"•[^\S\n]*\n\s*", "• ", _BLANK_RE.sub(" ", text))
    lines: list[str] = []
    for line in (part.strip() for part in text.split("\n")):
        if line == "•" or (not line and (not lines or not lines[-1])):
            continue
        if line.startswith("•") and len(lines) > 1 and not lines[-1] and lines[-2].startswith("•"):
            lines.pop()
        lines.append(line)
    return "\n".join(lines).strip()[:limit].strip() or None


def one_line(value: Any, limit: int) -> str | None:
    return " ".join((html_to_text(value, limit * 4) or "").split())[:limit].strip() or None


def parse_date(value: Any, now: datetime | None = None) -> datetime | None:
    """ISO, epoch seconds or milliseconds, RFC 2822, "… UTC", 24.12.2026. Nonsense gives None."""
    if value in (None, ""):
        return None
    parsed: datetime | None = None
    raw = str(value).strip()
    try:
        if isinstance(value, datetime):
            parsed = value
        elif re.fullmatch(r"\d{9,14}(?:\.\d+)?", raw):
            number = float(raw)
            parsed = datetime.fromtimestamp(number / 1000 if number > 1e11 else number, timezone.utc)
        elif match := re.fullmatch(r"(\d{1,2})\.(\d{1,2})\.(\d{4})", raw):
            parsed = datetime(int(match[3]), int(match[2]), int(match[1]))
        else:
            iso = re.sub(r"(\.\d{1,6})\d*", r"\1", re.sub(r"\s*(?:UTC|Z)$", "+00:00", raw))
            try:
                parsed = datetime.fromisoformat(iso)
            except ValueError:
                parsed = parsedate_to_datetime(raw)
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=timezone.utc)
        parsed = parsed.astimezone(timezone.utc)
    except (ValueError, TypeError, OverflowError, OSError, IndexError):
        return None
    now = now or base.utcnow()
    if parsed.year < 2000 or parsed > now + timedelta(days=2):
        return None
    return min(parsed, now)


# ---------------------------------------------------------------- places

_UK_ENDING_RE = re.compile(r"(?:ом|ами|ах|ою|ею|[аеиіїоуюяьй])$")


def _names_re(names: list[str]) -> re.Pattern[str]:
    ordered = sorted({fold(name) for name in names}, key=len, reverse=True)
    return re.compile(r"(?<!\w)(?:" + "|".join(map(re.escape, ordered)) + r")(?!\w)")


@lru_cache
def _places(country: str) -> dict[str, Any]:
    regions: dict[str, tuple[str, list[str]]] = {}
    cities: dict[str, tuple[str, list[str]]] = {}
    for row in load("job_places.json")["regions"][country]:
        for name in row["region"]:
            regions.setdefault(fold(name), (row["code"], row["region"]))
        for spellings in row["cities"]:
            for name in spellings:
                cities.setdefault(fold(name), (row["code"], spellings))
    codes = "|".join(sorted({code.removeprefix(f"{country}-") for code, _ in regions.values()}))
    return {
        "regions": regions,
        "cities": cities,
        "region_re": _names_re(list(regions)),
        "city_re": _names_re(list(cities)),
        # "Aesch BL", "Buchs (ZH)", "Zürich, ZH": capital letters only. Austria's are numbers.
        "code_re": re.compile(rf"(?:^|[\s,(/])({codes})(?=\s*(?:$|[),/;]))")
        if country != "AT"
        else re.compile(r"(?!)"),
    }


@lru_cache
def _country_names() -> dict[str, re.Pattern[str]]:
    return {code: _names_re(names) for code, names in load("job_places.json")["countries"].items()}


def region_code(country: str, location: str | None) -> str | None:
    """The canton or state of a place inside this country: whole words, the longest name first."""
    if not location or country not in _country_names():
        return None
    data = _places(country)
    if code := data["code_re"].search(location):
        return code[1] if country == "CH" else f"{country}-{code[1]}"
    text = fold(location)
    city = data["city_re"].search(text)
    for match in data["region_re"].finditer(text):
        # "Baden bei Wien" is one name, not Vienna.
        inside = city and city.start() <= match.start() and match.end() <= city.end()
        if not inside or city[0] == match[0]:
            return data["regions"][match[0]][0]
    return data["cities"][city[0]][0] if city else None


def country_of(location: str | None) -> str | None:
    """The country a location names for certain. "Baden" lies in all three: that gives None."""
    if not location:
        return None
    text = fold(location)
    named = [code for code, pattern in _country_names().items() if pattern.search(text)]
    if not named:
        named = [
            code for code in _country_names() if re.search(rf"(?:^|[\s,(/]){code}\s*(?:$|\))", location)
        ]
    if not named:
        named = [
            code
            for code in _country_names()
            if _places(code)["region_re"].search(text) or _places(code)["city_re"].search(text)
        ]
    return named[0] if len(named) == 1 else None


def find_place(country: str, text: str) -> tuple[list[str], str | None] | None:
    """What somebody typed ("Bern", "у Берні", "Wallis"): the spellings to look for, and the region
    code if the name is a region. None: not a place we know."""
    wanted = re.sub(r"^(?:in|bei|у|в|біля)\s+", "", " ".join(fold(text).split()))
    if country not in _country_names() or len(wanted) < 2:
        return None
    data = _places(country)

    def stem(name: str) -> str:
        return _UK_ENDING_RE.sub("", name)

    for table, is_region in ((data["regions"], True), (data["cities"], False)):
        entry = table.get(wanted)
        if entry is None and re.search(r"[а-яіїєґ]", wanted) and len(wanted) > 3:
            entry = next((row for name, row in table.items() if stem(name) == stem(wanted)), None)
        if entry is not None:
            return [fold(name) for name in entry[1]], entry[0] if is_region else None
    return None


# ---------------------------------------------------------------- sentences

_ABBREVIATION_RE = re.compile(
    r"\b(mind|min|max|z|b|bzw|inkl|ca|evtl|ggf|usw|std|vgl|nr|dr|allg|gem|d|h|u|a|o|ä|sog|bspw|idealerw|ev|kat|cat|kl|abgeschl|kfm|techn|tel|st|str)\.",
    re.IGNORECASE,
)
_SENTENCE_RE = re.compile(r"(?<=[.!?;])\s+|\n+|•")
_CLAUSE_RE = re.compile(r"[,;]|\s(?:und|and|sowie|та|і)\s")
_WISH_RE = re.compile(
    r"von vorteil|vorteilhaft|wünschenswert|idealerweise|im idealfall|optional|nice to have|(?:ein|a) plus"
    r"|preferred|bevorzugt|wäre schön|kein muss|gern(?:e)? gesehen|un atout|souhaité|бажано|перевага"
)
_NOT_BEFORE_RE = re.compile(r"(?:\bkeine?[nrs]?|\bohne|\bno|\bnot|\bnicht|без|не)\s+(?:[\w-]+\s+){0,2}$")
_NOT_AFTER_RE = re.compile(
    r"^[\w-]*\s+(?:[\w-]+\s+){0,2}(?:nicht|not|не)\s+(?:zwingend\s+|unbedingt\s+|strictly\s+)?"
    r"(?:erforderlich|nötig|notwendig|vorausgesetzt|required|needed|necessary|потрібн|обов)"
)


def _sentences(text: str) -> list[str]:
    parts = _SENTENCE_RE.split(_ABBREVIATION_RE.sub(r"\1", fold(text)))
    return [part.strip()[:600] for part in parts if part.strip()]


def _clause(sentence: str, position: int) -> str:
    start, end = 0, len(sentence)
    for cut in _CLAUSE_RE.finditer(sentence):
        if cut.end() <= position:
            start = cut.end()
        elif cut.start() >= position:
            end = cut.start()
            break
    return sentence[start:end]


# ---------------------------------------------------------------- German level

_LANGUAGE_RE = re.compile(
    r"(?<!\w)(?:(?P<de>deutsch(?=kenntn|sprach|niveau|\W|$)|deutsche[nr]? sprache|german(?!y)|allemand(?!e)|німецьк)"
    r"|(?P<en>englisch|english|anglais|англійськ)|(?P<fr>französisch|french|français|французьк)"
    r"|(?P<it>italienisch|italian|italiano|italien(?!\w)|італійськ)"
    r"|(?P<other>spanisch|spanish|portugiesisch|türkisch|turkish|polnisch|ukrainisch|ukrainian|russisch|arabisch"
    r"|kroatisch|serbisch|rumänisch|ungarisch|slowakisch|tschechisch|українськ|schweizerdeutsch|mundart))"
)
_JOIN_RE = re.compile(r"[\w-]*\s*(?:,|/|&|\+|und|and|sowie|та|і)\s*")
_EITHER_RE = re.compile(r"[\w-]*\s*(?:oder|or|або|bzw)\s*")
_LEVEL_RE = re.compile(r"(?<![\w-])([abc][12])(?!\w|-?\s*(?:führerschein|ausweis))")
_NOT_A_LANGUAGE_LEVEL_RE = re.compile(
    r"(?:klasse|kategorie|kat|führerschein|ausweis|fahrausweis|bewilligung|permit|gruppe|stufe|licen[cs]e)\W*"
    r"(?:[a-z]\d?e?\W+(?:und |oder )?){0,4}$"
)
_NO_GERMAN_RE = re.compile(
    r"(?:keine?|ohne)\s+(?:deutsch\w*|german)(?=[^,]{0,60}(?:erforderlich|nötig|notwendig|voraus|möglich|needed|required|problem))"
    r"|deutsch(?:kenntnisse)?\s+(?:[\w-]+\s+){0,2}nicht\s+(?:zwingend\s+|unbedingt\s+)?(?:erforderlich|nötig|notwendig|voraus)"
    r"|no german (?:language )?(?:skills |knowledge )?(?:is |are )?(?:needed|required|necessary)"
    r"|german (?:\w+ ){0,3}not (?:strictly )?(?:required|needed|necessary)"
    r"|німецька не (?:потрібна|обов)|без (?:знання )?німецької"
)
# From strong to weak: "sehr gute" holds "gute".
_LEVEL_WORDS = (
    ("c2", re.compile(r"muttersprach\w*|native|рідна")),
    (
        "c1",
        re.compile(
            r"sehr gute?[nrsm]?|fliessend\w*|verhandlungssicher\w*|stilsicher\w*|ausgezeichnet\w*|hervorragend\w*"
            r"|perfekt\w*|exzellent\w*|einwandfrei\w*|fluent|excellent|very good|вільн\w*"
        ),
    ),
    ("b1", re.compile(r"(?<!\w)gute?[nrsm]?(?!\w)|solide\w*|konversationssicher\w*|(?<!\w)good(?!\w)|хорош\w*|добр\w*")),
    ("a2", re.compile(r"grundkenntnis\w*|einfache\w*|elementar\w*|(?<!\w)basic\w*|базов\w*")),
)


@dataclass
class _Languages:
    """Languages named together: "Deutsch und Englisch" is one group."""

    start: int
    end: int
    codes: set[str]
    german_at: int | None
    either: bool = False  # "Deutsch oder Englisch": one of them is enough

    @property
    def asks_german(self) -> bool:
        return self.german_at is not None and not (self.either and len(self.codes) > 1)


def _languages_in(sentence: str) -> list[_Languages]:
    groups: list[_Languages] = []
    for match in _LANGUAGE_RE.finditer(sentence):
        code = str(match.lastgroup)
        between = sentence[groups[-1].end : match.start()] if groups else ""
        choice = bool(_EITHER_RE.fullmatch(between))
        if groups and (choice or _JOIN_RE.fullmatch(between)):
            last = groups[-1]
            last.end, last.either = match.end(), last.either or choice
            last.codes.add(code)
        else:
            last = _Languages(match.start(), match.end(), {code}, None)
            groups.append(last)
        if code == "de" and last.german_at is None:
            last.german_at = match.start()
    return groups


def _stated_level(sentence: str) -> str | None:
    groups = _languages_in(sentence)
    if not any(group.asks_german for group in groups):
        return None
    found: list[str] = []
    for level in _LEVEL_RE.finditer(sentence):
        before = [group for group in groups if group.end <= level.start()]
        after = [group for group in groups if group.start >= level.end()]
        owner = before[-1] if before and level.start() - before[-1].end <= 60 else None
        # "Englisch C1 und mindestens B2 in Deutsch"
        if after and re.fullmatch(r"\W*(?:niveau|level)?\s*(?:in|auf|im)\s+", sentence[level.end() : after[0].start]):
            owner = after[0]
        if owner is None and not before and after and after[0].start - level.end() <= 60:
            owner = after[0]
        if (
            owner is None
            or not owner.asks_german
            or _NOT_A_LANGUAGE_LEVEL_RE.search(sentence[max(0, level.start() - 40) : level.start()])
            or _WISH_RE.search(_clause(sentence, level.start()))
        ):
            continue
        found.append(level[1])
    return min(found, key=GERMAN_LEVELS.index) if found else None


def _guessed_level(sentence: str) -> str | None:
    sentence = re.sub(r"gute?[nrs]? bis sehr gute?[nrs]?", "gute", sentence)
    groups = _languages_in(sentence)
    if not any(group.asks_german for group in groups):
        return None
    for level, pattern in _LEVEL_WORDS:
        for word in pattern.finditer(sentence):
            near = min(
                groups,
                key=lambda group: group.start - word.end() if group.start >= word.end() else word.start() - group.end,
            )
            ahead = near.start >= word.end()
            gap = sentence[word.end() : near.start] if ahead else sentence[near.end : word.start()]
            if (
                not near.asks_german
                or len(gap) > (45 if ahead else 25)
                or (ahead and re.search(r"[,;:]", gap))
                or re.search(r"\b(?:keine?[nr]?|nicht)\s+$", sentence[: word.start()])
                or _WISH_RE.search(_clause(sentence, near.german_at or 0))
            ):
                continue
            return level
    return None


def german_level(text: str | None) -> tuple[str | None, bool]:
    """(level, stated). stated: the text names a level or says that no German is needed."""
    sentences = _sentences(text or "")
    for sentence in sentences:
        if _NO_GERMAN_RE.search(sentence):
            return "none", True
    for sentence in sentences:
        if level := _stated_level(sentence):
            return level, True
    for sentence in sentences:
        if level := _guessed_level(sentence):
            return level, False
    return None, False


# ---------------------------------------------------------------- requirements

_OFFER_RE = re.compile(
    r"wir bieten|bieten wir|unser angebot|benefits|deine vorteile|ihre vorteile|erwartet dich|erwartet sie"
    r"|we offer|nous offrons"
)
_ASK_RE = re.compile(
    r"profil|anforderung|mitbring|bringst|qualifikation|voraussetzung|aufgaben|du hast|sie haben|requirements|your|skills"
)


def requirement_codes(text: str | None) -> list[dict[str, Any]]:
    """[{"code", "wish", "group"}]. Requirements with the same group number: one of them is enough."""
    found: dict[str, dict[str, Any]] = {}
    groups = 0
    offer = False
    for sentence in _sentences(text or ""):
        if len(sentence) <= 70 and (_OFFER_RE.search(sentence) or _ASK_RE.search(sentence)):
            offer = bool(_OFFER_RE.search(sentence))
        if offer:
            continue
        hits: list[tuple[int, int, str]] = []
        for item in requirements().values():
            skip = [span.span() for span in item.unless.finditer(sentence)] if item.unless else []
            for match in item.pattern.finditer(sentence):
                if any(start < match.end() and match.start() < end for start, end in skip):
                    continue
                word_start = match.start() - len(re.search(r"[\w-]*$", sentence[: match.start()])[0])
                if _NOT_BEFORE_RE.search(sentence[:word_start]) or _NOT_AFTER_RE.search(sentence[match.end() :]):
                    continue
                hits.append((match.start(), match.end(), item.code))
                break
        hits.sort()
        wish = bool(_WISH_RE.search(sentence))
        numbers: dict[str, int] = {}
        for (_, end, first), (start, _, second) in zip(hits, hits[1:], strict=False):
            between = sentence[end:start] if start > end else ""
            if first != second and re.search(r"(?<!\w)(?:oder|or|bzw|або|ou)(?!\w)", between) and "," not in between:
                if first not in numbers:
                    groups += 1
                    numbers[first] = groups
                numbers[second] = numbers[first]
        for _, _, code in hits:
            row = {"code": code, "wish": wish, "group": numbers.get(code)}
            known = found.get(code)
            # The strictest mention counts: asked, asked with an alternative, wished.
            if known is None or (row["wish"], row["group"] is not None) < (known["wish"], known["group"] is not None):
                found[code] = row
    return [found[code] for code in requirements() if code in found]


_PERMIT_RE = re.compile(
    r"(?:(?i:\b\w*bewilligung|\bpermit|\bpermis de (?:séjour|travail)|(?<!\w)ausweis))\s*[:(]?\s*"
    r"((?:[BCSLGF](?!\w)(?:\s*[,/]\s*|\s+(?:oder|und|or|and|ou|et)\s+)?){1,6})"
)
_NO_EXPERIENCE = compile_words(
    ["ohne erfahrung", "ohne berufserfahrung", "ohne vorkenntnisse", "keine erfahrung", "keine berufserfahrung",
     "keine vorkenntnisse", "quereinsteig", "quereinstieg", "no experience", "débutant", "sans expérience", "без досвіду"]
)
_WORKLOAD_RE = re.compile(r"(?<!\d)(\d{2,3})\s*%?\s*(?:-|–|bis)\s*(\d{2,3})\s*%|(?<!\d)(\d{2,3})\s*%")
_REMOTE_RE = re.compile(r"(?<!\w)(?:remote|home[ -]?office|télétravail|віддален)")
_HYBRID_RE = re.compile(r"(?<!\w)hybrid")


def permits(text: str) -> list[str]:
    codes = "".join(match[1] for match in _PERMIT_RE.finditer(text))
    return [code for code in "BCSLGF" if re.search(rf"(?<!\w){code}(?!\w)", codes)]


def languages(text: str) -> list[str]:
    found = {match.lastgroup for match in _LANGUAGE_RE.finditer(fold(text))}
    return [code for code in ("de", "fr", "it", "en") if code in found]


def workplace(text: str) -> str | None:
    low = fold(text)
    if _HYBRID_RE.search(low):
        return "hybrid"
    return "remote" if _REMOTE_RE.search(low) else ("on_site" if text.strip() else None)


# ---------------------------------------------------------------- application address

_EMAIL_RE = re.compile(r"(?<![\w.+-])[A-Za-z0-9][A-Za-z0-9._%+-]{0,63}@[A-Za-z0-9-]{1,63}(?:\.[A-Za-z0-9-]{1,63}){1,5}")
_APPLY_HINTS = ("bewerb", "unterlagen", "lebenslauf", "cv", "dossier", "apply", "send", "candidat", "postul", "резюме")
_NOT_FOR_APPLYING = ("datenschutz", "privacy", "dsb", "dpo", "noreply", "no-reply", "donotreply", "support")
_EMAIL = TypeAdapter(EmailStr)


def valid_email(value: str) -> str | None:
    """Lower case and checked like the address of an account, or None."""
    try:
        address = str(_EMAIL.validate_python(value.strip())).lower()
    except ValidationError:
        return None
    return address if len(address) <= 254 else None


def apply_email(text: str | None) -> str | None:
    """An address counts only if the text around it speaks about applying."""
    for paragraph in re.split(r"\n\s*\n", text or ""):
        for match in _EMAIL_RE.finditer(paragraph):
            before = paragraph[max(0, match.start() - 160) : match.start()]
            around = fold(f"{before} {paragraph[match.end() : match.end() + 80]}")
            if match[0].lower().startswith(_NOT_FOR_APPLYING):
                continue
            if any(re.search(rf"(?<!\w){hint}", around) for hint in _APPLY_HINTS) and (
                address := valid_email(match[0].rstrip("."))
            ):
                return address
    return None


# ---------------------------------------------------------------- all together

_FORM_SOURCES = {"personio", "recruitee", "greenhouse", "lever"}


def apply_kind(job: Job) -> str:
    if job.employer_id or job.source == "sweezy":
        return "in_app" if (job.apply_url or "").startswith("sweezy://") else "website"
    return "form" if job.source.partition(":")[0] in _FORM_SOURCES else "website"


def derive(job: Job) -> None:
    """Fill every column that is read out of the text. Called when a vacancy is stored, created,
    edited and approved, and by the worker for rows with an older DERIVED_VERSION."""
    body = job.description or job.snippet or ""
    text = f"{job.title}\n{body}"
    own = bool(job.employer_id) or job.source == "sweezy"
    job.occupation = occupation(job.title)
    job.german_level, job.german_level_stated = german_level(text)
    codes = requirement_codes(text)
    job.requirement_codes = codes
    job.apply_kind = apply_kind(job)
    job.apply_email = None if own else apply_email(body)
    if not own:
        # The employer of a Sweezy vacancy has answered these in the form.
        hard = {row["code"] for row in codes if not row["wish"] and row["group"] is None}
        job.degree_required = "degree" in hard
        job.recognition_required = "recognition" in hard
        job.no_experience_required = bool(_NO_EXPERIENCE.search(fold(text)))
        job.permit_requirements = permits(text)
        job.languages = languages(text)
        job.workplace_type = job.workplace_type or workplace(text)
        if job.workload_max is None and (share := _WORKLOAD_RE.search(job.title)):
            low, high = int(share[1] or share[3]), int(share[2] or share[3])
            if 5 <= low <= high <= 100:
                job.workload_min, job.workload_max = low, high
        if job.source == "jooble" and (named := country_of(job.location)):
            job.country = named
        job.canton = region_code(job.country, job.location) or (
            job.canton if job.source.startswith("recruitee:") else None
        )
    job.derived_version = DERIVED_VERSION
