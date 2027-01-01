#!/usr/bin/env python3
"""Decode personalized diagnostic-only board records. No actuator output."""
import argparse
import binascii
import json
import struct

MAGIC = b"PCN2"
SIZE = 44
CLASSES = ("LIGHT1_ON", "LIGHT1_OFF", "LIGHT2_ON", "LIGHT2_OFF",
           "LIGHT3_ON", "LIGHT3_OFF", "FAN1_ON", "FAN1_OFF",
           "FAN2_ON", "FAN2_OFF", "TV_ON", "TV_OFF")


class Decoder:
    def __init__(self):
        self.buf = bytearray()
        self.discarded = 0
        self.invalid = 0

    def feed(self, chunk):
        self.buf.extend(chunk)
        while True:
            start = self.buf.find(MAGIC)
            if start < 0:
                n = max(0, len(self.buf) - 3)
                self.discarded += n
                del self.buf[:n]
                return
            self.discarded += start
            del self.buf[:start]
            if len(self.buf) < SIZE:
                return
            packet = bytes(self.buf[:SIZE])
            kind, reason, winner, reserved, sid, *scores = struct.unpack_from("<BBBBH8i", packet, 4)
            if (binascii.crc_hqx(packet[:-2], 0xFFFF) != int.from_bytes(packet[-2:], "little")
                    or kind not in (1, 2, 3) or reserved != 0
                    or (kind == 1 and (winner >= 12 or reason != 0))
                    or (kind != 1 and (winner != 255 or any(scores)))
                    or (kind == 3 and sid != 65535)):
                self.invalid += 1
                self.discarded += 1
                del self.buf[0]
                continue
            del self.buf[:SIZE]
            yield {"type": ("DONE", "REJECT", "FAULT")[kind-1], "reason": reason,
                   "segment_id": sid, "winner": winner if kind == 1 else None,
                   "command": CLASSES[winner] if kind == 1 else None,
                   "action_logits": scores[:2], "device_scores": scores[2:],
                   "actuation_authorized": False}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--port", default="/dev/ttyUSB1")
    p.add_argument("--file", help="Decode binary capture instead of opening serial")
    a = p.parse_args()
    if a.file:
        stream = open(a.file, "rb")
    else:
        import serial
        stream = serial.Serial(a.port, 115200, timeout=0.2, xonxoff=False, rtscts=False, dsrdtr=False)
    d = Decoder()
    try:
        with stream:
            while True:
                b = stream.read(256)
                if not b and a.file:
                    break
                for record in d.feed(b):
                    print(json.dumps(record), flush=True)
    except KeyboardInterrupt:
        pass
    finally:
        print(f"CRC/format failures={d.invalid}; discarded bytes={d.discarded}")


if __name__ == "__main__":
    main()
