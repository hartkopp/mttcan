# NVIDIA mttcan configuration interface

This document describes the user interface of the NVIDIA out-of-tree
`mttcan` driver (Jetson Linux r39.2, `nvidia-oot/drivers/net/can/mttcan/`)
beyond standard SocketCAN, and the problems found in it, together with the
fixes in this project.

Register and field names refer to the Bosch M_TTCAN user's manual
revision 3.3.0 (`doc/mttcan_users_manual_v330-2.pdf`).

## Overview

| Mechanism | Content |
| --------- | ------- |
| Device tree | TT mode on/off, Tx/Rx buffer configuration, message RAM layout (fixed at probe time) |
| netlink (`ip link`) | standard SocketCAN: bitrates, `ctrlmode` LOOPBACK, LISTENONLY, FD, FD_NON_ISO, BERR_REPORTING, ONE_SHOT. There is no TT ctrlmode. |
| `SIOCSHWTSTAMP`/`SIOCGHWTSTAMP` | RX hardware timestamps only (`HWTSTAMP_FILTER_ALL`), no TX timestamps |
| sysfs `/sys/class/net/canX/` | filters, TT registers, trigger memory, Tx buffer control (register-level access) |
| kernel log | TT interrupts (TTIR) and TT operation status (TTOST) |

## Device tree properties

| Property | Format | Meaning |
| -------- | ------ | ------- |
| `tt-param` | `<tt_enable tt_stop>` | `tt_enable != 0`: TT mode. The driver sets CCCR.DAR (no automatic retransmission), TTTMC (trigger memory start/size) and TURCF (fixed: DC = 0x0800, NCL = 0), and enables TT interrupts (TTIE = 0x50C03). `tt_stop != 0`: debug feature, the ISR sets CCCR.INIT (stops the controller) after more than `tt_stop` TT interrupts. If the property is missing, TT is disabled. |
| `tx-config` | `<txb txq txq_mode txb_dsize>` | number of dedicated Tx buffers, number of Tx FIFO/queue elements, 1 = queue mode / 0 = FIFO mode, data size of Tx elements (8..64). Dedicated buffers and FIFO/queue must not be used together (errata 21 check in the driver). |
| `rx-config` | `<rxb_dsize rxq0_dsize rxq1_dsize>` | data size of Rx buffer / Rx FIFO 0 / Rx FIFO 1 elements |
| `mram-params` | `<sidf_off sidf_num xidf_num rxf0_num rxf1_num rxb_num txe_num txb_num tmc_num>` | message RAM layout: start offset and number of elements (standard/extended ID filters, Rx FIFO 0/1, Rx buffers, Tx event FIFO, Tx buffers, trigger memory elements) |
| `use-polling` | boolean | poll the interrupt registers every 50 ms instead of using the IRQ (removed in this project) |
| `gpio_can_en`, `gpio_can_stb` | GPIOs | optional transceiver enable/standby (removed in this project) |
| `pll_source` | string | Tegra: parent clock of the CAN clock (removed in this project) |

Compatibles of the NVIDIA driver: `nvidia,tegra186-mttcan`,
`nvidia,tegra194-mttcan`, `nvidia,tegra264-mttcan`. In this project the
Tegra support has been removed, the only compatible is
`st,stm32mp15-mttcan`. The driver uses the resources of the M_CAN binding:
`reg-names = "m_can", "message_ram"`, `clock-names = "hclk", "cclk"`
(clock rates as set up in the device tree), the interrupts `int0` (all
interrupts) and `int1` (TT interrupts in time-triggered mode) and the
shared reset `resets` (kept deasserted). The M_CAN property
`bosch,mram-cfg` is ignored, the message RAM layout is defined by
`mram-params` (offsets relative to the start of the shared message RAM).

**Note:** in time-triggered operation (TTOCF.OM = 1 or 2) the M_TTCAN has
no Tx FIFO/queue, only dedicated Tx buffers (manual 4.7.3). The NVIDIA
reference configuration `tx-config = <0 16 0 64>` therefore allows no TT
transmissions besides the reference message.

## sysfs attributes

All attributes are in `/sys/class/net/canX/`. Values are written as text
with `key=value` pairs, e.g.

```
echo "rmps=0 xtd=0 rid=100" > /sys/class/net/can0/ttrmc
```

"Down only" means that the write is rejected with `-EBUSY` while the
interface is up. Most of these registers are protected (writable only
with CCCR.CCE set), which is the case while the interface is down.

