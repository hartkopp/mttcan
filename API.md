# mttcan debugfs interface

**Status:** implemented (commit `can: mttcan: add a debugfs interface for
the TT configuration`). Tested: event-driven mode, Level 1 time master
with the reference message (see the example below and the test results
in [README.md](README.md)). debugfs is
explicitly not an ABI: file names and formats may change at any time.

## Concept

* **SocketCAN** stays the data path: reception of all frames (including
  the reference messages), local echo, transmission in event-driven mode,
  bitrates and `ctrlmode` via netlink.
* The NVIDIA sysfs interface has been **removed** (reasons: see the end
  of [API_NV.md](API_NV.md)).
* The **device tree** only describes the hardware. The message RAM layout
  is defined by the driver for each operating mode, the operating mode
  and the complete TT configuration are set at runtime in **debugfs**.
* The configuration (mode, `cfg/`, filters, trigger memory, Tx buffers)
  is kept in the driver and written to the controller at
  `ip link set canX up`. The TT operation starts with the interface. The
  configuration is also restored after a bus-off restart and after
  resume.
* Changing the mode, `cfg/`, filters and trigger memory is only possible
  while the interface is **down** (`-EBUSY` otherwise). The runtime
  registers (`reg/`) and the Tx buffers (`txbuf/`) can also be written
  while the interface is up.

Requirements: `CONFIG_DEBUG_FS=y` (set in `multi_v7_defconfig`), debugfs
mounted at `/sys/kernel/debug` (default with systemd), root access.

## Location

```
/sys/kernel/debug/mttcan/<device>/
```

`<device>` is the name of the platform device (`4400e000.can` for the
FDCAN1 of the STM32MP15), so the path does not change when the network
interface is renamed. In the examples:

```
D=/sys/kernel/debug/mttcan/4400e000.can
```

```
$D/
  mode              operating mode: event, level0, level1, level2
  status            decoded TT status (reads TTOST!)
  regs              all registers except TTOST (read only)
  ttir_count        counters per TT interrupt source
  tt_stop           debug: stop the controller after n TT interrupts
  cfg/              configuration registers, written at start (down only)
    GFC XIDAM TTRMC TTOCF TTMLM TURCF TTIE TTTS
  reg/              runtime registers, direct access
    TTOCN TTGTP TTTMK
  filter/std/00..15 11 bit filter elements (down only)
  filter/xtd/00..15 29 bit filter elements (down only)
  trigger/00..63    trigger memory elements (down only)
  txbuf/00..31      dedicated Tx buffers (time-triggered mode)
```

## Message RAM layout

The driver uses a fixed layout per operating mode in the FDCAN1 part of
the shared message RAM (0x0000 - 0x13ff, 5120 bytes). All Rx and Tx
elements have 64 byte data fields (CAN FD).

| Section | event-driven | time-triggered |
| ------- | ------------ | -------------- |
| 11 bit filters (4 bytes) | 16 | 16 |
| 29 bit filters (8 bytes) | 16 | 16 |
| Rx FIFO 0 (72 bytes) | 32 | 24 |
| Rx FIFO 1, Rx buffers | - | - |
| Tx event FIFO (8 bytes) | 16 | 32 |
| Tx buffers (72 bytes) | 16 element Tx FIFO | 32 dedicated Tx buffers |
| trigger memory (8 bytes) | - | 64 |
| total | 3776 bytes | 4992 bytes |

The number of active filter elements (SIDFC.LSS, XIDFC.LSE) and trigger
elements (TTTMC.TME) is the index of the last element != 0 plus one.

## Field format

Registers and message RAM elements are shown and written as `key=value`
fields:

```
# cat $D/cfg/TTMLM
ccm=0 css=0 txew=0 entt=0x0 raw=0x00000000
# echo "ccm=3 txew=4" > $D/cfg/TTMLM
```

* Read: all fields, fields wider than 8 bits in hex, fields with names
  as names, at the end the raw value(s).
* Write: only the given fields are changed, the others keep their value.
  Values are decimal or hex with `0x` prefix. Values that do not fit into
  the field are rejected (`-ERANGE`).
* `raw=<word0>[,<word1>]` sets the complete value, `clear` sets 0.
* Unknown keys or invalid values: `-EINVAL`, nothing is changed.

## Files

### `mode`

Operating mode (TTOCF.OM). Writable while the interface is down.

