# Test scripts

Scripts for the TTCAN experiments with the `mttcan` driver on the
STM32MP157A-DK1 (FDCAN1 = `mttcan`, FDCAN2 = `m_can`, PEAK PCAN-USB Pro
FD as observer with hardware timestamps). The configuration is
done via debugfs (see [../API.md](../API.md)), the results are collected
in [../README.md](../README.md).

## On the DK1

```
git clone -b dk1-mttcan https://github.com/hartkopp/mttcan.git
cd mttcan/scripts
./tt-01-ref.sh
```

Update: `git pull` in the clone. The scripts need root access (debugfs,
`ip link`), a current can-utils (`candump -H -T -f`) and `python3` for
the CAN_BCM time master (`apt install --no-install-recommends python3`).
With a serial console set a low console log level first (`dmesg -n 1`):
kernel messages on the console delay the timers by milliseconds. They find the
interface names themselves (platform devices `4400e000.can` and
`4400f000.can`, driver `peak_usb`).

Each script takes the `mttcan` interface down, resets the complete
configuration to the driver defaults, writes the configuration of the
test, brings FDCAN2, the PEAK channels and FDCAN1 up, shows the TT status
and records the bus traffic (see below).

| Script | Test |
| ------ | ---- |
| `event.sh` | back to event-driven operation with the default configuration (no recording) |
| `tt-01-ref.sh` | Level 1 time master, reference message `100` every 1000 NTU |
| `tt-02-tx-window.sh [single]` | additionally `200` from Tx buffer 1 at 200 (exclusive window, continuous or single) |
| `tt-03-two-tx.sh` | `200` at 200 and `201` at 400 (two consecutive exclusive windows) |
| `tt-04-arbitration.sh` | `200` in an arbitrating window at 200, add request every `ADDGAP` s (default 0.01), optional event traffic from FDCAN2 during the recording: `CANGEN="-g 5 -I 150 -L 8 -D i" ./tt-04-arbitration.sh` |
| `tt-05-rx-trigger.sh` | Rx_Trigger at 950 for filter element 0 (ID 0x300), FDCAN2 sends 0x300 every 1.5 ms for `SENDFRAMES` frames (default 1000) and stops: MSC from the message RAM logged every 0.2 s (`msc.log`), expected: MSC 0 while 0x300 is received, then rising to 7 (Scheduling_Error_1, S1); `SENDFRAMES=0`: no 0x300, S1 from the start |
| `tt-06-long-cycle.sh [tm ...]` | reference message only with Tx_Ref_Trigger at `tm` (default: one run each for 999, 9999 and 49999, i.e. 2 ms, 20 ms, 100 ms at 500 kbit/s), `FRAMES` for ~`DURATION` s per run (default 60): is the deviation of the period constant or proportional to the cycle length? |
| `tt-07-phase.sh` | reference message only (as `tt-01-ref.sh`), FDCAN2 sends `SINGLES` (default 20) single frames 0x300 with a random pause of 0.5-1.5 s: period of the reference message per segment between these frames (`segments.txt`): does a foreign frame switch between the states 2000.12 us and 2001.12 us? |
| `tt-10-slave.sh` | **Level 1 time slave**: CAN_BCM on `MASTER` sends the reference message `100#00` every 2 ms, the M_TTCAN sends `200` at 200 in every basic cycle; after `RUN` s (default 5) the BCM stops (missing reference message, S3) |
| `tt-11-matrix.sh` | **matrix cycle** of 4 basic cycles: CAN_BCM sends the sequence `100#00` .. `100#03` (Cycle_Count), the slave sends `200` every cycle, `201` in cycle 0, `202` in cycle 2, `203` in cycles 1 and 3 (cycle codes) |
| `tt-12-gap.sh` | **Level 2 time slave with gaps** (TTOCF.GEN = 1, LDSDL = 7): CAN_BCM sends 16 reference messages with consistent Master_Ref_Mark every 8.192 ms, `GAP=1` (default) with Next_is_Gap: one basic cycle per reference message, then a gap; `GAP=0` control run without Next_is_Gap (Watch_Trigger, S3) |
| `tt-13-failover.sh` | **potential time master**: CAN_BCM as time master with priority 0 (`100`), the M_TTCAN as backup master with priority 1 (`101`): takes over when the BCM stops and returns to backup master when it runs again |
| `tt-14-level2.sh` | **Level 2 time slave** (diagnosis for `tt-12`): `REF=mrm` (default) Disc_Bit 0 and consistent Master_Ref_Mark (CAN_BCM sequence of 64 frames every 2.048 ms), `REF=disc` Disc_Bit 1 and Master_Ref_Mark 0 every 2 ms; `GEN=1` event-synchronized operation |

