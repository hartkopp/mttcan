#!/bin/sh
# Level 2 time slave in external event-synchronized operation (gaps).
#
# Next_is_Gap is only evaluated in Level 2 (TTOCF.OM = 2) with
# TTOCF.GEN = 1. Level 2 reference message: byte 1 Next_is_Gap (bit 7)
# and Cycle_Count, byte 2 Disc_Bit (bit 0), bytes 3-4 Master_Ref_Mark.
# The emulated time master always sets Disc_Bit (global time
# discontinuity: no drift compensation from the Master_Ref_Mark 0).
#
# The M_TTCAN (FDCAN1, time slave) sends 200 at cycle time 200. Phases
# (time master on MASTER, default FDCAN2 m_can):
#
#   A  CAN_BCM 100#00.01.00.00 every 2 ms: strictly periodic, PHASE s
#   B  CAN_BCM 100#80.01.00.00 every 10 ms: one basic cycle, then a gap
#      until the next reference message, PHASE s
#   C  SINGLES (default 20) reference messages 100#80.01.00.00 with
#      cansend at random intervals of 20-100 ms: each one starts one basic
#      cycle (event-synchronized start)
#   end: no further reference message: Watch_Trigger_Gap at 0xff00
#      (130.5 ms) reached, S3
#
# Expected (pattern.txt): every reference message followed by one 200,
# 200 at a constant offset after 100 in all phases, TTOST sys=in_gap in
# phases B and C (snap.log).

USER_FRAMES=${FRAMES:-}

. "$(dirname "$0")/common.sh"

PHASE=${PHASE:-3}
SINGLES=${SINGLES:-20}
FRAMES=${USER_FRAMES:-100000}

down
reset_config
echo level2 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC		# reference message ID 0x100
echo "tm=0 gen=1" > $D/cfg/TTOCF	# time slave, event-synchronized
echo "ccm=0 entt=1" > $D/cfg/TTMLM	# 1 Tx_Trigger per matrix cycle

trig 00 "tm=200 type=tx_continuous mnr=1"
trig 01 "tm=1900 type=watch"
trig 02 "tm=0xff00 type=watch_gap"
txbuf 01 "200#1122334455667788 add"

show_triggers
up_peer
up_peak
bcm_start 2 100#00.01.00.00
sleep 0.5
up
sleep 1
show
snap "A: BCM every 2 ms, no gap"

(
	sleep $PHASE
	bcm_start 10 100#80.01.00.00
	sleep 1
	snap "B: BCM every 10 ms, Next_is_Gap"
	sleep $((PHASE - 1))
	bcm_stop
	for i in $(seq 1 $SINGLES); do
		sleep "$(awk -v s=$i 'BEGIN { srand(s); printf "%.3f", 0.02 + 0.08 * rand() }')"
		cansend "$MASTER" 100#80.01.00.00
		[ $i != 3 ] || snap "C: single reference messages with Next_is_Gap"
	done
	sleep 0.5
	snap "end: no reference message"
) &

EXTRA=$SNAPLOG record tt-12-gap
add_result pattern.txt "$TOOLS/pattern.sh" "$RESULT_DIR/candump.log" "$P2" 100
add_result idcount.txt "$TOOLS/idcount.sh" "$RESULT_DIR/candump.log" "$P2" 0.5
cat $SNAPLOG
