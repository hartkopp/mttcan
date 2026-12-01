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
reference message. TT hardware could then be an optional backend for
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
| 4 | STM32MP15 integration: compatible `st,stm32mp15-mttcan`, resources by name, clocks `hclk`/`cclk`, shared `FDCAN_R` reset, optional Tegra glue registers, shared message RAM, DT for FDCAN1 on the DK1 | open |
| 5 | Event-driven (non-TT) test: `mttcan` on FDCAN1 against mainline `m_can` on FDCAN2 | open |
| 6 | Fix the NVIDIA sysfs interface (see [API_NV.md](API_NV.md)) | open |
| 7 | New debugfs interface for diagnosis and full TT control (see [API.md](API.md)) | open |
| 8 | Test scripts/programs for the TT features | open |
| 9 | Try out the TTCAN features: Level 1, Level 0/2 (global time), gaps, clock synchronisation | open |

### Test setup

* 2x STM32MP157A-DK1, each with two CAN FD transceivers on the CN2
  connector (see
  [M_CAN-on-STM32MP157A-DK1](https://github.com/hartkopp/M_CAN-on-STM32MP157A-DK1)).
* All four controllers on one CAN bus:
  * FDCAN1 of both boards with `mttcan`: two real TTCAN nodes (time master,
    time slave, potential masters, Level 2 clock synchronisation between
    two independent oscillators).
  * FDCAN2 of both boards with mainline `m_can`: observers or
    event-driven traffic generators/disturbers.
* Optional: a USB CAN adapter with hardware timestamps (e.g. PEAK or
  gs_usb/candleLight) as neutral observer. Mainline `m_can` provides no
  hardware timestamps.
* Debian trixie with a mainline kernel as described in
  [DebianTrixie2026.md](https://github.com/hartkopp/M_CAN-on-STM32MP157A-DK1/blob/master/DebianTrixie2026.md).

### Planned test scenarios

1. Level 1 time master with the reference message only (no Tx buffer
   needed): period and jitter of the reference message.
2. Exclusive time windows (`Tx_Trigger_Single`, `Tx_Trigger_Continuous`)
   including payload updates according to the manual (chapter 4.7.3).
3. Arbitrating and merged arbitrating windows with event-driven traffic
   from FDCAN2.
4. `Rx_Trigger` and the message status count (MSC).
5. Time master / time slave between the two boards, master failover with
   potential time masters.
6. Level 2: global time, clock calibration (TUR), external clock
   synchronisation.
7. Error handling: configuration errors, watch triggers, missing reference
   messages, bus-off in TT mode.
8. For comparison: a time master emulated in software (e.g. `CAN_BCM`)
   with the M_TTCAN as time slave.

## Repository content

| Path | Content |
| ---- | ------- |
| `nvidia-oot/` | Original NVIDIA sources from Jetson Linux r39.2 (`public_sources.tbz2`): driver and Tegra264 DT binding |
| `doc/mttcan_users_manual_v330-2.pdf` | Bosch M_TTCAN user's manual, revision 3.3.0 |
| `patches/` | The patch series for the Linux kernel (driver patches only) |
| [API.md](API.md) | The new debugfs/sysfs interface of this project |
| [API_NV.md](API_NV.md) | The NVIDIA sysfs interface and the fixes |

## Kernel base and patches

* Base: Linux **7.4-rc5** (commit `19cc08c1a`).
* Development branch: `dk1-mttcan` in
  [hartkopp/linux](https://github.com/hartkopp/linux/tree/dk1-mttcan).
  It sits on top of `dk1-can`, which holds the two STM32MP157A-DK1 device
  tree patches.
* `patches/` contains the mttcan series only. The driver patches can be
  applied with `git am` to a plain 7.4-rc5 tree. Device tree patches for
  the DK1 (planned in step 4) will need the DK1 device tree patches from
  the M_CAN-on-STM32MP157A-DK1 repository first.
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

**Note:** in the current state (steps 1 to 3) the driver builds for ARM32
without warnings, but it has no STM32MP15 support yet (step 4). Enabling
`CONFIG_CAN_MTTCAN` is possible, but the driver does not probe on the DK1.

## License

GPL-2.0 (see [LICENSE](LICENSE)). The NVIDIA sources are GPL-2.0-only.

---

*Documented by Claude Opus 5.5*
