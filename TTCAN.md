# TTCAN with the M_TTCAN controller

This document describes what time-triggered CAN (TTCAN, ISO 11898-4) is
used for and what the Bosch M_TTCAN controller can generate and process
in hardware. It is the basis for the discussion of a Linux API: first
know what is possible, then decide what is worth an interface.

Source: Bosch M_TTCAN user's manual, revision 3.3.0
(`doc/mttcan_users_manual_v330-2.pdf`). Section numbers in brackets
refer to this manual. The STM32MP15 specific parts refer to RM0436 Rev 7
(`doc/rm0436-stm32mp157-advanced-armbased-32bit-mpus-stmicroelectronics.pdf`).

## Contents

1. [Idea](#1-idea)
2. [Roles of the nodes](#2-roles-of-the-nodes)
3. [Operation modes (levels)](#3-operation-modes-levels)
4. [Time base](#4-time-base)
5. [Schedule: basic cycle, system matrix, time windows](#5-schedule-basic-cycle-system-matrix-time-windows)
6. [Trigger memory](#6-trigger-memory)
7. [Message handling](#7-message-handling)
8. [Message RAM and registers: event-driven vs. TTCAN](#8-message-ram-and-registers-event-driven-vs-ttcan)
9. [TTCAN and CAN FD](#9-ttcan-and-can-fd)
10. [Synchronization, master states and error levels](#10-synchronization-master-states-and-error-levels)
11. [Gaps: event-synchronized time-triggered operation](#11-gaps-event-synchronized-time-triggered-operation)
12. [Global time, clock calibration and external synchronization](#12-global-time-clock-calibration-and-external-synchronization)
13. [Events, interrupts and hardware signals](#13-events-interrupts-and-hardware-signals)
14. [Use cases](#14-use-cases)
15. [What can be tested with our setup](#15-what-can-be-tested-with-our-setup)

## 1. Idea

In event-driven CAN (ISO 11898-1) a node transmits whenever the
application requests it. The bus access is decided by the arbitration
(CAN ID priority). The latency of a frame depends on the bus load.

In time-triggered CAN (ISO 11898-4) the bus time is divided into
**time windows** which are repeated periodically. Each node transmits
its frames at **predefined points in time** relative to a common time
base. The time base is established by a **reference message** which is
sent periodically by a **time master**. All nodes synchronize to the
start of frame (SoF) of the reference message.

```
event-driven:   frames start whenever requested, order by arbitration

  ---A---B-B----A-----C--A-B-------A-----C----B------> bus

time-triggered: frames start at fixed time marks after the reference message

  |Ref| A |  B  | C |      |Ref| A |  B  | C |      |Ref| ...
  ^                        ^                        ^
  start of basic cycle     start of basic cycle     ...
  (reference message SoF)
```

TTCAN is a session layer on top of the unchanged CAN protocol: the same
frames, the same physical layer, the same error handling (with an
additional TTCAN error handling on top). Time-triggered and arbitrating
(event-driven) traffic can be mixed within the schedule.

The M_TTCAN implements the complete schedule handling in hardware (the
"frame synchronization entity", FSE): the host only configures the
schedule and provides the payload, the controller starts the
transmissions at the time marks.

## 2. Roles of the nodes

[4.1, 4.2.2]

| Role | Description |
| ---- | ----------- |
| **current time master** | transmits the reference messages (TTOST.MS = 11) |
| **backup time master** | potential time master that currently receives the reference messages (TTOST.MS = 10) |
| **time slave** | receives the reference messages only (TTOCF.TM = 0, TTOST.MS = 01) |

- Up to **8 potential time masters**. The three LSBs of the reference
  message CAN ID are the **master priority** (0 = highest). All other ID
  bits identify the reference message (TTRMC.RID).
- When all potential time masters are configured, the node with the
  highest priority becomes the current time master.
- When the current time master fails, the **backup time master with
  the highest priority takes over**: each backup master waits for its
  Tx_Ref_Trigger plus its **initial reference trigger offset**
  (TTOCF.IRTO, recommended: priority × drift factor). The backup with
  the smallest offset starts the reference message first.

```
          basic cycle n                         basic cycle n+1
 |Ref(prio 0)| ... windows ... |   no Ref!   |Ref(prio 1)| ...
 ^                             ^   ^         ^
 master 0 (current)            |   |         backup master 1 starts at
                               |   |         Tx_Ref_Trigger + IRTO(1)
          Tx_Ref_Trigger ------+   |
          (master 0 failed)        +-- backup master 2 would start
                                       later (IRTO(2) > IRTO(1))
```

A time master may also transmit other messages.

## 3. Operation modes (levels)

[4.1, 4.2.2, 4.9] Configured with TTOCF.OM (the last step of the
configuration).

| TTOCF.OM | Mode | Schedule | Time base | Reference message |
| -------- | ---- | -------- | --------- | ----------------- |
| 00 | event-driven CAN (ISO 11898-1) | none | – | – |
| 01 | **TTCAN Level 1** | time windows, trigger memory | cycle time (NTU = nominal bit time) | ≥ 1 data byte |
| 10 | **TTCAN Level 2** | time windows, trigger memory, optional gaps | cycle time + **global time**, clock calibration | ≥ 4 data bytes |
| 11 | **TTCAN Level 0** (not part of ISO 11898-4) | none (event-driven CAN) | **global time**, clock calibration | ≥ 4 data bytes, sent from Tx buffer 0 |

Additionally:

- **TTOCF.GEN**: strictly time-triggered (0) or external
  event-synchronized time-triggered operation with **gaps** (1). Gaps
  need Level 2 (section 4.2.2: in Level 1 the Next_is_Gap bit is
  ignored; section 4.1.1 also mentions GEN for Level 1 – to be verified
  on the hardware). Not available in Level 0.
- **TTOCF.EECS**: external clock synchronization of the time master
  (Level 0/2).
- All potential time masters of a network use the same level. Time
  slaves may operate in Level 1 in a Level 2 network.

**Level 0** keeps the hardware for the calibrated global time of Level 2
available for normal event-driven CAN: no trigger memory, no time
windows, but a synchronized global time in all nodes. The reference
message is sent from Tx buffer 0 whenever the host sets the transmission
request. At cycle time IRTO × 0x200 the interrupt TTIR.TTMI reminds the
host to request the next reference message.

### Reference message content

[4.1.1 – 4.1.3] The time master's FSE fills in the first byte(s), the
rest of the 8 data bytes can be application payload (taken from Tx
buffer 0 if TTRMC.RMPS is set).

```
Level 1:
  byte 0:  | Next_is_Gap | res | Cycle_Count[5:0] |

Level 0/2:
  byte 0:  | Next_is_Gap | res | Cycle_Count[5:0] |
  byte 1:  | NTU_Res[6:0]                | Disc_Bit |
  byte 2:  | Master_Ref_Mark[7:0]                   |
  byte 3:  | Master_Ref_Mark[15:8]                  |
  byte 4..7: optional payload (Tx buffer 0)
```

## 4. Time base

[4.2.1, 4.5]

| Term | Description |
| ---- | ----------- |
| **NTU** | network time unit, unit of all TTCAN times. Level 1: nominal CAN bit time. Level 0/2: a fraction of the physical second |
| **TUR** | time unit ratio, NTU = CAN clock period × TUR, TUR = TURNA.NAV / TURCF.DC (non-integer) |
| **local time** | 16 bit counter (+ 3 bit fraction), incremented every NTU |
| **Sync_Mark** | local time captured at the sample point of the SoF of **every** frame |
| **Ref_Mark** | the Sync_Mark of the last valid reference message |
| **cycle time** | local time − Ref_Mark: time since the start of the basic cycle (TTCTC.CT) |
| **cycle count** | number of the basic cycle within the system matrix (TTCTC.CC) |
| **global time** | local time + local offset (Level 0/2 only, TTLGT.GT): the time of the time master |
| **Master_Ref_Mark** | the Ref_Mark of the time master, transmitted in the reference message |

```
 local time   ----|----|----|----|----|----|----|----|----|----> (NTU ticks)

 reference message      SoF
 on the bus             v
                  ______|Ref msg|____________________________
                        ^
                        Sync_Mark captured at the SoF sample point,
                        becomes Ref_Mark when the reference message
                        is valid (end of frame)

 cycle time             0   1   2   3   4  ...  (restarts with every
                                                 valid reference message)

 global time  (Level 0/2) = local time + local offset
              local offset = Master_Ref_Mark (received) - own Ref_Mark
```

The cycle time is restarted when the reference message has been
transmitted or received successfully. Therefore the cycle time is never
smaller than the length of the reference message (except during
initialization) [4.2.3].

Length of a basic cycle: time mark of the Tx_Ref_Trigger + 1 NTU + 1
CAN bit time.

## 5. Schedule: basic cycle, system matrix, time windows

### Basic cycle and time windows

[4.2.2, 4.7.3] A **basic cycle** starts with the reference message and
consists of time windows. The start of each time window is a **time
mark** (cycle time in NTU).

```
cycle time: 0                                                    Tx_Ref_Trigger
            |                                                    |
            v                                                    v
            +-----+---------+---------+-----------------+-------+-----+
            | Ref | excl.   | arbitr. | merged arbitr.  | free  | Ref | ...
            | msg | window  | window  | window          |       | msg |
            +-----+---------+---------+-----------------+-------+-----+
                  ^         ^         ^                         ^
                  |         |         |                         next basic cycle
                  |         |         Tx_Trigger_Merged ...
                  |         |         ... Tx_Trigger_Arbitration
                  |         Tx_Trigger_Arbitration
                  Tx_Trigger_Single / Tx_Trigger_Continuous
```

| Window type | Bus access | Retransmission after error | Typical use |
| ----------- | ---------- | -------------------------- | ----------- |
| **exclusive** | one predefined frame, no competition | not in the same window: next matching window | periodic state messages, deterministic latency |
| **arbitrating** | several nodes may start, CAN arbitration decides | next matching window | spontaneous messages with bounded latency |
| **merged arbitrating** | several consecutive windows merged into one, up to 3 messages per node, may start before their time mark | within the same merged window | bursts of spontaneous messages from several nodes |
| **free** | no trigger, reserved for later extensions | – | – |

In exclusive and arbitrating windows a failed transmission is not
repeated immediately but at the next matching trigger of this message
[4.7.3.1, 4.7.3.2]; only in merged arbitrating windows a message may be
retransmitted within the same window [4.7.3.3]. (The NVIDIA driver
additionally sets CCCR.DAR in TT mode.)

### Tx enable window

[4.2.2] A transmission may only start within the **Tx enable window**
(TTMLM.TXEW + 1 NTU) after the time mark. If the bus is not idle at
that point (e.g. a previous frame overlaps), the transmission is skipped
for this window.

```
          time mark of the Tx_Trigger
          |
          v<-- TXEW -->|
  --------+============+-------------------------
          ^            ^
          SoF sample point must be in here,
          otherwise no transmission in this window
```

### System matrix

[4.2.3.3] The schedule is not limited to one basic cycle: the
**system matrix** consists of 1, 2, 4, 8, 16, 32 or 64 basic cycles
(cycle count 0 .. TTMLM.CCM). Each trigger has a **cycle code** which
selects in which basic cycles it is active:

| Cycle code | Active in |
| ---------- | --------- |
| `0b000000x` | every basic cycle |
| `0b000001c` | every 2nd basic cycle, cycle count mod 2 = c |
| `0b00001cc` | every 4th basic cycle, cycle count mod 4 = cc |
| ... | ... |
| `0b1cccccc` | every 64th basic cycle, cycle count mod 64 = cccccc |

Example: system matrix with 4 basic cycles (TTMLM.CCM = 3):

```
             time window:  1        2        3        4       (Ref)
cycle count 0:          | A      | B      | arb.   | C      | Ref
cycle count 1:          | A      | D      | arb.   | free   | Ref
cycle count 2:          | A      | B      | arb.   | C      | Ref
cycle count 3:          | A      | E      | arb.   | free   | Ref
                          |        |                 |
                          |        |                 C: every 2nd cycle, offset 0
                          |        B: every 2nd cycle, offset 0
                          |        D: every 4th cycle, offset 1
                          |        E: every 4th cycle, offset 3
                          A: every basic cycle
```

So a message can be scheduled with periods of 1, 2, 4, ... 64 basic
cycles and a phase offset within this period.

## 6. Trigger memory

[4.2.3, 2.4.7] Each node has its own **trigger list** (up to 64
elements in the message RAM), sorted by time mark. It contains only the
triggers relevant for this node: its own Tx windows, the Rx windows it
wants to monitor, and the reference message triggers.

Trigger element: time mark TM, cycle code CC, type, message number MNR
(Tx buffer 0..31 or filter element 0..127), filter type, message status
count MSC, TMIN/TMEX (event generation), ASC.

| Type | Effect |
| ---- | ------ |
| **Tx_Ref_Trigger** | time master: transmit the reference message (end of the basic cycle) |
| **Tx_Ref_Trigger_Gap** | as above, used while in a gap (event-synchronized operation): latest point to finish the gap |
| **Tx_Trigger_Single** | exclusive window: transmit Tx buffer MNR once (TXBRP reset after success) |
| **Tx_Trigger_Continuous** | exclusive window: transmit Tx buffer MNR in every matching window (TXBRP stays set) |
| **Tx_Trigger_Arbitration** | arbitrating window (also the last element of a merged window) |
| **Tx_Trigger_Merged** | start/part of a merged arbitrating window |
| **Watch_Trigger** | "the reference message is missing": severe error S3 when reached |
| **Watch_Trigger_Gap** | the same while in a gap |
| **Rx_Trigger** | check that the message of filter element MNR was received since the start of cycle / the previous Rx_Trigger, update MSC |
| **Time_Base_Trigger** | no bus action: only generate events (TMIN/TMEX) or switch ASC |
| **End_of_List** | illegal type, marks unused elements (configuration error when reached before the watch trigger) |

Typical trigger list of a **potential time master** (time slaves: the
same without the Tx_Ref_Trigger(s)):

```
 TM1  Tx_Trigger_Single  (Tx buffer 2, CC every cycle)
 TM2  Rx_Trigger         (filter 5, CC every 2nd cycle)
 TM3  Tx_Trigger_Arbitration (Tx buffer 3)
 TM6  Tx_Ref_Trigger            <- end of basic cycle, next reference message
 TM7  Watch_Trigger             <- reached only if the reference message failed
      End_of_List ...
```

Node specific restrictions [4.2.3.2]: no two triggers active at the same
cycle time and cycle count, no Rx/Time_Base_Trigger inside a Tx enable
window, time marks must be larger than the length of the reference
message, the host clock and message RAM speed limit the minimum distance
between triggers.

The trigger memory may only be written in INIT state: the schedule is
static during operation.

**Watch_Trigger margin with event-driven nodes on the bus:** a node
without TT schedule (e.g. an M_CAN or a PC adapter) may occupy the bus at
the time mark of the Tx_Ref_Trigger. The reference message then starts
after this frame (it wins the next arbitration with its high priority
ID), delayed by up to one frame length. If the Watch_Trigger is closer
to the Tx_Ref_Trigger than this delay, the reference message is
considered missing: Watch_Trigger reached, error level S3, all TT
communication stopped (found in the test with 101 NTU margin and
`cangen` traffic). In a pure TTCAN network this cannot happen, because
event traffic is restricted to arbitrating windows that end before the
reference message.

**Found on the STM32MP15 (M_TTCAN 3.2.1): no Tx_Ref_Trigger directly
after a Tx_Trigger.** When a Tx_Trigger becomes active, the FSE switches
to the next trigger. If this is the Tx_Ref_Trigger, the reference message
is loaded into the output buffer of the Tx handler before the frame of
the active Tx_Trigger starts (at the next sample point): the bus shows a
reference message at the time mark of the Tx_Trigger (which restarts the
basic cycle), while the Tx event FIFO reports a successful transmission
of the original Tx buffer. The distance between the time marks does not
matter (799 NTU in the test). Two consecutive Tx_Triggers work correctly
without a trigger in between. A Time_Base_Trigger between the last
Tx_Trigger and the Tx_Ref_Trigger, outside of the Tx enable window,
solves this:

```
 TM 100  Time_Base_Trigger
 TM 200  Tx_Trigger_Continuous (Tx buffer 1)
 TM 400  Tx_Trigger_Continuous (Tx buffer 2)   <- ok directly after a Tx_Trigger
 TM 500  Time_Base_Trigger      <- required, otherwise the reference
                                   message is sent at TM 400
 TM 999  Tx_Ref_Trigger
 TM 1100 Watch_Trigger
```

## 7. Message handling

### Transmission

[4.7.3] Each Tx_Trigger refers to a dedicated Tx buffer (there is no Tx
FIFO/queue in Level 1/2). The schedule is fixed, the **payload is
updated by the host** in time, synchronized to the cycle:

```
Tx_Trigger_Single / _Merged / _Arbitration:
  1. wait until the previous transmission is done (TXBTO)
  2. write the new payload into the Tx buffer
  3. add request (TXBAR) -> sent at the next matching time mark

Tx_Trigger_Continuous:
  1. cancellation request (TXBCR), wait for TXBCF
  2. write the new payload into the Tx buffer
  3. add request (TXBAR)
```

The Tx handler copies the message from the message RAM at the trigger
**before** the Tx_Trigger. From then on the buffer must not be changed.
A Time_Base_Trigger can be placed before the Tx_Trigger to define this
point in time (and to notify the host with TMIN).

```
           Time_Base_Trigger (TMIN=1)       Tx_Trigger
           |                                |
  ---------v--------------------------------v=========> 
           ^ TTIR.TTMI: host must have      ^ frame starts
           | finished the payload update    |
           |<--- buffer is read by the ---->|
                 Tx handler, no updates
```

### Reception

[4.7.2] Received messages are stored in the Rx FIFOs/buffers as in
event-driven CAN (acceptance filtering is independent of the schedule).
Rx_Triggers only **monitor** periodic messages in exclusive windows.

### Message status count (MSC)

[2.4.7, 4.7] 3 bit counter per trigger element for periodic messages in
exclusive windows:

- Tx: +1 if the transmission could not be started in the window or
  failed, −1 if it was successful.
- Rx: −1 if the expected message (filter element MNR) was received
  before the Rx_Trigger, +1 if not.

The MSCs feed the TTCAN error levels (scheduling errors, section 10).

## 8. Message RAM and registers: event-driven vs. TTCAN

### Message RAM

[2.4.1, 3.5, 4.7.3] The message RAM layout is configured by start
addresses and element counts per section, in event-driven and in
time-triggered operation. TTCAN adds the trigger memory and restricts
the Tx section to dedicated Tx buffers:

```
 message RAM (32 bit words)          event-driven       TTCAN Level 1/2         TTCAN Level 0
                                     (OM = 00)          (OM = 01/10)            (OM = 11)
 SIDFC.FLSSA +--------------------+
             | 11-bit filters     |  acceptance         acceptance filtering,   as event-driven
             |   0..128 x 1 word  |  filtering          Rx_Trigger MNR = filter
 XIDFC.FLESA +--------------------+                     element index (place
             | 29-bit filters     |                     these filters first)
             |   0..64 x 2 words  |
 RXF0C.F0SA  +--------------------+
             | Rx FIFO 0, 0..64   |  received frames    received frames         received frames
 RXF1C.F1SA  | Rx FIFO 1, 0..64   |  (incl. reference   (incl. reference        (incl. reference
 RXBC.RBSA   | Rx buffers, 0..64  |  messages if they   messages)               messages)
             |   4..18 words each |  pass the filters)
 TXEFC.EFSA  +--------------------+
             | Tx event FIFO      |  Tx events          Tx events               Tx events
             |   0..32 x 2 words  |
 TXBC.TBSA   +--------------------+
             | Tx buffers         |  dedicated buffers  dedicated buffers       dedicated buffer 0:
             |   0..32            |  + Tx FIFO or       only (no FIFO/queue),   reference message,
             |   4..18 words each |  Tx queue           referenced by the       + FIFO/queue
             |                    |                     Tx_Triggers (MNR 0..31) for other frames
 TTTMC.TMSA  +--------------------+
             | trigger memory     |  unused             the TT schedule         unused
             |   0..64 x 2 words  |                     of this node
             +--------------------+
```

The order of the sections is free, the start addresses are word
addresses. The element size of the Rx/Tx sections depends on the
configured data field size (RXESC/TXESC: 8..64 bytes -> 4..18 words).
The Bosch M_TTCAN can address up to 4480 words per controller; on the
STM32MP15 FDCAN1 and FDCAN2 share one 10 Kbyte message RAM (2560 words,
RM0436 59.2).

### Transmission: the main difference

| | event-driven | TTCAN Level 1/2 |
| - | ------------ | --------------- |
| Tx sections | dedicated Tx buffers, Tx FIFO or Tx queue | dedicated Tx buffers only |
| TXBAR (add request) | request transmission now | enable the buffer for its Tx_Trigger(s) |
| start of transmission | as soon as possible, Tx scan selects the pending buffer with the highest priority (lowest CAN ID) | at the time mark of a matching Tx_Trigger (cycle code), within the Tx enable window |
| competition | CAN arbitration with all other nodes | none in exclusive windows, arbitration in (merged) arbitrating windows |
| after transmission | TXBRP reset | TXBRP reset (Single/Arbitration/Merged) or kept set (Continuous) |
| failed transmission | automatic retransmission (unless CCCR.DAR) | at the next matching trigger (merged windows: within the window) |
| payload update | write buffer, add request | buffer is read by the Tx handler at the trigger before the Tx_Trigger, update procedure of section 7 |
| one buffer, several transmissions | – | several Tx_Triggers may reference the same buffer |

Reception (filters, Rx FIFOs/buffers, Rx timestamps, Tx event FIFO) is
the same in both modes; TTCAN only adds the monitoring by Rx_Triggers.

### Registers

[2.3, RM0436 59.6]

```
 offset
 0x000 .. 0x0FC  M_CAN register set        used in all modes
                 (CCCR, bit timing, IR/IE, filters, Rx/Tx configuration and status)
 0x100 .. 0x140  TT register set           TTCAN Level 0/1/2 only (no function with OM = 00)
                 0x100 TTTMC  trigger memory configuration (start, number of elements)
                 0x104 TTRMC  reference message configuration (ID, payload select)
                 0x108 TTOCF  TT operation configuration (level, time master, gap, ...)
                 0x10C TTMLM  matrix limits (cycle count max, Tx enable window, ...)
                 0x110 TURCF  TUR configuration (NTU)
                 0x114 TTOCN  TT operation control (gap, time marks, stop watch, ...)
                 0x118 TTGTP  global time preset / target cycle time phase
                 0x11C TTTMK  register time mark
                 0x120 TTIR, 0x124 TTIE, 0x128 TTILS   TT interrupts
                 0x12C TTOST  TT operation status
                 0x130 TURNA  actual TUR numerator
                 0x134 TTLGT  local and global time
                 0x138 TTCTC  cycle time and cycle count
                 0x13C TTCPT  stop watch capture
                 0x140 TTCSM  cycle sync mark
 0x300           FDCAN_TTTS                STM32MP15 specific: evt/swt input selection
```

On the STM32MP15 only FDCAN1 has the TT register set (and FDCAN_TTTS);
FDCAN2 is a plain M_CAN. Some M_CAN bits get a TT meaning: CCCR.INIT/CCE
(the trigger memory may only be written in INIT state), CCCR.MON (set
by the controller at error level S3), CCCR.ASM (ASC windows).

## 9. TTCAN and CAN FD

**Yes, TTCAN can be used with CAN FD frames.** The Bosch manual states:
"The CAN FD option can be used together with event-triggered and
time-triggered CAN communication" [1], RM0436 (59.2) says the same for
FDCAN1. The frame format is selected per Tx buffer (FDF, BRS in the Tx
buffer element, CCCR.FDOE/BRSE) [3.5], so a schedule can mix CAN CC and
CAN FD frames, e.g. 64 byte frames in exclusive windows.

```
 basic cycle with CAN CC and CAN FD frames (nominal 500 kbit/s, data 2 Mbit/s)

 |Ref (CC, 4 bytes)|  A (CC, 8 bytes)  |   B (FD+BRS, 64 bytes)   | arbitr. | ...
 |<--- ~ 95 bit --->|<--- ~ 130 bit --->|<-- ~ 30 + ~545/4 bit --->|
                                          nominal   data phase in
                                          phase     nominal bit times
                                          = ~ 165 nominal bit times
```

Points to consider:

- **ISO 11898-4 (2004) predates CAN FD.** Time-triggered CAN FD is an
  extension of the M_TTCAN, not covered by the TTCAN standard itself.
- **Time base unaffected:** synchronization uses the SoF sample point
  (nominal bit timing), the NTU is derived from the CAN clock via TUR
  (in Level 1 it is configured to the nominal bit time). Bit rate
  switching in the data phase does not change the time base.
- **Window planning:** the window length (in NTU) has to cover the
  worst case length of the FD frame: arbitration phase at the nominal
  bit rate plus the data phase at the data bit rate, including stuff
  bits. With BRS the payload per window increases considerably: at
  500 kbit/s / 2 Mbit/s a 64 byte FD frame needs about 165 nominal bit
  times for 8 times the payload of a CAN CC frame with 8 bytes (about
  130 bit times). The NTU-based time marks have to be planned with
  these frame lengths.
- **Reference message:** limited to 8 data bytes [4.1]. Whether it can
  be sent as FD frame (FDF of Tx buffer 0 with TTRMC.RMPS) is not
  specified in the manual; treat it as CAN CC frame unless verified on
  the hardware.
- **All nodes** of the network must be CAN FD capable (as for any CAN
  FD network).
- **Message RAM size:** 64 byte data fields need 18 words per Rx/Tx
  element instead of 4. With 32 Tx buffers that is 576 instead of 128
  words, which matters on the STM32MP15 with 10 Kbyte message RAM for
  both controllers.
- **Rx timestamps:** the internal timestamp counter counts nominal bit
  times and is therefore not exact for CAN FD frames with BRS; RM0436
  (FDCAN_TSCC) requires the external timestamp counter (TIM3) for CAN
  FD. The TT time values (cycle, local, global time, Sync_Mark) are not
  affected.

## 10. Synchronization, master states and error levels

### Synchronization state (TTOST.SYS)

[4.2.4]

```
         CCCR.INIT reset
              |
              v
      +---------------+  1st reference   +---------------+  2nd reference
      | Out_of_Sync   |----------------->| Synchronizing |---------------+
      | (00)          |     message      | (01)          |   message     |
      +---------------+                  +---------------+               |
         only the reference                                              |
         message may be sent                     Next_is_Gap = 0 /       |  Next_is_Gap = 1
                                         +-------------------------------+-----------+
                                         v                                           v
                                 +---------------+     Next_is_Gap = 1      +---------------+
                                 | In_Schedule   |------------------------->| In_Gap        |
                                 | (11)          |<-------------------------| (10)          |
                                 +---------------+  reference message,     +---------------+
                                    all Tx/Rx triggers enabled  Next_is_Gap = 0
```

Tx_Triggers and Rx_Triggers are only active in In_Schedule and In_Gap.
A node which sees other frames but no reference message before reaching
the watch trigger assumes a fatal error (S3, bus monitoring mode).

### Master state (TTOST.MS)

00 Master_Off, 01 time slave, 10 backup time master, 11 current time
master.

### Error levels (TTOST.EL)

[4.6] TTCAN error levels on top of the CAN error states:

| Level | Meaning | Reaction of the controller | Causes |
| ----- | ------- | -------------------------- | ------ |
| S0 | no error | – | – |
| S1 | warning | notification only | Scheduling_Error_1 (MSC differences > 2, Rx MSC = 7), Tx_Underflow (fewer Tx_Triggers than TTMLM.ENTT in a matrix cycle) |
| S2 | error | **no transmissions** in exclusive/arbitrating windows; masters still send reference messages with maximum offset | Scheduling_Error_2 (Tx MSC = 7), Tx_Overflow (more Tx_Triggers than TTMLM.ENTT) |
| S3 | severe error | **all bus activity stopped**, bus monitoring mode, until reconfiguration | Config_Error, Watch_Trigger_Reached (reference message missing), Application_Watchdog, CAN bus-off |

The **application watchdog** (TTOCF.AWL, up to 256 NTU) must be served
by reading TTOST: if the application stops, the node stops its bus
activity (fail silent).

## 11. Gaps: event-synchronized time-triggered operation

[4.3] With TTOCF.GEN = 1 the schedule can be suspended between basic
cycles by a **gap**. The next basic cycle starts with the next
reference message, synchronized to an event.

```
 Ref (Next_is_Gap=1)                                  event
 |                                                    |
 v                basic cycle                         v
 +-----+----+----+----+--------+     Gap (bus idle)   +-----+----+----
 | Ref | A  | B  | C  |  ...   |......................| Ref | A  | ...
 +-----+----+----+----+--------+                      +-----+----+----
                               ^                      ^
                               TTOST.GSI (gap         Ref sent at the event,
                               started)               latest at Tx_Ref_Trigger_Gap
```

Starting a gap (current time master):
- software: TTOCN.NIG = 1 -> the next reference message has
  Next_is_Gap = 1
- hardware: TTOCN.GCS = 1 and level at input `m_ttcan_evt`

Finishing a gap (any potential time master):
- software: TTOCN.FGP = 1
- hardware: TTOCN.GCS = 1 and edge at input `m_ttcan_evt`
- time-triggered: TTOCN.TMG = 1 and the next register time mark
  interrupt (TTTMK)
- at the latest: Tx_Ref_Trigger_Gap

Use: synchronize the communication schedule to an external process,
e.g. the rotation of an engine or a machine cycle.

## 12. Global time, clock calibration and external synchronization

[4.5, 4.11] Level 0/2 only.

**Global time**: all nodes share the local time of the time master.
Each receiver calculates its local offset from the Master_Ref_Mark in
the reference message. TTLGT.GT is low pass filtered (continuous and
monotonic), except at a signalled discontinuity (Disc_Bit).

**Clock calibration** (TTOCF.ECC): each receiver compares the length of
a basic cycle in local time and in global time and adapts its TUR
(TURNA.NAV), so that its NTU has the same length as the NTU of the time
master. The deviation is limited by the synchronization deviation limit
(TTOCF.LDSDL), TTOST.QCS shows if the calibration is active.

```
 master:   |<-------- basic cycle: 1000 NTU (master clock) -------->|
           Ref                                                      Ref
 slave:    |<-------- measured: 1003 local NTU --------------------->|
                      -> slave clock is 0.3 % too fast
                      -> TURNA.NAV corrected, slave NTU stretched
```

**External clock synchronization** of the time master (TTOCF.EECS):
- clock speed: write a new TURCF.NCL, activate with TTOCN.ECS (at the
  next basic cycle)
- clock phase: write the offset to TTGTP, activate with TTOCN.SGT (the
  next reference message has Disc_Bit = 1)
- the stop watch can measure the external clock (see section 13)

**Synchronization to an external schedule** [4.11]: the time master
can lock the phase of its basic cycle to the rising edge at
`m_ttcan_evt` (TTOCN.ESCN, target phase TTGTP.CTP, lock within 9 NTU
shown by TTOST.SPL), e.g. to couple two TTCAN networks or a TTCAN and a
FlexRay network.

## 13. Events, interrupts and hardware signals

### TT interrupts (TTIR)

[4.8]

| Group | Flags | Meaning |
| ----- | ----- | ------- |
| fatal errors (communication stopped) | CER, AW, WT, IWT | configuration error, application watchdog, watch trigger (reference message missing), init watch trigger |
| disturbances | ELC, SE1, SE2, TXO, TXU, GTE | error level changed, scheduling errors, Tx count over/underflow, global time error |
| time events | GTD, GTW, SWE, TTMI, RTMI | global time discontinuity/wrap, stop watch event, trigger time mark (TMIN), register time mark (TTTMK) |
| schedule events | SOG, CSM, SMC, SBC | start of gap, change of synchronization mode, start of matrix cycle, start of basic cycle |

The schedule events let the application synchronize itself to the
communication schedule (e.g. update the payload after SBC).

### Time values for the application

| Register | Content |
| -------- | ------- |
| TTCTC | cycle time and cycle count |
| TTLGT | local time and global time |
| TTCSM | cycle sync mark: SoF of the last frame relative to the reference message |
| TTCPT | stop watch value (captured cycle/local/global time) |
| TTTMK | register time mark: interrupt (and pulse) when cycle/local/global time reaches a value |
| TTOST | synchronization state, master state, error level, quality of clock and global time |

### Hardware signals of the M_TTCAN

| Signal | Direction | Function |
| ------ | --------- | -------- |
| `m_ttcan_evt` | input | gap control (start/finish gap), synchronization to an external schedule |
| `m_ttcan_swt` | input | stop watch trigger: capture cycle/local/global time |
| `m_ttcan_tmp` | output | trigger time mark pulse (TMEX in a trigger element) |
| `m_ttcan_rtp` | output | register time mark pulse (TTTMK) |
| `m_ttcan_soc` | output | start of cycle pulse (basic or matrix cycle, TTMLM.CSS) |
| `m_ttcan_ascm`, `m_ttcan_asct` | output | switch the transceiver to an ASC module (e.g. UART) in ASC windows |

The outputs can e.g. trigger sampling or actuation synchronized to the
bus schedule, or be connected to `m_ttcan_evt`/`m_ttcan_swt` of another
TTCAN node to couple two networks [4.2.1.1].

### Integration in the STM32MP15

[RM0436 Rev 7: 59.2 Table 444, Table 446, 59.6.18; 14 Table 97;
63.9.15]

On the STM32MP15 the TTCAN signals of FDCAN1 are **not connected to
pins** but to other peripherals inside the SoC:

| M_TTCAN signal | STM32MP15 connection | Possible use |
| -------------- | -------------------- | ------------ |
| `evt` (event trigger input) | EVT0 = TIM2_TRGO, EVT1 = TIM3_TRGO, **EVT2 = ETH1_PPS**, EVT3 = not connected | gap control, synchronization of the schedule phase to a timer or to the PTP second (pulse per second of the Ethernet PTP clock) |
| `swt` (stop watch trigger input) | SWT0 = TIM2_TRGO, SWT1 = TIM3_TRGO, **SWT2 = ETH1_PPS**, SWT3 = not connected | capture cycle/local/global time at a timer event or at the PTP second |
| `soc` (start of cycle pulse) | TIM5_ITR6 (internal trigger input of TIM5) | start/reset/gate TIM5 synchronous to the basic or matrix cycle |
| `tmp` (trigger time mark pulse) | TIM5_TI1 input 1, **ETH1_PTP3** (auxiliary snapshot trigger of the Ethernet PTP clock) | capture TIM5 or the **PTP system time** at a time mark of the schedule |
| `rtp` (register time mark pulse) | TIM5_TI1 input 2 | capture TIM5 at the register time mark |
| `ts[15:0]` (external timestamp) | TIM3 counter (FDCAN_TSCC.TSS = 10) | Rx/Tx timestamps from TIM3 instead of the internal counter, needed for CAN FD (the internal counter counts nominal bit times) |
| `ascm`, `asct` (ASC) | not listed | ASC not available |

The inputs are selected by the STM32 specific register **FDCAN_TTTS**
(offset 0x300, not part of the Bosch M_TTCAN): EVTSEL[1:0] and
SWTDEL[1:0] select evt0..3 and swt0..3. TIM5_TI1 selects
`fdcan1_tmp`/`fdcan1_rtp` with TIM5_TISEL.TI1SEL.

Consequences:

- External events can only reach the TTCAN via TIM2/TIM3 (e.g. a timer
  input capture or a timer period generating TRGO) or via the PTP PPS
  of ETH1.
- **TTCAN and PTP can be coupled in both directions**: the stop watch
  captures the TTCAN global time at the PTP second (SWT2 = ETH1_PPS),
  and a time mark pulse captures the PTP system time at a defined point
  of the TTCAN schedule (TMEX -> `tmp` -> ETH1 auxiliary snapshot 3).
  With external clock synchronization (TTOCF.EECS, TURCF.NCL +
  TTOCN.ECS, TTGTP + TTOCN.SGT) the time master can lock the TTCAN
  global time to the PTP time, and with EVT2 the schedule phase can be
  locked to the PTP second (TTOCN.ESCN, section 12).
- On the Linux side the ETH1 auxiliary snapshot 3 is available via the
  PTP hardware clock of the stmmac driver as external timestamp
  (`PTP_EXTTS`, index 3): `n_ext_ts` comes from ETH_MACHWF2R.AUXSNAPNUM
  (4 inputs on the STM32MP15), `PTP_CLK_REQ_EXTTS` sets
  ETH_MACACR.ATSEN3, the snapshots are reported as `PTP_CLOCK_EXTTS`
  events (e.g. `testptp -d /dev/ptpX -i 3 -e 10`, or linuxptp
  `ts2phc`). Limitations of stmmac: only one auxiliary snapshot input
  can be enabled at a time, rising edge only. Not yet verified: whether
  the short `tmp` pulse (one CAN clock period, about 42 ns at 24 MHz)
  is captured reliably by the PTP trigger input.
- The software alternatives remain usable without the signals:
  TTOCN.NIG/FGP for gaps, TTTMK/RTMI for time-triggered actions, the TT
  interrupts for the synchronization of the application.

### Asynchronous serial communication (ASC)

[4.10] In Level 1/2 the time base can switch the CAN transceiver to an
external ASC module (e.g. a UART) for predefined windows, allowing
non-CAN data with higher bit rates on the same wires. This needs the
`m_ttcan_ascm`/`m_ttcan_asct` signals and an ASC module. They are not
listed for the STM32MP15 (RM0436 Table 444), ASC is not usable there. (Note: the ASC encoding differs
between section 4.10 and the trigger element description 2.4.7.)

## 14. Use cases

| Use case | What TTCAN provides | Level | Main features |
| -------- | ------------------- | ----- | ------------- |
| **Deterministic periodic communication** (control loops, sensor/actuator data) | each message in its exclusive window, latency and jitter independent of the bus load | 1 | basic cycle, exclusive windows, Tx_Trigger_Continuous/Single |
| **Mixed traffic** | periodic messages deterministic, spontaneous messages with bounded latency | 1 | exclusive + arbitrating/merged windows |
| **Different periods / multiplexing** | messages every 1, 2, 4 ... 64 basic cycles with phase offsets | 1 | system matrix, cycle codes |
| **Supervision of periodic messages** | detection of missing/late messages in hardware | 1 | Rx_Trigger, MSC, scheduling errors |
| **Fail silent nodes** | a node stops its bus activity if the application hangs or the schedule is broken | 1 | application watchdog, error level S3 |
| **Time master redundancy** | the schedule continues if the time master fails | 1 | potential time masters, priorities, IRTO |
| **Application synchronized to the bus** | software runs in phase with the communication (e.g. compute between two windows) | 1 | SBC/SMC/TTMI interrupts, Time_Base_Trigger, `m_ttcan_soc` |
| **Distributed global time** | all nodes share one time with clock drift compensation, e.g. for timestamps of distributed measurements | 0, 2 | global time, clock calibration |
| **Global time without schedule** | synchronized time base in an otherwise event-driven network | 0 | Level 0 |
| **Synchronization to external events** | schedule restarts in phase with an external process (engine, machine cycle) | 2 + GEN | gaps, `m_ttcan_evt` or TTOCN.FGP |
| **Synchronization to an external clock** | global time locked to an external reference (e.g. GPS/PTP via the time master) | 2 (0) | EECS, TURCF.NCL/TTOCN.ECS, TTGTP/TTOCN.SGT, stop watch |
| **Coupling of networks** | two TTCAN networks (or TTCAN and FlexRay) in phase | 2 | TTOCN.ESCN, `m_ttcan_evt`, time mark outputs |
| **Coupling with Ethernet/PTP** (STM32MP15) | TTCAN global time and schedule phase locked to the PTP time of ETH1, correlation of CAN and Ethernet timestamps | 2 (0) | stop watch at ETH1_PPS, time mark pulse to the ETH1 auxiliary snapshot, EECS, ESCN |
| **Time measurement** | capture the cycle/local/global time at external events | 1, 0, 2 | stop watch (`m_ttcan_swt`) |
| **Non-CAN data on the CAN wires** | ASC windows for other protocols | 1, 2 | ASC |

## 15. What can be tested with our setup

Setup phases see the [README](README.md#test-setup).

| Feature | One DK1 + PEAK (phase 1) | Two DK1 (phase 2) | Notes |
| ------- | ------------------------ | ----------------- | ----- |
| Level 1 time master, reference message, cycle count | yes | yes | observe period and jitter with the PEAK hardware timestamps |
| exclusive / arbitrating / merged windows | yes | yes | disturbing traffic from FDCAN2 or the PEAK |
| system matrix, cycle codes | yes | yes | |
| Rx_Trigger, MSC, scheduling errors | yes | yes | periodic messages from FDCAN2/PEAK |
| watch trigger, error levels, application watchdog | yes | yes | |
| time slave | with a software time master (e.g. `CAN_BCM`) | yes | software master: jitter, limited value for Level 2 |
| time master failover | – | yes | needs two potential time masters |
| Level 2 global time, clock calibration | limited | yes | two independent oscillators |
| Level 0 | yes | yes | |
| gaps (software control: NIG/FGP/TMG) | yes | yes | |
| gaps / schedule phase sync via `evt` from TIM2/TIM3 | yes | yes | TIM2/TIM3 TRGO as event source, FDCAN_TTTS.EVTSEL |
| stop watch via `swt` from TIM2/TIM3 | yes | yes | FDCAN_TTTS.SWTDEL |
| time mark pulses / start of cycle to TIM5 | yes | yes | TIM5 input capture/trigger |
| coupling with PTP (ETH1_PPS, auxiliary snapshot) | yes, with a PTP master on the Ethernet | yes | needs PTP on ETH1 (e.g. linuxptp) |
| ASC | no | no | ASC signals not available on the STM32MP15 |

Note: the NVIDIA driver currently uses a fixed TUR (TURCF) and has no
access to TTOCN, TTGTP, TTTMK and the time registers (see
[API_NV.md](API_NV.md), C and D). These are needed for most of the
features above and are part of the planned debugfs interface
([API.md](API.md)).

---

*Documented by Claude Opus 5.5*
