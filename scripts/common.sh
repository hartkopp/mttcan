# Common settings and helpers for the mttcan test scripts (sourced).
#
# Environment:
#   BITRATE   nominal bitrate (default 500000)
#   FD        1: CAN FD with DBITRATE (default: classic CAN)
#   DBITRATE  data bitrate for FD=1 (default 2000000)
#   FRAMES    number of frames recorded with the PEAK adapter (default 5000)
#   RESULTS   directory for the results (default ../results)
#   EXTRA     additional files copied into the result directory
#   MASTER    interface of the BCM time master (default: FDCAN2 m_can)
#   BCMTIMER  default: default CAN_BCM timer instead of TX_TIMER_FORWARD

set -e

# C locale: decimal point for awk/printf (e.g. German locale on the DK1)
export LC_ALL=C

BITRATE=${BITRATE:-500000}
DBITRATE=${DBITRATE:-2000000}
FD=${FD:-0}
FRAMES=${FRAMES:-5000}

SCRIPTS=$(cd "$(dirname "$0")" && pwd)
TOOLS=$SCRIPTS/tools
RESULTS=${RESULTS:-$SCRIPTS/../results}

D=/sys/kernel/debug/mttcan/4400e000.can
M=$(ls /sys/bus/platform/devices/4400e000.can/net/ 2>/dev/null || true)
C=$(ls /sys/bus/platform/devices/4400f000.can/net/ 2>/dev/null || true)

if [ ! -d "$D" ] || [ -z "$M" ]; then
	echo "mttcan (FDCAN1, 4400e000.can) or its debugfs directory not found"
	exit 1
fi

# PEAK PCAN-USB (Pro FD) channels: observer with hardware timestamps
P1=
P2=
for n in /sys/class/net/*; do
	drv=$(readlink -f "$n/device/driver" 2>/dev/null || true)
	if [ "${drv##*/}" = peak_usb ]; then
		if [ -z "$P1" ]; then P1=${n##*/}; elif [ -z "$P2" ]; then P2=${n##*/}; fi
	fi
done

# load the CAN protocol modules now: loading them during a test (first
# candump/cansend after boot) delays the CAN_BCM timer by milliseconds
modprobe -a can-raw can-bcm 2>/dev/null || true

echo "mttcan=$M m_can=${C:-none} peak=${P1:-none} ${P2:-} bitrate=$BITRATE fd=$FD"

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

# PEAK channels on the bus (acknowledge, hardware timestamps)
up_peak() {
	for p in $P1 $P2; do
		ip link set "$p" down
		ip link set "$p" up type can $CANOPTS
	done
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

# BCM time master (tools/bcm.py) on MASTER (default: FDCAN2 m_can, or e.g.
# MASTER=$P1 for the first PEAK channel). One bcm.py process per script,
# controlled via a FIFO (file descriptor 3, also from background jobs).
MASTER=${MASTER:-$C}
BCMPID=
BCMFIFO=/tmp/mttcan-bcm.fifo

# bcm_start <interval in ms> <frame> [<frame> ...]: set up or update the
# cyclic transmission, the first frame is sent immediately
bcm_start() {
	if [ -z "$BCMPID" ]; then
		[ -n "$MASTER" ] || { echo "no interface for the BCM time master"; exit 1; }
		command -v python3 > /dev/null || { echo "python3 needed for tools/bcm.py"; exit 1; }
		rm -f $BCMFIFO
		mkfifo $BCMFIFO
		[ "$BCMTIMER" = default ] && bcmopt=-d || bcmopt=
		python3 -I "$TOOLS/bcm.py" $bcmopt "$MASTER" < $BCMFIFO &
		BCMPID=$!
		exec 3> $BCMFIFO
		trap bcm_close EXIT
	fi
	echo "$*" >&3
	echo "$(date +%T.%N | cut -c1-12) BCM on $MASTER: every $1 ms: $(shift; echo "$@")"
}

# bcm_stop: stop the cyclic transmission
bcm_stop() {
	echo stop >&3
	echo "$(date +%T.%N | cut -c1-12) BCM on $MASTER stopped"
}

bcm_close() {
	[ -n "$BCMPID" ] || return 0
	exec 3>&-
	kill $BCMPID 2>/dev/null || true
	wait $BCMPID 2>/dev/null || true
	rm -f $BCMFIFO
	BCMPID=
}

# snap <label>: append the TT status and the TT interrupt counters != 0
# with a time stamp to SNAPLOG (copied into the result with EXTRA=$SNAPLOG)
SNAPLOG=/tmp/snap.log
rm -f $SNAPLOG
snap() {
	{
		echo "== $(date +%T.%N | cut -c1-12) $*"
		grep -E "^TTOST|^TTCTC|^TTCSM" $D/status
		awk '$2 != 0' $D/ttir_count | tr '\n' ' '
		echo
	} >> $SNAPLOG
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

# show the configuration (mode, cfg/, triggers, Tx buffers, filters)
dump_config() {
	echo "mode: $(cat $D/mode)"
	for f in $D/cfg/*; do echo "${f##*/}: $(cat $f)"; done
	echo "triggers:"
	show_triggers
	echo "Tx buffers:"
	for i in $(seq -w 0 31); do
		t=$(head -1 $D/txbuf/$i)
		[ "$t" = "-" ] || echo "$i: $t"
	done
	echo "filters:"
	for i in $(seq -w 0 15); do
		for t in std xtd; do
			f=$(cat $D/filter/$t/$i)
			case "$f" in
			*"raw=0x00000000"|*"raw=0x00000000,0x00000000") ;;
			*) echo "$t/$i: $f" ;;
			esac
		done
	done
}

