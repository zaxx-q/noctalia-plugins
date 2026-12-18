"""One Noctalia panel, one camera. No camera access before the pixel stream handshake."""

import fcntl
import io
import json
import os
from pathlib import Path
import re
import select
import socket
import struct
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager

WIDTH, HEIGHT = 640, 480
SIZE = WIDTH * HEIGHT * 4
HELLO = struct.pack("<II", 1, 1)
REQUEST = struct.pack("<II", 2, 0)


def transform(raw, controls):
    from PIL import Image, ImageOps

    image = Image.frombytes("RGBA", (WIDTH, HEIGHT), raw)
    if controls["mirror"]:
        image = ImageOps.mirror(image)
    zoom = max(1, min(3, controls["zoom"]))
    if zoom > 1:
        w, h = round(WIDTH / zoom), round(HEIGHT / zoom)
        x = round(max(0, min(WIDTH - w, controls["x"] * WIDTH - w / 2)))
        y = round(max(0, min(HEIGHT - h, controls["y"] * HEIGHT - h / 2)))
        image = image.resize((WIDTH, HEIGHT), Image.Resampling.BILINEAR, (x, y, x + w, y + h))
    return image


def save(image, directory):
    directory = Path(directory).expanduser()
    if not directory.is_absolute():
        raise ValueError("Expected an absolute save directory")
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=directory, prefix=time.strftime("Snap_%Y%m%d_%H%M%S_"),
                                     suffix=".png", delete=False) as file:
        try:
            image.save(file, "PNG")
        except Exception:
            Path(file.name).unlink(missing_ok=True)
            raise


def copy(image):
    data = io.BytesIO()
    image.save(data, "PNG")
    subprocess.run(["wl-copy", "--type", "image/png"], input=data.getvalue(), check=True, timeout=3)


@contextmanager
def camera(device):
    if not re.fullmatch(r"/dev/video[0-9]+", device):
        raise ValueError("Invalid camera")
    command = [
        "ffmpeg", "-nostdin", "-loglevel", "error", "-f", "v4l2", "-i", device,
        "-an", "-vf", "fps=20,scale=640:480:force_original_aspect_ratio=increase,crop=640:480",
        "-pix_fmt", "rgba", "-f", "rawvideo", "pipe:1",
    ]
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as child:
        try:
            yield child.stdout
        finally:
            child.terminate()
            try:
                child.wait(timeout=0.5)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()


@contextmanager
def buffer(client):
    # Noctalia pixel stream v1. The next REQUEST releases the previous frame.
    fd = os.memfd_create("hand-mirror", os.MFD_CLOEXEC | os.MFD_ALLOW_SEALING)
    try:
        os.ftruncate(fd, SIZE)
        fcntl.fcntl(fd, fcntl.F_ADD_SEALS, fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SEAL)
        client.sendmsg([struct.pack("<IIII", 1, 0, WIDTH, HEIGHT)],
                       [(socket.SOL_SOCKET, socket.SCM_RIGHTS, struct.pack("i", fd))])
        yield fd
    finally:
        os.close(fd)


def status(base, state, error="", serial=0):
    temp = base.with_suffix(".tmp")
    temp.write_text(json.dumps({"state": state, "error": error, "serial": serial}))
    temp.replace(base.with_suffix(".status"))


def capture(base, device, client, fd, pending):
    """Keep only the last displayed frame. Drain FFmpeg even under backpressure."""
    partial = bytearray()
    latest = None
    deadline = time.monotonic() + 6
    control = base.with_suffix(".json")
    with camera(device) as pipe:
        while control.exists():
            readers, _, _ = select.select([pipe, client], [], [], 0.06)
            if client in readers:
                if client.recv(16) != REQUEST or pending:
                    return None, False
                pending = True
            if time.monotonic() > deadline:
                raise TimeoutError("Camera stalled")
            if pipe not in readers:
                continue
            chunk = pipe.read1(SIZE - len(partial))
            if not chunk:
                raise OSError("Camera unavailable")
            partial.extend(chunk)
            if len(partial) < SIZE:
                continue
            deadline = time.monotonic() + 3
            controls = json.loads(control.read_text())
            if controls.get("action") == "capture" and latest is not None:
                return latest, pending
            if pending:
                image = transform(bytes(partial), controls)
                os.pwrite(fd, image.tobytes(), 0)
                client.sendall(struct.pack("<II", 2, 0))
                if latest is None:
                    status(base, "live", serial=controls["serial"])
                latest, pending = image, False
            partial.clear()
    return None, False


def review(base, client, image, pending, directory):
    # No temporary photo file. The shell holds the frozen frame until another
    # frame is requested and supplied, and the camera is closed during review.
    status(base, "review", serial=json.loads(base.with_suffix(".json").read_text())["serial"])
    control = base.with_suffix(".json")
    handled = None
    while control.exists():
        if select.select([client], [], [], 0.1)[0]:
            if client.recv(16) != REQUEST or pending:
                return None
            pending = True
        controls = json.loads(control.read_text())
        action = controls.get("action")
        if action == "discard":
            return pending
        if action not in ("save", "copy") or handled == controls.get("serial"):
            continue
        handled = controls["serial"]
        try:
            if action == "save":
                save(image, directory)
            else:
                copy(image)
        except (ValueError, OSError, subprocess.SubprocessError):
            status(base, "review", action, handled)
        else:
            return pending
    return None


def serve(base, device, directory):
    path = base.with_suffix(".sock")
    control = base.with_suffix(".json")
    with socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET) as server:
        server.bind(str(path))
        os.chmod(path, 0o600)
        server.listen(1)
        deadline = time.monotonic() + 6
        while control.exists():
            if time.monotonic() >= deadline:
                raise TimeoutError("No panel")
            if not select.select([server], [], [], 0.1)[0]:
                continue
            client, _ = server.accept()
            with client:
                _, uid, _ = struct.unpack("3i", client.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
                if uid != os.geteuid():
                    continue
                client.settimeout(2)
                if client.recv(16) != HELLO or client.recv(16) != REQUEST:
                    return
                with buffer(client) as fd:
                    pending = True
                    while control.exists():
                        image, pending = capture(base, device, client, fd, pending)
                        if image is None:
                            return
                        pending = review(base, client, image, pending, directory)
                        if pending is None:
                            return
                        image = None
                        status(base, "starting")
            return


def main(base, device, directory):
    os.umask(0o077)
    error = "camera"
    try:
        import PIL.Image
        serve(base, device, directory)
    except ImportError:
        error = "pillow"
    except (OSError, ValueError, KeyError):
        pass
    finally:
        base.with_suffix(".sock").unlink(missing_ok=True)
        if base.with_suffix(".json").exists():
            status(base, "error", error)
        else:
            base.with_suffix(".status").unlink(missing_ok=True)


if __name__ == "__main__":
    main(Path(sys.argv[1]), sys.argv[2], sys.argv[3])
