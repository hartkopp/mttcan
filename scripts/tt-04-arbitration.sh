#!/bin/sh
# Level 1 time master with an arbitrating time window.
#
# 200#1122334455667788 from Tx buffer 1 with Tx_Trigger_Arbitration at
# cycle time 200, add request every ADDGAP seconds (see below). In an arbitrating window the frame competes with frames
# of other nodes (CAN arbitration). A lost arbitration or a disturbance is
# repeated at the next matching Tx_Trigger, the MSC is not updated.
#
# Event traffic from FDCAN2 (m_can) during the recording with CANGEN:
#   CANGEN="-g 5 -I 150 -L 8 -D i" ./tt-04-arbitration.sh  (higher priority than 0x200)
#   CANGEN="-g 5 -I 300 -L 8 -D i" ./tt-04-arbitration.sh  (lower priority than 0x200)
#
# The event traffic does not know the schedule: a frame on the bus at the
# time mark of the Tx_Ref_Trigger delays the reference message by up to
# one frame (8 byte classic frame: up to ~135 bit = 135 NTU). The
# Watch_Trigger must leave room for this, otherwise it is reached (TTIR.WT,
# error level S3, all TT communication stopped until the next start).
# A frame of the arbitrating window is only started if the bus is idle
# within the Tx enable window (TTMLM.TXEW + 1 NTU, maximum 16 NTU).

. "$(dirname "$0")/common.sh"

down
reset_config
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC
echo "tm=1" > $D/cfg/TTOCF
echo "ccm=0 entt=1 txew=15" > $D/cfg/TTMLM	# Tx enable window 16 NTU

trig 00 "tm=100 type=time_base"
trig 01 "tm=200 type=tx_arbitration mnr=1"
trig 02 "tm=300 type=time_base"
trig 03 "tm=999 type=tx_ref"
trig 04 "tm=1400 type=watch"	# room for a delayed reference message

txbuf 01 "200#1122334455667788 add"

show_triggers
up_peer
up_peak
up
sleep 1
show
cat $D/txbuf/01

# Tx_Trigger_Arbitration sends Tx buffer 1 once per add request (TXBRP is
# reset after the transmission). Set the add request every ADDGAP seconds
# during the recording (default 0.01 = 10 ms, 0: off).
ADDGAP=${ADDGAP:-0.01}
PIDS=
if [ "$ADDGAP" != 0 ]; then
	( while :; do echo add > $D/txbuf/01; sleep "$ADDGAP"; done ) &
	PIDS="$PIDS $!"
fi

# optional event traffic from FDCAN2 during the recording:
# CANGEN="-g 5 -I 150 -L 8 -D i" ./tt-04-arbitration.sh
if [ -n "$CANGEN" ] && [ -n "$C" ]; then
	cangen "$C" $CANGEN &
	PIDS="$PIDS $!"
fi
trap 'kill $PIDS 2>/dev/null' EXIT
record tt-04-arbitration
