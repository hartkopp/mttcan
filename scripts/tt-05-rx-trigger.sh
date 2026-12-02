#!/bin/sh
# Level 1 time master with an Rx_Trigger and the message status count.
#
# Filter element 0 accepts 0x300 (into Rx FIFO 0). The Rx_Trigger at 950
# checks whether the last message received since the start of the basic
# cycle matched filter element 0: MSC is decremented if yes, incremented
# if not. An Rx MSC of 7 causes Scheduling_Error_1 (TTIR.SE1, error level
# S1).
#
# FDCAN2 (m_can) sends 0x300 with cangen (not synchronized to the
# schedule, gap 1.5 ms: at least one frame per 2 ms basic cycle) for
# SENDFRAMES frames (default 1000, ~2 s), then stops. The MSC (from the
# message RAM) is logged every 0.2 s into msc.log of the result.
# SENDFRAMES=0: no 0x300 at all (MSC 7 and S1 right from the start).

. "$(dirname "$0")/common.sh"

SENDFRAMES=${SENDFRAMES:-1000}

down
reset_config
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC
echo "tm=1" > $D/cfg/TTOCF
echo "ccm=0 entt=0" > $D/cfg/TTMLM

# filter element 0: classic filter ID 0x300, mask 0x7ff, into Rx FIFO 0
echo "sft=2 sfec=1 sfid1=0x300 sfid2=0x7ff" > $D/filter/std/00

trig 00 "tm=950 type=rx mnr=0 ftype=0"
trig 01 "tm=999 type=tx_ref"
trig 02 "tm=1400 type=watch"

show_triggers
up_peer
up_peak
up
sleep 1
show

MSCLOG=/tmp/msc.log
( while :; do
	echo "$(date +%T.%N | cut -c1-12) $(grep ram: $D/trigger/00 | sed 's/.* msc=\([0-9]*\).*/msc=\1/') $(grep TTOST $D/status | sed 's/.*\(el=S[0-3]\).*/\1/')"
	sleep 0.2
done ) > $MSCLOG &
PIDS=$!

if [ -n "$C" ] && [ "$SENDFRAMES" -gt 0 ]; then
	cangen "$C" -g 1.5 -I 300 -L 8 -D i -p 100 -n "$SENDFRAMES" &
	PIDS="$PIDS $!"
fi
trap 'kill $PIDS 2>/dev/null' EXIT

EXTRA=$MSCLOG record tt-05-rx-trigger
echo "== MSC log (excerpt)"
uniq -f1 -c $MSCLOG | head -20