| Mode | TTOCF.OM | Message RAM layout | socket TX |
| ---- | -------- | ------------------ | --------- |
| `event` | 0 | Tx FIFO | yes |
| `level1` | 1 | dedicated Tx buffers + trigger memory | no |
| `level2` | 2 | dedicated Tx buffers + trigger memory | no |
| `level0` | 3 | dedicated Tx buffers + trigger memory | no |

In the time-triggered modes:

* the driver sets CCCR.DAR (no automatic retransmission), TTTMC, TTRMC,
  TTOCF (with OM from `mode`), TTMLM, TURCF (with ELT), FDCAN_TTTS and
  TTIE, writes the trigger memory and the prepared Tx buffers, leaves
  CCCR.INIT and sets the add requests of the Tx buffers marked with
  `add`
* frames from sockets are **dropped** (counted as `tx_dropped`, rate
  limited kernel message). A CAN driver cannot return an error code to
  `write()`: the frame is queued in the qdisc before the driver sees it
* the TT interrupts are routed to interrupt line 1 (`int1`) if available
* transmissions from the Tx buffers are counted via the Tx event FIFO
  (`tx_packets`, `tx_bytes` and per Tx buffer in `txbuf/NN`)

### `status` (read only)

```
mode:  level1
CCCR:  init=0 cce=0 dar=1 csa=0
elements: sidf=0 xidf=0 trig=2
TTOST: el=S0 ms=current_master sys=in_schedule qgtp=0 qcs=1 rto=0x0 ...
TTCTC: cc=0 ct=0x1a2b raw=...
TTLGT: gt=0x... lt=0x... raw=...
TURNA: nav=0x... raw=...
TTCPT: ccv=0 swv=0x0 raw=...
TTCSM: csm=0x0 raw=...
TXBRP: 0x00000000
TXBTO: 0x00000000
TXBCF: 0x00000000
```

**Reading `status` reads TTOST and therefore serves the application
watchdog** (manual 2.3.59). For tests of the application watchdog do not
read `status`. With TTOCF.AWL = 0 (default) the watchdog is disabled.

### `regs` (read only)

Dump of all registers (`debugfs_create_regset32()`), including the TT
registers and the STM32MP15 FDCAN_TTTS register (offset 0x300), but
**without TTOST**.

### `ttir_count`

Counter per TTIR source (SBC, SMC, CSM, SOG, RTMI, TTMI, SWE, GTW, GTD,
GTE, TXU, TXO, SE1, SE2, ELC, IWT, WT, AW, CER). The handler counts all
set TTIR bits, but only the enabled interrupts (`cfg/TTIE`) trigger the
handler: the counters of disabled sources are not reliable. TT errors are
additionally printed at debug level (dynamic debug, `netdev_dbg()`: no
console output from the interrupt handler). Writing anything resets all
counters.

### `tt_stop`

Debug feature taken over from the NVIDIA driver (`tt-param`): if != 0,
the interrupt handler stops the controller (CCCR.INIT) after `tt_stop` TT
interrupts. The counter starts at 0 with every start of the interface.

### `cfg/` (down only)

Configuration registers, kept in the driver and written at start.

| File | Fields | Default | Notes |
| ---- | ------ | ------- | ----- |
| `GFC` | `anfs anfe rrfs rrfe` | 0 | 0 = accept non-matching frames into Rx FIFO 0 |
| `XIDAM` | `eidm` | 0x1fffffff | |
| `TTRMC` | `rmps xtd rid sid` | 0 | reference message: `sid` = 11 bit ID (bits 28:18 of `rid`), `rid` = 29 bit ID with `xtd=1`, `rmps=1`: payload from Tx buffer 0 |
| `TTOCF` | `gen tm ldsdl irto eecs awl egtf ecc evtp` | 0 | OM is set by `mode` |
| `TTMLM` | `ccm css txew entt` | 0 | `ccm` = cycle count max (0, 1, 3, 7, 15, 31, 63) |
| `TURCF` | `ncl dc` | 0 | `dc=0`: calculated by the driver for NTU = nominal bit time (NC = bit time in CAN clocks × DC, DC as large as possible). ELT is set by the driver |
| `TTIE` | `sbc smc csm sog rtmi ttmi swe gtw gtd gte txu txo se1 se2 elc iwt wt aw cer` | errors + sbc, smc, sog, gtw | TT interrupts in TT mode |
| `TTTS` | `swtdel evtsel` | 0 | STM32MP15 FDCAN_TTTS: stop watch trigger and event trigger input selection (RM0436, Table 444/446) |

### `reg/`

Runtime registers with direct hardware access (read-modify-write, the
given fields are changed). Writes take effect while the controller is
running.

