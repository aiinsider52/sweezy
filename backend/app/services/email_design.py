"""
Look and wording of the transactional emails.

Mail programs are not browsers: layout is tables, every style that matters is inline, and the
<style> block only adds dark colours and phone spacing. Pictures travel inside the message, so
they show without "load remote images" and do not depend on any website being reachable.
"""

from __future__ import annotations

import base64
import html
from dataclasses import dataclass
from datetime import date, datetime
from functools import lru_cache
from pathlib import Path
from zoneinfo import ZoneInfo

ASSETS = Path(__file__).resolve().parent.parent / "data" / "email"
SUPPORT_EMAIL = "support@sweezy.world"
LANGUAGES = ("uk", "en", "de")

FONT = "-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif"
INK = "#111110"
LIME = "#C7FF05"


@dataclass(frozen=True)
class Mail:
    subject: str
    text: str
    html: str
    images: tuple[str, ...]


@dataclass(frozen=True)
class _Copy:
    subject: str
    heading: str
    intro: str
    ignore: str


_VERIFICATION = {
    "uk": _Copy(
        "{code} — код підтвердження Sweezy",
        "Підтвердьте вашу пошту",
        "Введіть цей код у додатку Sweezy, і ваш акаунт готовий.",
        "Не створювали акаунт у Sweezy? Просто проігноруйте цей лист.",
    ),
    "en": _Copy(
        "{code} is your Sweezy code",
        "Confirm your email",
        "Enter this code in the Sweezy app and your account is ready.",
        "Didn’t create a Sweezy account? You can ignore this email.",
    ),
    "de": _Copy(
        "{code} ist dein Sweezy-Code",
        "Bestätige deine E\u2011Mail",
        "Gib diesen Code in der Sweezy-App ein, und dein Konto ist bereit.",
        "Du hast kein Sweezy-Konto erstellt? Dann ignoriere diese E-Mail einfach.",
    ),
}

_PASSWORD_RESET = {
    "uk": _Copy(
        "{code} — код для нового пароля Sweezy",
        "Новий пароль",
        "Введіть цей код у додатку Sweezy, щоб встановити новий пароль.",
        "Не просили змінити пароль? Проігноруйте цей лист, старий пароль діє далі.",
    ),
    "en": _Copy(
        "{code} is your code for a new Sweezy password",
        "Set a new password",
        "Enter this code in the Sweezy app to choose a new password.",
        "Didn’t ask for a new password? Ignore this email, your old password still works.",
    ),
    "de": _Copy(
        "{code} ist dein Code für ein neues Sweezy-Passwort",
        "Neues Passwort",
        "Gib diesen Code in der Sweezy-App ein, um ein neues Passwort festzulegen.",
        "Du wolltest kein neues Passwort? Ignoriere diese E-Mail, dein altes gilt weiter.",
    ),
}

_EXPIRY = {
    "uk": "Код дійсний {} хвилин",
    "en": "Valid for {} minutes",
    "de": "{} Minuten gültig",
}

_KEEP_SECRET = {
    "uk": "Нікому не показуйте цей код. Команда Sweezy ніколи його не попросить.",
    "en": "Don’t share this code with anyone. The Sweezy team will never ask for it.",
    "de": "Zeig diesen Code niemandem. Das Sweezy-Team fragt nie danach.",
}

_APPLICATION = {
    "uk": _Copy(
        "Нова заявка на «{title}»",
        "У вас нова заявка",
        "CV і лист кандидата чекають у Sweezy. Відкрийте «Робота», далі «Для роботодавців».",
        "Дані кандидата ми поштою не надсилаємо, вони є тільки в додатку.",
    ),
    "en": _Copy(
        'New application for "{title}"',
        "You have a new application",
        'The CV and letter are waiting in Sweezy. Open "Jobs", then "For employers".',
        "We never send candidate details by email. They stay in the app.",
    ),
    "de": _Copy(
        "Neue Bewerbung für «{title}»",
        "Du hast eine neue Bewerbung",
        "CV und Brief liegen in Sweezy bereit. Öffne «Arbeit», dann «Für Firmen».",
        "Angaben zur Person verschicken wir nie per E-Mail. Sie bleiben in der App.",
    ),
}