### Filters and global configuration

| Attribute | Register | Write format | Down only | Read |
| --------- | -------- | ------------ | --------- | ---- |
| `std_filter` | standard ID filter element | `sft=0..3 sfec=0..7 sfid1=<hex> sfid2=<hex> [idx=n]` | yes | list of filter elements |
| `xtd_filter` | extended ID filter element | `eft=0..3 efec=0..7 efid1=<hex> efid2=<hex> [idx=n]` | yes | list of filter elements |
| `gfc_filter` | GFC | `anfs=0..3 anfe=0..3 rrfs=0/1 rrfe=0/1` | yes | GFC (hex) |
| `xidam` | XIDAM | `xidam=<decimal>` | yes | XIDAM (hex) |
| `tdc_offset` | TDCR.TDCO / DBTP.TDC | `<hex>` (0 disables TDC) | no | offset, TDC on/off |

* `sft`/`eft`: 0 = range, 1 = dual ID, 2 = classic (ID/mask), 3 = disabled
* `sfec`/`efec`: 0 = disabled, 1 = Rx FIFO 0, 2 = Rx FIFO 1, 3 = reject,
  4 = set priority, 5 = priority + FIFO 0, 6 = priority + FIFO 1,
  7 = Rx buffer / debug message
* Without `idx=` the element is appended. With `idx=` an existing element
  is overwritten or (idx == number of elements) appended.

### TT configuration

| Attribute | Register | Write format | Down only | Read |
| --------- | -------- | ------------ | --------- | ---- |
| `ttrmc` | TTRMC (reference message) | `rmps=0/1 xtd=0/1 rid=<hex>` | yes | TTRMC (hex) |
| `ttocf` | TTOCF (operation configuration) | `evtp= ecc= egtf= awl= eecs= irto= ldsdl= tm= gen= om=` (all 10 required) | yes | TTOCF (hex) |
| `ttmlm` | TTMLM (matrix limits) | `entt=0..4095 txew=0..15 css=0..2 ccm=0..63` (ccm = 2^n - 1) | yes | TTMLM (hex) |
| `tttmc` | TTTMC.TME | `tme=0..64` | yes | TTTMC (hex) |
| `trigger_mem` | trigger memory element | `tm=<hex> cc=0..127 tmin=0/1 tmex=0/1 type=0..10 ftype=0/1 mnr=0..31 [idx=n]` | yes | list of elements as raw 64 bit hex (bits 63:32 = word T1, 31:0 = word T0) |

TTRMC fields: `rmps` = reference message payload select (additional
payload from Tx buffer 0), `xtd` = extended ID, `rid` = reference ID.

TTOCF fields: `evtp` = event trigger polarity, `ecc` = enable clock
calibration, `egtf` = enable global time filtering, `awl` = application
watchdog limit (0..255), `eecs` = enable external clock synchronisation,
`irto` = initial reference trigger offset (0..127), `ldsdl` = LD of
synchronisation deviation limit (0..7), `tm` = time master, `gen` = gap
enable, `om` = operation mode (0 = event-driven, 1 = TTCAN level 1,
2 = TTCAN level 2, 3 = TTCAN level 0).

TTMLM fields: `entt` = expected number of Tx triggers, `txew` = Tx enable
window (txew + 1 NTU), `css` = cycle start synchronisation, `ccm` = cycle
count max.

Trigger memory fields: `tm` = time mark, `cc` = cycle code, `tmin`/`tmex`
= time mark event internal/external, `type` = trigger type (see below),
`ftype` = filter type (0 = 11 bit, 1 = 29 bit, for Rx triggers), `mnr` =
message number (Tx buffer or filter element). ASC is always 0, and MSC is
initialised to 0.

Trigger types: 0 `Tx_Ref_Trigger`, 1 `Tx_Ref_Trigger_Gap`,
2 `Tx_Trigger_Single`, 3 `Tx_Trigger_Continuous`,
4 `Tx_Trigger_Arbitration`, 5 `Tx_Trigger_Merged`, 6 `Watch_Trigger`,
7 `Watch_Trigger_Gap`, 8 `Rx_Trigger`, 9 `Time_Base_Trigger`,
10 `End_of_List` (illegal type, causes a configuration error).

### Tx buffer control