Environment variables:

| Variable | Default | Meaning |
| -------- | ------- | ------- |
| `BITRATE` | 500000 | nominal bitrate (at 500 kbit/s 1 NTU = 1 bit time = 2 us) |
| `FD`, `DBITRATE` | 0, 2000000 | `FD=1`: CAN FD with data bitrate `DBITRATE` |
| `FRAMES` | 5000 | number of frames recorded with the PEAK adapter |
| `RESULTS` | `../results` | directory for the results |
| `EXTRA` | - | additional files copied into the result directory |
| `MASTER` | FDCAN2 (`m_can`) | interface of the time master emulated with CAN_BCM (`tools/bcm.py`, needs `python3`), e.g. `MASTER=can2` for the first PEAK channel |
| `BCMTIMER` | - | `default`: CAN_BCM without `TX_TIMER_FORWARD` (period drift, for comparison) |

`common.sh` contains the helpers (`down`, `up`, `up_peer`, `up_peak`,
`reset_config`, `trig`, `txbuf`, `show`, `show_triggers`,
`dump_config`, `record`). It can also be used interactively in the
`scripts` directory: `. ./common.sh`, then e.g. `show`.

## Recording with the PEAK adapter

A PEAK PCAN-USB (Pro FD) with two channels connected to the DK1 is found
via its driver (`peak_usb`). Both channels are brought up with the same
bitrate (they acknowledge the frames), the second channel records with
hardware timestamps:

```
candump -H -T 2000 -n $FRAMES -f candump.log <peak2>,0:0,#FFFFFFFF
```

(all frames and error frames, end after `FRAMES` frames or 2 s without
traffic). The PEAK hardware timestamps are taken at the end of the frame
with 1 us resolution.

Each run creates `results/<test>-<date>-<time>/` and the archive
`results/<test>-<date>-<time>.tar.gz` with:

| File | Content |
| ---- | ------- |
| `config.txt` | test, date, kernel, interfaces, mode, `cfg/`, trigger list, Tx buffers, filters |
| `candump.log` | recorded frames (`candump -l` format, hardware timestamps) |
| `summary.txt` | offsets of all frames to the preceding reference message, period histogram and mean of the reference message (`tools/offsets.sh`) |
| `status.txt`, `status-full.txt` | TT status and TT interrupt counters after the recording |
| `regs.txt`, `txbuf.txt` | registers, Tx buffers (content, state, Tx event counter) |
| `links.txt` | `ip -s -d link` of all CAN interfaces |
| `dmesg.txt` | last kernel messages |
| `snap.log` | TT status at the phases of the test (`tt-10` .. `tt-13`, `snap` in `common.sh`) |
| `pattern.txt`, `idcount.txt`, `segments.txt` | additional evaluations of some tests |

The `.tar.gz` can be uploaded for the evaluation. `results/` is not part
of the git repository.

## Evaluation tools (`tools/`)

They work on the DK1 and on the PC.

| Script | Function |
| ------ | -------- |
| `period.sh <if> [ID] [count]` | histogram of the period of a CAN ID with the PEAK hardware timestamps, e.g. `tools/period.sh can3 100 5000` |
| `segments.sh <log> [if] [ref ID]` | period of the reference message (count, mean, histogram) per segment between other frames |
| `bcm.py [-d] <if> [<ms> <frame> ...]` | cyclic transmission with CAN_BCM (frame sequences, e.g. a cycle count), further settings and `stop` line by line from stdin (used via `bcm_start`/`bcm_stop` in `common.sh`); uses `TX_TIMER_FORWARD` (patch 0025), `-d` the default timer |
| `pattern.sh <log> [if] [ref IDs]` | frames per basic cycle: first data byte of the reference message and the IDs up to the next reference message, counted |
| `idcount.sh <log> [if] [slot]` | number of frames per ID in time slots (default 0.5 s) |
| `offsets.sh <log> [if] [ref ID]` | offsets of all frames relative to the preceding reference message, period histogram and mean from a `candump -H -l` log file |

---

*Documented by Claude Opus 5.5*