| File | Fields | Use |
| ---- | ------ | --- |
| `TTOCN` | `sgt ecs swp sws rtie tmc ttie gcs fgp tmg nig escn lckc` | set global time, external clock sync, stop watch, register time mark, gap control (`fgp`, `tmg`, `nig`) |
| `TTGTP` | `tp ctp` | global time preset, cycle time target phase |
| `TTTMK` | `tm ticc lckm` | register time mark (TTIR.RTMI), `lckm` is read only |

### `filter/std/NN`, `filter/xtd/NN` (down only)

Filter elements (manual 2.4.5 / 2.4.6).

```
# std: sft=0..3 sfec=0..7 sfid1=<11 bit> sfid2=<11 bit>
echo "sft=2 sfec=1 sfid1=0x100 sfid2=0x7ff" > $D/filter/std/00
# xtd: eft=0..3 efec=0..7 efid1=<29 bit> efid2=<29 bit>
echo "eft=2 efec=1 efid1=0x1234 efid2=0x1fffffff" > $D/filter/xtd/00
```

* `sft`/`eft`: 0 = range, 1 = dual ID, 2 = classic (ID/mask), 3 =
  disabled (`eft` 3: range without XIDAM)
* `sfec`/`efec`: 0 = disabled, 1 = Rx FIFO 0, 2 = Rx FIFO 1, 3 = reject,
  4 = set priority, 5 = priority + FIFO 0, 6 = priority + FIFO 1, 7 = Rx
  buffer / debug message
* The layout has no Rx FIFO 1 and no Rx buffers: use `sfec`/`efec` 1, 3,
  4 or 5.
* The filter element index is the MNR of an `Rx_Trigger`.

### `trigger/NN` (down only)

Trigger memory elements (manual 2.4.7). The elements have to be sorted
by time mark (and cycle code), the number of elements is the index of the
last element != 0 plus one.

```
# cat $D/trigger/00
tm=0x0 cc=0 asc=0 tmin=0 tmex=0 type=tx_ref ftype=0 mnr=0 msc=0 raw=0x00000000,0x00000000
```

| Field | Meaning |
| ----- | ------- |
| `tm` | time mark (cycle time in NTU) |
| `cc` | cycle code (0b000000x = every cycle, see TTCAN.md) |
| `asc` | asynchronous serial communication (not available on the STM32MP15) |
| `tmin`, `tmex` | time mark event internal (TTIR.TTMI) / external (m_ttcan_tmp output) |
| `type` | `tx_ref`, `tx_ref_gap`, `tx_single`, `tx_continuous`, `tx_arbitration`, `tx_merged`, `watch`, `watch_gap`, `rx`, `time_base`, `end_of_list` (or 0..10) |
| `ftype` | `rx`: 0 = 11 bit filter, 1 = 29 bit filter |
| `mnr` | message number: Tx buffer (Tx triggers) or filter element (`rx`) |
| `msc` | message status count (maintained by the hardware, see below) |

While the interface is running in a time-triggered mode, a second line
`ram: ...` shows the element in the message RAM, including the current
MSC maintained by the hardware.

### `txbuf/NN`

Dedicated Tx buffers in time-triggered operation. This is the explicit
frame → Tx buffer mapping (the MNR of the Tx triggers).

**Tx buffer 0** belongs to the reference message of a (potential) time
master (manual 4.7.1): with TTRMC `rmps=1` and a pending request for Tx
buffer 0 the additional payload (Level 1: bytes 2-8, Level 0/2: bytes
5-8) and the DLC of the reference message are taken from Tx buffer 0.
The transmission of the reference message also sets TXBTO bit 0. Use Tx
buffers 1-31 for the Tx triggers.

Write (frames in `cansend` notation):

| Input | Function |
| ----- | -------- |
| `<frame>` | store the frame, no add request |
| `<frame> add` | store the frame and set the add request |
| `add` | set the add request for the stored frame |
| `cancel` | cancellation request (TXBCR), no add request at the next start |
| `clear` | cancellation request, remove the stored frame and reset the Tx event counter |

Frame notation as in `cansend`: `123#1122334455667788` (11 bit ID),
`12345678#11` (29 bit ID), `123#R` / `123#R4` (RTR), `123##1112233`
(CAN FD, flags digit: 1 = BRS, 2 = ESI). CAN FD frames are padded with 0
to the next valid CAN FD length.

