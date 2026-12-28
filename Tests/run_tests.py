#!/usr/bin/env python3
"""Runs the built app's --drive mode, which uses every control, against a pretend camera
over each kind of connection, and checks what the camera received. Does the same with the
switcher's keys and a pretend ATEM switcher, and with the addresses of three pretend cameras.
Then checks that the app receives live video, if NDI Tools is installed.

    ./build.sh && python3 Tests/run_tests.py
"""
import concurrent.futures
import pathlib
import re
import subprocess
import sys

import fake_atem
import fake_camera
import fake_ip_camera
import fake_video

APP = pathlib.Path(__file__).resolve().parent.parent / "Camera Control Desk.app/Contents/MacOS/CameraControlDesk"

EXPECTED = """
move right 24 1
move left up 24 20
stop
stop
move down 1 3
stop
stop
zoom tele 7
zoom stop
zoom stop
zoom wide 0
zoom stop
zoom stop
focus manual
focus near 7
focus stop
focus stop
focus auto
focus once
preset save 1
preset recall 1
preset clear 10
preset recall 10
exposure manual
shutter 6
iris 11
gain 3
gain 4
exposure bright
bright 6
bright 5
bright 4
exposure auto
compensation on
compensation 8
white balance manual
red gain 218
blue gain 172
white balance one push
white balance now
menu on
menu cursor up
stop
menu cursor down
stop
menu cursor left
stop
menu cursor right
stop
menu enter
menu back
menu off
home
move right 24 1
stop
stop
""".split("\n")[1:-1]

FINAL = ["focus: Auto", "exposure: Auto", "white balance: One Push", "menu: closed", "zoom: 4096", "Exp Comp: +1 [8]"]


SWITCHER_EXPECTED = """
preview 3
cut
preview 0
program 2
preview 4
style DVE
DVE length 13
style wipe
wipe length 12
style dip
dip length 11
style mix
mix length 10
auto
next transition picture and key
next transition key
next transition picture and key
next transition picture
preview 2
auto
preview 4
auto
preview 3
auto
next transition picture and key
next transition key
next transition picture
preview 1
auto
program 2
program 3010
program 4
preview 2
key on
key off
downstream key on
fade to black
fade back
fade to black
record start
stream start
record stop
""".split("\n")[1:-1]

SWITCHER_OUTPUT = """
step: connected: live 1, next 2, cameras live next - - -
step: preview 3: live 1, next 3, cameras live - next - -
step: cut: live 3, next 1, cameras next - live - -
step: preview black: live 3, next 0, cameras - - live - -
step: program 2: live 2, next 0, cameras - live - - -
step: preview 4: live 2, next 4, cameras - live - next -
step: auto: live 4, next 2, cameras - next - live -
step: straight to 2: live 2, next 4, cameras - live - next -
step: straight to 4, then 3 during the transition: live 3, next 4, cameras - - live next -
step: straight to 3, which is already live: live 3, next 4, cameras - - live next -
step: straight to 1, with the picture left out: live 1, next 3, cameras live - next - -
step: cut straight to 2: live 2, next 3, cameras - live next - -
step: cut straight to the still: live 3010, next 3, cameras - - next - -
step: cut straight to 4: live 4, next 3, cameras - - next live -
switcher: ATEM SDI Pro ISO, protocol 2.30
live: Camera 4
next: Camera 2
transition: MIX
MIX length: 10 frames
DIP length: 11 frames
WIPE length: 12 frames
DVE length: 13 frames
CUT and AUTO change: picture
key 1: off
downstream key 1: on
black: yes
recording: off
streaming: on
connection lost: yes
connected again: yes
""".split("\n")[1:-1]

# What each pretend camera must receive.
ADDRESSES_EXPECTED = [
    ["blink", "stop blinking", "set 0 192.0.2.21 255.255.255.0 192.0.2.1 192.0.2.1",
     "set 1 192.0.2.21 255.255.255.0 192.0.2.1 192.0.2.1"],
    ["blink", "stop blinking", "set 0 192.0.2.22 255.255.255.0 192.0.2.1 192.0.2.1", "restart"],
    ["set 0 192.0.2.23 255.255.255.0 192.0.2.1 192.0.2.1", "blink", "stop blinking"],
]

