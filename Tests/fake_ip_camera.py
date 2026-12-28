#!/usr/bin/env python3
"""Pretends to be three JVC PTZ cameras on this Mac's network, for testing the Camera IP Addresses
window without any.

    python3 Tests/fake_ip_camera.py                          # the network that this Mac uses
    python3 Tests/fake_ip_camera.py --iface 192.168.1.23     # the one with this Mac's address 192.168.1.23

They answer the messages that find cameras, change their address, blink their light and restart them,
and print each one. The answers follow JVC's Windows Upgrade tool. Camera 1 takes a new address at
once, camera 2 only after a restart, and camera 3 refuses every change. They have no video, and
can't be moved.
"""
import argparse
import re
import socket
import threading
import time
import uuid

GROUP, PORT = "239.255.255.251", 8005
# Addresses that are set aside for examples, so they can't be anyone's real camera.
ADDRESSES = {1: "192.0.2.11", 2: "192.0.2.12", 3: "192.0.2.13"}
FROM_ROUTER = "192.0.2.99"


def this_computer():
    """This Mac's address on the network it uses, or None. Nothing is sent."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        try:
            probe.connect(("192.0.2.1", 9))
            return probe.getsockname()[0]
        except OSError:
            return None


def field(text, key):
    found = re.search(rf"^{re.escape(key)}(.*?)\r?$", text, re.MULTILINE)
    return found.group(1).strip() if found else None


class Camera:
    def __init__(self, number, quiet=False):
        self.number = number
        self.quiet = quiet
        self.log = []
        # Real cameras' MAC addresses don't start with 02. The app's --drive-camera-ip mode relies on that.
        self.mac = f"02:00:00:00:00:{number:02x}"
        self.id = uuid.uuid5(uuid.NAMESPACE_DNS, self.mac).hex
        self.settings = {"dhcp": "0", "ip": ADDRESSES[number], "mask": "255.255.255.0",
                         "gateway": "192.0.2.1", "dns": "192.0.2.1"}
        self.after_restart = None
        self.last = (None, 0)

    def note(self, text):
        self.log.append(text)
        if not self.quiet:
            print(f"camera {self.number}: {text}", flush=True)

    def handle(self, text):
        """Takes one message, and returns the answer or None."""
        client = field(text, "Client ID:")
        if text.startswith("SEARCH * UPGRADE"):
            now = self.settings
            return (f"REPLY OK SEARCH * UPGRADE\r\nVERSION:V2.1.0\r\nDEVICE_MODEL:KY-PZ200N\r\nClient ID:{client}\r\n"
                    f"Device ID:{self.id}\r\nUptime=3725\r\nDHCP={now['dhcp']}\r\nIP={now['ip']}\r\n"
                    f"MASK={now['mask']}\r\nGATEWAY={now['gateway']}\r\nMAC={self.mac}\r\nFDNS={now['dns']}\r\n")
        if field(text, "Device ID:") != self.id:
            return None
        # A Mac with two connections to the same network sends everything twice.
        before, self.last = self.last, (text, time.monotonic())
        if text == before[0] and self.last[1] - before[1] < 0.2:
            return None
        if text.startswith("CONFIGNET\n"):
            return f"{self.change(text)} * CONFIGNET\r\nDevice ID:{self.id}\r\nClient ID:{client}\r\n"
        if text.startswith("CAMERA_FLICKER\n"):
            self.note({"open": "blink", "close": "stop blinking"}.get(field(text, "status="), "strange blink"))
        elif text.startswith("CAMERA_REBOOT\n"):
            self.note("restart")
            self.settings, self.after_restart = self.after_restart or self.settings, None
        else:
            self.note(f"not understood: {text!r}")
        return None

    def change(self, text):
        new = {"dhcp": field(text, "dhcp="), "ip": field(text, "ipaddr="), "mask": field(text, "netmask="),
               "gateway": field(text, "gateway="), "dns": field(text, "fdns=")}
        self.note("set " + " ".join(str(value) for value in new.values()))
        if field(text, "macaddr=") != self.mac:
            self.note(f"wrong MAC address {field(text, 'macaddr=')}")
            return "FAILED"
        if self.number == 3:
            return "FAILED"
        if new["dhcp"] == "1":
            new["ip"] = FROM_ROUTER
        if self.number == 2:
            self.after_restart = new
        else:
            self.settings = new
        return "SUCCEED"


class Server:
    """Puts one camera on the network that has this Mac's address `iface`."""

    def __init__(self, camera, iface):
        self.camera = camera
        self.socket = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        for option in ("SO_REUSEADDR", "SO_REUSEPORT"):
            self.socket.setsockopt(socket.SOL_SOCKET, getattr(socket, option), 1)
        self.socket.bind(("", PORT))
        here = socket.inet_aton(iface)
        self.socket.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, socket.inet_aton(GROUP) + here)
        self.socket.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, here)
        self.socket.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 1)
        self.socket.settimeout(0.2)
        self.open = True
        self.thread = threading.Thread(target=self.run, daemon=True)
        self.thread.start()

    def run(self):
        while self.open:
            try:
                data = self.socket.recvfrom(65535)[0]
            except socket.timeout:
                continue
            text = data.decode("utf-8", "replace")
            # The answers of all the cameras come here too.
            if re.match("SUCCEED|FAILED|REPLY", text):
                continue
            answer = self.camera.handle(text)
            if answer:
                self.socket.sendto(answer.encode(), (GROUP, PORT))

    def close(self):
        self.open = False
        self.thread.join()
        self.socket.close()


def main():
    parser = argparse.ArgumentParser(description="Pretend JVC PTZ cameras for changing addresses")
    parser.add_argument("--iface", default=this_computer(), help="this Mac's address on the network to use")
    args = parser.parse_args()
    if args.iface is None:
        parser.error("this Mac isn't connected to a network")
    for number in ADDRESSES:
        Server(Camera(number), args.iface)
    print(f"{len(ADDRESSES)} pretend cameras on the network of {args.iface}. Press Control-C to stop.", flush=True)
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
