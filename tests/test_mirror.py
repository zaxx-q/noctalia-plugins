"""Exercise the real Hand Mirror socket, buffer and review lifecycle without a camera."""

import array
import contextlib
import json
import os
from pathlib import Path
import socket
import struct
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "hand_mirror"))
import mirror

try:
    from PIL import Image
except ImportError:
    Image = None


@unittest.skipUnless(Image, "install Pillow for Hand Mirror tests")
class MirrorTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.base = Path(folder.name) / "session"
        self.socket = self.base.with_suffix(".sock")
        self.control = self.base.with_suffix(".json")
        self.status = self.base.with_suffix(".status")
        self.photos = self.base.parent / "photos"
        self.serial = 0
        self.command(None)
        self.running = threading.Event()

    def command(self, action):
        self.serial += 1
        temp = self.base.with_suffix(".new")
        temp.write_text(json.dumps(dict(action=action, serial=self.serial, mirror=True, zoom=1, x=0.5, y=0.5)))
        temp.replace(self.control)

    def wait_for(self, predicate):
        until = time.monotonic() + 4
        while not predicate():
            if time.monotonic() >= until:
                self.fail(f"Timeout. Status: {self.status.read_text() if self.status.exists() else 'none'}")
            time.sleep(0.01)

    @contextlib.contextmanager
    def synthetic(self, device):
        self.assertEqual(device, "/dev/video0")
        self.running.set()
        # A regular file is selectable and provides complete, asymmetric RGBA frames.
        with tempfile.TemporaryFile() as stream:
            row = (b"\xff\x00\x00\xff" * 320 + b"\x00\x00\xff\xff" * 320)
            stream.write(row * 480)
            stream.seek(0)
            def read_frame(count):
                time.sleep(0.01)
                stream.seek(0)
                return stream.read(count)
            with patch.object(stream, "read1", read_frame):
                try:
                    yield stream
                finally:
                    self.running.clear()

    def test_transform(self):
        image = Image.new("RGBA", (640, 480), "red")
        image.paste("blue", (320, 0, 640, 480))
        zoomed = mirror.transform(image.tobytes(), dict(mirror=True, zoom=3, x=0, y=0))
        self.assertEqual(zoomed.getpixel((639, 479)), (0, 0, 255, 255))

    def test_stream_review_save_and_disconnect(self):
        with patch.object(mirror, "camera", self.synthetic):
            worker = threading.Thread(target=mirror.serve, args=(self.base, "/dev/video0", self.photos), daemon=True)
            worker.start()
            try:
                self.wait_for(self.socket.exists)
                with socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET) as client:
                    client.settimeout(3)
                    client.connect(str(self.socket))
                    self.assertFalse(self.running.is_set())
                    client.send(mirror.HELLO)
                    client.send(mirror.REQUEST)
                    data, ancillary, _, _ = client.recvmsg(16, socket.CMSG_SPACE(4))
                    self.assertEqual(struct.unpack("<IIII", data), (1, 0, 640, 480))
                    fd = array.array("i", ancillary[0][2])[0]
                    self.addCleanup(os.close, fd)
                    self.assertEqual(client.recv(8), struct.pack("<II", 2, 0))
                    self.assertEqual(os.pread(fd, 4, 0), b"\x00\x00\xff\xff")
                    self.command("capture")
                    client.send(mirror.REQUEST)
                    self.wait_for(lambda: self.status.exists() and json.loads(self.status.read_text())["state"] == "review")
                    self.assertFalse(self.running.is_set())
                    self.assertFalse(self.photos.exists())
                    self.command("save")
                    self.assertEqual(client.recv(8), struct.pack("<II", 2, 0))
                    self.assertTrue(self.running.is_set())
                    photo, = self.photos.glob("*.png")
                    self.assertEqual(photo.stat().st_mode & 0o777, 0o600)
                    with Image.open(photo) as saved:
                        self.assertEqual(saved.getpixel((0, 0)), (0, 0, 255, 255))
                worker.join(2)
                self.assertFalse(worker.is_alive())
                self.assertFalse(self.running.is_set())
            finally:
                self.control.unlink(missing_ok=True)
                worker.join(2)