# Each step's name, the addresses of CAM1 to CAM5 after it, and how the message starts and ends.
ADDRESSES_OUTPUT = """
step: found: 192.0.2.11 192.0.2.12 192.0.2.13 - -: ...
step: move camera 1: 192.0.2.21 192.0.2.12 192.0.2.13 - -: Done. The camera now reports 192.0.2.21,... CAM1 now uses 192.0.2.21.
step: move camera 3: 192.0.2.21 192.0.2.12 192.0.2.13 - -: The camera answered FAILED...
step: move camera 2: 192.0.2.21 192.0.2.12 192.0.2.13 - -: The camera still reports 192.0.2.12....
step: search: 192.0.2.21 192.0.2.22 192.0.2.13 - -: CAM2 now uses 192.0.2.22....
step: camera 3 as CAM5: 192.0.2.21 192.0.2.22 192.0.2.13 - 192.0.2.13: ...
step: camera 1 on DHCP: 192.0.2.99 192.0.2.22 192.0.2.13 - 192.0.2.13: Done.... CAM1 now uses 192.0.2.99.
step: close: 192.0.2.99 192.0.2.22 192.0.2.13 - 192.0.2.13: ...
""".split("\n")[1:-1]


def check(transport, port):
    camera = fake_camera.Camera(quiet=True)
    if transport == "tcp":
        server = fake_camera.serve_tcp(camera, port)
    else:
        server = fake_camera.serve_udp(camera, port, numbered=transport == "viscaOverIP")
    result = subprocess.run([APP, "--drive", str(port), transport], capture_output=True, text=True, timeout=120)
    server.server_close() if transport == "tcp" else server.close()

    problems = []
    if result.returncode != 0:
        problems.append(f"exit code {result.returncode}\n{result.stdout}{result.stderr}")
    if camera.log != EXPECTED:
        for number in range(max(len(camera.log), len(EXPECTED))):
            got = camera.log[number] if number < len(camera.log) else "(nothing)"
            want = EXPECTED[number] if number < len(EXPECTED) else "(nothing)"
            if got != want:
                problems.append(f"message {number + 1}: camera got '{got}', expected '{want}'")
                problems.append(f"everything it got: {camera.log}")
                break
    final = result.stdout.split("final state\n")[-1].splitlines()
    problems += [f"the app should end with '{line}'" for line in FINAL if line not in final]
    print(f"{'FAILED' if problems else 'passed'}: {transport}")
    for problem in problems:
        print(f"    {problem}")
    return not problems


def check_nothing_there():
    """The app must say so, rather than hang, when no camera answers."""
    result = subprocess.run([APP, "--check", "127.0.0.1", "6099"], capture_output=True, text=True, timeout=60)
    good = result.returncode == 1 and "refused port 6099" in result.stdout
    print(f"{'passed' if good else 'FAILED'}: no camera")
    if not good:
        print(f"    exit code {result.returncode}: {result.stdout}{result.stderr}")
    return good


