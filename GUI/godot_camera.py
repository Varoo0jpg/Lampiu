"""Batch CCTV sintetis ARGUS v1. Koneksi hanya ke server Godot pada loopback."""
import json
import socket
import struct

import cv2
import numpy as np

LANES = ("Utara", "Timur", "Selatan", "Barat")
ADDRESS = ("127.0.0.1", 18765)


def sources():
    return {name: "godot://" + name for name in LANES}


def _exact(sock, size):
    data = bytearray()
    while len(data) < size:
        chunk = sock.recv(size - len(data))
        if not chunk:
            raise ConnectionError("ARGUS terputus")
        data.extend(chunk)
    return bytes(data)


def _block(sock, limit):
    size, = struct.unpack("!I", _exact(sock, 4))
    if not 0 < size <= limit:
        raise ValueError("Panjang blok ARGUS tidak valid")
    return _exact(sock, size)


class GodotCamera:
    """Satu permintaan per langkah YOLO, tanpa antrean frame kedaluwarsa."""

    def __init__(self):
        self.sock = None
        self.metadata = {}
        self.previous = None

    def close(self):
        if self.sock is not None:
            self.sock.close()
        self.sock = None
        self.metadata = {}
        self.previous = None

    def _send(self, message):
        line = json.dumps(message, separators=(",", ":"), allow_nan=False)
        self.sock.sendall(line.encode("ascii") + b"\n")

    def read(self):
        if self.sock is None:
            self.sock = socket.create_connection(ADDRESS, timeout=1.0)
            self.sock.settimeout(3.0)
        self._send({"get": 1})
        meta = json.loads(_block(self.sock, 2048))
        if (not isinstance(meta, dict) or meta.get("version") != 1
                or meta.get("lanes") != list(LANES)
                or type(meta.get("frame")) is not int
                or type(meta.get("revision")) is not int
                or meta.get("noise") not in (0, 1, 2, 3)):
            raise ValueError("Metadata kamera ARGUS tidak valid")
        if "signal" in meta:
            state = meta["signal"]
            if (not isinstance(state, dict) or state.get("arm") not in LANES
                    or state.get("phase") not in ("HIJAU", "KUNING", "ALL_RED")
                    or state.get("mode") not in ("fixed", "lampiu", "fallback")
                    or type(state.get("left")) is not int or not 0 <= state["left"] <= 40
                    or type(state.get("time")) not in (int, float) or not np.isfinite(state["time"])
                    or type(state.get("paused")) is not bool):
                raise ValueError("Status APILL ARGUS tidak valid")
        images = {}
        for lane in LANES:
            data = _block(self.sock, 1_000_000)
            img = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
            if img is None or img.shape != (360, 640, 3):
                raise ValueError("Resolusi kamera ARGUS harus 640x360")
            images[lane] = img
        self.metadata = meta
        reset = self.previous != meta["revision"]
        self.previous = meta["revision"]
        return images, reset

    def report(self, detections):
        self._send({"frame": self.metadata["frame"],
                    "revision": self.metadata["revision"],
                    "results": detections})
