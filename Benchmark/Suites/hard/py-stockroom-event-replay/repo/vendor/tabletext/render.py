"""Rendering a Table as text in one of the styles.

``simple``
    The header, a rule of dashes under each column, then the rows; columns two spaces apart.
``grid``
    Every cell boxed with ``+``, ``-`` and ``|``; ``=`` under the header.
``markdown``
    A GitHub-flavoured Markdown table, with ``:`` marking right and centered columns.

Lines never end in spaces, and the text never ends in a newline: the caller decides how it ends.
"""

from __future__ import annotations

from .errors import StyleError, TableError
from .table import Table

GAP = "  "


def _pad(text, width, align):
    if align == "right":
        return text.rjust(width)
    if align == "center":
        return text.center(width)
    return text.ljust(width)


def _widths(titles, cells):
    widths = [len(title) for title in titles]
    for row in cells:
        for index, text in enumerate(row):
            if len(text) > widths[index]:
                widths[index] = len(text)
    return widths


def _simple(titles, cells, alignments, widths):
    lines = [GAP.join(_pad(title, width, align) for title, width, align in zip(titles, widths, alignments))]
    lines.append(GAP.join("-" * width for width in widths))
    for row in cells:
        lines.append(GAP.join(_pad(text, width, align) for text, width, align in zip(row, widths, alignments)))
    return [line.rstrip() for line in lines]


def _grid(titles, cells, alignments, widths):
    def rule(char):
        return "+" + "+".join(char * (width + 2) for width in widths) + "+"

    def line(values):
        return "|" + "|".join(" " + _pad(text, width, align) + " "
                              for text, width, align in zip(values, widths, alignments)) + "|"

    lines = [rule("-"), line(titles), rule("=")]
    for row in cells:
        lines.append(line(row))
        lines.append(rule("-"))
    if not cells:
        lines[-1] = rule("-")
    return lines


def _markdown(titles, cells, alignments, widths):
    widths = [max(width, 3) for width in widths]

    def escape(text):
        return text.replace("|", "\\|")

    def line(values):
        return "| " + " | ".join(_pad(escape(text), width, align)
                                 for text, width, align in zip(values, widths, alignments)) + " |"

    def marker(width, align):
        if align == "right":
            return "-" * (width - 1) + ":"
        if align == "center":
            return ":" + "-" * (width - 2) + ":"
        return "-" * width

    lines = [line(titles), "| " + " | ".join(marker(width, align) for width, align in zip(widths, alignments)) + " |"]
    lines.extend(line(row) for row in cells)
    return [text.rstrip() for text in lines]


STYLES = {"simple": _simple, "grid": _grid, "markdown": _markdown}


def render(table, style="simple"):
    """The table as text, in a style named in ``STYLES``. No trailing newline."""
    if not isinstance(table, Table):
        raise TableError("render() takes a Table, not %s" % type(table).__name__)
    try:
        draw = STYLES[style]
    except (KeyError, TypeError):
        raise StyleError(style, STYLES)
    titles = [column.title for column in table.columns]
    cells = table.cells()
    alignments = table.alignments()
    return "\n".join(draw(titles, cells, alignments, _widths(titles, cells)))


def render_lines(table, style="simple"):
    """The rendered table as a list of lines."""
    return render(table, style).split("\n")
