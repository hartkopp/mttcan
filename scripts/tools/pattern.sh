#!/bin/sh
# Frames per basic cycle from a candump log file (candump -H -l / -L
# format), using one interface only: for each reference message the first
# data byte (Next_is_Gap and Cycle_Count) and the IDs of the following
# frames up to the next reference message, counted over the log.
#
# usage: pattern.sh <logfile> [interface (default car11)] [reference IDs (default 100)]
#
# Several reference IDs (potential time masters) separated by commas, e.g.
# 100,101. Output: "<count> <ref ID>#<first byte>: <IDs>".

# C locale: decimal point for awk (e.g. German locale)
export LC_ALL=C

LOG=${1:?usage: pattern.sh <logfile> [interface] [reference IDs]}
IF=${2:-car11}
REFS=${3:-100}

awk -v ifc="$IF" -v refs="$REFS" '
BEGIN { n = split(refs, r, ","); for (i = 1; i <= n; i++) isref[r[i]] = 1 }
$2 == ifc {
	split($3, a, "#")
	if (a[1] in isref) {
		if (key != "") cnt[key ":" ids]++
		key = a[1] "#" substr(a[2], 1, 2)
		ids = ""
	} else if (key != "") {
		ids = ids " " a[1]
	}
}
END {
	if (key != "") cnt[key ":" ids]++
	for (k in cnt) print cnt[k], k
}' "$LOG" | sort -k2