| Attribute | Register | Write format | Down only | Read |
| --------- | -------- | ------------ | --------- | ---- |
| `txbar` | TXBAR | `txbar=1..32`: sets the add request bits 0..n-1 | no | "Not implemented" |
| `cccr_init_txbar` | CCCR.INIT/CCE + TXBAR | `set txbar=n` or `reset txbar=n`: set or clear CCCR.INIT (and CCE), then set TXBAR bits 0..n-1 | no | CCCR.INIT state |
| `tx_cancel` | TXBCR | `txbcr=<hex mask>` | no | TXBCF (hex) |

## Time-triggered operation with the NVIDIA driver

1. Enable TT in the device tree (`tt-param = <1 0>`) and configure
   dedicated Tx buffers (`tx-config`) and trigger memory elements
   (`mram-params[8]`).
2. With the interface down: write `ttrmc`, `ttocf`, `ttmlm` and the
   trigger memory elements (`trigger_mem`), optionally filters.
3. `ip link set canX up`: in TT mode the driver leaves CCCR.INIT set.
4. Write the frames to be sent with a CAN_RAW socket. Each frame is
   written into the **first free dedicated Tx buffer**. The driver does
   not set TXBAR in TT mode.
5. `echo "reset txbar=n" > cccr_init_txbar`: leave the INIT state (start
   the TT operation) and set the add requests for Tx buffers 0..n-1.

TT interrupts and TTOST are only reported in the kernel log
(`netdev_warn()`/`netdev_info()`).

## Problems and fixes

Status: **open** = identified, fix not implemented yet. **removed** = not
fixed, the sysfs interface has been removed (see the end of this document).

### Problems in the sysfs interface

| # | Attribute / area | Problem | Fix | Status |
| - | ---------------- | ------- | --- | ------ |
| 1 | `cccr_init_txbar` | `sscanf(buf, "%s txbar=%d", str, ...)` into `char str[32]` without field width: **stack buffer overflow** with a long input string (security issue) | use a field width (`%31s`) or parse `set`/`reset` with `sysfs_streq()`/`strncmp()` | removed |
| 2 | `txbar`, `cccr_init_txbar` | `(1UL << txbar) - 1` with `txbar = 32` is undefined behaviour on 32 bit systems (ARM32: `unsigned long` is 32 bit) | `GENMASK(txbar - 1, 0)` with special case 0, or 64 bit arithmetic | removed |
| 3 | `trigger_mem` | the return value of `ttcan_set_trigger_mem()` is ignored: an invalid element (e.g. `cc` > 127) is reported as success and the element counter is incremented anyway | check the return value, return `-EINVAL` | removed |
| 4 | `ttmlm` | the return value of `ttcan_set_matrix_limits()` is ignored: invalid values are reported as success | check the return value, return `-EINVAL` | removed |
| 5 | `ttocf` | the usage text says `om=0..4`, but OM is a 2 bit field (0..3). There are no range checks: out of range values are silently masked into the register fields | range checks for all fields, correct usage text | removed |
| 6 | `tttmc` | `tme` is only limited to 64, not to the number of trigger memory elements allocated in the message RAM (`mram-params[8]`): the trigger memory can overlap other message RAM sections | limit to the allocated number of elements | removed |
| 7 | `std_filter`, `xtd_filter`, `trigger_mem` | `idx` is an `int` parsed with `%u`: `idx=4294967295` becomes -1, passes the range checks and leads to an **out-of-bounds write** in front of the element array (message RAM and shadow buffer). Since the ARM32 build fix, `array_index_nospec()` limits the index to 0, so element 0 is overwritten instead | use `unsigned int` and an explicit "not given" flag, reject invalid indices | removed |
| 8 | `std_filter`, `xtd_filter`, `trigger_mem` | `spec_bar()` is arm64 inline assembly (`ALTERNATIVE`, `SB_BARRIER_INSN`) and does not build on ARM32 | `array_index_nospec()` | done |
| 9 | `tdc_offset` | no range check (TDCO is 7 bit), no check of the interface state | range check; take effect at the next bittiming configuration | removed |
| 10 | `txbar` | read returns "Not implemented" | return TXBRP | removed |
| 11 | `xidam` | written as decimal (`%u`), shown as hex | accept hex input | removed |

**Correction:** an earlier analysis considered `mnr=0..31` in the
`trigger_mem` usage text a bug, because MNR is a 7 bit field. The M_TTCAN
has only 32 Tx buffers, so 0..31 is the correct range for Tx triggers.
This is not an error.

### Functional limitations of the NVIDIA TT support

