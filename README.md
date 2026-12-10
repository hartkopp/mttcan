# mttcan - experiments with the Bosch M_TTCAN time-triggered CAN features

This project ports the NVIDIA out-of-tree `mttcan` Linux driver for the
Bosch M_TTCAN CAN controller to a current mainline kernel and to the
**STM32MP157A-DK1** board. The goal is to make the **time-triggered CAN
(TTCAN, ISO 11898-4)** features of the controller accessible and to try
them out on real hardware.

## Idea

The Bosch M_TTCAN IP core is an M_CAN (CAN / CAN FD) controller with an
additional time-triggered extension: trigger memory, reference message
handling, cycle/matrix scheduling, global time and clock synchronisation
(registers 0x100 - 0x140, trigger memory in the message RAM).

* The mainline `m_can` driver supports the M_CAN part only. It uses the
  Tx FIFO, but time-triggered operation needs dedicated Tx buffers, and
  there is no support for the trigger memory or the TT registers.
* NVIDIA ships the M_TTCAN core in its Tegra SoCs (T186/T194/T234/T264)
  together with an out-of-tree driver (`nvidia-oot`). The TT features are
  exposed only as a register-level sysfs interface, and they do not seem to
  be used in practice. The NVIDIA device tree binding, for example, has no
  `tt-param` and configures no dedicated Tx buffers.
* The STM32MP15 SoC contains two FDCAN controllers. **FDCAN1 is an
  M_TTCAN**, FDCAN2 is a plain M_CAN. STM documents this as "FDCAN1
  supports TTCAN". In mainline both are driven by `m_can`, without TT
  support.

This leads to the question: *what can the TT hardware do, how is it
configured, and which parts of it are worth a proper API?*

