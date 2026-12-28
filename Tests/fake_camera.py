#!/usr/bin/env python3
"""Pretends to be a JVC PTZ camera on this Mac, for testing Camera Control Desk without one.

It answers on the same three kinds of connection as the real cameras and prints every
command it receives. The answers follow JVC's "Standard Command support table V002".

    python3 Tests/fake_camera.py                      # the usual ports
    python3 Tests/fake_camera.py --tcp 6001 --udp 6002 --visca-ip 6003
"""
import argparse
import socket
import socketserver
import threading

EXPOSURE = {0x00: "auto", 0x03: "manual", 0x0A: "shutter priority", 0x0B: "iris priority", 0x0D: "bright"}
WHITE_BALANCE = {0x00: "auto", 0x01: "indoor", 0x02: "outdoor", 0x03: "one push", 0x05: "manual"}
# Setting: (question and "set to this value" code, lowest, highest)
VALUES = {
    "red gain": (0x43, 0, 255), "blue gain": (0x44, 0, 255), "shutter": (0x4A, 1, 17),
    "iris": (0x4B, 0, 12), "gain": (0x4C, 0, 15), "bright": (0x4D, 0, 17), "compensation": (0x4E, 0, 14),
}
DIRECT = {0x43: "red gain", 0x44: "blue gain", 0x4A: "shutter", 0x4B: "iris", 0x4E: "compensation"}
STEPS = {0x0C: "gain", 0x0D: "bright"}
# Settings that the camera refuses outside these exposure modes.
ONLY_IN = {"shutter": (0x03, 0x0A), "iris": (0x03, 0x0B), "gain": (0x03,), "bright": (0x0D,)}

ACCEPTED = [bytes([0x90, 0x41, 0xFF]), bytes([0x90, 0x51, 0xFF])]
SYNTAX_ERROR = [bytes([0x90, 0x60, 0x02, 0xFF])]
NOT_NOW = [bytes([0x90, 0x61, 0x41, 0xFF])]


class Camera:
    def __init__(self, quiet=False):
        self.lock = threading.Lock()
        self.quiet = quiet
        self.log = []
        self.auto_focus = True
        self.exposure = 0x00
        self.white_balance = 0x00
        self.compensation_on = False
        self.menu_open = False
        self.zoom = 0x1000
        self.presets = set()
        self.values = {"red gain": 213, "blue gain": 177, "shutter": 5, "iris": 12, "gain": 2,
                       "bright": 7, "compensation": 7}

    def handle(self, packet):
        """Takes one message, from the address byte to FF, and returns the replies."""
        with self.lock:
            if len(packet) < 4 or packet[0] != 0x81 or packet[-1] != 0xFF:
                return self.note("not understood", packet, SYNTAX_ERROR)
            body = packet[1:-1]
            if body[0] == 0x09:
                return self.answer(body[1:], packet)
            if body[0] == 0x01:
                return self.command(body[1:], packet)
            return self.note("not understood", packet, SYNTAX_ERROR)

    def note(self, text, packet, replies=ACCEPTED):
        self.log.append(text)
        if not self.quiet:
            print(f"{packet.hex(' ').upper():<33} {text}", flush=True)
        return replies

    def answer(self, question, packet):
        code = tuple(question)
        if code == (0x00, 0x02):
            return [bytes([0x90, 0x50, 0, 1, 0, 2, 0, 3, 1, 0xFF])]
        single = {
            (0x04, 0x00): 0x02,
            (0x04, 0x38): 0x02 if self.auto_focus else 0x03,
            (0x04, 0x39): self.exposure,
            (0x04, 0x35): self.white_balance,
            (0x04, 0x3E): 0x02 if self.compensation_on else 0x03,
            (0x06, 0x06): 0x02 if self.menu_open else 0x03,
        }
        if code in single:
            return [bytes([0x90, 0x50, single[code], 0xFF])]
        numbers = {(0x04, spec[0]): self.values[name] for name, spec in VALUES.items()}
        numbers[(0x04, 0x47)] = self.zoom
        if code in numbers:
            n = numbers[code]
            return [bytes([0x90, 0x50, n >> 12 & 15, n >> 8 & 15, n >> 4 & 15, n & 15, 0xFF])]
        return self.note("unknown question", packet, SYNTAX_ERROR)

    def change(self, name, value, packet):
        if name in ONLY_IN and self.exposure not in ONLY_IN[name]:
            return self.note(f"refused {name} in {EXPOSURE[self.exposure]}", packet, NOT_NOW)
        if name in ("red gain", "blue gain") and self.white_balance != 0x05:
            return self.note(f"refused {name}", packet, NOT_NOW)
        _, low, high = VALUES[name]
        if not low <= value <= high:
            return self.note(f"{name} out of range", packet, SYNTAX_ERROR)
        self.values[name] = value
        return self.note(f"{name} {value}", packet)

    def command(self, body, packet):
        group, code, args = body[0], body[1], list(body[2:])
        if group == 0x06:
            return self.move(code, args, packet)
        if group != 0x04:
            return self.note("unknown command", packet, SYNTAX_ERROR)

        if code in (0x07, 0x08) and len(args) == 1:
            what, plus, minus = ("zoom", "tele", "wide") if code == 0x07 else ("focus", "far", "near")
            if args[0] == 0:
                return self.note(f"{what} stop", packet)
            if args[0] >> 4 in (2, 3) and args[0] & 15 <= 7:
                if code == 0x08 and self.auto_focus:
                    return self.note("refused focus in auto", packet, NOT_NOW)
                return self.note(f"{what} {plus if args[0] >> 4 == 2 else minus} {args[0] & 15}", packet)
        if code == 0x38 and args in ([2], [3]):
            self.auto_focus = args == [2]
            return self.note(f"focus {'auto' if self.auto_focus else 'manual'}", packet)
        if code == 0x18 and args == [1]:
            return self.note("focus once", packet)
        if code == 0x3F and len(args) == 2 and args[0] in (0, 1, 2) and args[1] <= 0xFE:
            if args[0] == 1:
                self.presets.add(args[1])
            elif args[0] == 0:
                self.presets.discard(args[1])
            return self.note(f"preset {('clear', 'save', 'recall')[args[0]]} {args[1]}", packet)
        if code == 0x39 and len(args) == 1 and args[0] in EXPOSURE:
            self.exposure = args[0]
            return self.note(f"exposure {EXPOSURE[args[0]]}", packet)
        if code == 0x35 and len(args) == 1 and args[0] in WHITE_BALANCE:
            self.white_balance = args[0]
            return self.note(f"white balance {WHITE_BALANCE[args[0]]}", packet)
        if code == 0x10 and args == [5]:
            return self.note("white balance now", packet)
        if code == 0x3E and args in ([2], [3]):
            self.compensation_on = args == [2]
            return self.note(f"compensation {'on' if self.compensation_on else 'off'}", packet)
        if code in STEPS and args in ([2], [3]):
            name = STEPS[code]
            return self.change(name, self.values[name] + (1 if args == [2] else -1), packet)
        if code in DIRECT and len(args) == 4 and args[:2] == [0, 0] and max(args) <= 15:
            return self.change(DIRECT[code], args[2] << 4 | args[3], packet)
        return self.note("unknown command", packet, SYNTAX_ERROR)

    def move(self, code, args, packet):
        if code == 0x04 and not args:
            return self.note("home", packet)
        if code == 0x06 and len(args) == 1 and args[0] in (2, 3, 4, 5):
            if args[0] in (2, 3):
                self.menu_open = args[0] == 2
            return self.note(f"menu {({2: 'on', 3: 'off', 4: 'back', 5: 'enter'})[args[0]]}", packet)
        if code == 0x01 and len(args) == 4 and 1 <= args[0] <= 0x18 and 1 <= args[1] <= 0x14:
            pan = {1: "left", 2: "right", 3: ""}.get(args[2])
            tilt = {1: "up", 2: "down", 3: ""}.get(args[3])
            if pan is not None and tilt is not None:
                way = " ".join(filter(None, (pan, tilt)))
                if not way:
                    return self.note("stop", packet)
                if self.menu_open:
                    return self.note(f"menu cursor {way}", packet)
                return self.note(f"move {way} {args[0]} {args[1]}", packet)
        return self.note("unknown command", packet, SYNTAX_ERROR)


