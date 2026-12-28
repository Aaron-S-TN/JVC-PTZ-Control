#!/usr/bin/env python3
"""Pretends to be an ATEM SDI Pro ISO, so the app can be tried without one.

It answers on UDP port 9910 and prints every change it's asked to make. Run it, then enter
127.0.0.1 as the ATEM switcher in Camera Setup:

    python3 fake_atem.py

It understands only the messages that the app uses, and rejects anything else.
"""
import argparse
import random
import socket
import struct
import threading
import time

ACK_ME, HELLO, AGAIN, SEND_AGAIN, ACK = 1, 2, 4, 8, 16

# Number, name, short name, kind (0 input, 1 black, 2 bars, 3 color, 4 media player, 5 its key, 128 output)
SOURCES = [
    (0, "Black", "BLK", 1), (1, "Camera 1", "CAM1", 0), (2, "Camera 2", "CAM2", 0), (3, "Camera 3", "CAM3", 0),
    (4, "Camera 4", "CAM4", 0), (1000, "Color Bars", "BARS", 2), (2001, "Color 1", "COL1", 3),
    (2002, "Color 2", "COL2", 3), (3010, "Media Player 1", "MP1", 4), (3011, "Media Player 1 Key", "MP1K", 5),
    (10010, "Program", "PGM", 128), (10011, "Preview", "PVW", 128),
]
STYLES = ["mix", "dip", "wipe", "DVE"]
FADE_FRAMES = 6


def message(name, body):
    body += bytes(-len(body) % 4)
    return struct.pack(">HH4s", len(body) + 8, 0, name.encode()) + body


