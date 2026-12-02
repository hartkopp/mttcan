#!/bin/sh
# Level 1 time master with two consecutive exclusive time windows.
#
# 200#1122334455667788 from Tx buffer 1 at 200 and 201#0102030405060708
# from Tx buffer 2 at 400 (directly after the first Tx_Trigger, works
# without a trigger in between), Time_Base_Trigger at 500 before the
# Tx_Ref_Trigger.

. "$(dirname "$0")/common.sh"

down
reset_config
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC
echo "tm=1" > $D/cfg/TTOCF
echo "ccm=0 entt=2" > $D/cfg/TTMLM	# 2 Tx_Triggers per matrix cycle

trig 00 "tm=100 type=time_base"
trig 01 "tm=200 type=tx_continuous mnr=1"
trig 02 "tm=400 type=tx_continuous mnr=2"
trig 03 "tm=500 type=time_base"
trig 04 "tm=999 type=tx_ref"
trig 05 "tm=1100 type=watch"

txbuf 01 "200#1122334455667788 add"
txbuf 02 "201#0102030405060708 add"

show_triggers
up_peer
up_peak
up
sleep 1
show
record tt-03-two-tx