_FOOTER = {
    "uk": ("Питання? Напишіть нам:", "Швейцарія, Німеччина, Австрія"),
    "en": ("Questions? Write to us:", "Switzerland, Germany, Austria"),
    "de": ("Fragen? Schreib uns:", "Schweiz, Deutschland, Österreich"),
}


def language(value: str | None) -> str:
    """The app sends its own language; older versions send nothing and keep Ukrainian."""
    code = (value or "").strip().lower().replace("_", "-").split("-")[0]
    return code if code in LANGUAGES else "uk"


def is_festive(day: date) -> bool:
    """Same dates as FestiveSeason in the app: 1 December to 7 January."""
    return day.month == 12 or (day.month == 1 and day.day <= 7)


def _today() -> date:
    return datetime.now(ZoneInfo("Europe/Zurich")).date()


def _hero(scene: str, day: date | None) -> str:
    return f"{scene}-winter.jpg" if is_festive(day or _today()) else f"{scene}.jpg"


@lru_cache(maxsize=16)
def _encoded(name: str) -> str:
    return base64.b64encode((ASSETS / name).read_bytes()).decode("ascii")


def attachments(images: tuple[str, ...]) -> list[dict[str, str]]:
    """Inline pictures in the form Resend expects; the HTML refers to them as cid:<name>."""
    return [
        {"filename": name, "content": _encoded(name), "content_id": name, "content_type": "image/jpeg"}
        for name in images
    ]


_STYLE = """
:root{color-scheme:light dark;supported-color-schemes:light dark}
a[x-apple-data-detectors]{color:inherit!important;text-decoration:none!important}
@media (max-width:480px){.pad{padding-left:24px!important;padding-right:24px!important}.h1{font-size:27px!important}.code{font-size:40px!important}}
@media (prefers-color-scheme:dark){.page{background:#0e0f0d!important}.card{background:#1b1d19!important}.ink{color:#f5f6f2!important}.soft{color:#b4b8b0!important}.quiet{background:#262922!important}}
""".strip()


def _document(*, lang: str, heading: str, preview: str, intro: str, hero: str, panel: str, notes: list[str]) -> str:
    question, countries = _FOOTER[lang]
    notes_html = "".join(
        f'<p class="soft" style="margin:0 0 8px;font-size:14px;line-height:21px;color:#5c615a;">{html.escape(note)}</p>'
        for note in notes
    )
    # The invisible padding stops inboxes from appending body text to the preview line.
    padding = "&#847;&zwnj;&nbsp;" * 60
    return f"""<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="supported-color-schemes" content="light dark">
<meta name="format-detection" content="telephone=no,date=no,address=no,email=no,url=no">
<title>{html.escape(heading)}</title>
<style>{_STYLE}</style>
</head>
<body class="page" style="margin:0;padding:0;background:#eff1ec;">
<div style="display:none;max-height:0;overflow:hidden;opacity:0;">{html.escape(preview)}{padding}</div>
<table role="presentation" class="page" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#eff1ec;font-family:{FONT};">
<tr><td align="center" style="padding:28px 12px 36px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:560px;">
<tr><td style="padding:0 8px 18px;">
<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
<td style="padding-right:12px;"><img src="cid:icon.jpg" width="44" height="44" alt="" style="display:block;border:0;border-radius:11px;"></td>
<td class="ink" style="font-size:21px;line-height:26px;font-weight:700;letter-spacing:-0.3px;color:{INK};">Sweezy</td>
</tr></table>
</td></tr>
<tr><td class="card" style="background:#ffffff;border-radius:28px;overflow:hidden;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
<tr><td style="font-size:0;line-height:0;"><img src="cid:{hero}" width="560" alt="" style="display:block;width:100%;max-width:560px;height:auto;border:0;border-radius:28px 28px 0 0;"></td></tr>
<tr><td class="pad" style="padding:32px 40px 0;">
<h1 class="h1 ink" style="margin:0 0 10px;font-size:32px;line-height:1.15;font-weight:700;letter-spacing:-0.6px;color:{INK};">{html.escape(heading)}</h1>
<p class="soft" style="margin:0;font-size:17px;line-height:25px;color:#40443e;">{html.escape(intro)}</p>
</td></tr>
<tr><td class="pad" style="padding:24px 40px 0;">{panel}</td></tr>
<tr><td class="pad" style="padding:24px 40px 26px;">{notes_html}</td></tr>
</table>
</td></tr>
<tr><td class="soft" align="center" style="padding:24px 16px 0;font-size:13px;line-height:20px;color:#6a6f67;">
{html.escape(question)} <a class="ink" href="mailto:{SUPPORT_EMAIL}" style="color:{INK};text-decoration:underline;">{SUPPORT_EMAIL}</a><br>{html.escape(countries)}
</td></tr>
</table>
</td></tr>
</table>
</body>
</html>"""


