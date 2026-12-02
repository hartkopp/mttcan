#!/bin/sh
# Level 1 time master, reference message only (as tt-01-ref.sh), with
# single frames from FDCAN2 (m_can) at random times between them.
#
# The manual gives Tx_Ref_Trigger time mark + 1 NTU + 1 CAN bit time as
# length of the basic cycle: the transmission request is served at the
# next sample point. Measured were two stable states: a mean of 2000.12 us
# (S0 and S1 without other frames, long cycles) and 2001.12 us
# (alternating 2000/2002 us, after event traffic). Assumption: the state
# depends on the phase of the sample points (bit timing, resynchronized
# by other frames) relative to the NTU counter.
#
# FDCAN2 sends SINGLES (default 20) frames 0x300 with a random pause of
# 0.5-1.5 s. Evaluation per segment between these frames:
# tools/segments.sh (also in segments.txt of the result).

USER_FRAMES=${FRAMES:-}

. "$(dirname "$0")/common.sh"

SINGLES=${SINGLES:-20}
# record until all single frames have been sent (~2 ms per frame)
FRAMES=${USER_FRAMES:-$(( (SINGLES + 2) * 500 + SINGLES ))}

down
reset_config
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC		# reference message ID 0x100
echo "tm=1" > $D/cfg/TTOCF		# time master, application watchdog off
echo "ccm=0 entt=0" > $D/cfg/TTMLM	# 1 basic cycle per matrix cycle

trig 00 "tm=999 type=tx_ref"
trig 01 "tm=1100 type=watch"

show_triggers
up_peer
up_peak
up
sleep 1
show

PIDS=
if [ -n "$C" ]; then
	( sleep 1
	  for i in $(seq 1 $SINGLES); do
		cansend "$C" "300#$(printf %02X $i)"
		sleep "$(awk -v s=$i 'BEGIN { srand(s); printf "%.3f", 0.5 + rand() }')"
	  done ) &
	PIDS=$!
fi
trap '[ -z "$PIDS" ] || kill $PIDS 2>/dev/null' EXIT

record tt-07-phase
last=$(ls -td "$RESULTS"/tt-07-phase-*/ | head -1)
"$TOOLS/segments.sh" "$last/candump.log" "$P2" "$(ref_id)" | tee "$last/segments.txt"
tar -C "$RESULTS" -czf "${last%/}.tar.gz" "$(basename "$last")"
