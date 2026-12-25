import os
import signal
import socket
import sys

signal.signal(signal.SIGPIPE, signal.SIG_DFL)

VIDEO_STREAM_TYPES = {0x01, 0x02, 0x10, 0x1B, 0x24}
MAX_DROPPED_BYTES = 2 * 1024 * 1024


def write_all(data):
    view = memoryview(data)
    while view:
        written = os.write(1, view)
        view = view[written:]


def ts_payload(pkt):
    afc = (pkt[3] >> 4) & 0x03
    if afc == 1:
        return pkt[4:]
    if afc == 3:
        return pkt[5 + pkt[4] :]
    return b""


def parse_pat(pkt):
    payload = ts_payload(pkt)
    if not payload or not (pkt[1] & 0x40):
        return None
    sec = payload[1 + payload[0] :]
    if len(sec) < 12 or sec[0] != 0x00:
        return None
    sec_len = ((sec[1] & 0x0F) << 8) | sec[2]
    end = min(len(sec), 3 + sec_len - 4)
    for pos in range(8, end - 3, 4):
        prog = (sec[pos] << 8) | sec[pos + 1]
        if prog != 0:
            return ((sec[pos + 2] & 0x1F) << 8) | sec[pos + 3]
    return None


def parse_pmt(pkt):
    payload = ts_payload(pkt)
    if not payload or not (pkt[1] & 0x40):
        return None
    sec = payload[1 + payload[0] :]
    if len(sec) < 16 or sec[0] != 0x02:
        return None
    sec_len = ((sec[1] & 0x0F) << 8) | sec[2]
    prog_info_len = ((sec[10] & 0x0F) << 8) | sec[11]
    pos = 12 + prog_info_len
    end = min(len(sec), 3 + sec_len - 4)
    video_pids = set()
    while pos + 5 <= end:
        stype = sec[pos]
        es_pid = ((sec[pos + 1] & 0x1F) << 8) | sec[pos + 2]
        es_info_len = ((sec[pos + 3] & 0x0F) << 8) | sec[pos + 4]
        if stype in VIDEO_STREAM_TYPES:
            video_pids.add(es_pid)
        pos += 5 + es_info_len
    return video_pids


def flush_gate(pat_pkt, pmt_pkt, pkt, pending):
    if pat_pkt:
        write_all(pat_pkt)
    if pmt_pkt:
        write_all(pmt_pkt)
    if pkt:
        write_all(pkt)
    if pending:
        write_all(pending)


def main():
    socket_path = sys.argv[1]
    streamlink_args = sys.argv[2:]

    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect(socket_path)
    sock.sendall(b"".join(arg.encode() + b"\0" for arg in streamlink_args))
    sock.shutdown(socket.SHUT_WR)

    # Drop leading audio-only TS packets until the first video packet arrives:
    # DASH streams can start audio >2s ahead of video, exhausting Jellyfin's
    # 2s -analyzeduration probe before video appears.
    pending = bytearray()
    pat_pkt = None
    pmt_pkt = None
    pmt_pid = None
    video_pids = None
    dropped = 0
    gated = True

    while gated:
        chunk = sock.recv(65536)
        if not chunk:
            flush_gate(pat_pkt, pmt_pkt, None, pending)
            return
        pending.extend(chunk)
        off = 0
        n = len(pending)
        with memoryview(pending) as mv:
            while n - off >= 188:
                if pending[off] != 0x47:
                    sync = pending.find(b"\x47", off)
                    if sync < 0:
                        dropped += n - off
                        off = n
                        break
                    dropped += sync - off
                    off = sync
                    if n - off < 188:
                        break
                pkt = mv[off : off + 188]
                off += 188
                pid = ((pkt[1] & 0x1F) << 8) | pkt[2]
                if pid == 0x0000:
                    pat_pkt = bytes(pkt)
                    parsed = parse_pat(pkt)
                    if parsed is not None:
                        pmt_pid = parsed
                elif pmt_pid is not None and pid == pmt_pid:
                    pmt_pkt = bytes(pkt)
                    parsed = parse_pmt(pkt)
                    if parsed is not None:
                        video_pids = parsed
                        if not video_pids:
                            flush_gate(pat_pkt, pmt_pkt, None, mv[off:])
                            gated = False
                            break
                elif video_pids and pid in video_pids and (pkt[1] & 0x40):
                    flush_gate(pat_pkt, pmt_pkt, pkt, mv[off:])
                    gated = False
                    break
                else:
                    dropped += 188
                    if dropped > MAX_DROPPED_BYTES:
                        flush_gate(pat_pkt, pmt_pkt, pkt, mv[off:])
                        gated = False
                        break
        if gated and off:
            del pending[:off]

    buf = memoryview(bytearray(65536))
    while n := sock.recv_into(buf):
        write_all(buf[:n])


if __name__ == "__main__":
    main()
