"""stockroom's settings: the schema of every setting and the loader that reads them."""

from __future__ import annotations

from .loader import Config, defaults, load

__all__ = ["Config", "defaults", "load"]
