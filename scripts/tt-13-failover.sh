#!/bin/sh
# Potential time master: failover from a CAN_BCM time master to the M_TTCAN
# and back.
#
# Time master 1: CAN_BCM on MASTER (default: FDCAN2 m_can), reference
# message 100#00 every 2 ms (ID 0x100: master priority 0, the highest).
# Time master 2: the M_TTCAN (FDCAN1), potential time master with ID 0x101
# (master priority 1), Tx_Ref_Trigger at 1050, Initial Reference Trigger
# Offset IRTO = 127: as backup time master it would send its reference
# message at cycle time 1050 + 127 = 1177 (2354 us), later than the BCM
# (2000 us). The M_TTCAN sends 200 at cycle time 200 in every basic cycle.
#
# Phases of PHASE s (default 4) each:
#   A  BCM running: the M_TTCAN is backup master (ms=backup_master)
#   B  BCM stopped: the M_TTCAN takes over (ms=current_master), 101#00
#   C  BCM running again: the higher priority wins, back to backup master
#   D  BCM stopped: the M_TTCAN takes over again
# then the M_TTCAN is taken down (end of the recording).
#
# Expected (pattern.txt, idcount.txt): 100#00: 200 in A and C, 101#00: 200
# in B and D, every basic cycle with exactly one 200 (snap.log for TTOST).

USER_FRAMES=${FRAMES:-}

. "$(dirname "$0")/common.sh"

PHASE=${PHASE:-4}
FRAMES=${USER_FRAMES:-100000}

down
reset_config
echo level1 > $D/mode
echo "sid=0x101" > $D/cfg/TTRMC		# reference message ID 0x101: priority 1
echo "tm=1 irto=127" > $D/cfg/TTOCF	# potential time master
echo "ccm=0 entt=1" > $D/cfg/TTMLM	# 1 Tx_Trigger per matrix cycle

trig 00 "tm=200 type=tx_continuous mnr=1"
trig 01 "tm=300 type=time_base"
trig 02 "tm=1050 type=tx_ref"
trig 03 "tm=1900 type=watch"
txbuf 01 "200#1122334455667788 add"

show_triggers
up_peer
up_peak
bcm_start 2 100#00
sleep 0.5
up
sleep 1
show
snap "A: BCM time master running"

(
	sleep $PHASE
	bcm_stop
	sleep 1
	snap "B: BCM stopped"
	sleep $((PHASE - 1))
	bcm_start 2 100#00
	sleep 1
	snap "C: BCM running again"
	sleep $((PHASE - 1))
	bcm_stop
	sleep 1
	snap "D: BCM stopped again"
	sleep $((PHASE - 1))
	down
	echo "$M down"
) &

EXTRA=$SNAPLOG record tt-13-failover
add_result pattern.txt "$TOOLS/pattern.sh" "$RESULT_DIR/candump.log" "$P2" 100,101
add_result idcount.txt "$TOOLS/idcount.sh" "$RESULT_DIR/candump.log" "$P2" 0.5
cat $SNAPLOG
