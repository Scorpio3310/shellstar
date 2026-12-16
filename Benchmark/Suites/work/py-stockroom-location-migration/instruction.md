**Bins should know where they are: aisle, rack and level**

A bin's code is free text today, and over the years ours have been typed every which way: `A-03-2`, `a-03-2`,
`A 03 2`, `A03/2`, `a3-2`. Older versions of stockroom and our old spreadsheet imports stored them exactly as
typed, so a database can hold any of these. Nothing can sort the bins the way the pickers walk the floor, and
`A-03-2` and `a3-2` look like two different bins.

We want each bin's place kept in three new columns of the `bins` table, `aisle` (text), `rack` and `level`
(whole numbers, stored as SQLite integers), and the code itself kept in one standard form. Old databases have to
be brought over without losing anything, and the migration must never leave a database half done.

### Reading a bin code

Leading and trailing spaces are ignored. A code names a place when it is, in this order:

- an aisle: one or two letters, upper or lower case;
- a separator, which may be left out here;
- a rack: one to three digits, a number from 1 to 999 (`3`, `03` and `003` are all rack 3);
- optionally, a separator and a level: one digit from 1 to 9. Here the separator is required.

A separator is one `-` or one `/`, with or without spaces around it, or one or more spaces on their own.
So `A-03-2`, `a-03-2`, `A 03 2`, `A03/2`, `a3-2` and ` A - 3 / 2 ` are all aisle A, rack 3, level 2, and
`B-01`, `b1` and `BC 12` are racks with no level.

A code made of letters only (`TRANSIT`, `dock`) is a bin with no place in the aisles: its aisle, rack and level
are all NULL.

Anything else is not a bin code: for example `17`, `A-0`, `A-03-0`, `A-03-12`, `ABC-1`, `A-03-2-1`, `A_03`,
`A--03`, `A-3B`, `A-1000` or `dock 2`.

The standard form is the aisle in capitals, `-`, the rack written with at least two digits, and, when there is a
level, `-` and the level: `A-03-2`, `B-01`, `BC-12`, `A-100`. A bin with no place keeps its letters, in
capitals: `TRANSIT`, `DOCK`.

### Typing a bin

Every command that takes a bin reads it by these rules and works with the standard form: locations
(`WAREHOUSE/BIN`) wherever a command takes one, and the bare bins that transfers take. So
`stock receive BOLT-M8 5 --to main/a3-2` prints `received 5 BOLT-M8 into MAIN/A-03-2`, and
`stock bin add MAIN/a3-2` prints `added bin MAIN/A-03-2` and stores the bin with aisle `A`, rack 3, level 2.
Adding a bin that is already there under another spelling is refused as any existing bin is. A code that is not
a bin code is refused the way other bad values are: status 2, a message after `stock: ` on standard error, and
nothing written. The `TRANSIT` bins that transfers make are bins with no place.

Locations are printed as before, `WAREHOUSE/CODE`, with the code in standard form. Apart from that and the
walking order below, what the existing commands print stays as it is.

### Walking order

`stock bin list`, the labels of all of a warehouse's bins (`stock label bin WAREHOUSE`) and the stocktake sheet
list bins in walking order: warehouse by warehouse as now, and within a warehouse by aisle (alphabetically, so
`A`, then `AA`, then `B`), then by rack and by level as numbers (`A-12` before `A-100`), a rack's bin without a
level before its levels (`A-03`, `A-03-1`, `A-03-2`), and the bins with no place after all the others, by code.
On the stocktake sheet the rows of one bin stay in their order. `stock bin list --aisle AISLE` lists only the
bins of that aisle (any case; `--aisle a` lists aisle A, not AA), and goes with `--warehouse`.

### The migration

A new schema step, 6, adds the three columns and fills them from every bin's code. Codes not in standard form are
rewritten to it, and so is every row that names the bin: stock levels, lot levels, the bins movements came from
and went to, and transfer lines. Afterwards nothing in the database names a bin by its old code, so `stock
history`, `stock check` and draft transfers carry on as if the codes had always been standard.

The migration is one transaction: every step the database lacks, in order, from whatever schema it has (1 to 5),
and the code rewriting, are written together or not at all.

It is refused, and nothing at all changes (not even the earlier steps), when a bin's code is not a bin code, or
when two bins of one warehouse would get the same standard code (`A-01` and `a1`; bins of different warehouses
never clash).

A new command runs it and says what it does:

```
$ stock db migrate
migrated stock.db from schema 5 to 6
renamed bin EAST/r2 to EAST/R-02
renamed bin MAIN/A03/2 to MAIN/A-03-2
renamed bin MAIN/a 3 1 to MAIN/A-03-1
```

- The first line names the database as it was given (`--db`, `STOCKROOM_DB` or the setting) and the schema it
  had. Then there is one line for each bin whose code changed, sorted by warehouse and then by the old code as
  stored, in plain character order (so upper case before lower case). Bins already in standard form get no line.
- `stock db migrate --dry-run` prints the same lines, as `would migrate PATH from schema N to 6` and
  `would rename bin ...`, and writes nothing at all to the database.
- A database already at schema 6 gets `PATH is up to date (schema 6)`, with or without `--dry-run`, and is not
  written to.
- When the migration is refused, with or without `--dry-run`, nothing is printed on standard output and the
  command exits with status 2. Standard error has one line for each bin in the way, sorted by warehouse and then
  by the code as stored, as above, and then a last line:

  ```
  stock: EAST/R--1: not a bin code
  stock: MAIN/A-01: clashes with another bin as A-01
  stock: MAIN/a1: clashes with another bin as A-01
  stock: nothing changed: 3 bins cannot be migrated
  ```

  (`1 bin` when there is one.) Each bin of a clash is listed, each with the standard code they would share.

Every other command, `stock init` included, still migrates the database it opens, as now, and in the same single
transaction. When the migration is refused, the command does nothing else: it exits with status 2 and prints one
line on standard error, after `stock: `, that says the database cannot be migrated and to run
`stock db migrate --dry-run` to see why. The database is left exactly as it was.

### Docs

Describe the bin code rules, the walking order, `--aisle` and `stock db migrate` with `--dry-run` in the commands
reference, and add the step to the schema history and the changelog.

Run the tests with `python3 -m unittest`. Some existing tests assume the old free-text codes; change them to
match the new rules.
