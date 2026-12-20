"""The `stock` command line. ``main(argv)`` runs one command and returns its exit status."""

from __future__ import annotations

from .app import build_parser, main

__all__ = ["build_parser", "main"]
