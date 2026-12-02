#!/bin/sh
# Level 1 time master, reference message only.
#
# Reference message ID 0x100 every 1000 NTU (500 kbit/s: 2 ms).
# Expected on the bus: 100#00 every ~2 ms.

. "$(dirname "$0")/common.sh"

down
reset_config
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC		# reference message ID 0x100
echo "tm=1" > $D/cfg/TTOCF		# time master, application watchdog off
echo "ccm=0 entt=0" > $D/cfg/TTMLM	# 1 basic cycle per matrix cycle

trig 00 "tm=999 type=tx_ref"
trig 01 "tm=1100 type=watch"

show_triggers
up_peer
up_peak
up
sleep 1
show
record tt-01-ref
