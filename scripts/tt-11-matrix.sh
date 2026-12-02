#!/bin/sh
# Level 1 time slave with a matrix cycle of 4 basic cycles.
#
# CAN_BCM on MASTER (default: FDCAN2 m_can) sends the sequence 100#00,
# 100#01, 100#02, 100#03 (Cycle_Count 0-3), one frame every 2 ms. The
# M_TTCAN (FDCAN1, time slave) sends depending on the cycle code
# (repeat factor = most significant 1, first basic cycle = bits below):
#
#   200 at 200 in every basic cycle     cc=1 (0b001: every cycle)
#   201 at 400 in basic cycle 0         cc=4 (0b100: every 4th, from 0)
#   202 at 400 in basic cycle 2         cc=6 (0b110: every 4th, from 2)
#   203 at 600 in basic cycles 1, 3     cc=3 (0b011: every 2nd, from 1)
#
# TTMLM.ENTT = 4 + 1 + 1 + 2 = 8 Tx_Triggers per matrix cycle. After RUN
# seconds (default 5) the BCM stops (S3, as in tt-10-slave.sh).
#
# Expected (pattern.txt): 100#00: 200 201, 100#01: 200 203,
# 100#02: 200 202, 100#03: 200 203, no Tx_Underflow/Tx_Overflow.

USER_FRAMES=${FRAMES:-}

. "$(dirname "$0")/common.sh"

RUN=${RUN:-5}
FRAMES=${USER_FRAMES:-100000}

down
reset_config
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC		# reference message ID 0x100
echo "tm=0" > $D/cfg/TTOCF		# time slave
echo "ccm=3 entt=8" > $D/cfg/TTMLM	# 4 basic cycles, 8 Tx_Triggers

trig 00 "tm=200 cc=1 type=tx_continuous mnr=1"
trig 01 "tm=400 cc=4 type=tx_continuous mnr=2"
trig 02 "tm=400 cc=6 type=tx_continuous mnr=3"
trig 03 "tm=600 cc=3 type=tx_continuous mnr=4"
trig 04 "tm=1900 type=watch"
txbuf 01 "200#2000000000000000 add"
txbuf 02 "201#2010000000000000 add"
txbuf 03 "202#2020000000000000 add"
txbuf 04 "203#2030000000000000 add"

show_triggers
up_peer
up_peak
bcm_start 2 100#00 100#01 100#02 100#03
sleep 0.5
up
sleep 1
show
snap "BCM running"

( sleep $RUN; bcm_stop; sleep 0.5; snap "BCM stopped" ) &

EXTRA=$SNAPLOG record tt-11-matrix
add_result pattern.txt "$TOOLS/pattern.sh" "$RESULT_DIR/candump.log" "$P2" 100
cat $SNAPLOG