# reference message ID from TTRMC as printed by candump (e.g. 100)
ref_id() {
	sid=$(sed -n 's/.* sid=0x\([0-9a-f]*\) .*/\1/p' $D/cfg/TTRMC)
	printf "%03X" "0x${sid:-100}"
}

# record <name>: record FRAMES frames with the second PEAK channel (hardware
# timestamps), save configuration, status, registers and statistics, run
# the offset evaluation and pack everything into <RESULTS>/<name>-<time>.tar.gz
record() {
	name=$1
	if [ -z "$P2" ]; then
		echo "no PEAK adapter with two channels found, nothing recorded"
		return 0
	fi

	dir=$RESULTS/$name-$(date +%Y%m%d-%H%M%S)
	mkdir -p "$dir"
	RESULT_DIR=$dir

	# start the recording first, collect the configuration meanwhile
	echo "recording $FRAMES frames on $P2 ..."
	candump -H -T 2000 -n "$FRAMES" -f "$dir/candump.log" "$P2,0:0,#FFFFFFFF" &
	cdpid=$!

	{
		echo "test: $name"
		echo "date: $(date)"
		echo "kernel: $(uname -r)"
		echo "mttcan=$M m_can=${C:-none} peak=$P1 $P2"
		echo "can options: $CANOPTS"
		echo
		dump_config
	} > "$dir/config.txt"

	wait $cdpid || true

	# additional files of the test (e.g. a monitor log)
	[ -z "$EXTRA" ] || cp $EXTRA "$dir/"

	show > "$dir/status.txt"
	cat $D/status > "$dir/status-full.txt"
	cat $D/regs > "$dir/regs.txt"
	for i in $(seq -w 0 31); do
		[ "$(head -1 $D/txbuf/$i)" = "-" ] || { echo "== $i"; cat $D/txbuf/$i; }
	done > "$dir/txbuf.txt"
	for i in $M $C $P1 $P2; do ip -s -d link show "$i"; done > "$dir/links.txt"
	dmesg | tail -50 > "$dir/dmesg.txt"
	"$TOOLS/offsets.sh" "$dir/candump.log" "$P2" "$(ref_id)" > "$dir/summary.txt"

	tar -C "$RESULTS" -czf "$dir.tar.gz" "${dir##*/}"

	echo "== summary"
	cat "$dir/summary.txt"
	echo "== result: $dir.tar.gz"
}

# add_result <file> <command> [<args>]: run an evaluation on the last
# result (RESULT_DIR), save and show its output and update the archive
add_result() {
	[ -n "$RESULT_DIR" ] || return 0
	f=$1
	shift
	echo "== ${f%.txt}"
	"$@" | tee "$RESULT_DIR/$f"
	tar -C "${RESULT_DIR%/*}" -czf "$RESULT_DIR.tar.gz" "${RESULT_DIR##*/}"
}
