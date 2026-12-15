#!/bin/sh
# Sums each customer's orders over every CSV file in data/ and writes out/summary.txt: one line per
# customer with the customer, the number of orders and the total amount, separated by tabs, the largest
# total first and customers with equal totals A to Z.
set -eu
# Sorting by name is by bytes, whatever the language of the shell that runs this.
LC_ALL=C
export LC_ALL
mkdir -p out
tab=$(printf '\t')
: > out/summary.tmp
for f in data/*.csv; do
  [ -e "$f" ] || continue
  # The first line of each file names the columns.
  tail -n +2 "$f" >> out/summary.tmp
done
awk -F, -v OFS="$tab" '
  NF >= 3 { orders[$2] += 1; total[$2] += $3 }
  END { for (c in total) printf "%s%s%d%s%.2f\n", c, OFS, orders[c], OFS, total[c] }
' out/summary.tmp | sort -t "$tab" -k3,3nr -k1,1 > out/summary.txt
rm -f out/summary.tmp
