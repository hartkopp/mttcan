#!/bin/sh
# Level 1 time master, reference message only, with different basic cycle
# lengths: is the deviation of the reference period from the nominal value
# constant (quantization at the start of the reference message) or does
# it grow with the cycle length (NTU rate: TURCF NC/DC, crystal tolerance
# of the DK1 against the PEAK adapter)?
#
# usage: tt-06-long-cycle.sh [tm ...]   (default: 999 9999 49999)
#
# The Tx_Ref_Trigger is set to <tm>, the Watch_Trigger to <tm> + 101.
# With tm=999 the reference period was ~2000-2002 us at 500 kbit/s (1 NTU
# = 1 bit time = 2 us), i.e. a basic cycle of tm + 1 NTU. One recording per
# tm value. FRAMES (number of recorded reference messages) is chosen for
# ~DURATION seconds per run (default 60 s, 100 .. 5000 frames) unless set.

USER_FRAMES=${FRAMES:-}

. "$(dirname "$0")/common.sh"

DURATION=${DURATION:-60}
TMS=${*:-999 9999 49999}

for tm in $TMS; do
	watch=$((tm + 101))
	if [ "$tm" -lt 200 ] || [ "$watch" -gt 65535 ]; then
		echo "tm=$tm: out of range (200 .. 65434)"
		exit 1
	fi

	if [ -n "$USER_FRAMES" ]; then
		FRAMES=$USER_FRAMES
	else
		FRAMES=$((DURATION * BITRATE / (tm + 1)))
		[ "$FRAMES" -le 5000 ] || FRAMES=5000
		[ "$FRAMES" -ge 100 ] || FRAMES=100
	fi

	# nominal period in us: (tm + 1) NTU, 1 NTU = 1 bit time
	echo "== tm=$tm watch=$watch: nominal period" \
		"$(awk -v t=$tm -v b=$BITRATE 'BEGIN { printf "%.1f", (t + 1) * 1e6 / b }') us," \
		"$FRAMES frames"

	down
	reset_config
	echo level1 > $D/mode
	echo "sid=0x100" > $D/cfg/TTRMC		# reference message ID 0x100
	echo "tm=1" > $D/cfg/TTOCF		# time master, application watchdog off
	echo "ccm=0 entt=0" > $D/cfg/TTMLM	# 1 basic cycle per matrix cycle

	trig 00 "tm=$tm type=tx_ref"
	trig 01 "tm=$watch type=watch"

	show_triggers
	up_peer
	up_peak
	up
	sleep 1
	show
	record tt-06-long-cycle-tm$tm
done