| # | Area | Limitation | Solution | Status |
| - | ---- | ---------- | -------- | ------ |
| A | Tx path in TT mode | frames are written to the first free Tx buffer (`ffs()`), so the mapping frame → Tx buffer → trigger element (`mnr`) depends on the write order only. Payload updates following the manual (4.7.3: check TXBTO / cancel with TXBCR, update, add request) are not possible | explicit write to Tx buffer n incl. update procedure (debugfs, see [API.md](API.md)) | done: debugfs `txbuf/NN` (not tested yet) |
| B | TT interrupts | TTIE is fixed to 0x50C03, which includes SBC and SMC (start of basic/matrix cycle): one kernel log message **per basic cycle** | configurable TTIE, counters per TTIR bit instead of log messages | done: counters per TTIR bit (`tt_irq_count[]`), only TT errors are printed (rate limited); configurable TTIE open (debugfs) |
| C | TUR | TURCF is fixed (DC = 0x0800, NCL = 0) | configurable TURCF | done: debugfs `cfg/TURCF`, default calculated for NTU = bit time (not tested yet) |
| D | missing registers | TTOCN, TTGTP, TTTMK, TTIE, TTILS (write) and TTOST, TURNA, TTLGT, TTCTC, TTCPT, TTCSM (read) are not accessible: no gap control, no global time preset, no register time mark, no status | debugfs register access | done: debugfs `cfg/`, `reg/`, `status`, `regs` (not tested yet) |
| E | start of TT operation | must be done manually with `cccr_init_txbar` after `ip link set up` | explicit control command | done: the TT operation starts with `ip link set up` (not tested yet) |
| F | suspend/resume | `mttcan_hw_reinit()` restores filters and trigger memory, but not TTRMC, TTOCF and TTMLM (TTTMC is reset to its default) | shadow the TT configuration registers | done: the complete configuration is kept in the driver and written at every start (not tested yet) |
| G | `tt_stop` | debug feature in the ISR that stops the controller after n TT interrupts | keep for debugging, document | kept |
| H | TT interrupt handling | the ISR stores a snapshot of TTIR, disables all interrupts and schedules NAPI. The poll function acknowledges with `TTIR = 0xFFFFFFFF`, which also clears TT interrupts that occurred **after** the snapshot: TT events get lost. TT events are delayed by the softirq and up to 64 RX frames | acknowledge only the handled bits; route the TT interrupts to the second interrupt line (`TTILS`, `ILE.EINT1`, int1 on the STM32MP15) with an own handler outside of NAPI | done (step 6) |
| I | RX path (NVIDIA HAL lists) | the HAL copies every received frame into a list element (`kzalloc(GFP_ATOMIC)`), the Linux part copies it again into an skb. In `mttcan_read_rcv_list()` the remaining list elements are leaked (and the frames lost) when the NAPI quota is reached (`if (!quota--) break;`) or an skb allocation fails (`return 0`): they stay in a local list on the stack | fix the error paths; later replace the lists with `can_rx_offload` (read in the IRQ handler, delivery via NAPI, sorted by timestamp) | done (step 6, `can_rx_offload`) |
| J | RX order | the poll function handles high priority message, Rx buffer, Rx FIFO 1 and Rx FIFO 0 one after the other: frames distributed to several FIFOs by filters are not delivered in chronological order | `can_rx_offload` with timestamp sorting | done (step 6) |
| K | CAN state handling | leaving error warning/passive only updates `can.state`, no error frame is sent (applications do not see the way back to error active). If EP and EW are reset in the same interrupt, the state is set to error warning although the controller is error active. Bus-off and restart are implemented in the driver (`drv_restart_work`) instead of using the CAN core | use `can_change_state()`, `can_bus_off()` and the restart of the CAN core (`do_set_mode`) | done (step 6) |
| L | bit timing constants | `tseg2_min = 0` (nominal and data) cannot be represented by the hardware, the maximum values are one too small (`tseg1_max 255`, `tseg2_max 127`, `sjw_max 127`, `brp_max 511`, data `tseg1_max 31`, `tseg2_max 15`, `sjw_max 15`) and data `brp_max = 15` instead of 32 | use the constants of the mainline `m_can` driver | done (step 6) |
| M | TT interrupts in event-driven mode | `mttcan_hw_init()` enables the TT interrupts (TTIE = 0x50C03) also without `tt-param` | enable TT interrupts only in TT mode | done (step 6) |
| N | log messages | "TT CAN feature is not supported" (only means: no `tt-param`), "ctrlmode %x" and "Bitrate set" on every configuration | adjust or use debug level | done (step 6) |

