#!/bin/sh
# Sums each customer's orders over every CSV file in data/ and writes out/summary.txt: one line per
# customer with the customer, the number of orders and the total amount, separated by tabs, the largest
# total first and customers with equal totals A to Z.
set -eu
mkdir -p out
tab=$(printf '\t')
: > out/summary.tmp
for f in $(ls data/*.csv); do
  cat $f >> out/summary.tmp
done
awk -F, -v OFS="$tab" '
  { orders[$2] += 1; total[$2] += $3 }
  END { for (c in total) printf "%s%s%d%s%.2f\n", c, OFS, orders[c], OFS, total[c] }
' out/summary.tmp | sort -t "$tab" -k3 -r > out/summary.txt
rm -f out/summary.tmp
