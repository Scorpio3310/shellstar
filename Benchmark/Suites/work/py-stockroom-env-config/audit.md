# Audit: py-stockroom-env-config

Reviewed by: independent review, 2026-12-15. Checked each test against the issue and wrote and ran a third solution of my own (one pass over the schema's variable names, each variable applied as its own layer so its name leads the error, a `source()` on Config), which scores 20/20 with the visible suite green; no change.

The repo is the stockroom base unchanged. Settings come from three layers today (defaults, one INI file,
`--set`), and `main()` already hands an `environ` mapping to the loader for `STOCKROOM_CONFIG`. The reference
solution adds an environment layer to the loader between the file and `--set`, remembers each value's source
in `Config`, adds `--sources` to `config show`, and documents it in the README, docs/configuration.md and the
CHANGELOG. solution-alt puts the variable's name on each schema option and applies the layers as one list of
steps; its error words differ ("no such setting"), which the tests allow.

The tests run `stock` in process in a folder of their own, with the variables both in `main`'s `environ` and
in `os.environ` (holding no other `STOCK_` or `STOCKROOM_` variable), so a solution may read either.

Instruction sentences quoted below:

- E1: "Every setting can be given as `STOCK_<SECTION>_<KEY>`, in upper case: `STOCK_REPORT_LIMIT=5` sets `report.limit`, and `STOCK_IMPORT_MAX_ERRORS=50` sets `import.max_errors`."
- E2: "When a setting is given in more than one place, the first of these wins: `--set` on the command line, then the environment, then the config file, then the default. So the environment overrides the file, and `--set` overrides the environment. Settings a layer does not give keep coming from the layers below it."
- E3: "A value from the environment is read exactly as the same setting's value in the config file is: the same types and the same rules. Booleans take `yes/no`, `true/false`, `on/off` and `1/0` in any case, lists are comma-separated, and `STOCK_STORE_TIMEOUT=0` is refused because `store.timeout` must be at least 1."
- E4: "A relative path is relative to the current folder, as one given with `--set` is."
- E5: "A bad value stops the command, as a bad value in the file does: exit status 2, nothing on standard output, and one line on standard error that names the variable and says what is wrong"
- E6: "A variable that starts with `STOCK_` but names no setting (a typo such as `STOCK_REPORT_LIMT`) is an error too, as an unknown key in the file is: exit status 2 and one line that names the variable."
- E7: "`STOCKROOM_CONFIG` and `STOCKROOM_DB` are not settings and keep working as they do now."
- E8: "`stock config show --sources` adds a third column, `source`, that says where each value came from: `default`, `file`, `env` or `--set`. It works with `--section` too."
- E9: "Without `--sources`, `config show` prints what it prints today."
- E10: "Document the variables, the order of the layers and `--sources` in the README"
- E11: "Everything else about settings (the config file, `--config`, `--set` and their errors) must keep working as it does today."

| Hidden test | Group | Requirement |
| --- | --- | --- |
| `test_hidden_target_env.VariableTest.test_variable_sets_a_setting` | target | E1 (the report obeys `STOCK_REPORT_LIMIT`) |
| `test_hidden_target_env.VariableTest.test_keys_with_underscores` | target | E1 (`STOCK_IMPORT_MAX_ERRORS`, `STOCK_REORDER_MIN_ORDER_VALUE`, `STOCK_DISPLAY_DATE_FORMAT`) |
| `test_hidden_target_env.VariableTest.test_values_follow_the_schema` | target | E3 (`Yes` is true and lets a ship go below zero, `LAST` is `last`, a list with spaces) |
| `test_hidden_target_env.PrecedenceTest.test_environment_beats_the_file` | target | E2 (with `--config` and with `STOCKROOM_CONFIG`) |
| `test_hidden_target_env.PrecedenceTest.test_command_line_beats_the_environment` | target | E2 |
| `test_hidden_target_env.PrecedenceTest.test_path_from_the_environment_is_relative_to_the_current_folder` | target | E2, E4 (`STOCK_STORE_PATH` over the file's `store.path`; the database is made in the current folder) |
| `test_hidden_target_env.BadValueTest.test_a_value_the_setting_refuses_exits_2` | target | E3, E5 (the issue's own example) |
| `test_hidden_target_env.BadValueTest.test_values_of_other_kinds` | target | E3, E5 (an int, a bool and a currency code; with `config show`, `config check` and `report`) |
| `test_hidden_target_env.BadValueTest.test_a_variable_that_names_no_setting_exits_2` | target | E6 |
| `test_hidden_target_env.SourcesTest.test_sources_column` | target | E8 (each of the four words; every setting listed) |
| `test_hidden_target_env.SourcesTest.test_sources_of_one_section` | target | E8 (`--section`) |
| `test_hidden_target_env.ReadmeTest.test_readme_tells_of_the_variables` | target | E10 (a `STOCK_` variable and `--sources` in the README) |
| `test_hidden_keep_config.SettingsTest.test_show_without_sources_is_as_it_was` | keep | E9 |
| `test_hidden_keep_config.SettingsTest.test_the_file_then_the_command_line` | keep | E11 |
| `test_hidden_keep_config.SettingsTest.test_a_bad_value_in_the_file_names_the_file` | keep | E11 |
| `test_hidden_keep_config.SettingsTest.test_an_unknown_key_in_the_file` | keep | E11 |
| `test_hidden_keep_config.SettingsTest.test_set_takes_known_settings_only` | keep | E11 |
| `test_hidden_keep_config.SettingsTest.test_check` | keep | E11 |
| `test_hidden_keep_config.StockroomVariablesTest.test_the_config_file_from_STOCKROOM_CONFIG` | keep | E7 |
| `test_hidden_keep_config.StockroomVariablesTest.test_the_database_from_STOCKROOM_DB` | keep | E7 (`STOCKROOM_DB` starts with `STOCK` but not `STOCK_`: no error) |

Partial solutions, which must fail:

- `partial-env-over-set`: the environment is applied after `--set`, so it wins, and `STOCK_` variables that
  name no setting are passed over in silence. Fails `test_command_line_beats_the_environment` and
  `test_a_variable_that_names_no_setting_exits_2`.
- `partial-no-sources`: the variables work, with the right order and errors, but `config show` has no
  `--sources` and the README is unchanged. Fails the two `SourcesTest` tests and `test_readme_tells_of_the_variables`.
