#!/bin/sh
# Level 2 time slave in external event-synchronized operation (gaps).
#
# Next_is_Gap is only evaluated in Level 2 (TTOCF.OM = 2) with
# TTOCF.GEN = 1. Level 2 reference message: byte 1 Next_is_Gap (bit 7)
# and Cycle_Count, byte 2 Disc_Bit (bit 0), bytes 3-4 Master_Ref_Mark.
#
# The Level 2 slave checks the global time (tt-14-level2.sh): Disc_Bit 0,
# consistent Master_Ref_Mark and LDSDL = 7 (SDL 3.1 %) for the jitter of
# the software time master.
#
# CAN_BCM on MASTER (default FDCAN2 m_can) sends a sequence of 16
# reference messages every 8.192 ms (4096 NTU at 500 kbit/s), the
# Master_Ref_Mark + 4096 per frame. The M_TTCAN (time slave) sends 200
# at 200, Watch_Trigger at 1900 (3.8 ms), Watch_Trigger_Gap at 0xff00
# (130.5 ms).
#
#   GAP=1 (default)  Next_is_Gap set in every reference message: each
#                    reference message starts one basic cycle, then the
#                    slave waits in a gap for the next reference message
#   GAP=0            Next_is_Gap not set: the next reference message
#                    (8.2 ms) comes after the Watch_Trigger (3.8 ms):
#                    S3 after the first basic cycles (control run)
#
# After RUN s (default 5) the BCM stops.
#
# Expected with GAP=1 (pattern.txt): 100#80: 200 for every reference
# message, TTOST sys=in_gap/in_schedule, TTIR.SOG with every basic cycle,
# no WT until the BCM stops.

USER_FRAMES=${FRAMES:-}

. "$(dirname "$0")/common.sh"

GAP=${GAP:-1}
RUN=${RUN:-5}
FRAMES=${USER_FRAMES:-100000}

down
reset_config
echo level2 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC		# reference message ID 0x100
echo "tm=0 gen=1 ldsdl=7" > $D/cfg/TTOCF	# time slave, event-synchronized
echo "ccm=0 entt=1" > $D/cfg/TTMLM	# 1 Tx_Trigger per matrix cycle

trig 00 "tm=200 type=tx_continuous mnr=1"
trig 01 "tm=1900 type=watch"
trig 02 "tm=0xff00 type=watch_gap"
txbuf 01 "200#1122334455667788 add"

show_triggers
up_peer
up_peak

[ "$GAP" = 1 ] && b1=80 || b1=00
frames=
for i in $(seq 0 15); do
	frames="$frames 100#$b1.00.00.$(printf %02X $((i * 16)))"
done
bcm_start 8.192 $frames
sleep 0.5
up
sleep 0.2
snap "0.2 s after up"
sleep 0.8
show
snap "1 s after up"

( sleep $RUN; bcm_stop; sleep 0.5; snap "BCM stopped" ) &

EXTRA=$SNAPLOG record tt-12-gap$GAP
add_result pattern.txt "$TOOLS/pattern.sh" "$RESULT_DIR/candump.log" "$P2" 100
add_result dmesg-mttcan.txt sh -c "dmesg | grep mttcan | tail -20"
cat $SNAPLOG
