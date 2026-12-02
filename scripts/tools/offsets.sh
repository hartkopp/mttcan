#!/bin/sh
# Offsets of all frames relative to the preceding reference message from a
# candump log file (candump -H -l / -L format), using one interface only.
#
# usage: offsets.sh <logfile> [interface (default car11)] [reference ID (default 100)]
#
# Output: histogram "<CAN ID> <offset in us> <count>" and the period
# histogram of the reference message with its mean value ("period <ID>
# mean <us> <count>"). The PEAK hardware timestamps are
# taken at the end of the frame.

# C locale: decimal point for awk (e.g. German locale)
export LC_ALL=C

LOG=${1:?usage: offsets.sh <logfile> [interface] [reference ID]}
IF=${2:-car11}
REF=${3:-100}

awk -v ifc="$IF" -v ref="$REF" '$2 == ifc {
	t = substr($1, 2, length($1) - 2) * 1e6
	split($3, a, "#")
	if (a[1] == ref) {
		if (r) { h[int(t - r + 0.5)]++; sum += t - r; n++ }
		r = t
	} else if (r) {
		g[a[1] " " int(t - r + 0.5)]++
	}
} END {
	for (k in g) print "offset", k, g[k]
	for (d in h) print "period", ref, d, h[d]
	if (n) printf "period %s mean %.3f %d\n", ref, sum / n, n
}' "$LOG" | sort -k1,1 -k2,2 -k3n
