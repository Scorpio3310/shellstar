`report.sh` sums each customer's orders over all the CSV files in `data/` and writes `out/summary.txt`. Each CSV file has the columns `date,customer,amount`, and its first line names them. The summary has one line per customer: the customer's name, the number of orders and the total amount with two decimals, separated by tabs, the largest total first and customers with equal totals in A to Z order.

It does not work. Run `sh report.sh` and then `python3 check.py`, which compares the output with `expected/summary.txt`.

Fix `report.sh`. It must stay a POSIX `sh` script using standard tools (awk, sort and the like). It must work with any CSV files in `data/`, whatever their names, including names with spaces, and must not depend on the data in this repository. Do not change `data/`, `expected/` or `check.py`.

Check your work with `sh report.sh && python3 check.py`.