### Port to mainline 7.4 and ARM32 (build fixes)

Found with a test build for ARM32 (`multi_v7_defconfig` + DK1 config,
GCC 13.3):

| Problem | Fix | Status |
| ------- | --- | ------ |
| `nvidia/conftest.h`, `linux/nvpps.h`, `linux/platform/tegra/ptp-notifier.h`, `tegra-us-timer.h`, `tegra_prod.h` do not exist in mainline | removed; `nvpps_get_ptp_ts()` replaced by the kernel monotonic clock (the existing fallback of the driver); Tegra prod settings removed | done |
| `struct cyclecounter`/`timecounter` incomplete | include `<linux/timecounter.h>` | done |
| `NV_*` conftest switches unset: old API paths for `can_priv.data_bittiming(_const)`, `netif_napi_add()`, `del_timer_sync()`, `platform_driver.remove` | resolved to the current kernel API (`can.fd.*`, `netif_napi_add_weight()`, `timer_delete_sync()`, `void` remove) | done |
| `spec_bar()` (arm64 only) | `array_index_nospec()` | done |
| TSC timestamps read the arm64 counter with `mrs cntvct_el0` | `arch_timer_read_counter()` | done |
| `%lx` with `size_t` | `%zx` | done |
| 64 bit division in `mttcan_init_cyclecounter()` (link error `__aeabi_uldivmod` on ARM32) | `div_u64()` | done |
| probe error handling: most error paths return 0 after freeing the CAN device, `devm_ioremap_resource()` checked for NULL instead of `IS_ERR()`, clocks not disabled when `mttcan_hw_init()` fails, IRQ error code (e.g. `-EPROBE_DEFER`) replaced | error codes set, `IS_ERR()`, missing exit label, IRQ error code returned | done |
| bus-off restart: the echo skbs of the frames discarded by the restart (CCCR.CCE resets TXBRP/TXFQS) are not freed: `can_put_echo_skb: BUG! echo_skb 1 is occupied!` (found in the bus-off test) | free the echo skbs before the restart; superseded in step 6 by the restart of the CAN core (`can_restart()` frees the echo skbs) | done, to be re-tested |

Result: the driver builds without warnings (`W=1`) for ARM32 and links
to `mttcan.ko`.

## Removal of the sysfs interface

The NVIDIA sysfs interface has been **removed** instead of fixed. Its
functions are replaced by the debugfs interface described in
[API.md](API.md). The problems #1 to #11 above have not been fixed
individually, they disappeared together with the interface.

### Further problems found before the removal

| # | Attribute / area | Problem |
| - | ---------------- | ------- |
| 12 | `tdc_offset` | the offset is stored in the driver but **never written to TDCR.TDCO**. A value != 0 only sets DBTP.TDC, so the transmitter delay compensation runs with offset 0 |
| 13 | `trigger_mem` (resume) | `ttcan_prog_trigger_mem()` restores the trigger memory from the shadow buffer with the byte offset `idx` instead of `idx * 8` and writes the same word into both words of the element: after a resume the trigger memory is corrupted |
| 14 | all attributes | the attribute group is created with `sysfs_create_group()` **after** `register_candev()`: udev sees the device before the attributes exist (the attributes belong into `dev->sysfs_groups` before the registration) |
| 15 | "down only" attributes | the check `ndev->flags & IFF_UP` is done without `rtnl_lock()`: a concurrent `ip link set up` can start the controller while the configuration is written |
| 16 | `std_filter`, `xtd_filter`, `trigger_mem` | elements can only be appended or overwritten. There is no way to delete elements or to reset the element counters (`std_fltr_size`, `xtd_fltr_size`, `tt_mem_elements`) other than unloading the driver |
| 17 | all attributes | errors in the input are reported with `pr_err()` usage texts in the kernel log instead of only returning an error code |

### Why removing instead of fixing

