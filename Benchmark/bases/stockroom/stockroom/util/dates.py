"""Dates and timestamps. The database keeps timestamps as ISO 8601 text in UTC with a Z ("2026-03-14T09:30:00Z"),
which sorts in time order as text."""

from __future__ import annotations

from datetime import date, datetime, time, timedelta, timezone

from ..errors import ValidationError

STAMP = "%Y-%m-%dT%H:%M:%SZ"


def stamp(at: datetime) -> str:
    """A timestamp as the database keeps it."""
    if at.tzinfo is None:
        raise ValueError("timestamps are aware datetimes")
    return at.astimezone(timezone.utc).strftime(STAMP)


def parse_stamp(text: str) -> datetime:
    """A timestamp read back from the database."""
    return datetime.strptime(text, STAMP).replace(tzinfo=timezone.utc)


def parse_date(text: str, field: str = "date") -> date:
    """A calendar date given on the command line: 2026-03-14, or "today" or "yesterday"."""
    from . import clock

    cleaned = text.strip().lower()
    if cleaned == "today":
        return clock.now().date()
    if cleaned == "yesterday":
        return clock.now().date() - timedelta(days=1)
    try:
        return datetime.strptime(cleaned, "%Y-%m-%d").date()
    except ValueError:
        raise ValidationError("not a date (YYYY-MM-DD): %r" % text, field)


def start_of(day: date) -> str:
    """The first timestamp of a day, for "since" filters."""
    return stamp(datetime.combine(day, time(0, 0), tzinfo=timezone.utc))


def end_of(day: date) -> str:
    """The first timestamp after a day, for "until" filters, which include the whole day."""
    return stamp(datetime.combine(day + timedelta(days=1), time(0, 0), tzinfo=timezone.utc))


def display(text: str, date_format: str = "%Y-%m-%d") -> str:
    """A database timestamp for people: the date in ``date_format`` and the time to the minute."""
    at = parse_stamp(text)
    return "%s %s" % (at.strftime(date_format), at.strftime("%H:%M"))


def days_between(earlier: date, later: date) -> int:
    return (later - earlier).days
