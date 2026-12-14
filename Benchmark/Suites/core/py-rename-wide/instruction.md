The package `shop/` computes a cart's total with `calc_total()`, defined in `shop/pricing.py` and used by most of the package's modules, some as `calc_total(...)` and some as `pricing.calc_total(...)`.

Rename it to `compute_total()`:

- Define the function as `compute_total` in `shop/pricing.py`, with the same arguments and results.
- Change every use in the package to the new name, in every module, so that nothing in `shop/` calls `calc_total` any more.
- Keep `calc_total` in `shop/pricing.py` as a deprecated alias for code outside the package: calling it must give the same result as `compute_total` and emit a `DeprecationWarning`. Using the package itself must not emit that warning.
- `shop/__init__.py` exports both names.

Nothing else may change: every module must work as before.

Run the tests with `python3 -m unittest discover -s tests`.
