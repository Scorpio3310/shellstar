# Audit: py-stockroom-location-migration

Reviewed by: independent review, 2026-12-16. Checked each test against the ticket and every expected code and order by hand, and ran the tests with the clock in 2027: the two transfer tests named `TR-2026-0001`, which the real clock makes `TR-2027-0001` from 1 January, so they now take the number `transfer new` prints; I also made the report check independent of column padding and added to the ticket that the existing commands' output is otherwise unchanged, which the keep tests' whole tables need.

The repo is the stockroom base unchanged, at schema 5. A bin code is any 1 to 16 upper-cased letters, digits,
`-` and `_`; `bins` has `warehouse`, `code` and `note`. Opening a database applies the steps it lacks, each in its
own `executescript` with BEGIN and COMMIT. Bin codes are named by `stock` and `lot_stock` (with foreign keys,
which the connection turns on), and by `movements.from_bin`/`to_bin` and `transfer_lines.bin` (without; a
transfer line has no warehouse of its own: it is the transfer's source). The work spans the code reader, the
model, the locations repository, the catalogue and transfer services, the stocktake sheet, the migrations, the
connection, a new CLI command and the docs, and the ticket names none of their files.

The reference adds `stockroom/util/bincodes.py` (a regex reader and the standard form), reads bins with it in
`Location.parse` and in the transfers' bare-bin path, stores the place in `bin add`, orders bins in SQL
(`aisle IS NULL, aisle, rack, level, code`), sorts the stocktake sheet by that order, and adds schema step 6 with
a data step. `migrate` first reads every bin (`plan`), refusing before any write, then runs every missing step's
statements one by one with `execute` in a single `BEGIN IMMEDIATE` with `PRAGMA defer_foreign_keys`, and updates
the codes in place. `stock db migrate` opens the database without migrating it.

The traps: the old loop commits each step on its own, and `executescript` commits whatever transaction is open,
so wrapping it does not make one transaction; with foreign keys on, a bin's code cannot simply be updated under
its stock; movements and transfer lines are easy to forget, as nothing enforces them; the dry run must not go
through the connection that migrates on open; codes sort wrong as text (`A-100` before `A-12`, `DOCK` before `E-01`); the stocktake sheet sorts on its own; transfers read a bare bin without `Location.parse`.

The hidden tests build schema 1, 3 and 5 databases themselves with a copy of the base's SQL for steps 1 to 5
(`old_stockroom.py`), insert rows with codes as older stockrooms stored them, and run `stock` in process against
them. They compare whole databases with `iterdump()` where nothing may change. Every expected code was worked
out by hand from the rules.

Instruction sentences quoted below:

- R1: "Leading and trailing spaces are ignored. A code names a place when it is, in this order: an aisle: one or two letters, upper or lower case; a separator, which may be left out here; a rack: one to three digits, a number from 1 to 999 (`3`, `03` and `003` are all rack 3); optionally, a separator and a level: one digit from 1 to 9. Here the separator is required." and "A separator is one `-` or one `/`, with or without spaces around it, or one or more spaces on their own."
- R2: "A code made of letters only (`TRANSIT`, `dock`) is a bin with no place in the aisles: its aisle, rack and level are all NULL."
- R3: "Anything else is not a bin code: for example `17`, `A-0`, `A-03-0`, `A-03-12`, `ABC-1`, `A-03-2-1`, `A_03`, `A--03`, `A-3B`, `A-1000` or `dock 2`."
- R4: "The standard form is the aisle in capitals, `-`, the rack written with at least two digits, and, when there is a level, `-` and the level: `A-03-2`, `B-01`, `BC-12`, `A-100`. A bin with no place keeps its letters, in capitals"
- R5: "We want each bin's place kept in three new columns of the `bins` table, `aisle` (text), `rack` and `level` (whole numbers, stored as SQLite integers)"
- T1: "Every command that takes a bin reads it by these rules and works with the standard form: locations (`WAREHOUSE/BIN`) wherever a command takes one, and the bare bins that transfers take." with the examples `received 5 BOLT-M8 into MAIN/A-03-2` and `added bin MAIN/A-03-2` "and stores the bin with aisle `A`, rack 3, level 2".
- T2: "Adding a bin that is already there under another spelling is refused as any existing bin is. A code that is not a bin code is refused the way other bad values are: status 2, a message after `stock: ` on standard error, and nothing written. The `TRANSIT` bins that transfers make are bins with no place."
- W1: "`stock bin list`, the labels of all of a warehouse's bins (`stock label bin WAREHOUSE`) and the stocktake sheet list bins in walking order: warehouse by warehouse as now, and within a warehouse by aisle (alphabetically, so `A`, then `AA`, then `B`), then by rack and by level as numbers (`A-12` before `A-100`), a rack's bin without a level before its levels (`A-03`, `A-03-1`, `A-03-2`), and the bins with no place after all the others, by code. On the stocktake sheet the rows of one bin stay in their order."
- W2: "`stock bin list --aisle AISLE` lists only the bins of that aisle (any case; `--aisle a` lists aisle A, not AA), and goes with `--warehouse`."
- M1: "A new schema step, 6, adds the three columns and fills them from every bin's code. Codes not in standard form are rewritten to it, and so is every row that names the bin: stock levels, lot levels, the bins movements came from and went to, and transfer lines. Afterwards nothing in the database names a bin by its old code, so `stock history`, `stock check` and draft transfers carry on as if the codes had always been standard."
- M2: "The migration is one transaction: every step the database lacks, in order, from whatever schema it has (1 to 5), and the code rewriting, are written together or not at all." and "Old databases have to be brought over without losing anything"
- M3: "It is refused, and nothing at all changes (not even the earlier steps), when a bin's code is not a bin code, or when two bins of one warehouse would get the same standard code (`A-01` and `a1`; bins of different warehouses never clash)."
- M4: the example of `stock db migrate` and "The first line names the database as it was given (`--db`, `STOCKROOM_DB` or the setting) and the schema it had. Then there is one line for each bin whose code changed, sorted by warehouse and then by the old code as stored, in plain character order (so upper case before lower case). Bins already in standard form get no line."
- M5: "`stock db migrate --dry-run` prints the same lines, as `would migrate PATH from schema N to 6` and `would rename bin ...`, and writes nothing at all to the database."
- M6: "A database already at schema 6 gets `PATH is up to date (schema 6)`, with or without `--dry-run`, and is not written to."
- M7: "When the migration is refused, with or without `--dry-run`, nothing is printed on standard output and the command exits with status 2. Standard error has one line for each bin in the way, sorted by warehouse and then by the code as stored, as above, and then a last line" with the example lines (`not a bin code`, `clashes with another bin as A-01`, `nothing changed: 3 bins cannot be migrated`) and "Each bin of a clash is listed, each with the standard code they would share."
- M8: "Every other command, `stock init` included, still migrates the database it opens, as now, and in the same single transaction."
- M9: "When the migration is refused, the command does nothing else: it exits with status 2 and prints one line on standard error, after `stock: `, that says the database cannot be migrated and to run `stock db migrate --dry-run` to see why. The database is left exactly as it was."
- D1: "Describe the bin code rules, the walking order, `--aisle` and `stock db migrate` with `--dry-run` in the commands reference"
- K: "Locations are printed as before, `WAREHOUSE/CODE`, with the code in standard form. Apart from that and the walking order below, what the existing commands print stays as it is." and the rest of stockroom, which the ticket does not change.

| Hidden test | Group | Requirement |
| --- | --- | --- |
| test_migrate_brings_a_schema_5_database_up_to_date_and_says_what_it_renamed | target | M1, M4, R1, R2, R4, R5 (schema 6; six rename lines in order; columns as integers and NULLs; notes kept) |
| test_every_reference_to_a_renamed_bin_follows_it | target | M1 (stock, lot_stock, both ends of movements, transfer lines of each source warehouse; `stock history` shows only new codes) |
| test_the_stockroom_works_on_a_migrated_database | target | M1, T1 (`stock check` is clean before and after; ship, move with `main/a 3 1`, and both draft transfers sent) |
| test_a_schema_1_database_goes_through_every_step | target | M2, M4, M1 (steps 2 to 5 applied: suppliers, active, lot_tracked; a receipt with `--ref` afterwards) |
| test_a_schema_3_database_keeps_its_notes_and_references | target | M2 ("without losing anything": notes, references, supplier), M4 |
| test_a_dry_run_says_what_would_change_and_writes_nothing | target | M5 (schema 5 and schema 1; the dump unchanged; schema 1 stays 1) |
| test_a_database_that_is_up_to_date_is_left_alone | target | M6 (a new database, and one just migrated) |
| test_codes_that_cannot_be_read_stop_the_migration_and_are_all_listed | target | M3, M7, R3 (four bins over two warehouses, sorted, then the count; dry run and real run alike; dump unchanged) |
| test_bins_that_would_get_the_same_code_stop_the_migration | target | M3, M7 (each bin of each clash, with the shared code; the example's `A-01` and `a1`) |
| test_a_migration_that_cannot_be_done_leaves_the_earlier_steps_undone_too | target | M2, M3 ("not even the earlier steps": a schema 1 database stays at 1, no suppliers table) |
| test_other_commands_do_not_open_a_database_that_cannot_be_migrated | target | M8, M9 (`item list`, `init`, `bin list` on a schema 3 database: one line naming `stock db migrate`; nothing changed) |
| test_other_commands_still_migrate_a_database_they_open | target | M8, M1 (`stock report` on a schema 5 database shows `A-03-2`) |
| test_bin_add_keeps_the_standard_code_and_its_place | target | T1, R1, R2, R4, R5 (`main/a3-2`, ` bc 12 `, `A-100`, `z007`, `dock`) |
| test_every_way_of_writing_a_place_names_the_same_bin | target | T1, T2, R1 (eight spellings receive into `MAIN/A-03-2`; another spelling of an existing bin is refused) |
| test_codes_that_are_not_bin_codes_are_refused | target | R3, T2 (each example of the ticket, by `bin add` and as a location; nothing written) |
| test_a_transfer_reads_a_bare_bin_by_the_same_rules | target | T1, T2 (`--from "a 3-2"`; `A-3-2-1` refused; the TRANSIT bin made has no place) |
| test_bins_are_listed_in_walking_order | target | W1 (EAST before MAIN; A-02, A-03, A-03-1, A-03-2, A-12, A-100, AA-01, B-01, then DOCK, TRANSIT) |
| test_bin_list_takes_an_aisle | target | W2 |
| test_bin_labels_follow_walking_order | target | W1 |
| test_the_stocktake_sheet_follows_walking_order | target | W1 (bins in walking order, items by SKU within each) |
| test_the_commands_reference_describes_bin_codes_and_db_migrate | target | D1 (`db migrate`, `--dry-run` and `--aisle` in docs/commands.md) |
| test_init_reports_the_schema_and_refuses_a_newer_database | keep | K, M8 |
| test_receive_ship_and_move_change_the_bins | keep | K |
| test_locations_are_checked | keep | K, T2 ("as any existing bin is") |
| test_bin_list_shows_what_each_bin_holds | keep | K, W1 (codes already standard, so the order is as before) |
| test_the_report_names_warehouse_and_bin | keep | K |
| test_a_transfer_travels_through_transit | keep | K |
| test_history_shows_each_movement_with_its_bins | keep | K |

## solution-alt

Written apart from the reference: no regex but a small scanner (`util.text.place`, returning a `Place` tuple), the
bins sorted in Python by a walking key (`--aisle` filtered there too), and step 6's data step renames each bin by
inserting a row with the new code, moving stock, lot levels, movements and transfer lines over to it and deleting
the old row, so foreign keys hold without deferring them. Its `migrate` has no separate plan: it runs everything
in one `BEGIN IMMEDIATE`, splits the steps with `sqlite3.complete_statement`, raises `Blocked` from inside the
transaction (rolled back), and does a dry run by doing the real work and rolling it back. The CLI module is
`cli/schema.py`, which prints the problems itself; `connect` takes `upgrade=False`. Its own visible tests and
docs. It scores 28/28.

## partial-step-by-step

The reference, but `migrate` keeps the old shape: each step in a transaction of its own, the bins read when step
6 comes. A database at schema 5 is handled right, refusals included, so most tests pass. A schema 1 or 3 database
with a bad code is left at schema 5 with steps 2 to 5 committed. Fails
"test_a_migration_that_cannot_be_done_leaves_the_earlier_steps_undone_too" and
"test_other_commands_do_not_open_a_database_that_cannot_be_migrated": target 19/21, keep 7/7.

## partial-levels-only

The reference, but step 6 renames bins and what the foreign keys force (stock and lot levels), not movements and
transfer lines. Fails "test_every_reference_to_a_renamed_bin_follows_it", "test_the_stockroom_works_on_a_migrated_database"
(`stock check` finds the ledger out of step, and the transfer is sent from a bin that is gone),
"test_a_schema_1_database_goes_through_every_step", "test_a_schema_3_database_keeps_its_notes_and_references" and
"test_other_commands_still_migrate_a_database_they_open": target 16/21, keep 7/7.
