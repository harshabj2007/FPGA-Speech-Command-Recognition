"""TRC1 loss-detecting PCM24 and aligned inference telemetry decoder."""
import struct
import zlib
from read_diagnostic import CLASSES

MAGIC = b"TRC1"
SIZE = 860


class Decoder:
    def __init__(self):
        self.buf = bytearray()
        self.invalid = self.discarded = self.gaps = self.dropped = 0
        self.packets = 0
        self.first_index = self.next_index = self.next_seq = None

    def packets_from(self, chunk):
        self.buf.extend(chunk)
        while True:
            start = self.buf.find(MAGIC)
            if start < 0:
                n = max(0, len(self.buf)-3)
                self.discarded += n
                del self.buf[:n]
                return
            self.discarded += start
            del self.buf[:start]
            if len(self.buf) < SIZE:
                return
            packet = bytes(self.buf[:SIZE])
            seq, first, dropped, gap = struct.unpack_from("<IQIB", packet, 4)
            kind, reason, winner, flags, sid, reserved, begin, end, result_at, *rest = struct.unpack_from("<BBBBHHIIQ8iIHH", packet, 24)
            scores, crc, count, reserved2 = rest[:8], rest[8], rest[9], rest[10]
            if (zlib.crc32(packet[:-4]) != int.from_bytes(packet[-4:], "little")
                or gap not in (0,1) or kind not in (0,1,2,3) or reserved or reserved2
                or flags not in (0,1) or any(packet[21:24])
                or (kind==0 and any(packet[24:88]))
                or (kind==1 and (winner>=12 or reason!=0))
                or (kind in (2,3) and (winner!=255 or any(scores)))):
                self.invalid += 1
                self.discarded += 1
                del self.buf[0]
                continue
            del self.buf[:SIZE]
            discontinuity = bool(gap or (self.next_index is not None and
                                  (self.next_index!=first or self.next_seq!=seq)))
            self.gaps += int(discontinuity)
            self.dropped = max(self.dropped,dropped)
            if self.first_index is None:
                self.first_index=first
            self.next_index=first+256
            self.next_seq=(seq+1)&0xffffffff
            self.packets += 1
            event=None
            if kind:
                event={"type":("DONE","REJECT","FAULT")[kind-1], "reason":reason,
                       "winner":winner if kind==1 else None,"command":CLASSES[winner] if kind==1 else None,
                       "segment_id":sid,"begin":begin,"end":end,"result_sample_index":result_at,
                       "action_logits":scores[:2],"device_scores":scores[2:],
                       "feature_crc32":crc,"feature_count":count,"feature_index_error":bool(flags),
                       "actuation_authorized":False}
            yield first,packet[88:856],event,discontinuity

    def feed(self, chunk):
        for _,_,event,_ in self.packets_from(chunk):
            if event is not None:
                yield event
