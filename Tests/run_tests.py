#!/usr/bin/env python3
"""Runs the built app's --drive mode, which uses every control, against a pretend camera
over each kind of connection, and checks what the camera received. Then checks that the
app receives live video, if NDI Tools is installed.

    ./build.sh && python3 Tests/run_tests.py
"""
import pathlib
import re
import subprocess
import sys

import fake_camera
import fake_video

APP = pathlib.Path(__file__).resolve().parent.parent / "JVC-PTZ-Control.app/Contents/MacOS/JVCPTZControl"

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


def check_video():
    """The app must find NDI sources and receive both sizes of picture from them."""
    library = fake_video.load_library()
    if library is None:
        print("skipped: video (NDI Tools isn't installed)")
        return True
    names = ["JVC-PTZ-Control test 1", "JVC-PTZ-Control test 2"]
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
    results = [check("tcp", 6001), check("udp", 6002), check("viscaOverIP", 6003), check_nothing_there(), check_video()]
    sys.exit(0 if all(results) else 1)
