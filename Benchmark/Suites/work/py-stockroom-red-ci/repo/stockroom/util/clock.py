"""The time stockroom stamps movements with. One place reads the system clock, so tests can freeze it:

    with clock.frozen(datetime(2026, 3, 14, 9, 30, tzinfo=timezone.utc)):
        ...
"""

from __future__ import annotations

import contextlib
from datetime import datetime, timezone
from typing import Iterator, Optional

_frozen: Optional[datetime] = None


def now() -> datetime:
    """The current time, in UTC, to the second."""
    current = _frozen if _frozen is not None else datetime.now(timezone.utc)
    return current.astimezone(timezone.utc).replace(microsecond=0)


@contextlib.contextmanager
def frozen(at: datetime) -> Iterator[datetime]:
    """Makes now() return ``at`` (an aware datetime) until the block ends."""
    global _frozen
    if at.tzinfo is None:
        raise ValueError("frozen() needs an aware datetime")
    previous = _frozen
    _frozen = at
    try:
        yield at
    finally:
        _frozen = previous