def split(data):
    """Splits bytes into whole messages and the unfinished rest."""
    *whole, rest = data.split(b"\xff")
    return [part + b"\xff" for part in whole], rest


def serve_tcp(camera, port, host="127.0.0.1"):
    class Handler(socketserver.BaseRequestHandler):
        def handle(self):
            self.request.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            rest = b""
            while True:
                try:
                    data = self.request.recv(1024)
                except ConnectionError:
                    return
                if not data:
                    return
                packets, rest = split(rest + data)
                for packet in packets:
                    for reply in camera.handle(packet):
                        self.request.sendall(reply)

    class Server(socketserver.ThreadingTCPServer):
        allow_reuse_address = True
        daemon_threads = True

    server = Server((host, port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def serve_udp(camera, port, numbered, host="127.0.0.1"):
    """`numbered` is VISCA over IP: each message has 8 bytes in front, with a running number."""
    server = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    server.bind((host, port))

    def run():
        while True:
            try:
                data, sender = server.recvfrom(1024)
            except OSError:
                return
            if not numbered:
                for packet in split(data)[0]:
                    for reply in camera.handle(packet):
                        server.sendto(reply, sender)
                continue
            kind, length, number, payload = data[:2], int.from_bytes(data[2:4], "big"), data[4:8], data[8:]
            if length != len(payload):
                camera.note("wrong length in the header", data)
            elif kind == b"\x02\x00":
                if payload == b"\x01":
                    server.sendto(b"\x02\x01\x00\x01" + number + b"\x01", sender)
            elif kind == (b"\x01\x10" if payload[1:2] == b"\x09" else b"\x01\x00"):
                for reply in camera.handle(payload):
                    server.sendto(b"\x01\x11" + len(reply).to_bytes(2, "big") + number + reply, sender)
            else:
                camera.note("wrong kind of message in the header", data)

    threading.Thread(target=run, daemon=True).start()
    return server


def main():
    parser = argparse.ArgumentParser(description="Pretend JVC PTZ camera")
    parser.add_argument("--tcp", type=int, default=5678)
    parser.add_argument("--udp", type=int, default=1259)
    parser.add_argument("--visca-ip", type=int, default=52381)
    args = parser.parse_args()
    camera = Camera()
    serve_tcp(camera, args.tcp)
    serve_udp(camera, args.udp, numbered=False)
    serve_udp(camera, args.visca_ip, numbered=True)
    print(f"Pretend camera at 127.0.0.1: TCP {args.tcp}, UDP {args.udp}, VISCA over IP {args.visca_ip}. "
          "Press Control-C to stop.", flush=True)
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
