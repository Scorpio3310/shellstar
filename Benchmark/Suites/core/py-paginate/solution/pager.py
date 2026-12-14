"""Splits a list into pages. Pages are numbered from 1."""


def page_count(total, per_page):
    """How many pages `total` items fill, `per_page` to a page.

    A page that is only partly filled counts as a page. No items at all is one empty page.
    """
    if per_page < 1:
        raise ValueError("per_page must be at least 1")
    if total < 0:
        raise ValueError("total cannot be negative")
    if total == 0:
        return 1
    return (total + per_page - 1) // per_page


def paginate(items, page, per_page=10):
    """The items on page `page`, the first page being 1.

    A page number below 1 or past the last page raises ValueError.
    """
    if page < 1:
        raise ValueError("pages are numbered from 1")
    pages = page_count(len(items), per_page)
    if page > pages:
        raise ValueError("page %d is past the last page, %d" % (page, pages))
    start = (page - 1) * per_page
    return items[start:start + per_page]
