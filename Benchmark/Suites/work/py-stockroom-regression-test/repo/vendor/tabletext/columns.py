"""A table's columns: a name, a title for the header, how cells are aligned, formatted and clipped."""

from __future__ import annotations

from .errors import ColumnError
from .formats import ELLIPSIS, cell_text, clip, is_number, single_line

ALIGNMENTS = ("left", "right", "center")


class Column:
    """One column of a table.

    ``name``
        How rows given as mappings name the column's value. Must be a non-empty string.
    ``title``
        What the header shows. Defaults to the name.
    ``align``
        ``"left"``, ``"right"`` or ``"center"``. ``None`` (the default) aligns a column right when every value in
        it that is not ``None`` is a number, and left otherwise.
    ``format``
        A format spec for ``format()`` (``".2f"``) or a callable from value to text. See ``tabletext.formats``.
    ``max_width``
        The most characters a cell may take, the ellipsis included. ``None`` means no limit. The header is never
        clipped.
    ``ellipsis``
        What ends a clipped cell. ``"…"`` by default.
    """

    __slots__ = ("name", "title", "align", "format", "max_width", "ellipsis")

    def __init__(self, name, *, title=None, align=None, format=None, max_width=None, ellipsis=ELLIPSIS):
        if not isinstance(name, str) or not name:
            raise ColumnError("a column needs a name")
        if align is not None and align not in ALIGNMENTS:
            raise ColumnError("column %r: unknown alignment %r (use %s)" % (name, align, ", ".join(ALIGNMENTS)))
        if format is not None and not (isinstance(format, str) or callable(format)):
            raise ColumnError("column %r: format must be a format spec or a callable" % name)
        if max_width is not None:
            if not isinstance(max_width, int) or isinstance(max_width, bool) or max_width < 1:
                raise ColumnError("column %r: max_width must be a positive int" % name)
            if max_width <= len(ellipsis):
                raise ColumnError("column %r: max_width %d leaves no room beside the ellipsis" % (name, max_width))
        self.name = name
        self.title = name if title is None else str(title)
        self.align = align
        self.format = format
        self.max_width = max_width
        self.ellipsis = ellipsis

    def __repr__(self):
        return "Column(%r)" % self.name

    def text(self, value):
        """A cell's text: formatted, on one line, clipped to the column's width."""
        return clip(single_line(cell_text(value, self.format)), self.max_width, self.ellipsis)

    def full_text(self, value):
        """A cell's text without clipping, as CSV output takes it."""
        return single_line(cell_text(value, self.format))

    def alignment(self, values):
        """The alignment the column renders with, given its raw values."""
        if self.align is not None:
            return self.align
        present = [value for value in values if value is not None]
        if present and all(is_number(value) for value in present):
            return "right"
        return "left"


def as_column(spec):
    """A Column from a Column or a name."""
    if isinstance(spec, Column):
        return spec
    if isinstance(spec, str):
        return Column(spec)
    raise ColumnError("a column is a Column or a name, not %s" % type(spec).__name__)
