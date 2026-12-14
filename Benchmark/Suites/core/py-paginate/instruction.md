`pager.py` splits a list into pages, numbered from 1. It returns the wrong items: with 25 items and 10 to a page, page 1 should be items 0–9, page 2 items 10–19 and page 3 items 20–24, and there should be 3 pages.

Fix `paginate()` and `page_count()` in `pager.py` so that pages are numbered from 1 and the last, partly filled page counts as a page. Keep the rest of their behaviour: no items is one empty page, and a page number below 1, past the last page, or a `per_page` below 1 raises `ValueError`.

Run the tests with `python3 -m unittest discover -s tests`.
