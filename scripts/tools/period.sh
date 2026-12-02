#!/bin/sh
# Histogram of the period of a CAN ID with the PEAK hardware timestamps.
#
# usage: period.sh <interface> [CAN ID (default 100)] [number of frames (default 5000)]
#
# Example: period.sh car11 100 5000

# C locale: decimal point for awk (e.g. German locale)
export LC_ALL=C

IF=${1:?usage: period.sh <interface> [CAN ID] [count]}
ID=${2:-100}
N=${3:-5000}

candump -H -L -n $((N + 1)) "$IF,$ID:7FF" |
awk '{
	t = substr($1, 2, length($1) - 2)
	if (p) { d = int((t - p) * 1e6 + 0.5); h[d]++; n++; s += d }
	p = t
} END {
	for (d in h) print d " us", h[d]
	if (n) printf "mean %.2f us (%d periods)\n", s / n, n
}' | sort -n