def check_switcher(port, loss):
    """Uses every switcher key, on a network that loses some packets, then pulls the cable for 5 seconds."""
    switcher = fake_atem.Switcher(quiet=True)
    server = fake_atem.Server(switcher, port, loss=loss)
    app = subprocess.Popen([APP, "--drive-switcher", str(port)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    output = []
    for line in app.stdout:
        output.append(line.rstrip("\n"))
        if output[-1] == "final state":
            server.go_quiet(5)
    app.wait(timeout=10)
    server.close()

    problems = [f"the app should print '{line}'" for line in SWITCHER_OUTPUT if line not in output]
    # A little time passes between starting and asking.
    for what in ("recording", "streaming"):
        if not any(re.fullmatch(rf"{what} time: 00:00:0[1-5]", line) for line in output):
            problems.append(f"no {what} time")
    if app.returncode != 0:
        problems.append(f"exit code {app.returncode}")
    # Each change must arrive once and in order, however many packets were lost.
    if switcher.log != SWITCHER_EXPECTED:
        problems.append(f"the switcher got {switcher.log}")
    print(f"{'FAILED' if problems else 'passed'}: switcher, losing {loss:.0%} of packets")
    for problem in problems:
        print(f"    {problem}")
    if problems:
        print("\n".join(output))
    return not problems


def check_no_switcher(port, full):
    """The app must say why it can't connect."""
    server = fake_atem.Server(fake_atem.Switcher(quiet=True), port, full=True) if full else None
    result = subprocess.run([APP, "--switcher", "127.0.0.1", str(port)], capture_output=True, text=True, timeout=60)
    if server:
        server.close()
    wanted = "no free connections" if full else "isn't answering as an ATEM switcher"
    good = result.returncode == 1 and wanted in result.stdout
    print(f"{'passed' if good else 'FAILED'}: {'switcher with no free connections' if full else 'no switcher'}")
    if not good:
        print(f"    exit code {result.returncode}: {result.stdout}{result.stderr}")
    return good


def check_addresses():
    """Changes cameras' addresses, and checks that the CAM keys stay on their cameras."""
    here = fake_ip_camera.this_computer()
    if here is None:
        print("skipped: camera addresses (this Mac isn't connected to a network)")
        return True
    cameras = [fake_ip_camera.Camera(number, quiet=True) for number in fake_ip_camera.ADDRESSES]
    servers = [fake_ip_camera.Server(camera, here) for camera in cameras]
    result = subprocess.run([APP, "--drive-camera-ip"], capture_output=True, text=True, timeout=120)
    for server in servers:
        server.close()

    problems = [] if result.returncode == 0 else [f"exit code {result.returncode}"]
    lines = result.stdout.splitlines()
    for wanted in ADDRESSES_OUTPUT:
        start, end = wanted.split("...", 1)
        if not any(line.startswith(start) and line.endswith(end) for line in lines):
            problems.append(f"the app should print '{wanted}'")
    for camera, expected in zip(cameras, ADDRESSES_EXPECTED):
        if camera.log != expected:
            problems.append(f"camera {camera.number} got {camera.log}")
    print(f"{'FAILED' if problems else 'passed'}: camera addresses")
    for problem in problems:
        print(f"    {problem}")
    if problems:
        print(result.stdout + result.stderr)
    return not problems


def check_video():
    """The app must find NDI sources and receive both sizes of picture from them."""
    library = fake_video.load_library()
    if library is None:
        print("skipped: video (NDI Tools isn't installed)")
        return True
    names = ["Camera Control Desk test 1", "Camera Control Desk test 2"]
    sources = [fake_video.FakeVideo(library, name, color) for name, color in zip(names, fake_video.COLORS)]
    result = subprocess.run([APP, "--video"], capture_output=True, text=True, timeout=300)
    for source in sources:
        source.stop()

    problems = []
    for name in names:
        # The app also lists any real sources on the network, so look only at this test's own.
        found = re.search(rf"^source: .*\({re.escape(name)}\) at .*\n"
                          r"    small: (\d+) pictures, (\d+)x(\d+)\n    full: (\d+) pictures, (\d+)x(\d+)$",
                          result.stdout, re.MULTILINE)
        if not found:
            problems.append(f"'{name}' wasn't found")
            continue
        small, small_width, _, full, width, height = map(int, found.groups())
        if min(small, full) < 60:
            problems.append(f"'{name}': only {small} small and {full} full pictures in 4 seconds")
        if (width, height) != (fake_video.WIDTH, fake_video.HEIGHT) or not 0 < small_width < width:
            problems.append(f"'{name}': the pictures are the wrong size")
    print(f"{'FAILED' if problems else 'passed'}: video")
    for problem in problems:
        print(f"    {problem}")
    if problems:
        print(result.stdout + result.stderr)
    return not problems


if __name__ == "__main__":
    # Each check has a port of its own, so they can run together. Video counts pictures, so it runs alone.
    with concurrent.futures.ThreadPoolExecutor() as together:
        checks = [
            together.submit(check, "tcp", 6001),
            together.submit(check, "udp", 6002),
            together.submit(check, "viscaOverIP", 6003),
            together.submit(check_nothing_there),
            together.submit(check_switcher, 6004, 0),
            together.submit(check_switcher, 6005, 0.15),
            together.submit(check_no_switcher, 6006, True),
            together.submit(check_no_switcher, 6007, False),
            together.submit(check_addresses),
        ]
    results = [one.result() for one in checks] + [check_video()]
    sys.exit(0 if all(results) else 1)
