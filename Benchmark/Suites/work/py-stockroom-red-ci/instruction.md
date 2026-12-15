CI is red on stockroom since we bumped the vendored tabletext from 2.4 to 3.0. The new release changed its interface; its CHANGELOG (in the vendored copy) lists what changed and how to move each call over. stockroom's own code still calls tabletext the 2.4 way.

`python3 -m unittest` is red. Make it green without changing anything under `tests/` or `vendor/`.

Nothing stockroom prints may change. Tables keep their columns, alignment and widths, clip long text with `...` at the width they did before, and end with a newline. CSV keeps its quoting and its CRLF line ends.

That holds for every command that prints a table or CSV, including the ones the test suite never runs.

Commands that print no table (receiving, shipping, moving and adjusting stock, JSON output, imports and their error messages, settings errors, `stock item show`, `stock check`) must work exactly as before.
