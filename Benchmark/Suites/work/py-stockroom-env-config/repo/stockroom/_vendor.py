"""Makes the vendored libraries in vendor/ importable. stockroom has no dependencies to install: what it needs
beyond the standard library is copied into vendor/ and must not be edited there."""

from __future__ import annotations

import os
import sys

VENDOR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "vendor")

if VENDOR not in sys.path:
    sys.path.insert(0, VENDOR)