class Switcher:
    """What the switcher is doing. `log` lists the changes it was asked to make."""

    def __init__(self, quiet=False):
        self.quiet = quiet
        self.log = []
        self.program, self.preview = 1, 2
        self.style, self.layers = 0, 1
        self.rates = [30, 25, 20, 15]
        self.key = self.downstream_key = self.black = False
        self.recording = self.streaming = None  # when it started
        self.frame = None  # how far a transition is, or None

    def note(self, text):
        self.log.append(text)
        if not self.quiet:
            print(text, flush=True)

    def everything(self):
        yield message("_ver", struct.pack(">HH", 2, 30))
        yield message("_pin", b"ATEM SDI Pro ISO".ljust(40, b"\0") + bytes([22]))
        yield message("_top", bytes([1, len(SOURCES), 1, 2, 0, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1]).ljust(28, b"\0"))
        yield message("_MeC", bytes([0, 1, 0, 0]))
        for number, name, short, kind in SOURCES:
            on_program = 1 if kind < 128 else 0
            yield message("InPr", struct.pack(">H20s4sBxHHBxBB", number, name.encode(), short.encode(), 1, 1, 1,
                                              kind, 0x13, on_program))
        yield from (self.say_program(), self.say_preview(), self.say_style(), self.say_transition(), self.say_tally(),
                    self.say_key(), self.say_downstream_key(), self.say_black(), self.say_recording(), self.say_streaming())
        for style in range(4):
            yield self.say_rate(style)
        # Real switchers also send a great deal that the app doesn't use.
        for number in range(60):
            yield message("Junk", bytes([number]) * 200)
        yield message("InCm", bytes([1, 0, 0, 0]))

    def say_program(self): return message("PrgI", struct.pack(">BxH", 0, self.program))
    def say_preview(self): return message("PrvI", struct.pack(">BxHB", 0, self.preview, 0))
    def say_style(self): return message("TrSS", bytes([0, self.style, self.layers, self.style, self.layers]))
    def say_key(self): return message("KeOn", bytes([0, 0, self.key]))
    def say_downstream_key(self): return message("DskS", bytes([0, self.downstream_key, 0, 0, 0, 0]))
    def say_black(self): return message("FtbS", bytes([0, self.black, 0, 0]))
    def say_recording(self): return message("RTMS", struct.pack(">HxxI", 2 | (self.recording is not None), 36000))
    def say_streaming(self): return message("StRS", struct.pack(">Hxx", 1 if self.streaming is None else 4))

    def say_transition(self):
        moving = self.frame is not None
        done = self.frame / FADE_FRAMES if moving else 0
        return message("TrPs", struct.pack(">BBBxH", 0, moving, FADE_FRAMES - (self.frame or 0), int(done * 10000)))

    def say_rate(self, style):
        name = ("TMxP", "TDpP", "TWpP", "TDvP")[style]
        return message(name, bytes([0, self.rates[style]]).ljust((4, 4, 20, 20)[style], b"\0"))

    def say_tally(self):
        lit = b""
        for number, *_ in SOURCES:
            live = number == self.program or (self.frame is not None and number == self.preview)
            lit += struct.pack(">HB", number, live | (number == self.preview) << 1)
        return message("TlSr", struct.pack(">H", len(SOURCES)) + lit)

    def say_time(self, name, started):
        seconds = 0 if started is None else int(time.monotonic() - started)
        return message(name, bytes([seconds // 3600, seconds // 60 % 60, seconds % 60, 0, 0]))

    def swap(self):
        if self.layers & 1:
            self.program, self.preview = self.preview, self.program
        if self.layers & 2:
            self.key = not self.key
        self.frame = None

    def advance(self):
        """Moves a running transition on by a frame. Returns what to say about it."""
        if self.frame is None:
            return []
        self.frame += 1
        if self.frame < FADE_FRAMES:
            return [self.say_transition()]
        self.swap()
        return [self.say_program(), self.say_preview(), self.say_key(), self.say_transition(), self.say_tally()]

    def command(self, name, body):
        """Makes a change. Returns what to say about it."""
        known = {number for number, _, _, kind in SOURCES if kind < 128}
        if name in ("CPgI", "CPvI") and len(body) == 4 and body[0] == 0:
            source = struct.unpack(">H", body[2:])[0]
            if source in known:
                if name == "CPgI":
                    self.program = source
                else:
                    self.preview = source
                self.note(f"{'program' if name == 'CPgI' else 'preview'} {source}")
                return [self.say_program(), self.say_preview(), self.say_tally()]
        if name == "DCut" and body == bytes(4):
            self.note("cut")
            self.swap()
            return [self.say_program(), self.say_preview(), self.say_key(), self.say_tally()]
        if name == "DAut" and body == bytes(4):
            self.note("auto")
            self.frame = 0
            return [self.say_transition(), self.say_tally()]
        if name == "CTTp" and len(body) == 4 and body[1] == 0:
            if body[0] == 1 and body[2] < 4:
                self.style = body[2]
                self.note(f"style {STYLES[self.style]}")
                return [self.say_style()]
            if body[0] == 2 and body[3] in (1, 2, 3):
                self.layers = body[3]
                self.note(f"next transition {['', 'picture', 'key', 'picture and key'][self.layers]}")
                return [self.say_style()]
        rate = {"CTMx": (0, b"\0", 4), "CTDp": (1, b"\1\0", 8), "CTWp": (2, b"\0\1\0", 20), "CTDv": (3, b"\0\1\0", 20)}
        if name in rate:
            style, start, length = rate[name]
            if len(body) == length and body.startswith(start) and 1 <= body[len(start)] <= 250:
                self.rates[style] = body[len(start)]
                self.note(f"{STYLES[style]} length {self.rates[style]}")
                return [self.say_rate(style)]
        if name == "CKOn" and body in (bytes([0, 0, 0, 0]), bytes([0, 0, 1, 0])):
            self.key = body[2] == 1
            self.note(f"key {'on' if self.key else 'off'}")
            return [self.say_key()]
        if name == "DDsA" and body in (bytes([1, 0, 0, 0]), bytes([1, 0, 1, 0])):
            self.downstream_key = body[2] == 1
            self.note(f"downstream key {'on' if self.downstream_key else 'off'}")
            return [self.say_downstream_key()]
        if name == "FtbA" and body == bytes(4):
            self.black = not self.black
            self.note(f"fade {'to black' if self.black else 'back'}")
            return [self.say_black()]
        if name in ("RcTM", "StrR") and body in (bytes(4), bytes([1, 0, 0, 0])):
            started = time.monotonic() if body[0] else None
            if name == "RcTM":
                self.recording = started
            else:
                self.streaming = started
            self.note(f"{'record' if name == 'RcTM' else 'stream'} {'start' if body[0] else 'stop'}")
            return [self.say_recording() if name == "RcTM" else self.say_streaming()]
        if name == "RMDR" and not body:
            return [self.say_time("RTMR", self.recording)]
        if name == "SRDR" and not body:
            return [self.say_time("SRST", self.streaming)]
        self.note(f"unknown message {name} {body.hex()}")
        return []


class Client:
    def __init__(self, address, number):
        self.address = address
        self.id = 0x8000 + number
        self.ready = False
        self.next = 1
        self.received = 0
        self.waiting = {}  # number: [packet, when it was sent]
        self.heard = time.monotonic()


class Server:
    """Speaks the ATEM's network protocol. `loss` is the share of packets to lose each way."""

    def __init__(self, switcher, port=9910, host="127.0.0.1", loss=0.0, full=False):
        self.switcher, self.loss, self.full = switcher, loss, full
        self.random = random.Random(1)
        self.quiet_until = 0.0
        self.clients = {}
        self.made = 0
        self.socket = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.socket.bind((host, port))
        self.socket.settimeout(0.01)
        self.running = True
        self.thread = threading.Thread(target=self.run, daemon=True)
        self.thread.start()

    def close(self):
        self.running = False
        self.thread.join()
        self.socket.close()

    def go_quiet(self, seconds):
        """As if the network cable was pulled."""
        self.quiet_until = time.monotonic() + seconds

    def transmit(self, address, flags, session, payload=b"", ack=0, wanted=0, number=0):
        packet = struct.pack(">HHHHHH", flags << 11 | len(payload) + 12, session, ack, wanted, 0, number) + payload
        self.put(packet, address)
        return packet

    def put(self, packet, address):
        if time.monotonic() >= self.quiet_until and self.random.random() >= self.loss:
            self.socket.sendto(packet, address)

    def tell(self, client, payload=b""):
        packet = self.transmit(client.address, ACK_ME, client.id, payload, number=client.next)
        client.waiting[client.next] = [packet, time.monotonic()]
        client.next = (client.next + 1) % 0x8000

    def tell_all(self, messages):
        if messages:
            for client in self.clients.values():
                if client.ready:
                    self.tell(client, b"".join(messages))

    def run(self):
        last_ping = last_frame = time.monotonic()
        while self.running:
            try:
                data, address = self.socket.recvfrom(2048)
                if time.monotonic() >= self.quiet_until and self.random.random() >= self.loss:
                    self.receive(data, address)
            except (TimeoutError, socket.timeout, ConnectionError):
                pass
            now = time.monotonic()
            if now - last_frame > 0.033:
                last_frame = now
                self.tell_all(self.switcher.advance())
            if now - last_ping > 0.5:
                last_ping = now
                self.tell_all([b""])
            for address, client in list(self.clients.items()):
                if now - client.heard > 5:
                    del self.clients[address]
                    continue
                for number, entry in client.waiting.items():
                    if now - entry[1] > 0.1:
                        entry[1] = now
                        self.put(bytes([entry[0][0] | AGAIN << 3]) + entry[0][1:], address)

    def receive(self, data, address):
        if len(data) < 12:
            return self.switcher.note(f"short packet {data.hex()}")
        first, session, ack, wanted, _, number = struct.unpack(">HHHHHH", data[:12])
        flags, payload = first >> 11, data[12:]
        if first & 0x7FF != len(data):
            return self.switcher.note(f"wrong length {data.hex()}")
        if flags & HELLO:
            if payload != b"\1" + bytes(7):
                return self.switcher.note(f"strange hello {data.hex()}")
            self.made += 1
            self.clients[address] = Client(address, self.made)
            self.transmit(address, HELLO, session, bytes([3 if self.full else 2, 0, 0, self.made]) + bytes(4))
            return None
        client = self.clients.get(address)
        if client is None:
            return None
        client.heard = time.monotonic()
        if flags & ACK:
            if not client.ready:
                client.ready = True
                payload_now = b""
                for part in self.switcher.everything():
                    if len(payload_now) + len(part) > 1300:
                        self.tell(client, payload_now)
                        payload_now = b""
                    payload_now += part
                self.tell(client, payload_now)
            else:
                for waiting in list(client.waiting):
                    if (ack - waiting) % 0x8000 < 0x4000:
                        del client.waiting[waiting]
        if flags & ACK_ME:
            if session != client.id:
                return self.switcher.note(f"wrong session {session:04x}")
            ahead = (number - client.received) % 0x8000
            if ahead == 1:
                client.received = number
                while payload:
                    length, name = struct.unpack(">Hxx4s", payload[:8])
                    self.tell_all(self.switcher.command(name.decode(), payload[8:length]))
                    payload = payload[length:]
            elif ahead < 0x4000 and ahead > 1:
                self.transmit(address, SEND_AGAIN, client.id, wanted=(client.received + 1) % 0x8000)
                return None
            self.transmit(address, ACK, client.id, ack=client.received)
        return None


def main():
    parser = argparse.ArgumentParser(description="Pretend ATEM switcher")
    parser.add_argument("--port", type=int, default=9910)
    parser.add_argument("--loss", type=float, default=0, help="share of packets to lose, such as 0.1")
    args = parser.parse_args()
    Server(Switcher(), args.port, loss=args.loss)
    print(f"Pretend ATEM switcher at 127.0.0.1 port {args.port}. Press Control-C to stop.", flush=True)
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
