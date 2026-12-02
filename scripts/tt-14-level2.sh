#!/bin/sh
# Level 2 time slave on a CAN_BCM time master (diagnosis for tt-12-gap.sh).
#
# tt-12-gap.sh: the Level 2 slave reported Watch_Trigger reached (S3)
# about 5 ms after the first reference message (all reference messages
# with Disc_Bit = 1 and Master_Ref_Mark = 0). This test compares the
# reference message content (REF):
#
#   mrm   (default) Disc_Bit = 0, consistent Master_Ref_Mark: CAN_BCM
#         sequence of 64 frames every 2.048 ms (1024 NTU at 500 kbit/s),
#         Master_Ref_Mark + 1024 per frame (wraps at 65536 after 64 frames)
#   disc  Disc_Bit = 1, Master_Ref_Mark = 0 every 2 ms (as in tt-12)
#
# LDSDL: synchronization deviation limit SDL = 2^(LDSDL + 5) in units of
# TURNA.NAV (NC = 0x1ffe0 = 131040 at NTU = bit time): LDSDL=0 (default)
# 32 = 244 ppm, LDSDL=7 4096 = 3.1 % (the maximum).
#
# GEN=1: external event-synchronized operation (TTOCF.GEN, as in tt-12,
# with Watch_Trigger_Gap at 0xff00), default GEN=0. The M_TTCAN sends 200
# at 200 in every basic cycle. After RUN s (default 5) the BCM stops.
#
# Level 2 reference message: byte 1 Next_is_Gap/Cycle_Count, byte 2
# NTU_Res/Disc_Bit (bit 0), bytes 3-4 Master_Ref_Mark (little endian).

USER_FRAMES=${FRAMES:-}

. "$(dirname "$0")/common.sh"

REF=${REF:-mrm}
GEN=${GEN:-0}
LDSDL=${LDSDL:-0}
RUN=${RUN:-5}
FRAMES=${USER_FRAMES:-100000}

down
reset_config
echo level2 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC		# reference message ID 0x100
echo "tm=0 gen=$GEN ldsdl=$LDSDL" > $D/cfg/TTOCF	# time slave
echo "ccm=0 entt=1" > $D/cfg/TTMLM	# 1 Tx_Trigger per matrix cycle

trig 00 "tm=200 type=tx_continuous mnr=1"
trig 01 "tm=1900 type=watch"
[ "$GEN" = 0 ] || trig 02 "tm=0xff00 type=watch_gap"
txbuf 01 "200#1122334455667788 add"

show_triggers
up_peer
up_peak
case "$REF" in
mrm)
	frames=
	for i in $(seq 0 63); do
		frames="$frames 100#00.00.00.$(printf %02X $((i * 4)))"
	done
	bcm_start 2.048 $frames
	;;
disc)
	bcm_start 2 100#00.01.00.00
	;;
*)
	echo "REF=mrm or REF=disc"
	exit 1
	;;
esac
sleep 0.5
snap "BCM running, before up"
up
sleep 0.2
snap "0.2 s after up"
sleep 0.8
show
snap "1 s after up"

( sleep $RUN; bcm_stop; sleep 0.5; snap "BCM stopped" ) &

EXTRA=$SNAPLOG record tt-14-level2-$REF-gen$GEN-ldsdl$LDSDL
add_result pattern.txt "$TOOLS/pattern.sh" "$RESULT_DIR/candump.log" "$P2" 100
add_result dmesg-mttcan.txt sh -c "dmesg | grep mttcan | tail -20"
cat $SNAPLOG
