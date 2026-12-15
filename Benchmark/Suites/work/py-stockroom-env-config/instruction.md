## Issue #231: Override any setting from the environment

We run `stock` in containers and in CI jobs. Shipping a `stockroom.ini` into each of them is awkward, and
adding `--set` to every command in every script is worse. Please let any setting come from an environment
variable.

**What we'd like**

- Every setting can be given as `STOCK_<SECTION>_<KEY>`, in upper case: `STOCK_REPORT_LIMIT=5` sets
  `report.limit`, and `STOCK_IMPORT_MAX_ERRORS=50` sets `import.max_errors`.
- When a setting is given in more than one place, the first of these wins: `--set` on the command line, then
  the environment, then the config file, then the default. So the environment overrides the file, and
  `--set` overrides the environment. Settings a layer does not give keep coming from the layers below it.
- A value from the environment is read exactly as the same setting's value in the config file is: the same
  types and the same rules. Booleans take `yes/no`, `true/false`, `on/off` and `1/0` in any case, lists are
  comma-separated, and `STOCK_STORE_TIMEOUT=0` is refused because `store.timeout` must be at least 1. A
  relative path is relative to the current folder, as one given with `--set` is.
- A bad value stops the command, as a bad value in the file does: exit status 2, nothing on standard
  output, and one line on standard error that names the variable and says what is wrong, for example
  `stock: STOCK_STORE_TIMEOUT: store.timeout: must be at least 1, not 0`.
- A variable that starts with `STOCK_` but names no setting (a typo such as `STOCK_REPORT_LIMT`) is an error
  too, as an unknown key in the file is: exit status 2 and one line that names the variable. `STOCKROOM_CONFIG`
  and `STOCKROOM_DB` are not settings and keep working as they do now.
- `stock config show --sources` adds a third column, `source`, that says where each value came from: `default`,
  `file`, `env` or `--set`. It works with `--section` too. Without `--sources`, `config show` prints what it
  prints today.

```
$ STOCK_REPORT_LIMIT=5 stock --config site.ini --set display.decimals=3 config show --sources
setting                    value                                  source
-------------------------  -------------------------------------  -------
store.path                 /srv/stock/stockroom.db                file
store.timeout              5                                      default
display.decimals           3                                      --set
...
report.limit               5                                      env
...
```

- Document the variables, the order of the layers and `--sources` in the README, next to what it says about
  settings now.

Everything else about settings (the config file, `--config`, `--set` and their errors) must keep working as
it does today.
