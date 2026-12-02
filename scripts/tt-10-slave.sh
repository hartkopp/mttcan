#!/bin/sh
# Level 1 time slave on a reference message from CAN_BCM.
#
# The time master is emulated with CAN_BCM (tools/bcm.py) on MASTER
# (default: FDCAN2 m_can): 100#00 every 2 ms. The M_TTCAN (FDCAN1) is
# time slave (TTOCF.TM = 0) and sends 200 from Tx buffer 1 at cycle time
# 200 in every basic cycle. After RUN seconds (default 5) the BCM stops:
# the slave reaches its Watch_Trigger (missing reference message, S3) and
# stops all TT communication.
#
# Watch_Trigger at 1900 (3.8 ms): a reference message of the CAN_BCM may
# be delayed by up to 1.8 ms (software timer) before the slave reports a
# missing reference message.
#
# Expected: 100 and 200 alternating (pattern.txt), 200 at a constant
# offset after 100 (summary.txt) although the period of the BCM jitters
# (software timer), TTOST ms=slave sys=in_schedule while the BCM runs,
# el=S3 after the BCM stopped (snap.log).

USER_FRAMES=${FRAMES:-}

. "$(dirname "$0")/common.sh"

RUN=${RUN:-5}
# the recording ends 2 s after the last frame
FRAMES=${USER_FRAMES:-100000}

down
reset_config
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC		# reference message ID 0x100
echo "tm=0" > $D/cfg/TTOCF		# time slave
echo "ccm=0 entt=1" > $D/cfg/TTMLM	# 1 Tx_Trigger per matrix cycle

trig 00 "tm=200 type=tx_continuous mnr=1"
trig 01 "tm=1900 type=watch"
txbuf 01 "200#1122334455667788 add"

show_triggers
up_peer
up_peak
bcm_start 2 100#00
sleep 0.5
up
sleep 1
show
snap "BCM running"

( sleep $RUN; bcm_stop; sleep 0.5; snap "BCM stopped" ) &

EXTRA=$SNAPLOG record tt-10-slave
add_result pattern.txt "$TOOLS/pattern.sh" "$RESULT_DIR/candump.log" "$P2" 100
cat $SNAPLOG
