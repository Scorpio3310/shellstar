"""The rules of the stockroom: what may be received, shipped, moved, adjusted and counted, how lots are picked,
how costs move, what needs reordering and from whom, and how stock travels between warehouses. Each public
function runs in one transaction."""

from __future__ import annotations
