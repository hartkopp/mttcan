# Test scripts

Scripts for the TTCAN experiments with the `mttcan` driver on the
STM32MP157A-DK1 (FDCAN1 = `mttcan`, FDCAN2 = `m_can`) and for the
evaluation with the PEAK PCAN-USB Pro FD on the PC. The configuration is
done via debugfs (see [../API.md](../API.md)), the results are collected
in [../README.md](../README.md).

## On the DK1

```
git clone -b dk1-mttcan https://github.com/hartkopp/mttcan.git
cd mttcan/scripts
./tt-01-ref.sh
```

Update: `git pull` in the clone. The scripts need root access (debugfs,
`ip link`) and find the interface names themselves (via the platform
devices `4400e000.can` and `4400f000.can`).

Each script takes the `mttcan` interface down, resets the complete
configuration to the driver defaults, writes the configuration of the
test, brings FDCAN2 and FDCAN1 up and shows the TT status.

| Script | Test |
| ------ | ---- |
| `event.sh` | back to event-driven operation with the default configuration |
| `tt-01-ref.sh` | Level 1 time master, reference message `100` every 1000 NTU |
| `tt-02-tx-window.sh [single]` | additionally `200` from Tx buffer 1 at 200 (exclusive window, continuous or single) |
| `tt-03-two-tx.sh` | `200` at 200 and `201` at 400 (two consecutive exclusive windows) |
| `tt-04-arbitration.sh` | `200` in an arbitrating window at 200, event traffic from FDCAN2 with `cangen` |

Environment variables: `BITRATE` (default 500000), `FD=1` with
`DBITRATE` (default 2000000) for CAN FD. At 500 kbit/s 1 NTU = 1 bit
time = 2 us.

`common.sh` contains the helpers (`down`, `up`, `up_peer`,
`reset_config`, `trig`, `txbuf`, `show`, `show_triggers`). It can also
be used interactively: `. ./common.sh`, then e.g. `show`.

## On the PC (`pc/`)

| Script | Function |
| ------ | -------- |
| `period.sh <if> [ID] [count]` | histogram of the period of a CAN ID with the PEAK hardware timestamps, e.g. `pc/period.sh car11 100 5000` |
| `offsets.sh <log> [if] [ref ID]` | offsets of all frames relative to the preceding reference message and period histogram from a `candump -H -l` log file |

Log files for the evaluation: `candump -H -l any,0:0,#FFFFFFFF`
(log file with all frames and error frames). The PEAK hardware
timestamps are taken at the end of the frame.

---

*Documented by Claude Opus 5.5*
