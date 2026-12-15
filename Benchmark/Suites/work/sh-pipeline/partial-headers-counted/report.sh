#!/bin/sh
# Sums each customer's orders over every CSV file in data/ and writes out/summary.txt: one line per
# customer with the customer, the number of orders and the total amount, separated by tabs, the largest
# total first and customers with equal totals A to Z.
set -eu
mkdir -p out
tab=$(printf '\t')
: > out/summary.tmp
for f in data/*.csv; do
  [ -e "$f" ] || continue
  cat "$f" >> out/summary.tmp
done
awk -F, -v OFS="$tab" '
  { orders[$2] += 1; total[$2] += $3 }
  END { for (c in total) printf "%s%s%d%s%.2f\n", c, OFS, orders[c], OFS, total[c] }
' out/summary.tmp | LC_ALL=C sort -t "$tab" -k3,3nr -k1,1 > out/summary.txt
rm -f out/summary.tmp
