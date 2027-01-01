from __future__ import annotations

import json

from ..core.config import get_settings
from ..core.database import SessionLocal
from ..core.logging import get_logger
from ..models.event_listing import EventListing

log = get_logger(module="events_moderation")

OPENAI_TIMEOUT_SECONDS = 25


def moderate_event_listing(event_id: str) -> tuple[str, str | None]:
    """Runs in a thread. Without a clear answer the event stays pending and waits for an administrator."""
    settings = get_settings()
    if not settings.OPENAI_API_KEY:
        return ("pending", None)

    with SessionLocal() as db:
        event = db.get(EventListing, event_id)
    if not event:
        return ("pending", None)

    country_names = {"CH": "Швейцарії", "DE": "Німеччині", "AT": "Австрії"}
    country_name = country_names.get((event.country_code or "CH").upper(), "обраній країні")
    prompt = f"""
Перевір подію для дошки спільноти іммігрантів у {country_name}.

Назва: {event.title}
Опис: {event.description}
Категорія: {event.category}
Місто: {event.city}
Адреса: {event.address}
Організатор: {event.organizer_name}

Відхили якщо:
- спам або нерелевантна реклама
- шахрайство або підозрілий контент
- ненависницький або образливий контент
- незаконна подія або небезпечний контент
- подія нерелевантна для життя, інтеграції або спільноти у {country_name}

Відповідь тільки JSON:
{{"decision":"approved"|"rejected","reason":"..."|null}}
""".strip()

    # No database connection is held while the AI answers.
    try:
        from openai import OpenAI

        client = OpenAI(api_key=settings.OPENAI_API_KEY, timeout=OPENAI_TIMEOUT_SECONDS, max_retries=1)
        response = client.responses.create(store=False, model="gpt-4.1-mini", input=prompt)
        data = json.loads(getattr(response, "output_text", "") or "")
        decision, reason = data.get("decision"), data.get("reason")
    except Exception as exc:
        log.warning("event_moderation_failed", event_id=event_id, error=str(exc)[:300])
        return ("pending", None)
    if decision not in {"approved", "rejected"}:
        return ("pending", None)

    with SessionLocal() as db:
        event = db.get(EventListing, event_id)
        # An administrator may have decided in the meantime.
        if event is None or event.status != "pending":
            return ("pending", None)
        event.status = decision
        event.rejection_reason = reason if decision == "rejected" else None
        db.commit()
        return (decision, event.rejection_reason)
