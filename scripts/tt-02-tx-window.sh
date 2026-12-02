#!/bin/sh
# Level 1 time master with an exclusive time window.
#
# 200#1122334455667788 from Tx buffer 1 at cycle time 200 in every basic
# cycle. The Time_Base_Trigger at 300 is required: the Tx_Ref_Trigger must
# not follow a Tx_Trigger directly (see TTCAN.md, section 6).
#
# Parameter: single (Tx_Trigger_Single, send once per "add") or
# continuous (default).

. "$(dirname "$0")/common.sh"

TYPE=tx_continuous
[ "$1" = single ] && TYPE=tx_single

down
reset_config
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC
echo "tm=1" > $D/cfg/TTOCF
echo "ccm=0 entt=1" > $D/cfg/TTMLM	# 1 Tx_Trigger per matrix cycle

trig 00 "tm=100 type=time_base"
trig 01 "tm=200 type=$TYPE mnr=1"
trig 02 "tm=300 type=time_base"
trig 03 "tm=999 type=tx_ref"
trig 04 "tm=1100 type=watch"

if [ "$TYPE" = tx_single ]; then
	txbuf 01 "200#1122334455667788"
	echo "send once: echo add > $D/txbuf/01"
else
	txbuf 01 "200#1122334455667788 add"
	echo "payload update: echo \"200#AABBCCDDEEFF0011 add\" > $D/txbuf/01"
fi

show_triggers
up_peer
up_peak
up
sleep 1
show
cat $D/txbuf/01
record "tt-02-tx-window-${TYPE#tx_}"