The intention is **not** to upstream TTCAN hardware support. Time-triggered
behaviour on CAN is usually built in software on top of plain CAN (OSEK
COM / AUTOSAR COM, CANopen SYNC). In Linux this is the domain of the
`CAN_BCM`. The experience from this project should help to improve the
`CAN_BCM`. Two ideas are a fixed-rate (phase stable) timer mode and a
`TX_SYNC` operation that synchronises cyclic transmissions to a received
reference message. The first one is in the patch series now as the new
TX_SETUP flag `TX_TIMER_FORWARD` (`can: bcm: add TX_TIMER_FORWARD for phase
stable cyclic transmissions`, see [Level 1 time slave](#level-1-time-slave)). TT hardware could then be an optional backend for
better timing precision, while the API stays hardware independent.

## Approach

The NVIDIA driver is used as the code base, not an extension of the
mainline `m_can` driver. It already contains the TT register definitions,
the message RAM layout including trigger memory, a Tx path with dedicated
Tx buffers and the TT interrupt handling. This is the shortest way to
"gain experience". The patches are kept as a clean series of small
commits on top of an unmodified import of the NVIDIA sources.

| Step | Content | Status |
| ---- | ------- | ------ |
| 1 | Import the NVIDIA driver unmodified (`drivers/net/can/mttcan/`) | done |
| 2 | Kconfig/Kbuild integration (`CONFIG_CAN_MTTCAN`) | done |
| 3 | Port to mainline 7.4 and ARM32: remove the NVIDIA/Tegra dependencies (conftest, `nvpps`, Tegra headers), resolve the `NV_*` conftest switches to the current kernel API, ARM32 fixes (`spec_bar()`, arm64 counter access, 64 bit divisions, format strings) | done |
| 4 | STM32MP15 integration: compatible `st,stm32mp15-mttcan`, resources by name, clocks `hclk`/`cclk`, shared `FDCAN_R` reset, optional Tegra glue registers, shared message RAM, DT for FDCAN1 on the DK1; fix of the probe error handling | done (not tested on hardware yet) |
| 5 | Event-driven (non-TT) test: `mttcan` on FDCAN1 against mainline `m_can` on FDCAN2 (see [Test results](#test-results-step-5)) | done |
| 6 | Remove the NVIDIA HAL (see [Driver structure](#driver-structure-after-step-6) and [API_NV.md](API_NV.md), H - N): Tegra support removed, flat source directory, `can_rx_offload` instead of the HAL message lists, CAN core state handling and bus-off restart, bit timing constants of `m_can`, TT interrupts on interrupt line 1, HAL controller struct merged into `mttcan_priv` | done, tested (see [Test results after step 6](#test-results-after-step-6)) |
| 7 | NVIDIA sysfs interface: removed instead of fixed, operating mode and message RAM layout at runtime instead of device tree properties (reasons: see the end of [API_NV.md](API_NV.md)) | done, tested (see [Test results after step 8](#test-results-after-step-8-event-driven-mode)) |
| 8 | New debugfs interface for diagnosis and full TT control (see [API.md](API.md)) | done, tested with all TT tests |
| 9 | Test scripts/programs for the TT features (see [scripts/](scripts/README.md)) | done for phase 1 (`tt-01` .. `tt-14`, CAN_BCM time master `tools/bcm.py`) |
| 10 | Try out the TTCAN features: Level 1, Level 0/2 (global time), gaps, clock synchronisation | phase 1 done: Level 1 time master and time slave, exclusive and arbitrating windows, Rx_Trigger/MSC, matrix cycle, Level 2 time slave, gaps, failover of potential time masters (see [TTCAN test results](#ttcan-test-results) and [TTCAN function tests](#ttcan-function-tests-with-a-can_bcm-time-master)); open: two real TTCAN nodes (phase 2), TT errors as error frames |

The working driver from step 5 is the reference for the larger rework in
step 6.

### Test setup

Only the FDCAN1 of the STM32MP15 is time-triggered capable. Tests with
two real TTCAN nodes therefore need two DK1 boards. The setup is built
up in phases:

| Phase | Setup | Covered |
| ----- | ----- | ------- |
| 1 | DK1: FDCAN1 (`mttcan`) + FDCAN2 (mainline `m_can`) + PCAN-USB Pro FD (2 channels) on the DK1 | event-driven mode, Level 1 time master, exclusive and arbitrating windows, `Rx_Trigger`/MSC, error cases, FDCAN1 as time slave of a time master emulated in software |
| 2 | additionally a second DK1 | time master / time slave between two real TTCAN nodes, master failover to potential time masters, Level 2 clock calibration between two independent oscillators |
| 3 | optional further nodes (see below) | e.g. `CAN_BCM` soft-TT nodes in comparison with hardware TT |

Phase 1 covers most scenarios. Missing are only the tests which need two
TT controllers working together. A Level 2 clock calibration against a
software master with jitter is of limited value: the Level 2 time slave
works with the CAN_BCM time master only with the maximum synchronization
deviation limit (LDSDL = 7).

Nodes:

* **STM32MP157A-DK1** with two CAN FD transceivers (MCP2562FD) on the CN2
  connector (see
  [M_CAN-on-STM32MP157A-DK1](https://github.com/hartkopp/M_CAN-on-STM32MP157A-DK1)):
  * FDCAN1 with `mttcan`: TTCAN node
  * FDCAN2 with mainline `m_can`: observer or event-driven traffic
    generator on the same bus. Mainline `m_can` provides no hardware
    timestamps.
* **PCAN-USB Pro FD** (2 channels), connected to the DK1 (first used on
  a host):
  * neutral observer with hardware timestamps (check with
    `ethtool -T canX`), so the USB latency does not matter
  * traffic generator / disturber for arbitrating windows (`cangen`)
  * time master emulated in software (e.g. `CAN_BCM`)
* **BeagleBone Black** (AM335x, D_CAN): classic CAN only, no hardware
  timestamps. Interesting for the `CAN_BCM` experiments (fixed-rate timer,
  `TX_SYNC`) as native ARM32 Linux node without USB. Requires a bus
  without CAN FD frames and own transceivers.
* **DE1-SoC with CAN XL controllers**: the controllers can also be
  operated in CAN CC/FD mode. CAN XL is not required for TTCAN.

Bus: exactly two 120 Ohm terminations, the same bitrates and a suitable
sample point on all nodes. The MCP2562FD transceivers are specified for
up to 8 Mbit/s. For the start 500 kbit/s nominal / 2 Mbit/s data bitrate
is recommended.

Software: Debian trixie with a mainline kernel as described in
[DebianTrixie2026.md](https://github.com/hartkopp/M_CAN-on-STM32MP157A-DK1/blob/master/DebianTrixie2026.md).

### Planned test scenarios

| # | Scenario | Status |
| - | -------- | ------ |
| 1 | Level 1 time master with the reference message only (no Tx buffer needed): period and jitter of the reference message | done (`tt-01`, `tt-06`, `tt-07`) |
| 2 | Exclusive time windows (`Tx_Trigger_Single`, `Tx_Trigger_Continuous`) including payload updates according to the manual (chapter 4.7.3) | done (`tt-02`, `tt-03`) |
| 3 | Arbitrating and merged arbitrating windows with event-driven traffic from FDCAN2 | arbitrating windows done (`tt-04`), merged windows and a real arbitration need two TT nodes |
| 4 | `Rx_Trigger` and the message status count (MSC) | done (`tt-05`) |
| 5 | Time master / time slave between the two boards, master failover with potential time masters | done with a CAN_BCM time master (`tt-10`, `tt-11`, `tt-13`), two boards open |
| 6 | Level 2: global time, clock calibration (TUR), external clock synchronisation | Level 2 time slave and gaps done (`tt-12`, `tt-14`), clock calibration and external synchronisation open |
| 7 | Error handling: configuration errors, watch triggers, missing reference messages, bus-off in TT mode | watch triggers, missing reference messages, Tx_Underflow, S1/S3 seen in the tests; configuration errors and bus-off in TT mode open |
| 8 | For comparison: a time master emulated in software (e.g. `CAN_BCM`) with the M_TTCAN as time slave | done (`tt-10` .. `tt-14`), CAN_BCM period drift: new flag `TX_TIMER_FORWARD` |

## Repository content

| Path | Content |
| ---- | ------- |
| `nvidia-oot/` | Original NVIDIA sources from Jetson Linux r39.2 (`public_sources.tbz2`): driver and Tegra264 DT binding |
| `doc/mttcan_users_manual_v330-2.pdf` | Bosch M_TTCAN user's manual, revision 3.3.0 |
| `doc/rm0436-stm32mp157-advanced-armbased-32bit-mpus-stmicroelectronics.pdf` | STMicroelectronics RM0436 Rev 7, STM32MP157 reference manual (FDCAN: chapter 59, TTCAN integration: Table 444/446, FDCAN_TTTS) |
| `patches/` | The patch series for the Linux kernel (driver, DK1 device tree, `can-rx-offload` and `CAN_BCM` fixes) |
| [scripts/](scripts/README.md) | Test scripts for the DK1 (TT configurations via debugfs, recording with the PEAK adapter) and evaluation tools |
| [TTCAN.md](TTCAN.md) | TTCAN use cases and what the M_TTCAN controller can generate and process |
| [API.md](API.md) | The debugfs interface of this project |
| [API_NV.md](API_NV.md) | The NVIDIA sysfs/device tree interface, its problems and why it was removed |

## Driver structure (after step 8)

```
drivers/net/can/mttcan/
  mttcan.h        driver data (struct mttcan_priv), constants, prototypes
  mttcan_regs.h   M_TTCAN register definitions
  mttcan_core.c   probe/remove, netdev ops, IRQ handlers, RX/Tx paths,
                  CAN state handling, bit timing, HW timestamps,
                  configuration at start
  mttcan_debugfs.c debugfs interface (see API.md)
  mttcan_hw.c     controller configuration (CCCR, bit timing, Tx/Rx
                  buffers, filters, timestamp counter)
  mttcan_intr.c   interrupt register access
  mttcan_mram.c   message RAM layout per operating mode and access
                  (Rx/Tx elements, filters, trigger memory)
  mttcan_tt.c     TT configuration (TTTMC, TTRMC, TTOCF, TTMLM, TURCF,
                  FDCAN_TTTS, Tx buffers)
```

Configuration:

* The device tree only describes the hardware (compatible, registers,
  message RAM region, clocks, interrupts, reset).
* The driver keeps the complete configuration (operating mode,
  configuration registers, filters, trigger memory, Tx buffer contents)
  and writes it to the controller at every start of the interface
  (`ip link set up`, bus-off restart, resume). It is set via debugfs
  while the interface is down (see [API.md](API.md)).
* The message RAM layout is fixed per operating mode: Tx FIFO in
  event-driven mode, 32 dedicated Tx buffers and 64 trigger elements in
  the time-triggered modes.
* In the time-triggered modes frames from sockets are dropped, the frames
  are sent from the Tx buffers written via debugfs (`txbuf/NN`).

Interrupt handling:

* `int0`: one hard IRQ handler reads IR, acknowledges exactly the read
  bits and handles everything directly: Rx FIFOs/buffers are read into
  skbs, error frames are created, and all skbs are queued into
  `can_rx_offload` sorted by the 16 bit hardware timestamp. The Tx
  completion uses the Tx event FIFO (message marker = Tx buffer index, Tx
  timestamp for the order of the echo skb).
* `int1`: TT interrupts in time-triggered mode (`TTILS`), counted per
  source in `tt_irq_count[]` (debugfs `ttir_count`), TT errors are
  printed at debug level only (`netdev_dbg()`).
* CAN state changes with `can_change_state()`, bus-off and restart with
  `can_bus_off()` and the CAN core restart (`restart-ms`).

## TTCAN test results

### Level 1 time master, reference message only

Configuration as in the example of [API.md](API.md): `mode` = `level1`,
TTRMC `sid=0x100`, TTOCF `tm=1`, trigger 00 `tm=999 type=tx_ref`,
trigger 01 `tm=1100 type=watch`, 500 kbit/s classic CAN, TURCF calculated
by the driver (NTU = bit time = 2 us). FDCAN2 (`m_can`) and the PEAK
adapter on the bus for the acknowledge, measured with the hardware
timestamps of the PEAK adapter (`candump -H`, 1 us resolution).

| Check | Result |
| ----- | ------ |
| reference message | `100 [1] 00` every 2 ms (Level 1: one data byte with the cycle count, 0 with `ccm=0`) |
| TTOST | `el=S0 ms=current_master sys=in_schedule qcs=1` |
| TT interrupts after ~25 s | SBC = SMC = 12332 (`ccm=0`: every basic cycle is a matrix cycle), CSM = 2 (start), no errors, no kernel messages |
| TURNA | `nav=0x1ffe0`: NC/DC = 131040/2730 = 48 CAN clocks = 1 bit time (TURCF calculated by the driver) |
| TTCSM | `csm=0x3e8`: sync mark of the reference message at cycle time 1000 |
| TXBTO | bit 0 set: the reference message counts as transmission of Tx buffer 0 (Tx buffer 0 provides the optional additional payload of the reference message, manual 4.7.1) |
| period over 5000 cycles | 2000 us: 2201, 2001 us: 299, 2002 us: 2202, 2003 us: 298. Mean 2001.12 us (1000.56 NTU), jitter +-1.5 us (< 1 NTU) |

### Level 1 time master, exclusive time window

Additionally `200#1122334455667788` from Tx buffer 1 at cycle time 200
(see the second example in [API.md](API.md)).

| Trigger list | Result |
| ------------ | ------ |
| `tx_continuous` 200, `tx_ref` 999, `watch` 1100 | frame `200` never on the bus: at cycle time 200 a **reference message** is sent (basic cycle 201 NTU = 402 us, TTCSM = 201), the Tx event FIFO reports transmissions of Tx buffer 1 (ID 0x200, DLC 8, MM 1) |
| additionally `time_base` 100 before the Tx_Trigger | unchanged |
| `tx_single` instead of `tx_continuous`, `add` three times | three Tx events of Tx buffer 1, no frame `200` on the bus |
| `cancel` of Tx buffer 1 while running | basic cycle back to 2 ms: the pending request of Tx buffer 1 causes the reference message at 200 |
| additionally `time_base` 300 **after** the Tx_Trigger | ok: `100` and `200` alternating, SOF to SOF 402 us, period 2000 us |

Explanation: when the Tx_Trigger becomes active, the FSE switches to the
next trigger. If this is the Tx_Ref_Trigger, the reference message is
loaded into the output buffer before the frame of the Tx_Trigger starts
at the next sample point. A Time_Base_Trigger between the last Tx_Trigger
and the Tx_Ref_Trigger is required (see [TTCAN.md](TTCAN.md), section 6).

Two consecutive Tx_Triggers (`200` from Tx buffer 1 at 200, `201` from
Tx buffer 2 at 400, `time_base` at 500, `entt=2`) work without a trigger
in between: 2427 basic cycles, every cycle `100`, `200`, `201`. End of
the reference message to end of `201`: 930/931 us. End of `200`:
alternating 516 and 518 us from cycle to cycle (1 bit, not explained
yet). Period 2000 us: 1532, 2001 us: 896.

The PEAK hardware timestamps are taken at the end of the frame.

Payload update while running (`echo "200#... add" > txbuf/01`: cancel,
wait for TXBCF, write, add request), measured over 4069 basic cycles with
one update from `AABBCCDDEEFF0011` to `1122334455667788`:

| Check | Result |
| ----- | ------ |
| frames | 2035 reference messages, 2034 frames `200`: no basic cycle without frame `200`, the update is seamless |
| reference message period | 2000 us: 1537, 2001 us: 497 (mean 2000.24 us) |
| end of reference message → end of frame `200` | `1122334455667788`: 516 us (746), 517 us (102); `AABBCCDDEEFF0011`: 518 us (1042), 519 us (144). The 2 us difference is one stuff bit, the jitter of the Tx_Trigger relative to the reference message is within the 1 us timestamp resolution |

### Level 1 time master, arbitrating window with event traffic (first attempt)

`scripts/tt-04-arbitration.sh` (first version: Tx_Trigger_Arbitration at
200, Watch_Trigger at 1100, TXEW = 0) with event traffic from FDCAN2,
`cangen -g 0.5 -L 8` with ID 0x150 and 0x300:

| Check | Result |
| ----- | ------ |
| recorded frames | only the `cangen` frames, no reference messages, no frame `200` (1 resp. 2 transmissions) |
| TTOST | `el=S3 ms=master_off sys=out_of_sync` |
| TT interrupts | WT (Watch_Trigger reached) and ELC (error level changed) right after the start of the event traffic |

The event traffic does not know the schedule. A frame on the bus at the
time mark of the Tx_Ref_Trigger delays the reference message by up to
one frame (8 byte classic frame: up to ~135 NTU at NTU = bit time). The
Watch_Trigger only 101 NTU after the Tx_Ref_Trigger is reached, the
M_TTCAN detects a missing reference message (severe error S3) and stops
all TT communication until the next start. The script now uses a
Watch_Trigger at 1400, TXEW = 15 (Tx enable window 16 NTU, maximum) and
less event traffic (`-g 5`) in the examples.

### Level 1 time master, arbitrating window with event traffic (second attempt)

Watch_Trigger at 1400, TXEW = 15, `cangen -g 5 -L 8` with ID 0x150 and
0x300 (bus load ~5 %):

| Check | ID 0x150 | ID 0x300 |
| ----- | -------- | -------- |
| TTOST | `el=S0 in_schedule` | `el=S0 in_schedule` |
| reference message period 2000-2003 us | 96.0 % | 95.8 % |
| delayed reference message (> 2003 us) | 144 (4.0 %), max. 2244 us | 151 (4.2 %), max. 2251 us |
| frame `200` | once per test run | once per test run |

* A frame of the event traffic at the time mark of the Tx_Ref_Trigger
  delays the reference message by up to one frame (~125 bit). The
  probability matches the bus load of the event traffic.
* **Tx_Trigger_Arbitration sends once per add request** (TXBRP is reset
  after the transmission, like Tx_Trigger_Single): arbitrating windows
  are meant for spontaneous messages. The script now sets the add
  request periodically (`ADDGAP`, default 10 ms) during the recording.
* A real arbitration between two frames in the same window needs a second
  TT node (second DK1): the event traffic of `cangen` is not
  synchronized to the schedule.

### Level 1 time master, arbitrating window with periodic add requests

As above with ID 0x150 (`cangen -g 5`), add request for Tx buffer 1 every
10 ms (`ADDGAP=0.01`, effective ~18 ms because of the shell loop):

| Check | Result |
| ----- | ------ |
| frames | 3341 reference messages, 377 frames `200`, 1282 frames `150` |
| TTOST | `el=S0 in_schedule`, no TT errors |
| end of reference message → end of `200` | 516-519 us: 373 (start at the beginning of the window), 531/534/535/542 us: 4 (start delayed by 7-13 NTU) |
| basic cycles between two frames `200` | 7: 4, 8: 85, 9: 250, 10: 37 (follows the add requests) |
| delayed reference messages | 152 of 3340 (4.6 %), max. 2248 us |

The four frames with a delayed start show the Tx enable window
(TXEW = 15, 16 NTU): the bus was occupied by a frame `150` at the time
mark 200, the frame `200` started after it within the Tx enable window.
A frame that cannot start within the window is sent at the next
matching Tx_Trigger.

### Level 1 time master, Rx_Trigger and message status count

`scripts/tt-05-rx-trigger.sh`: filter element 0 for ID 0x300, Rx_Trigger
at 950, FDCAN2 sends 0x300 with `cangen -g 1.5` (not synchronized to the
schedule) for 1000 frames and stops. MSC read from the message RAM
(`trigger/00`, line `ram:`) every 0.2 s:

| Phase | MSC | Error level |
| ----- | --- | ----------- |
| 0x300 received | 0, occasionally 1-3 (basic cycles without 0x300 because of the timing of `cangen`) | S0 |
| after `cangen` stopped | rising by one per basic cycle up to 7 | S1 (Scheduling_Error_1, TTIR.SE1) |

The M_TTCAN stays in schedule with error level S1 (warning): the
reference messages are still sent.

Repeated with the corrected scripts (989 of 1000 frames 0x300 recorded,
4011 basic cycles): 56 of 943 basic cycles without 0x300 while
`cangen` was sending (MSC 0-5), then MSC 7 and S1. Period of the
reference message while 0x300 was sent: 2000 us: 563, 2001 us: 264,
delayed by a frame 0x300: 13. After `cangen` stopped (reference messages
only): 2000 us: 1348, 2001 us: 185, 2002 us: 1351, 2003 us: 183 (mean
2001.120 us in every window of 200 cycles, as in the very first
measurement). The alternation 2000/2002 us starts about six basic cycles
after the last 0x300, i.e. when MSC reaches 7 and the error level changes
to S1. In S0 without Rx_Trigger the mean is 2000.12 us (see the long
cycle test below): the basic cycle is exactly 1 us (24 CAN clocks, half
an NTU) longer in this state.

Repeated with `SENDFRAMES=0` (no 0x300, MSC 7 and S1 from the start,
5000 frames): period 2000 us: 4400, 2001 us: 599, mean 2000.120 us in
every window. S1 is not the cause of the longer basic cycle.

The manual (4.4) gives Tx_Ref_Trigger time mark + 1 NTU + 1 CAN bit
time as length of the basic cycle: the M_TTCAN reacts on the
transmission request at the next sample point. The cycle time restarts
at the sample point of the start of frame bit (Ref_Mark, captured with a
3-bit fraction of the NTU = 6 CAN clocks). Assumption: the two stable
states are cycles of 1000 NTU (request before the sample point, +3 CAN
clocks on average from the 3-bit fraction) and cycles alternating
between 1000 and 1001 NTU (request just at the sample point). Which one
is taken depends on the phase of the sample points relative to the NTU
counter, which is changed by the (re)synchronization on frames of other
nodes: the alternation started right after the last 0x300 of `cangen`.
Test: `scripts/tt-07-phase.sh` (single foreign frames, period per
segment).

### Length of the basic cycle after frames of other nodes

`scripts/tt-07-phase.sh`: reference message only (`tm=999`), FDCAN2
sends single frames 0x300 with a random pause of 0.5-1.5 s. Recorded
were 5000 frames (the first 9 of 20 single frames: the script set
`FRAMES` too low, fixed). Period of the reference message per segment
(`tools/segments.sh`, without the first period after a 0x300):

| segment started by | periods | mean | histogram |
| ------------------ | ------- | ---- | --------- |
| start | 501 | 2001.122 us | 2000: 219, 2001: 31, 2002: 222, 2003: 29 |
| `300#01` | 681 | 2000.119 us | 2000: 600, 2001: 81 |
| `300#02` | 610 | 2000.120 us | 2000: 537, 2001: 73 |
| `300#03` | 540 | 2001.120 us | 2000: 238, 2001: 32, 2002: 237, 2003: 33 |
| `300#04` | 717 | 2000.120 us | 2000: 631, 2001: 86 |
| `300#05` | 397 | 2000.118 us | 2000: 350, 2001: 47 |
| `300#06` | 327 | 2001.122 us | 2000: 142, 2001: 21, 2002: 146, 2003: 18 |
| `300#07` | 503 | 2000.119 us | 2000: 443, 2001: 60 |
| `300#08` | 437 | 2000.121 us | 2000: 384, 2001: 53 |
| `300#09` | 259 | 2001.124 us | 2000: 113, 2001: 16, 2002: 115, 2003: 15 |

* There are exactly two states, and a single frame of another node
  switches between them at random: 2000.12 us (cycles of 1000 NTU) and
  2001.12 us (cycles alternating between 1000 and 1001 NTU). Inside a
  segment the state is stable (no drift, NTU = bit time exactly).
* No correlation with the position of the foreign frame in the basic
  cycle in steps of 1 us (resolution of the PEAK timestamps): the
  relevant phase is below one bit time.
* TTCSM at the end of the recording: 1001 (0x3e9) in the state 2001.12 us
  (also at the end of the tt-05 run with `cangen`), 1000 (0x3e8) in the
  state 2000.12 us (tt-01, tt-05 with `SENDFRAMES=0`, tt-06): the sync
  mark of the reference message is one NTU later.
* This confirms the explanation above: the frames of other nodes
  (hard synchronization at the start of frame, resynchronization)
  change the phase of the sample points relative to the NTU counter of
  the time master, which decides whether the transmission request of the
  Tx_Ref_Trigger is served at the next sample point or one bit time later
  (manual: basic cycle = time mark + 1 NTU + 1 CAN bit time as upper
  limit).
* For the TT schedule this is uncritical: the cycle time restarts with
  every reference message, all trigger time marks are relative to it.
  Only the absolute period of the reference message varies by up to one
  bit time.

Notes on the test setup:

* `cangen` on FDCAN2 (`m_can`) aborted twice with `ENOBUFS` (queue of
  10 frames full at a frame every 1.5 ms, no permanent stall: BQL
  inflight 0, Tx FIFO and Tx event FIFO empty). The script uses
  `cangen -p 100` now. The reason for the delay in `m_can` is not
  analyzed yet.
* `awk` on the DK1 used the German locale (decimal comma) for the
  timestamps: the scripts set `LC_ALL=C` now.
* The recording started after the configuration dump (over one second on
  the DK1): `candump` is started first now.

Repeated with `scripts/tt-01-ref.sh` (PEAK adapter on the DK1, 5000
frames): period 2000 us: 4401, 2001 us: 598 (mean 2000.12 us), TTOST
`el=S0 ms=current_master sys=in_schedule`, no TT errors. The later
measurements with Tx windows also gave 2000.24 us and 2000.37 us: the
first measurement (2001.12 us, alternating 2000/2002 us) is the outlier
(see the Rx_Trigger test above: S1).

### Length of the basic cycle (long cycles)

`scripts/tt-06-long-cycle.sh`: reference message only, Tx_Ref_Trigger at
`tm`, Watch_Trigger at `tm` + 101, 500 kbit/s (1 NTU = 2 us), ~60 s per
run. All runs `el=S0 ms=current_master sys=in_schedule`, SBC = SMC,
CSM = 2, no TT errors.

| `tm` | TTCSM | nominal (`tm` + 1 NTU) | period histogram | mean | deviation |
| ---- | ----- | ---------------------- | ---------------- | ---- | --------- |
| 999 | 1000 | 2000 us | 2000: 4400, 2001: 599 | 2000.120 us | +0.120 us |
| 9999 | 10000 | 20000 us | 20000: 2778, 20001: 221 | 20000.074 us | +0.074 us |
| 49999 | 50000 | 100000 us | 99999: 80, 100000: 519 | 99999.866 us | -0.134 us |

* The basic cycle is `tm` + 1 NTU: the sync mark of the reference message
  is at cycle time `tm` + 1 (TTCSM), the next basic cycle starts there.
  The "+ 1 bit time" of the manual (2002 us expected) is not seen. The
  NTU rate (TURCF NC/DC = 48 CAN clocks) is correct.
* The deviation does not grow with the cycle length: there is no clock
  deviation of 60-180 ppm. A fit of the three values gives a constant
  +0.126 us per basic cycle (3 CAN clocks at 24 MHz, probably the
  synchronization of the start of frame to the CAN clock) and -2.6 ppm
  between the clocks of the DK1 and the PEAK adapter.
* The histograms are the 1 us resolution of the PEAK timestamps: a real
  period of 2000.12 us gives 2000 us in 88 % and 2001 us in 12 % of the
  cycles.

## TTCAN function tests with a CAN_BCM time master

The time master is emulated with CAN_BCM on FDCAN2 (`m_can`,
`scripts/tools/bcm.py`): the M_TTCAN runs as time slave or backup time
master without a second TTCAN node.

### Level 1 time slave

`scripts/tt-10-slave.sh`: CAN_BCM sends `100#00` every 2 ms, the M_TTCAN
(time slave, TTOCF.TM = 0) sends `200` at cycle time 200 in every basic
cycle, Watch_Trigger at 1400 (now 1900). After 5 s the BCM is stopped.

| Check | Result |
| ----- | ------ |
| TTOST while the BCM runs | `el=S0 ms=slave sys=in_schedule`, SBC = SMC, CSM = 2 |
| frames per basic cycle | 2438 of 2438 reference messages followed by exactly one `200` |
| end of `100` → end of `200` | 516 us: 684, 517 us: 129, 518 us: 1348, 519 us: 277 (the same as with the M_TTCAN as time master) |
| period of the BCM reference message | mean 2042.3 us, min 2016 us, max 2162 us (two peaks at ~2030 and ~2074 us) |
| after the BCM stopped | Watch_Trigger reached: TTIR.WT, `el=S3 ms=master_off sys=out_of_sync`, no more frames from the M_TTCAN |

* The time slave synchronizes to the reference messages of the CAN_BCM
  and keeps its schedule relative to each reference message: the offset
  of `200` is independent of the period jitter of the BCM (cycle time
  restarts with every reference message).
* **CAN_BCM period drift**: `bcm_tx_timeout_handler()` sets the next
  expiry to `ktime_get() + ival` (`bcm_tx_set_expiry()`), i.e. relative
  to the time of the callback, after the transmission. The latency of the
  soft hrtimer (`HRTIMER_MODE_ABS_SOFT`) and the transmission path add up
  in every period: 2042 us instead of 2000 us on the DK1 (+2.1 %). With
  `hrtimer_forward()` on the previous expiry the mean period would be
  exact (the latency would remain as jitter). Candidate for the CAN_BCM
  improvements.

Repeated with the CAN_BCM patch `can: bcm: add TX_TIMER_FORWARD for phase
stable cyclic transmissions` (`patches/0025`, `hrtimer_forward_now()` in
`bcm_tx_timeout_handler()`; first version without flag, the default
behaviour changed). The patch is an opt-in now: the new TX_SETUP flag
`TX_TIMER_FORWARD` (0x1000) selects the phase stable timer, without the
flag the behaviour is unchanged (applications may depend on the minimum
distance of one interval between two frames). `tools/bcm.py` sets the
flag (`-d` / `BCMTIMER=default`: default timer):

| Check | without patch | with patch |
| ----- | ------------- | ---------- |
| mean period | 2042.3 us | **2000.09 us** |
| min / max | 2016 / 2162 us | 1950 / 2052 us |
| distribution | two peaks at ~2030 and ~2074 us | 1990-2009 us: 2215 of 2454 (90 %) |

The period is exact on average now, the latency of the timer callback
remains as jitter around the nominal time (+-50 us).

In this run the slave sent `200` only during the first ~580 basic cycles:
right at the start of the recording the Watch_Trigger at 1400 was
reached (TTIR.WT, S3 with bus monitoring: no more transmissions, SBC
counted further, SMC stopped). It was the first run after a reboot:
the kernel log shows the loading of `can-raw` (first `candump`) at the
same time (`158.835` / `158.837`). The module loading delayed the CAN_BCM
timer by more than 800 us (reference message later than 2.8 ms). The
scripts load `can-raw` and `can-bcm` now at the start, and the
Watch_Trigger of the slave tests is at 1900 (3.8 ms, tolerance 1.8 ms for
the software time master).

Repeated with these changes: 2491 of 2491 reference messages followed by
exactly one `200` (end of `100` → end of `200`: 516-519 us as before),
TTOST `el=S0 ms=slave sys=in_schedule`, SBC = SMC = 3037, Tx event
counter of Tx buffer 1: 3036 (reset by `clear` now), WT and S3 only after
the BCM stopped. Period of the CAN_BCM reference message: mean
1999.997 us, 1990-2009 us: 2207 of 2491 (89 %), min 1792 us / max 2215 us
(a delayed frame is followed by a shorter period: the next expiry stays
on the time grid).

### Matrix cycle with 4 basic cycles (time slave)

`scripts/tt-11-matrix.sh`: CAN_BCM sends the sequence `100#00`, `100#01`,
`100#02`, `100#03` (Cycle_Count 0-3, one frame every 2 ms), the M_TTCAN
(time slave) sends depending on the cycle code: `200` at 200 in every
basic cycle (cc=1), `201` at 400 in cycle 0 (cc=4), `202` at 400 in
cycle 2 (cc=6), `203` at 600 in cycles 1 and 3 (cc=3), TTMLM.ENTT = 8.

| Check | Result |
| ----- | ------ |
| frames per basic cycle | `100#00`: `200 201` (611), `100#01`: `200 203` (610), `100#02`: `200 202` (610), `100#03`: `200 203` (610): no deviation |
| TTOST while the BCM runs | `el=S0 ms=slave sys=in_schedule`, TTCTC.CC follows the received Cycle_Count |
| TT interrupts | SBC 2981, SMC 746 (= SBC / 4: start of matrix cycle at Cycle_Count 0), no Tx_Underflow/Tx_Overflow (ENTT correct) |
| Tx events per buffer | `201`: 745, `202`: 745, `203`: 1490 (= 1/4, 1/4, 1/2 of the basic cycles) |
| end of `100` → end of frame | `200`: 538-545 us, `201`/`202`: 934-937 us, `203`: 1332-1337 us |
| after the BCM stopped | WT, `el=S3 ms=master_off sys=out_of_sync` |

* Cycle codes work as described in the manual (repeat factor = most
  significant 1, first basic cycle = bits below). Two triggers with the
  same time mark (400) and different cycle codes are allowed.
* The time slave takes the Cycle_Count from the reference message
  (TTMLM.CCM is ignored by time slaves): a CAN_BCM frame sequence is
  sufficient to emulate a matrix cycle.
* The Tx event counter of Tx buffer 1 showed 5959 (2980 from the
  preceding tt-10 run): `echo clear > txbuf/NN` did not reset the
  counter. Fixed in the driver (fixup for the debugfs patch).

### Level 2 time slave with gaps (first attempt)

`scripts/tt-12-gap.sh`: Level 2 time slave (TTOCF.OM = 2, GEN = 1),
CAN_BCM reference messages `100#00.01.00.00` (Disc_Bit = 1,
Master_Ref_Mark = 0) every 2 ms, later with Next_is_Gap.

| Check | Result |
| ----- | ------ |
| first reference message | TTIR.GTD (global time discontinuity, Disc_Bit), TTOST `ms=slave sys=synchronizing` |
| ~5 ms later | TTIR.WT and ELC: `el=S3 ms=master_off sys=out_of_sync`, CCCR.MON set: no frame `200` at all |
| afterwards | GTD with every reference message (2340), SBC 2340, SMC 1, SOG (start of gap) with every reference message with Next_is_Gap, TTOST.WFE set: the reference messages are still evaluated in S3 |
| QCS | 0 (drift compensation suspended, Disc_Bit) |

The Watch_Trigger (1900, 3.8 ms) was reached after the first reference
message although the next ones followed every 2 ms: probably the
reference messages with Disc_Bit = 1 do not complete the
synchronization. `scripts/tt-14-level2.sh` compares reference messages
with a consistent Master_Ref_Mark (Disc_Bit = 0) and with Disc_Bit = 1.

`tt-14-level2.sh` with `REF=mrm` (Disc_Bit = 0, Master_Ref_Mark + 1024
per reference message every 2.048 ms), LDSDL = 0:

| Check | Result |
| ----- | ------ |
| synchronization | `sys=in_schedule`, 4 frames `200` sent (Tx event counter 4), SMC 5 |
| then | TTIR.GTE (global time error: synchronization deviation SD > SDL) while `in_schedule`, followed by ELC and WT: `el=S3 ms=master_off sys=out_of_sync`, QCS = 0 |
| period of the CAN_BCM reference message | mean 2047.97 us, min 1094 us, max 2999 us, 72 of 2430 outside +-20 us |

The Level 2 slave synchronizes to a consistent Master_Ref_Mark and sends
in its schedule. It compares the length of each basic cycle in local time
and in global time: with LDSDL = 0 the limit SDL is 32 of
NC = 131040 (244 ppm, 0.5 us per 2 ms), far below the jitter of the
software time master. In both runs (Disc_Bit = 1: GTD, consistent
Master_Ref_Mark: GTE) the Watch_Trigger was reached a few ms after the
drift compensation was suspended (QCS = 0). Next: `LDSDL=7` (SDL 3.1 %).

With `LDSDL=7` (SDL 4096 = 3.1 %):

| Check | Result |
| ----- | ------ |
| TTOST while the BCM runs | `el=S0 ms=slave sys=in_schedule qcs=1`, SBC = SMC, GTW (global time wrap) every 64 reference messages |
| frames per basic cycle | 2434 of 2434 reference messages followed by exactly one `200`, Tx event counter 2991 |
| end of `100` → end of `200` | 454-463 us (Level 1: 516-519 us): the Level 2 reference message has 4 data bytes instead of 1 (the end of the reference message is later), the changing Master_Ref_Mark changes the number of stuff bits |
| period of the CAN_BCM reference message | mean 2047.97 us, min 1858 us, max 2232 us, 77 of 2433 outside +-20 us |
| after the BCM stopped | GTE, ELC, WT: S3 |

Control run `REF=disc` (Disc_Bit = 1 in every reference message,
Master_Ref_Mark 0, LDSDL = 0): GTD with every reference message, WT and S3
after 3 basic cycles (SMC 3), no frame `200` at all (Tx event counter 0).
A Disc_Bit in every reference message prevents the synchronization of
the Level 2 slave: the Disc_Bit is meant for single global time
discontinuities (e.g. a preset via TTGTP) only.

The Level 2 time slave works with the CAN_BCM time master when the
Master_Ref_Mark is consistent and the synchronization deviation limit
is set to the maximum. `tt-12-gap.sh` uses this setup now.

### Level 2 time slave with gaps (event-synchronized operation)

`scripts/tt-12-gap.sh`: Level 2 time slave, TTOCF.GEN = 1, LDSDL = 7.
CAN_BCM sends a sequence of 16 reference messages every 8.192 ms
(4096 NTU) with consistent Master_Ref_Mark (+4096 per frame). The slave
sends `200` at 200, Watch_Trigger at 1900 (3.8 ms), Watch_Trigger_Gap at
0xff00 (130.5 ms).

| Check | `GAP=1`: Next_is_Gap set | `GAP=0`: Next_is_Gap not set |
| ----- | ------------------------ | ---------------------------- |
| TTOST while the BCM runs | `el=S0 ms=slave sys=in_gap qcs=1 wfe=1` | `el=S3 ms=master_off sys=out_of_sync` (WT after the first basic cycle) |
| TT interrupts | SBC = SMC = SOG = 745: a gap after every basic cycle | SMC 1, ELC, WT |
| frames per basic cycle | 608 of 608 reference messages `100#80...` followed by exactly one `200` | no `200` (Tx event counter 0) |
| period of the reference message | 8191.8 us (one basic cycle with `200`, then ~7.5 ms gap) | 8191.9 us |
| after the BCM stopped | Watch_Trigger_Gap: GTE, ELC, WT, S3 | - |

* With Next_is_Gap the slave runs one basic cycle per reference message
  and then waits in the gap (TTOST.SYS = In_Gap, TTIR.SOG) for the next
  reference message: the Watch_Trigger at 3.8 ms is ignored, only the
  Watch_Trigger_Gap at 130.5 ms checks for a missing reference message.
  The basic cycles follow the time master (event-synchronized start).
* Without Next_is_Gap the same reference message timing violates the
  schedule (Watch_Trigger reached).
* TTOST.GSI stays 0 in the time slave (manual 4.3: only set in time
  masters).

### Potential time master: failover between CAN_BCM and M_TTCAN

`scripts/tt-13-failover.sh`: CAN_BCM time master `100#00` every 2 ms
(master priority 0), the M_TTCAN potential time master with reference
message ID 0x101 (priority 1), Tx_Ref_Trigger at 1050, IRTO = 127,
`200` at 200, Watch_Trigger at 1900. Phases of 4 s: BCM running, BCM
stopped, BCM running again, BCM stopped again.

| Phase | TTOST | Bus (per 0.5 s) |
| ----- | ----- | --------------- |
| A: BCM running | `ms=backup_master sys=in_schedule rto=127` | `100`: 250, `200`: 250 |
| B: BCM stopped | `ms=current_master sys=in_schedule rto=0` | `101`: 238, `200`: 238 |
| C: BCM running again | `ms=backup_master rto=127` | `100`: 250, `200`: 250 |
| D: BCM stopped again | `ms=current_master` | `101`: 238, `200`: 238 |

* Takeover: the first `101` follows the last `100` after 2354 us
  (end of `200` + 1838 us): cycle time 1050 + IRTO 127 = 1177 NTU. As
  current master the M_TTCAN uses its own time mark: period 2102 us
  (1051 NTU), `200` 516-519 us after the reference message as before.
* When the CAN_BCM sends again, the M_TTCAN becomes backup master with
  the first `100` (higher priority) and synchronizes to it.
* 4031 basic cycles `100#00: 200`, 3923 `101#00: 200`; 16 cycles
  `100#00` and 2 cycles `101#00` without `200` at the switchovers:
  a reference message received before cycle time 200 restarts the basic
  cycle. These cycles are reported as Tx_Underflow (TXU 17, S1, ELC 12).
* At the start of phase C the CAN_BCM frames came irregularly for about
  45 ms: gaps of up to 16 ms without `100` (the M_TTCAN took over again
  three times) and frames `100` back-to-back (116 us apart, i.e. queued
  frames sent together). In this time the driver printed TT error
  messages (`netdev_warn()` from the TT interrupt handler): the kernel
  log timestamps of these lines are 5-6.5 ms apart, the time for ~60
  characters on the serial console at 115200 baud. The synchronous
  console output blocks the CPU and delays the CAN_BCM timer and the
  `m_can` interrupts. The same probably happened in the first `tt-10`
  run after the reboot (`can: raw protocol`).

Repeated with `dmesg -n 1` (the DK1 had `kernel.printk = 7 4 1 7` and
`console=ttySTM0,115200`: every kernel message went to the serial
console): the kernel log timestamps of consecutive TT error messages are
60 us apart instead of 5-6.5 ms, phase C starts cleanly (one switchover
from `101` to `100`), TXU 2 instead of 17. In phase A the M_TTCAN took
over for one basic cycle twice: the CAN_BCM reference message was more
than 354 us late (2354 us after the previous one), the jitter of the
software time master. Confirmed: the synchronous console output of
the TT error messages from the interrupt handler caused the irregular
CAN_BCM frames. The driver prints the TT errors at debug level now
(fixup of patch 0021, `netdev_dbg()`, counters in `ttir_count`).

## Test results after step 8 (event-driven mode)

Regression test of the event-driven mode after the removal of the sysfs
interface and the runtime configuration (message RAM layout defined by
the driver, configuration written at start). FDCAN1 with `mttcan`
(`can1`), FDCAN2 with mainline `m_can` (`can0`), 500 kbit/s / 2 Mbit/s.

| Test | Result |
| ---- | ------ |
| probe, debugfs directory, `mode` = `event` | ok |
| message RAM layout (SIDFC, XIDFC, RXF0C, RXESC, TXEFC, TXBC, TXESC, TTTMC, TTOCF) | ok: as documented in API.md |
| `canfdtest -g -l 1000` classic CAN | ok, RX/TX +1049 packets / 8392 bytes each (`canfdtest` keeps up to 50 frames in flight) |
| `canfdtest -g -d -b -l 1000` CAN FD with BRS, 8 bytes | ok, RX/TX +1049 packets / 8392 bytes each |
| `canfdtest -g -d -b -s 64 -l 1000` CAN FD with BRS, 64 bytes | ok, RX/TX +1049 packets / 67136 bytes each |

Found and fixed during the test: the CAN core calls `do_set_bittiming()`
at `ip link set ... bitrate` while the interface is down. Without the
configuration mode set at probe time the NBTP write failed. The bit timing
is now written at start only (as in `m_can`).

## Test results after step 6

Same setup as below (step 5), driver after the rework of step 6
including `can: mttcan: fix double counting of received frames` and
`can: rx-offload: do not count echo frames as received frames`.

| Test | Result |
| ---- | ------ |
| statistics: 300 frames in each direction between `can0` and `can1` | ok: RX/TX packets and bytes identical, no double counting, echo frames not counted as RX |
| `canfdtest` classic CAN, 1000 frames, both directions | ok (no "RX before TX!", echo order via the Tx event FIFO correct) |
| registers after the tests (TXFQS, TXEFS, TXBRP) | Tx FIFO and Tx event FIFO empty, no pending requests |
| no ACK (`can1` alone on the bus) | ok: error frames tx-error-warning (TEC 96), tx-error-passive (TEC 128) |
| recovery from error passive | ok: error frames tx-error-warning (TEC 127) and back-to-error-active (TEC 95), now reported via `can_change_state()` incl. `CAN_ERR_CNT` |
| bus-off: `can0` and `can1` sending the same ID with different data | ok: `can1` bus-off (error frame `bus-off`), restart of the CAN core after `restart-ms` (error frame `restarted-after-bus-off`), the 16 pending frames counted as TX dropped, no `echo_skb occupied` BUG, `can1` error active afterwards |

Notes:

* `candump -e` only formats error frames, they are received with an
  error mask in the filter only: `candump -e any,0:0,#FFFFFFFF` shows
  all frames and the error frames, `candump -e any,0~0,#FFFFFFFF` only
  the error frames (`0~0` is an inverted filter that matches no frame).
* can-utils versions without `CAN_ERR_CNT` support print "Error class
  0x204 is invalid" for state change error frames with error counters.
* The error counters are not reset by `ip link set down/up` (CCCR.INIT
  and CCE do not change them). As `mttcan` keeps the shared `FDCAN_R`
  reset deasserted, also the `m_can` controller FDCAN2 is not reset on
  `down`. Before error tests all nodes should be error active (e.g. after
  some hundred successfully transmitted frames).
* Bus-off with other nodes at a wrong bitrate is not reliable: the
  receivers become error passive (REC) first and stop destroying the
  frames, then the transmitter only sees ACK errors and stays error
  passive (ISO 11898-1). Two transmitters with the same CAN ID and
  different data are a reliable way to get the transmitter with the
  first recessive data bit into bus-off.
* Not repeated after step 6: the full bus load test with the final
  statistics fixes (`canfdtest -d -b` was repeated after step 8).

## Test results (step 5)

These tests were done before the rework of step 6.


STM32MP157A-DK1, Linux 7.4-rc5, FDCAN1 with `mttcan` (`can1`), FDCAN2 with
mainline `m_can` (`can0`), PCAN-USB Pro FD on a host as observer. CAN
clock 24 MHz (HSE), 500 kbit/s / 2 Mbit/s, sample point 87.5 % / 75 %.

| Test | Result |
| ---- | ------ |
| probe, message RAM layout, core release | ok (M_TTCAN core release 3.2.1, 18.12.2014) |
| bit timing calculation | identical to `m_can` (prop-seg 20, phase-seg1 21, phase-seg2 6 / 4, 4, 3) |
| `cansend`/`candump` in all directions (both controllers, PEAK) | ok |
| `canfdtest` classic CAN, 10000 frames, both directions | ok |
| `canfdtest -d -b` CAN FD with bitrate switch, both directions | ok |
| full bus load `cangen -g 0`, 100000 frames, `mttcan` receiving | ok, no frame lost (RX packets/bytes identical to TX of `can0`) |
| full bus load `cangen -g 0`, 100000 frames, `mttcan` sending | ok, no frame lost, Tx FIFO flow control works |
| no ACK (only `can1` on the bus) | ok: error warning (TEC 96), error passive (TEC 128), stays error passive |
| recovery from error passive | ok (TEC decreasing, state back to error active), but no error frames for the way back (API_NV.md, K) |
| bus-off (other nodes with wrong bitrate) | bus-off and automatic restart ok, but `can_put_echo_skb: BUG! echo_skb 1 is occupied!` after the restart: fixed in `can: mttcan: free echo skbs on bus-off restart`, to be re-tested |
| module unload/reload | ok |

Notes:

* `canfdtest`: start the DUT side (`canfdtest canX`) first. The generator
  sends 50 frames and then waits for the answers to exactly these
  frames.
* Full bus load: increase `txqueuelen` of the sending interface (e.g.
  1000) and use `cangen -i` to ignore `ENOBUFS`, then compare the TX and
  RX counters.

## Kernel base and patches

* Base: Linux **7.4-rc6** plus the fixes up to commit `17e6e84b2d` (tested
  on the DK1 with 7.4-rc5, commit `19cc08c1a`; the series applies
  unchanged to both).
* Development branch: `dk1-mttcan` in
  [hartkopp/linux](https://github.com/hartkopp/linux/tree/dk1-mttcan).
  It sits on top of `dk1-can`, which holds the two STM32MP157A-DK1 device
  tree patches.
* `patches/` contains the mttcan series (including the `can-rx-offload`
  fix 0019 and the `CAN_BCM` flag `TX_TIMER_FORWARD` 0025). The driver patches can be
  applied with `git am` to a plain 7.4-rc5/rc6 tree. The device tree patch for
  the DK1 (`ARM: dts: stm32: stm32mp157a-dk1: use mttcan driver for
  FDCAN1`) needs the DK1 device tree patches from the
  M_CAN-on-STM32MP157A-DK1 repository first.
* In the
  [M_CAN-on-STM32MP157A-DK1](https://github.com/hartkopp/M_CAN-on-STM32MP157A-DK1)
  repository the same series is located in `debian-trixie-2026/mttcan/`.
  It is applied after the two DK1 device tree patches from
  `debian-trixie-2026/`:

```
git am ../0001-ARM-dts-stm32-stm32mp157a-dk1-enable-both-M_CAN-cont.patch \
       ../0002-ARM-dts-stm32-stm32mp157a-dk1-use-HSE-as-FDCAN-kerne.patch
git am ../mttcan/*.patch
```

Then enable the driver, e.g. with `CONFIG_CAN_MTTCAN=m` in
`stm-local.config`.

With the device tree patch FDCAN1 is bound to `mttcan` and FDCAN2 to
`m_can`. The names of the network interfaces (`can0`/`can1`) depend on
the probe order of the two modules. Use e.g. `ip -d link show` or
`/sys/class/net/canX/device` (`4400e000.can` = FDCAN1, `4400f000.can` =
FDCAN2) to identify them.

After the probe FDCAN1 runs in event-driven mode. The time-triggered
modes are selected via debugfs while the interface is down (see
[API.md](API.md)), no device tree change is needed.

**Note:** the driver builds for ARM32 without warnings (`W=1`). With a
serial console set the console log level low (e.g. `dmesg -n 1` or
`kernel.printk = 4 4 1 7`): synchronous console output blocks the CPU for
milliseconds and disturbs the timing of the tests (see
[failover](#potential-time-master-failover-between-can_bcm-and-m_ttcan)).

## License

GPL-2.0 (see [LICENSE](LICENSE)). The NVIDIA sources are GPL-2.0-only.

---

*Documented by Claude Opus 5.5*
