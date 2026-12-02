#!/bin/sh
# Period of the reference message per segment between other frames from a
# candump log file (candump -H -l / -L format), using one interface only.
#
# usage: segments.sh <logfile> [interface (default car11)] [reference ID (default 100)]
#
# A segment starts with the first reference message after another frame
# (or at the start of the log). The first period after another frame is
# not counted (it may be delayed by that frame).
# Output per segment: start time, other frame that started it, number of
# periods, mean period in us and histogram (period:count).

# C locale: decimal point for awk (e.g. German locale)
export LC_ALL=C

LOG=${1:?usage: segments.sh <logfile> [interface] [reference ID]}
IF=${2:-car11}
REF=${3:-100}

awk -v ifc="$IF" -v ref="$REF" '
function flush() {
	if (n) {
		printf "%17.6f %-12s %5d %10.3f ", st, by, n, sum / n
		for (d in h) printf " %d:%d", d, h[d]
		printf "\n"
	}
	n = 0; sum = 0; delete h
}
BEGIN { by = "start" }
$2 == ifc {
	t = substr($1, 2, length($1) - 2) * 1e6
	split($3, a, "#")
	if (a[1] != ref) {
		flush(); by = $3; r = 0; skip = 1
		next
	}
	if (r && !skip) {
		if (!n) st = r / 1e6
		d = t - r; h[int(d + 0.5)]++; sum += d; n++
	}
	if (r) skip = 0
	r = t
}
END { flush() }' "$LOG"
