"""Serial link to the DUCO-S1 FPGA core (protocol: rtl/duco_top.v)."""
import struct
import time

import serial

from sha1_ref import digest, target_a76

# Bitstreams from before the 10-digit core ack with the lane count only and
# report 4-byte nonces; newer ones put their digit limit in the top nibble.


class BoardError(Exception):
    pass


class OverLimit(Exception):
    pass


class Board:
    def __init__(self, port, baud=115200):
        self.port = port
        self.ser = serial.Serial(port, baud, timeout=0.5, write_timeout=2)
        self.lanes = None
        self.false_hits = 0
        self.digits = 9
        self.nbytes = 4
        self.resync()
        self.probe()

    def probe(self):
        """Start a dummy job to learn the board's limits, then abort it."""
        self.ser.write(b"J" + b"0" * 40 + bytes(4))
        if self.ser.read(1) != b"A":
            raise BoardError("no answer from the board (bitstream loaded?)")
        self._ack()
        self.resync()

    def _ack(self):
        v = self._read(1)[0]
        self.lanes = v & 15
        self.digits = v >> 4 or 9
        self.nbytes = 5 if v >> 4 else 4

    def abort(self):
        self.ser.write(b"X")

    def resync(self):
        """Abort whatever runs; enough X to fill a half-received job frame."""
        self.ser.write(b"X" * 64)
        self.ser.flush()
        time.sleep(0.05)
        self.ser.reset_input_buffer()

    def _read(self, n):
        d = self.ser.read(n)
        if len(d) != n:
            raise BoardError("board stopped answering mid-message")
        return d

    def solve(self, last_hash, expected, diff=None, timeout=None):
        """Return (nonce, seconds); nonce None if the board tried everything."""
        if len(last_hash) != 40 or len(expected) != 40:
            raise ValueError("DUCO-S1 hashes must be 40 hex characters")
        if diff is not None and 100 * diff >= 10 ** self.digits:
            raise OverLimit(f"difficulty {diff} needs nonces up to {100 * diff}, but this "
                            f"bitstream stops at {self.digits} digits")
        if timeout is None:                     # whole range at >= 40 MH/s
            timeout = 30 + 10 ** self.digits / 40e6
        t0 = time.monotonic()
        self.ser.write(b"J" + last_hash.encode("ascii") +
                       struct.pack(">I", target_a76(expected)))
        acked = False
        while time.monotonic() - t0 < timeout:
            b = self.ser.read(1)
            if not b:
                if not acked:
                    self.resync()
                    raise BoardError("no job ack")
            elif b == b"A":
                self._ack()
                acked = True
            elif b == b"N":
                d = self._read(self.nbytes + 1)
                base, mask = int.from_bytes(d[:-1], "big"), d[-1]
                if not acked:
                    continue                    # left over from the last job
                for i in range(8):
                    if mask >> i & 1:
                        if digest(last_hash, base + i) == expected.lower():
                            dt = time.monotonic() - t0
                            self.ser.write(b"X")
                            return base + i, dt
                        self.false_hits += 1    # 32-bit match only
            elif b == b"D":
                if acked:
                    return None, time.monotonic() - t0
            elif acked:
                raise BoardError("unexpected byte %r from board" % b)
        self.resync()
        raise BoardError("job timed out")

    def close(self):
        self.ser.close()
