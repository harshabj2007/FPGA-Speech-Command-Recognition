#!/usr/bin/env python3
"""TRC1 FPGA diagnostic → encrypted command-only ntfy relay → virtual ESP32."""
import argparse
import binascii
import hmac
import json
import os
import queue
import re
import secrets
import struct
import sys
import threading
import urllib.request
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "fpga/personalized/python"))
from trace_protocol import Decoder
from read_diagnostic import CLASSES

CONFIG = Path.home() / ".config/fpga-cirkit"
KEY = CONFIG / "cnn-relay-key"
SESSION = Path(os.environ.get("FPGA_CIRKIT_SESSION_FILE") or CONFIG / "cnn-ntfy-session")
AAD = b"fpga-cmd-v2"
SIZE = 12


def command_record(winner, segment, source):
    # CMD1, version, class, u16 segment, source (0=live,1=synthetic), reserved, CRC16 LE
    if not (0 <= winner < 12 and 0 <= segment <= 65535 and source in (0, 1)):
        raise ValueError("Invalid command record")
    b = struct.pack("<4sBBHBB", b"CMD1", 1, winner, segment, source, 0)
    return b + struct.pack("<H", binascii.crc_hqx(b, 0xffff))


def decode_command(packet):
    if len(packet) != SIZE:
        raise ValueError("Wrong command size")
    magic, version, winner, segment, source, reserved, crc = struct.unpack("<4sBBHBBH", packet)
    if magic != b"CMD1" or version != 1 or winner >= 12 or source not in (0, 1) or reserved or crc != binascii.crc_hqx(packet[:-2], 0xffff):
        raise ValueError("Invalid command record")
    return winner, segment, source


class Gate:
    """Lock out on transport damage after initial synchronization, or FAULT."""
    def __init__(self):
        self.decoder = Decoder()
        self.baseline = None
        self.last_segment = None
        self.failed = False

    def feed(self, chunk):
        d = self.decoder
        result = []
        for _, _pcm, event, gap in d.packets_from(chunk):
            errors = (d.invalid, d.discarded)
            if self.baseline is None:
                self.baseline = errors  # Startup alignment is not a command.
            if gap or d.dropped or errors != self.baseline:
                self.failed = True
            if event and event["type"] == "FAULT":
                self.failed = True
            if self.failed or not event or event["type"] != "DONE":
                continue
            if event["reason"] or event["feature_index_error"] or event["feature_count"] != 768:
                self.failed = True
                continue
            if event["begin"] >= event["end"] or event["end"] > event["result_sample_index"]:
                self.failed = True
                continue
            seg = event["segment_id"]
            if self.last_segment is not None:
                delta = (seg - self.last_segment) & 0xffff
                if not 0 < delta < 0x8000:
                    continue
            self.last_segment = seg
            result.append(command_record(event["winner"], seg, 0))
        if self.baseline is not None and (d.invalid, d.discarded) != self.baseline:
            self.failed = True
        return [] if self.failed else result


