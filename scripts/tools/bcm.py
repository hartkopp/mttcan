#!/usr/bin/env python3
"""Cyclic transmission of CAN frames with CAN_BCM (TX_SETUP).

usage: bcm.py [-d] <interface> [<interval in ms> <frame> [<frame> ...]]

The cyclic transmission uses TX_TIMER_FORWARD (phase stable timer, patch
"can: bcm: add TX_TIMER_FORWARD ..."; ignored by kernels without it).
-d: default BCM timer (next expiry = current time + interval).

Frames in cansend notation, classic CAN: 100#00, 100#80.01.00.00.
With more than one frame, CAN_BCM sends the next frame of the sequence
at each interval (e.g. a cycle count in the reference message).

Further commands are read line by line from stdin:
  <interval in ms> <frame> [<frame> ...]   set up / update (the first
                                           frame is sent immediately)
  stop                                     delete the BCM operation
At the end of stdin the last setting stays active until SIGTERM/SIGINT;
closing the socket deletes the BCM operation.
"""

import signal
import socket
import struct
import sys

TX_SETUP = 1
TX_DELETE = 2
SETTIMER = 0x0001
STARTTIMER = 0x0002
TX_ANNOUNCE = 0x0008
TX_TIMER_FORWARD = 0x1000
CAN_EFF_FLAG = 0x80000000


def parse(frame):
    cid, _, data = frame.partition('#')
    if not cid or len(cid) > 8:
        raise ValueError(frame)
    can_id = int(cid, 16)
    if len(cid) > 3:
        can_id |= CAN_EFF_FLAG
    data = bytes.fromhex(data.replace('.', ''))
    if len(data) > 8:
        raise ValueError(frame)
    # struct can_frame: can_id, len, pad, res, len8_dlc, data[8]
    return can_id, struct.pack('=IB3x8s', can_id, len(data), data)


def head(opcode, flags, usec, can_id, nframes):
    # struct bcm_msg_head: opcode, flags, count, ival1, ival2 (struct
    # bcm_timeval with native long), can_id, nframes; the frames follow
    # 8 byte aligned
    h = struct.pack('@IIIllllII', opcode, flags, 0, 0, 0,
                    usec // 1000000, usec % 1000000, can_id, nframes)
    return h + bytes(-len(h) % 8)


class Bcm:
    def __init__(self, ifname, flags):
        self.s = socket.socket(socket.AF_CAN, socket.SOCK_DGRAM,
                               socket.CAN_BCM)
        self.s.connect((ifname,))
        self.can_id = None
        self.flags = flags

    def stop(self):
        if self.can_id is not None:
            self.s.send(head(TX_DELETE, 0, 0, self.can_id, 0))
            self.can_id = None

    def setup(self, ival, frames):
        frames = [parse(f) for f in frames]
        if self.can_id is not None and self.can_id != frames[0][0]:
            self.stop()
        usec = int(round(float(ival) * 1000))
        self.s.send(head(TX_SETUP, SETTIMER | STARTTIMER | TX_ANNOUNCE |
                         self.flags, usec, frames[0][0], len(frames)) +
                    b''.join(f[1] for f in frames))
        self.can_id = frames[0][0]


def main():
    args = sys.argv[1:]
    flags = TX_TIMER_FORWARD
    if args and args[0] == '-d':
        flags = 0
        args = args[1:]
    if not args or len(args) == 2:
        sys.exit(__doc__)
    signal.signal(signal.SIGTERM, lambda *a: sys.exit(0))
    bcm = Bcm(args[0], flags)
    try:
        if len(args) > 2:
            bcm.setup(args[1], args[2:])
        for line in sys.stdin:
            args = line.split()
            if not args:
                continue
            if args[0] == 'stop':
                bcm.stop()
            else:
                bcm.setup(args[0], args[1:])
        signal.pause()
    except KeyboardInterrupt:
        pass


if __name__ == '__main__':
    main()
