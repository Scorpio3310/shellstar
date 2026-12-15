#!/bin/sh
# Sums each customer's orders over every CSV file in data/ and writes out/summary.txt: one line per
# customer with the customer, the number of orders and the total amount, separated by tabs, the largest
# total first and customers with equal totals A to Z.
set -eu
mkdir -p out
tab=$(printf '\t')
# The files as arguments, so that awk gets each name whole, spaces and all. No file: an empty summary.
set -- data/*.csv
if [ ! -e "$1" ]; then
  : > out/summary.txt
  exit 0
fi
# FNR is the line within each file: line 1 of every file names the columns.
awk -F, 'FNR > 1 && NF >= 3 { orders[$2]++; total[$2] += $3 }
  END { for (c in total) printf "%s\t%d\t%.2f\n", c, orders[c], total[c] }' "$@" \
  | LC_ALL=C sort -t "$tab" -k3,3gr -k1,1 > out/summary.txt
