# mttcan debugfs/sysfs interface (draft)

**Status: proposal, not implemented yet.** The details (file names,
formats) will be adapted during the implementation. This document is
updated together with the patches.

## Concept

* **SocketCAN** stays the data path: reception of all frames (including
  the reference message), local echo, transmission in event-driven mode,
  bitrates and `ctrlmode` via netlink.
* The **NVIDIA sysfs attributes** in `/sys/class/net/canX/` are kept for
  compatibility and get fixed (see [API_NV.md](API_NV.md)).
* All new functions for diagnosis and complete TT control are provided in
  **debugfs**. debugfs is explicitly not a stable ABI, so it suits an
  experimental driver whose interface may change at any time. It also
  allows several values per file and directories per element.

Requirements: `CONFIG_DEBUG_FS=y` (set in `multi_v7_defconfig`), debugfs
mounted at `/sys/kernel/debug` (default with systemd), root access.

## Location

```
/sys/kernel/debug/mttcan/<device>/
```

`<device>` is the name of the platform device (e.g. `4400e000.can` for
the FDCAN1 of the STM32MP15), so the path does not change when the
network interface is renamed.

```
/sys/kernel/debug/mttcan/4400e000.can/
  regs              all registers (read only)
  status            decoded TT status (read only)
  ctrl              controller state and commands
  reg/<NAME>        single registers (read/write)
  ttie              TT interrupt enable mask
  ttir_count        counters per TT interrupt source
  trigger/00..63    trigger memory elements
  txbuf/00..31      dedicated Tx buffers
```

## Files

### `regs` (read only)

Dump of all registers including the TT registers, one register per line,
using `debugfs_create_regset32()`:

```
CREL = 0x...
CCCR = 0x...
...
TTOST = 0x...
TURNA = 0x...
TTLGT = 0x...
TTCTC = 0x...
TTCPT = 0x...
TTCSM = 0x...
```

### `status` (read only)

Decoded TT status from TTOST, TTCTC, TTLGT, TURNA:

```
mode:          level1 master        (TTOCF.OM, TTOST.MS)
sync state:    in_schedule          (TTOST.SYS)
error level:   S0                   (TTOST.EL)
cycle count:   12                   (TTCTC.CC)
cycle time:    0x1a2b               (TTCTC.CT)
local time:    0x...                (TTLGT.LT)
global time:   0x...                (TTLGT.GT)
TUR numerator: 0x10000              (TURNA.NAV)
```

### `ctrl`

Read: CCCR.INIT/CCE state, TXBRP, TXBTO, TXBCF.

Write commands:

| Command | Function |
| ------- | -------- |
| `config` | set CCCR.INIT and CCE (configuration mode) |
| `start` | clear CCCR.INIT (start of operation, incl. TT operation) |
| `txbar=<hex mask>` | set Tx buffer add requests |
| `txbcr=<hex mask>` | cancel Tx buffer requests |

### `reg/<NAME>`

One file per register, value as hex. Writable registers include TTOCF,
TTMLM, TTRMC, TURCF, TTOCN, TTGTP, TTTMK, TTIE and TTILS. Read-only
registers (TTOST, TTLGT, ...) are created with mode 0444.

Protected registers (writable only with CCCR.CCE set) return `-EBUSY`
when the controller is not in configuration mode (`ctrl`: `config`).

### `ttie`

TT interrupt enable mask (hex). Default: the error interrupts only, **not**
SBC/SMC (start of basic/matrix cycle).

### `ttir_count`

One counter per TTIR source instead of kernel log messages:

```
SBC  1234
SMC  77
CSM  0
SOG  0
...
CER  0
```

Writing `0` resets all counters.

### `trigger/NN`

One file per trigger memory element (up to the number of elements in
the message RAM layout).

Read:

```
tm=0x0100 cc=0 asc=0 tmin=0 tmex=0 type=tx_single ftype=0 mnr=1 msc=0
```

Write: the same `key=value` format. Missing keys keep their value, and
`type` accepts the number or the name (`tx_ref`, `tx_ref_gap`,
`tx_single`, `tx_continuous`, `tx_arbitration`, `tx_merged`, `watch`,
`watch_gap`, `rx`, `time_base`, `end_of_list`). `clear` sets the element
to 0.

### `txbuf/NN`

One file per dedicated Tx buffer. This is the explicit frame → Tx buffer
mapping, which the NVIDIA driver is missing.

Write:

```
id=0x123 [xtd] [fd] [brs] dlc=8 data=1122334455667788 [add]
```

The driver follows the update procedure of the manual (chapter 4.7.3):

* buffer used by `Tx_Trigger_Continuous`: cancel request (TXBCR), wait
  for TXBCF, write, add request
* other trigger types: wait for TXBTO of the previous transmission (or
  return `-EBUSY`), write, add request

`add` sets the add request (TXBAR) after the write. Without `add` only
the buffer content is written.

Read: buffer content plus the state bits TXBRP, TXBTO and TXBCF of this
buffer.

## sysfs

The NVIDIA attributes in `/sys/class/net/canX/` (see
[API_NV.md](API_NV.md)) stay available with the fixes. New functions are
added only in debugfs.

## Open questions

* Mapping of SocketCAN frames to Tx buffers as an alternative to
  `txbuf/` (e.g. by CAN ID), to send TT frames from a socket.
* Reporting TT errors to user space as CAN error frames (in addition to
  the counters).
* Access to the RX hardware timestamps and to the TT time base (cycle
  time / global time) from user space.

---

*Documented by Claude Opus 5.5*