def _code_panel(code: str, expiry: str) -> str:
    # One run of text, not a box per digit: it must copy and autofill as a single number.
    return (
        '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>'
        f'<td align="center" bgcolor="{LIME}" style="background:{LIME};border-radius:20px;padding:24px 12px 20px;">'
        f'<div class="code" style="font-size:46px;line-height:52px;font-weight:700;letter-spacing:9px;'
        f'padding-left:9px;color:{INK};font-variant-numeric:tabular-nums;">{html.escape(code)}</div>'
        f'<div style="padding-top:6px;font-size:14px;line-height:20px;color:#2f3a08;">{html.escape(expiry)}</div>'
        "</td></tr></table>"
    )


def _title_panel(title: str) -> str:
    return (
        '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr>'
        '<td class="quiet" style="background:#eff1ec;border-radius:16px;padding:20px 22px;">'
        f'<div class="ink" style="font-size:19px;line-height:26px;font-weight:600;color:{INK};">{html.escape(title)}</div>'
        "</td></tr></table>"
    )


def _code_mail(copy: _Copy, lang: str, scene: str, code: str, minutes: int, day: date | None) -> Mail:
    expiry = _EXPIRY[lang].format(minutes)
    hero = _hero(scene, day)
    notes = [_KEEP_SECRET[lang], copy.ignore]
    return Mail(
        subject=copy.subject.format(code=code),
        text=_plain(lang, copy.heading, copy.intro, code, f"{expiry}.", *notes),
        html=_document(
            lang=lang,
            heading=copy.heading,
            preview=f"{expiry}. {copy.intro}",
            intro=copy.intro,
            hero=hero,
            panel=_code_panel(code, expiry),
            notes=notes,
        ),
        images=("icon.jpg", hero),
    )


def _plain(lang: str, *parts: str) -> str:
    return "\n\n".join([*parts, f"{_FOOTER[lang][0]} {SUPPORT_EMAIL}"]) + "\n"


def verification(code: str, minutes: int, lang: str, day: date | None = None) -> Mail:
    lang = language(lang)
    return _code_mail(_VERIFICATION[lang], lang, "welcome", code, minutes, day)


def password_reset(code: str, minutes: int, lang: str, day: date | None = None) -> Mail:
    lang = language(lang)
    return _code_mail(_PASSWORD_RESET[lang], lang, "password", code, minutes, day)


def new_application(job_title: str, lang: str, day: date | None = None) -> Mail:
    lang = language(lang)
    copy = _APPLICATION[lang]
    title = " ".join(job_title.split())[:120]
    hero = "application.jpg"
    return Mail(
        subject=copy.subject.format(title=title),
        text=_plain(lang, copy.heading, title, copy.intro, copy.ignore),
        html=_document(
            lang=lang,
            heading=copy.heading,
            preview=title,
            intro=copy.intro,
            hero=hero,
            panel=_title_panel(title),
            notes=[copy.ignore],
        ),
        images=("icon.jpg", hero),
    )