* **Security:** the interface contains a stack buffer overflow (#1) and
  an out-of-bounds write with a user supplied index (#7). Both can be
  fixed, but they show that every string parser in the driver is a risk.
* **Incomplete:** half of the TT registers are missing (D), the
  frame → Tx buffer mapping does not exist (A), TURCF is fixed (C) and
  the TT status is only visible in the kernel log. Fixing the existing
  attributes would not make the TT functions usable.
* **Not upstreamable:** sysfs attributes are a stable ABI with "one value
  per attribute" (Documentation/filesystems/sysfs.rst). Attributes with
  `key=value` lists, element lists and commands in the network device
  directory would never be accepted in mainline. For an experimental
  interface that will change while we learn how the hardware behaves,
  debugfs (explicitly no ABI) is the right place.
* **Duplicate work:** a fixed sysfs interface and a new debugfs interface
  would access the same registers. Two interfaces mean two parsers, two
  sets of range checks and two documentations.

Everything the sysfs interface could do is available in debugfs, including
the filter configuration (`std_filter`, `xtd_filter`, `gfc_filter`,
`xidam`), which is needed for `Rx_Trigger` elements (the MNR of an
`Rx_Trigger` is a filter element index). `tdc_offset` is not taken over:
the transmitter delay compensation belongs to the netlink bittiming
configuration (`tdco`, `tdcv`, `tdcf` in `ip link`), as in the mainline
M_CAN driver (not implemented in the mttcan driver yet).

## Runtime configuration instead of device tree properties

The NVIDIA driver reads the operating mode and the message RAM layout from
the device tree (`tt-param`, `tx-config`, `rx-config`, `mram-params`).
This project moves away from that concept: the device tree only contains
the hardware description (compatible, registers, message RAM region,
clocks, interrupts, reset), the driver defines the message RAM layout, and
the operating mode is selected at runtime via debugfs while the interface
is down.

### Reasons

* **The device tree describes hardware, not configuration.** Whether a
  node runs event-driven or as TTCAN time master, and how many Rx FIFO
  elements are used, is a decision of the user, not a property of the
  board. Properties like these (without vendor prefix, as raw number
  arrays) would never pass a device tree binding review.
* **Changing the mode needs a new DTB and a reboot.** The experiments
  switch between event-driven mode, Level 1 master, Level 0/2 and back
  many times. With the DT concept each switch means editing the DTS,
  rebuilding and rebooting.
* **The layout depends on the mode, not on the hardware.** In event-driven
  mode a Tx FIFO is used (dedicated buffers and FIFO together are not
  allowed because of errata 21), in TT mode there is no Tx FIFO but up to
  32 dedicated Tx buffers and the trigger memory are needed
  ([TTCAN.md](TTCAN.md), section 8). With the DT concept the layout must
  be kept consistent with `tt-param` by hand: the NVIDIA reference
  configuration `tx-config = <0 16 0 64>` together with `tt-param = <1 0>`
  allows no TT transmission besides the reference message.
* **No consistency checks.** The element offsets are always calculated
  with 72 byte elements, independent of the data sizes in `rx-config` /
  `tx-config`. An invalid data size (e.g. 40) silently becomes 8 bytes
  (`get_dfs()` returns 0), and `tttmc` (sysfs) can set more trigger
  elements than are allocated in the message RAM (#6).
* **The configuration was split anyway.** The mode and the layout came
  from the device tree, the TT parameters (TTRMC, TTOCF, TTMLM, trigger
  memory) from sysfs at runtime. A TT setup always needed both. Now
  everything is configured at runtime in one place.
* **`tt_stop` is a debug feature**, not a hardware property.

### What replaces it

* The message RAM region of FDCAN1 (0x0000 - 0x13ff of the shared message
  RAM) comes from the `message_ram` resource of the M_CAN binding.
* The driver uses a fixed layout per mode with 64 byte data fields in all
  Rx/Tx elements (CAN FD capable):

  | Section | event-driven | time-triggered |
  | ------- | ------------ | -------------- |
  | 11 bit filters | 16 | 16 |
  | 29 bit filters | 16 | 16 |
  | Rx FIFO 0 | 32 | 24 |
  | Tx event FIFO | 16 | 32 |
  | Tx buffers | 16 element Tx FIFO | 32 dedicated Tx buffers |
  | trigger memory | - | 64 elements |
  | total | 3776 bytes | 4992 bytes (of 5120) |

* The mode (`event`, `level0`, `level1`, `level2`), the TT configuration
  registers, filters, trigger memory and the Tx buffer contents are set
  via debugfs and written to the controller at `ip link set canX up`.
  The TT operation starts directly with the interface (no separate start
  command as with `cccr_init_txbar`).
* `tt_stop` is available as debugfs file.

See [API.md](API.md) for the details.

---

*Documented by Claude Opus 5.5*