* Interface **down** (any mode): the frame is stored. At the start of a
  time-triggered mode all stored frames are written into the Tx buffers
  and the add requests of the frames marked with `add` are set.
* Interface **up** in a time-triggered mode: update procedure of the
  manual (4.7.3): a pending request is cancelled (TXBCR, wait for TXBCF
  up to 100 ms), then the buffer is written and with `add` the add
  request is set. The buffer must be written **before** the trigger
  element that precedes the `Tx_Trigger` (the Tx handler reads the
  buffer there). The driver cannot check this; use e.g. a
  `time_base` trigger with `tmin=1` before the `Tx_Trigger` as
  synchronisation point.
* Interface up in event-driven mode: `-EOPNOTSUPP`.

Read:

```
123#1122334455667788 add=1
ram: 123#1122334455667788 txbrp=1 txbto=0 txbcf=0
count=17 ts=0x1234
```

Line 1: stored frame (`-` if none). Line 2 (interface up, TT mode): the
content of the Tx buffer in the message RAM and the state bits. Line 3:
number of transmissions from this buffer (Tx events) and the timestamp
of the last transmission (TSCV, 16 bit). The counter is kept over
down/up of the interface (like the interface statistics) and reset by
`clear`.

## Example: Level 1 time master with the reference message only

Tested on the DK1 (500 kbit/s, NTU = bit time = 2 µs):

```
D=/sys/kernel/debug/mttcan/4400e000.can
ip link set can1 down
echo level1 > $D/mode
echo "sid=0x100" > $D/cfg/TTRMC            # reference message ID 0x100
echo "tm=1" > $D/cfg/TTOCF                 # time master, AWL=0
echo "ccm=0 entt=0" > $D/cfg/TTMLM         # 1 basic cycle per matrix cycle
echo "tm=999 cc=0 type=tx_ref" > $D/trigger/00   # basic cycle 1000 NTU = 2 ms
echo "tm=1100 cc=0 type=watch" > $D/trigger/01
ip link set can1 up type can bitrate 500000
cat $D/status
cat $D/ttir_count
```

Expected: the reference message (ID 0x100, DLC 1 in Level 1, cycle count
in the data byte) every 2 ms on the bus, TTOST `ms=current_master
sys=in_schedule el=S0`, SBC counter increasing. Period and jitter can be
measured with the hardware timestamps of the PEAK adapter.

## Example: exclusive time window with a Tx buffer

Tested on the DK1, continues the example above: frame `200` from Tx
buffer 1 in every basic cycle at cycle time 200 NTU.

```
ip link set can1 down
echo "ccm=0 entt=1" > $D/cfg/TTMLM         # 1 Tx_Trigger per matrix cycle
echo "tm=100 type=time_base" > $D/trigger/00
echo "tm=200 type=tx_continuous mnr=1" > $D/trigger/01
echo "tm=300 type=time_base" > $D/trigger/02   # required, see below
echo "tm=999 type=tx_ref" > $D/trigger/03
echo "tm=1100 type=watch" > $D/trigger/04
echo "200#1122334455667788 add" > $D/txbuf/01
ip link set can1 up type can bitrate 500000
```

Result: `100 [1] 00` and `200 [8] 11 22 33 44 55 66 77 88` alternating,
SOF to SOF 402 us (the PEAK timestamps are taken at the end of the
frame: 516 us).

* `entt` must match the number of Tx_Triggers in the matrix cycle (Tx
  underflow S1 / overflow S2 otherwise).
* **The Tx_Ref_Trigger must not follow a Tx_Trigger directly** (see
  [TTCAN.md](TTCAN.md), section 6): without the Time_Base_Trigger at 300
  the FSE switches to the Tx_Ref_Trigger when the Tx_Trigger at 200
  becomes active, the reference message is loaded into the output buffer
  before the frame of Tx buffer 1 starts, and the bus shows a reference
  message at cycle time 200 (which restarts the basic cycle). The Tx event
  FIFO reports a transmission of Tx buffer 1 nevertheless. Consecutive
  Tx_Triggers (e.g. Tx buffer 2 at 400 directly after Tx buffer 1 at 200)
  work without a trigger in between.

## Open points

* TT errors as CAN error frames to user space (in addition to the
  counters and the debug messages).
* Access to the TT time base (cycle time / global time) for received
  frames (e.g. as hardware timestamp).
* Rx buffers (`sfec=7`) and Rx FIFO 1 in the TT layout.
* Transmitter delay compensation via netlink (`tdco`), as in `m_can`.

---

*Documented by Claude Opus 5.5*
