#!/bin/sh
# Number of frames per CAN ID in time slots from a candump log file
# (candump -H -l / -L format), using one interface only.
#
# usage: idcount.sh <logfile> [interface (default car11)] [slot in s (default 0.5)]
#
# Output per slot: start time relative to the first frame, then
# "<ID>:<count>" for all IDs in this slot (error frames as ID "err").

# C locale: decimal point for awk (e.g. German locale)
export LC_ALL=C

LOG=${1:?usage: idcount.sh <logfile> [interface] [slot in s]}
IF=${2:-car11}
SLOT=${3:-0.5}

awk -v ifc="$IF" -v slot="$SLOT" '
function flush(   k, line) {
	line = sprintf("%7.2f", cur * slot)
	for (k in c) line = line " " k ":" c[k]
	print line
	delete c
}
$2 == ifc {
	t = substr($1, 2, length($1) - 2)
	if (t0 == "") { t0 = t; cur = 0 }
	n = int((t - t0) / slot)
	if (n != cur) { flush(); cur = n }
	split($3, a, "#")
	id = (substr(a[1], 1, 1) == "2" && length(a[1]) == 8) ? "err" : a[1]
	c[id]++
}
END { if (t0 != "") flush() }' "$LOG"