def init_key():
    CONFIG.mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        with os.fdopen(os.open(KEY, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
            f.write(secrets.token_urlsafe(32) + "\n")
        print("Created dedicated CNN relay key outside repository.")
    except FileExistsError:
        print("CNN relay key already exists.")


def load_key():
    if KEY.stat().st_mode & 0o077:
        raise ValueError("Restrict key permissions to 600.")
    key = KEY.read_text().strip().encode("ascii")
    if not re.fullmatch(rb"[A-Za-z0-9_-]{43}", key):
        raise ValueError("Invalid key format")
    return key


def start_session():
    session = secrets.token_hex(16).upper()
    # Unique temporary file, mode 0600 from the first write.
    temp = SESSION.parent / ("session-" + secrets.token_hex(8))
    with os.fdopen(os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
        f.write(session + "\n")
    os.replace(temp, SESSION)
    return session


def derive(key, session):
    return hmac.digest(key, f"fpga-relay-v2/ntfy:{session}:".encode("ascii"), "sha256")


def seal(key, seq, packet):
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    if not 1 <= seq <= 0xffffffff:
        raise ValueError("Invalid relay sequence")
    decode_command(packet)
    encrypted = AESGCM(key).encrypt(seq.to_bytes(12, "big"), packet, AAD)
    return json.dumps({"event": "sealed", "seq": seq, "ct": encrypted[:SIZE].hex().upper(),
                       "tag": encrypted[SIZE:].hex().upper()}, separators=(",", ":"))


def open_packet(key, seq, message):
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    body = json.loads(message)
    if body.get("event") != "sealed" or body.get("seq") != seq:
        raise ValueError("Wrong sequence")
    packet = AESGCM(key).decrypt(seq.to_bytes(12, "big"), bytes.fromhex(body["ct"]+body["tag"]), AAD)
    decode_command(packet)
    return packet


def send(topic, key, seq, packet):
    request = urllib.request.Request("https://ntfy.sh/"+topic, data=seal(key, seq, packet).encode("ascii"),
        method="POST", headers={"Content-Type":"text/plain; charset=utf-8", "Cache":"no", "Firebase":"no"})
    with urllib.request.urlopen(request, timeout=8) as response:
        if not 200 <= response.status < 300:
            raise RuntimeError("Relay HTTP failure")
        return response.status


def selftest():
    from cryptography.exceptions import InvalidTag
    def frame(seq, seg=0, winner=0, kind=1, flags=0, count=768, gap=0, dropped=0):
        if kind != 1:
            winner = 255
        scores = [0]*8
        event = bytes(64) if kind == 0 else struct.pack("<BBBBHHIIQ8iIHH", kind, 0 if kind == 1 else 1,
            winner, flags, seg if kind != 3 else 65535, 0, 100, 300, 400, *scores, 123, count, 0)
        b = b"TRC1"+struct.pack("<IQIB3x",seq,seq*256,dropped,gap)+event+bytes(768)
        return b+struct.pack("<I",zlib.crc32(b))
    g=Gate()
    stream=b"startup"+frame(0,kind=0)+frame(1,0)+frame(2,0)+frame(3,1,kind=2)+frame(4,2,11)
    result=[]
    for i in range(0,len(stream),37):
        result.extend(g.feed(stream[i:i+37]))
    assert [decode_command(p) for p in result]==[(0,0,0),(11,2,0)] and not g.failed
    bad=bytearray(frame(5,3));bad[-1]^=1
    assert not g.feed(bytes(bad)+frame(6,4)) and g.failed
    for invalid in (frame(1,1,flags=1),frame(1,1,count=767),frame(1,1,gap=1),frame(1,1,dropped=1),frame(1,kind=3)):
        h=Gate();h.feed(frame(0,kind=0));assert h.feed(invalid)==[] and h.failed
    key=derive(b"K"*43,"A"*32)
    for winner in range(12):
        p=command_record(winner,winner,1)
        msg=seal(key,winner+1,p)
        assert open_packet(key,winner+1,msg)==p
    p=command_record(0,1,1);msg=seal(key,1,p)
    try:
        open_packet(key,2,msg)
    except ValueError: pass
    else: raise AssertionError("Sequence mismatch accepted")
    altered=json.loads(msg);altered["tag"]=("00" if altered["tag"][:2]!="00" else "11")+altered["tag"][2:]
    try:
        open_packet(key,1,json.dumps(altered))
    except InvalidTag: pass
    else: raise AssertionError("Tampered tag accepted")
    assert key!=derive(b"K"*43,"B"*32)
    print("PASS: 12 CMD1 classes, synthetic TRC1 fragmentation, duplicates, REJECT, CRC/gaps/fault lockout, AEAD tampering and sequence mismatch.")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    modes=p.add_mutually_exclusive_group(required=True)
    for mode in ("init-key","test","live","session-input","self-test"):
        modes.add_argument("--"+mode, action="store_true")
    p.add_argument("--port",default="/dev/ttyUSB1")
    p.add_argument("--command",choices=CLASSES,default=CLASSES[0],help="Synthetic --test command")
    a=p.parse_args()
    if a.init_key:
        init_key();return
    if a.self_test:
        selftest();return
    key=load_key()
    if a.session_input:
        session=SESSION.read_text().strip()
        if not re.fullmatch(r"[0-9A-F]{32}",session):
            raise ValueError("Invalid session")
        print(key.decode("ascii"),session);return
    session=start_session()
    topic="fpga-cnn-"+session.lower()
    session_key=derive(key,session)
    print("Fresh encrypted CNN ntfy session. Wait for Cirkit WebSocket connected, then press Enter.",flush=True)
    input()
    if a.test:
        packet=command_record(CLASSES.index(a.command),1,1)
        print(f"HTTP {send(topic,session_key,1,packet)}: synthetic {a.command}")
        return
    import serial
    pending=queue.Queue(maxsize=4)
    stop=threading.Event()
    failure=threading.Event()
    def worker():
        seq=0
        while not stop.is_set():
            try: packet=pending.get(timeout=.1)
            except queue.Empty: continue
            if stop.is_set(): break
            seq+=1
            try:
                status=send(topic,session_key,seq,packet)
                print(f"FORWARDED {CLASSES[decode_command(packet)[0]]} (HTTP {status})",flush=True)
            except Exception as exc:
                print(f"Relay stopped after delivery failure: {type(exc).__name__}",file=sys.stderr,flush=True)
                failure.set()
                stop.set()
    gate=Gate()
    with serial.Serial(a.port,2000000,timeout=.1,exclusive=True) as uart:
        uart.reset_input_buffer()
        t=threading.Thread(target=worker,daemon=True)
        t.start()
        print("TRC1 live listener; simulated actuators only. Ctrl-C to stop.")
        try:
            while not stop.is_set():
                results=gate.feed(uart.read(8192))
                if gate.failed:
                    print("Transport/FPGA fault: forwarding locked. Start a new session after debugging.",file=sys.stderr)
                    stop.set();break
                for packet in results:
                    try: pending.put_nowait(packet)
                    except queue.Full:
                        print("Relay queue full; stopped without retry.",file=sys.stderr)
                        failure.set()
                        stop.set();break
        except KeyboardInterrupt:
            print("Bridge stopped.")
        finally:
            stop.set()
            t.join(timeout=9)
    # A network request already in flight cannot be recalled.
    if gate.failed or failure.is_set(): raise SystemExit(1)


if __name__=="__main__":
    main()
