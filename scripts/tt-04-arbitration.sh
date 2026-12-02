#!/bin/sh
# Level 1 time master with an arbitrating time window.
#
# 200#1122334455667788 from Tx buffer 1 with Tx_Trigger_Arbitration at
# cycle time 200. In an arbitrating window the frame competes with frames
# of other nodes (CAN arbitration). A lost arbitration or a disturbance is
# repeated at the next matching Tx_Trigger, the MSC is not updated.
#
# Event traffic from FDCAN2 (m_can), e.g.:
#   cangen <m_can> -g 0.5 -I 150 -L 8 -D i   (higher priority than 0x200)
#   cangen <m_can> -g 0.5 -I 300 -L 8 -D i   (lower priority than 0x200)

. "$(dirname "$0")/common.sh"

down
reset_config
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC
echo "tm=1" > $D/cfg/TTOCF
echo "ccm=0 entt=1" > $D/cfg/TTMLM

trig 00 "tm=100 type=time_base"
trig 01 "tm=200 type=tx_arbitration mnr=1"
trig 02 "tm=300 type=time_base"
trig 03 "tm=999 type=tx_ref"
trig 04 "tm=1100 type=watch"

txbuf 01 "200#1122334455667788 add"

show_triggers
up_peer
up
sleep 1
show
cat $D/txbuf/01
echo "event traffic: cangen $C -g 0.5 -I 150 -L 8 -D i"
