from __future__ import annotations

import calendar
from datetime import datetime, time, timedelta, timezone

from ..models.swiss_moment import SwissMoment

_MONTHS_BETWEEN = {"yearly": 12, "quarterly": 3}
# A window that ends at midnight UTC is over before its last day begins. 20:00 UTC is still the same day in
# Switzerland, Germany and Austria, in summer and in winter.
_END_OF_DAY = time(20, 0)


def _utc(value: datetime) -> datetime:
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def _later(value: datetime, months: int) -> datetime:
    index = value.year * 12 + value.month - 1 + months
    year, month = index // 12, index % 12 + 1
    last_day = calendar.monthrange(year, month)[1]
    # The end of a month stays one: 28 February becomes the 29th in a leap year.
    if value.day == calendar.monthrange(value.year, value.month)[1]:
        return value.replace(year=year, month=month, day=last_day)
    return value.replace(year=year, month=month, day=min(value.day, last_day))


def current_window(moment: SwissMoment, now: datetime) -> tuple[datetime, datetime]:
    """The window of a moment that is open or comes next. Only the first one is stored; those that come
    back every year or quarter are worked out from it. One that happens once keeps its dates."""
    now = _utc(now)
    starts, ends = _utc(moment.starts_at), _utc(moment.ends_at)
    if ends.time() == time(0, 0):
        ends = datetime.combine(ends.date(), _END_OF_DAY, tzinfo=ends.tzinfo)
    step = _MONTHS_BETWEEN.get(moment.recurrence)
    if step is None or ends >= now:
        return starts, ends
    passed = (now.year - ends.year) * 12 + now.month - ends.month
    months = max(step, passed // step * step)
    while _later(ends, months) < now:
        months += step
    return _later(starts, months), _later(ends, months)


def opens_within(moment: SwissMoment, now: datetime, horizon: timedelta) -> tuple[datetime, datetime] | None:
    starts, ends = current_window(moment, now)
    now = _utc(now)
    return (starts, ends) if ends >= now and starts <= now + horizon else None
