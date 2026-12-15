# Audit: py-rename-wide

Reviewed by: independent review, 2026-12-15. Checked the split (`test_using_the_package_does_not_warn` rightly keep, as nothing warned before), each test against the instruction, and that the AST checks accept the usual aliases (a warning wrapper function, a `functools.wraps` helper, `from .pricing import calc_total, compute_total` in `__init__.py`); no change.

Kept from Classic as it is: the same instruction, repository and solution. Only the hidden tests are split
into groups. The task is directed on purpose: it names the function, its module and the package, so it
measures many small edits across 13 modules, some calling `calc_total(...)` and some
`pricing.calc_total(...)`.

One test that checks what the task asks for passes before the change: nothing in the untouched package
warns, so `test_using_the_package_does_not_warn` is in the keep group (pass to pass), not the target group.

| Hidden test | Group | Instruction sentence |
| --- | --- | --- |
| `test_compute_total_in_pricing` | target | "Define the function as `compute_total` in `shop/pricing.py`, with the same arguments and results." |
| `test_compute_total_exported` | target | "`shop/__init__.py` exports both names." |
| `test_old_name_gives_the_same_result` | target | "calling it must give the same result as `compute_total`" and "`shop/__init__.py` exports both names." |
| `test_old_name_warns` | target | "Keep `calc_total` in `shop/pricing.py` as a deprecated alias ... and emit a `DeprecationWarning`." |
| `test_new_name_does_not_warn` | target | "Define the function as `compute_total` ... with the same arguments and results." (the new name is the function itself, not the deprecated alias) |
| `test_no_module_reads_the_old_name` | target | "Change every use in the package to the new name, in every module, so that nothing in `shop/` calls `calc_total` any more." |
| `test_only_the_package_init_imports_the_old_name` | target | the same sentence, and "`shop/__init__.py` exports both names" (the one import of the old name that stays) |
| `test_cart` | keep | "Nothing else may change: every module must work as before." |
| `test_checkout_shipping_tax_and_discounts` | keep | the same sentence |
| `test_orders_and_reports` | keep | the same sentence |
| `test_invoice_and_receipt` | keep | the same sentence |
| `test_errors` | keep | the same sentence (errors are part of how a module works) |
| `test_using_the_package_does_not_warn` | keep | "Using the package itself must not emit that warning." |

## solution-alt

Written apart from the solution: the alias is made by a small `_deprecated(function, old_name)` helper
with `functools.wraps` that warns on every call, and every module that imported `calc_total` by name now
imports the `pricing` module and calls `pricing.compute_total(...)`. The package's `__init__.py` imports
the deprecated name on a line of its own. The solution keeps each module's own style of import and
defines `calc_total` as a function that warns.

## partial-attribute-uses-missed

The rename as a search for `from .pricing import calc_total` finds it: `pricing.py`, `__init__.py` and
the seven modules that import the name are changed. The five that call `pricing.calc_total(...)` (api,
discounts, orders, reports, tax) are not, so they call the deprecated alias. `test_no_module_reads_the_old_name`
fails (target), and so does `test_using_the_package_does_not_warn` (keep).

## partial-silent-alias

Renames everywhere, but keeps the old name as a plain `calc_total = compute_total`, which never warns.
`test_old_name_warns` fails (target 6/7).
