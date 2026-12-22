#!/usr/bin/env python3
"""Sends pretend NDI camera pictures from this Mac, for testing the advanced view without
cameras. Each one is a different color with a white bar moving across it. Needs the NDI
library that NDI Tools installs.

    python3 Tests/fake_video.py                          # three sources, until Control-C
    python3 Tests/fake_video.py "Stage" "Lectern"        # these names instead
"""
import ctypes
import pathlib
import sys
import threading
import time

LIBRARIES = [
    "/usr/local/lib/libndi.dylib",
    "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib",
    "/Applications/NDI Scan Converter.app/Contents/Frameworks/libndi.dylib",
]
NAMES = ["Fake PZ200 1", "Fake PZ200 2", "Fake PZ200 3"]
COLORS = [(90, 90, 200), (90, 200, 90), (120, 60, 60), (150, 128, 200), (60, 160, 160)]  # Y, Cb, Cr
WIDTH, HEIGHT, RATE = 1280, 720, 30
UYVY = int.from_bytes(b"UYVY", "little")
PROGRESSIVE = 1
TIMECODE_NOW = 2**63 - 1


class SenderSettings(ctypes.Structure):
    _fields_ = [("name", ctypes.c_char_p), ("groups", ctypes.c_char_p),
                ("clock_video", ctypes.c_bool), ("clock_audio", ctypes.c_bool)]


class VideoFrame(ctypes.Structure):
    _fields_ = [("width", ctypes.c_int), ("height", ctypes.c_int), ("pixel_format", ctypes.c_uint32),
                ("rate_top", ctypes.c_int), ("rate_bottom", ctypes.c_int), ("aspect", ctypes.c_float),
                ("field_type", ctypes.c_int), ("timecode", ctypes.c_int64), ("data", ctypes.c_char_p),
                ("bytes_per_row", ctypes.c_int), ("metadata", ctypes.c_char_p), ("timestamp", ctypes.c_int64)]


def load_library():
    """The installed NDI library, or None."""
    path = next((path for path in LIBRARIES if pathlib.Path(path).exists()), None)
    if path is None:
        return None
    library = ctypes.CDLL(path)
    library.NDIlib_initialize.restype = ctypes.c_bool
    library.NDIlib_send_create.restype = ctypes.c_void_p
    library.NDIlib_send_create.argtypes = [ctypes.POINTER(SenderSettings)]
    library.NDIlib_send_destroy.restype = None
    library.NDIlib_send_destroy.argtypes = [ctypes.c_void_p]
    library.NDIlib_send_send_video_v2.restype = None
    library.NDIlib_send_send_video_v2.argtypes = [ctypes.c_void_p, ctypes.POINTER(VideoFrame)]
    return library if library.NDIlib_initialize() else None


class FakeVideo:
    """One NDI source, sending until `stop`."""

    def __init__(self, library, name, color):
        self.library = library
        self.running = True
        settings = SenderSettings(name.encode(), None, True, False)
        self.sender = library.NDIlib_send_create(ctypes.byref(settings))
        if not self.sender:
            raise RuntimeError(f"NDI couldn't start a source called {name}. Is the name already in use?")
        self.thread = threading.Thread(target=self.run, args=(color,), daemon=True)
        self.thread.start()

    def run(self, color):
        y, cb, cr = color
        background = bytes([cb, y, cr, y]) * (WIDTH // 2)
        bar = bytes([128, 235, 128, 235]) * 20
        position = 0
        while self.running:
            position = (position + 16) % (len(background) - len(bar))
            start = position // 4 * 4
            line = background[:start] + bar + background[start + len(bar):]
            frame = VideoFrame(WIDTH, HEIGHT, UYVY, RATE, 1, WIDTH / HEIGHT, PROGRESSIVE, TIMECODE_NOW,
                               line * HEIGHT, WIDTH * 2, None, 0)
            # Returns once it's time for the next picture.
            self.library.NDIlib_send_send_video_v2(self.sender, ctypes.byref(frame))

    def stop(self):
        self.running = False
        self.thread.join(timeout=2)
        self.library.NDIlib_send_destroy(self.sender)


def main():
    library = load_library()
    if library is None:
        sys.exit("The NDI library isn't installed. Get NDI Tools from https://ndi.video/tools/.")
    names = sys.argv[1:] or NAMES
    sources = [FakeVideo(library, name, COLORS[index % len(COLORS)]) for index, name in enumerate(names)]
    print(f"Sending {', '.join(names)}. Press Control-C to stop.", flush=True)
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        for source in sources:
            source.stop()


if __name__ == "__main__":
    main()
