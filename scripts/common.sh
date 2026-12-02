# Common settings and helpers for the mttcan test scripts (sourced).
#
# Environment:
#   BITRATE   nominal bitrate (default 500000)
#   FD        1: CAN FD with DBITRATE (default: classic CAN)
#   DBITRATE  data bitrate for FD=1 (default 2000000)

set -e

BITRATE=${BITRATE:-500000}
DBITRATE=${DBITRATE:-2000000}
FD=${FD:-0}

D=/sys/kernel/debug/mttcan/4400e000.can
M=$(ls /sys/bus/platform/devices/4400e000.can/net/ 2>/dev/null || true)
C=$(ls /sys/bus/platform/devices/4400f000.can/net/ 2>/dev/null || true)

if [ ! -d "$D" ] || [ -z "$M" ]; then
	echo "mttcan (FDCAN1, 4400e000.can) or its debugfs directory not found"
	exit 1
fi

echo "mttcan=$M m_can=${C:-none} bitrate=$BITRATE fd=$FD"

if [ "$FD" = 1 ]; then
	CANOPTS="bitrate $BITRATE dbitrate $DBITRATE fd on"
else
	CANOPTS="bitrate $BITRATE fd off"
fi

# mttcan interface down / up
down() {
	ip link set "$M" down
}

up() {
	ip link set "$M" up type can $CANOPTS restart-ms 100
}

# FDCAN2 (m_can) as second node on the bus (acknowledge, event traffic)
up_peer() {
	[ -n "$C" ] || return 0
	ip link set "$C" down
	ip link set "$C" up type can $CANOPTS restart-ms 100
}

# reset the complete configuration to the driver defaults (interface down)
reset_config() {
	for i in $(seq -w 0 63); do echo clear > $D/trigger/$i; done
	for i in $(seq -w 0 31); do echo clear > $D/txbuf/$i; done
	for i in $(seq -w 0 15); do
		echo clear > $D/filter/std/$i
		echo clear > $D/filter/xtd/$i
	done
	echo raw=0 > $D/cfg/GFC
	echo raw=0x1fffffff > $D/cfg/XIDAM
	echo raw=0 > $D/cfg/TTRMC
	echo raw=0 > $D/cfg/TTOCF
	echo raw=0 > $D/cfg/TTMLM
	echo raw=0 > $D/cfg/TURCF
	echo raw=0x7ff8b > $D/cfg/TTIE
	echo raw=0 > $D/cfg/TTTS
	echo 0 > $D/tt_stop
	echo 0 > $D/ttir_count
	echo event > $D/mode
}

# trigger element: trig <index 00..63> "<fields>"
trig() {
	echo "$2" > $D/trigger/$1
}

# Tx buffer: txbuf <index 00..31> "<frame> [add]"
txbuf() {
	echo "$2" > $D/txbuf/$1
}

# show the TT status and the TT interrupt counters != 0
show() {
	grep -E "^mode|TTOST|TTCTC|TTCSM|TXB" $D/status
	awk '$2 != 0' $D/ttir_count
}

# show the configured trigger list (elements != 0)
show_triggers() {
	for i in $(seq -w 0 63); do
		t=$(cat $D/trigger/$i)
		case "$t" in
		*"raw=0x00000000,0x00000000"*) ;;
		*) echo "$i: $t" ;;
		esac
	done
}
