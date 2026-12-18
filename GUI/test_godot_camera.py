"""Run 'python -m unittest discover -s GUI -p test_godot_camera.py'."""
import json
import struct
import unittest
from unittest.mock import patch

import cv2
import numpy as np

import godot_camera as camera


def block(data):
    return struct.pack("!I", len(data)) + data


def packet(frame=1, revision=0, noise=0, **kwargs):
    meta = dict(frame=frame, revision=revision, noise=noise, lanes=camera.LANES, version=1)
    meta.update(kwargs)
    data = block(json.dumps(meta).encode())
    for value in (10, 20, 30, 40):
        ok, buf = cv2.imencode(".jpg", np.full((360, 640, 3), value, np.uint8))
        assert ok
        data += block(buf.tobytes())
    return data


class Transport:
    def __init__(self, data):
        self.data = data
        self.written = []

    def recv(self, size):
        n = min(57, size)
        part, self.data = self.data[:n], self.data[n:]
        return part

    def sendall(self, line):
        self.written.append(json.loads(line))

    def close(self):
        pass


class TestGodotCamera(unittest.TestCase):
    def setUp(self):
        self.cam = camera.GodotCamera()
        self.addCleanup(self.cam.close)

    def test_batch_and_report(self):
        self.cam.sock = Transport(packet() + packet(2) + packet(3, 1, 3))
        imgs, reset = self.cam.read()
        self.assertTrue(reset)
        self.assertEqual(list(imgs), list(camera.LANES))
        self.assertEqual([int(img.mean()) for img in imgs.values()], [10, 20, 30, 40])
        self.assertFalse(self.cam.read()[1])
        self.assertTrue(self.cam.read()[1])
        self.assertEqual(self.cam.metadata["noise"], 3)
        result = {lane: dict(count=0, boxes=[], pcu=0.0) for lane in camera.LANES}
        self.cam.report(result)
        self.assertEqual(self.cam.sock.written, [{"get": 1}] * 3 +
                         [dict(frame=3, revision=1, results=result)])
        self.cam.close()
        self.assertFalse(self.cam.metadata)
        self.cam.sock = Transport(packet(4, 1, 3))
        self.assertTrue(self.cam.read()[1])

    def test_reject_invalid_or_incomplete_data(self):
        for data in [packet(lanes=camera.LANES[::-1]), packet(noise=4), packet(version=2),
                     packet(frame="a"), struct.pack("!I", 2049), struct.pack("!I", 0)]:
            self.cam.sock = Transport(data)
            with self.assertRaises(ValueError):
                self.cam.read()
        self.cam.sock = Transport(packet()[:-1])
        with self.assertRaises(ConnectionError):
            self.cam.read()
        self.assertFalse(self.cam.metadata)

    def test_bad_resolution(self):
        self.cam.sock = Transport(packet())
        with patch.object(cv2, "imdecode", return_value=np.zeros((12, 12, 3))):
            with self.assertRaises(ValueError):
                self.cam.read()

    def test_signal_and_plan(self):
        from smart_traffic_gui_100 import TrafficGUI
        state = dict(phase="HIJAU", arm="Utara", left=20, mode="lampiu", paused=False, time=10.25)
        self.cam.sock = Transport(packet(signal=state))
        self.cam.read()
        self.assertEqual(self.cam.metadata["signal"], state)
        with self.assertRaises(ValueError):
            self.cam.sock = Transport(packet(signal={"phase": "invalid"}))
            self.cam.read()
        for values in [(0, 0, 0, 0), (1, 99, 5, 3), (7, 3, 0, 0), (2.33, 2.33, 4, 6.66)]:
            plan = TrafficGUI.alokasi_dari_bobot(dict(zip(camera.LANES, values)))
            self.assertEqual(sum(plan.values()), 120)
            self.assertTrue(all(10 <= g <= 40 for g in plan.values()))


if __name__ == "__main__":
    unittest.main()
