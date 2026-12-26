import json, os, signal, sqlite3, subprocess, sys, tempfile, threading, time, unittest
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from stockvision_gateway import agent
from stockvision_gateway.agent import Box, Clock, Store

CAM = "00000000-0000-4000-8000-000000000001"


class Server:
    """Stands in for the Gastro Smart server. Remembers by event id, and loses some answers after it has stored the data."""
    def __init__(self, port=0, lose=0):
        me = self; self.events, self.received, self.outages, self.clips, self.states, self.lose, self.allowed = {}, 0, {}, {}, [], lose, True
        me.teach, me.taught, me.pictures = None, None, {}
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *a): pass
            def do_GET(self):
                body = me.pictures.get(self.path); self.send_response(200 if body else 404); self.end_headers(); self.wfile.write(body or b"")
            def do_POST(self):
                body = self.rfile.read(int(self.headers["content-length"]))
                if not me.allowed: self.send_response(401); self.end_headers(); return
                answer = {}
                if self.path.endswith("gateway-sync"):
                    data = json.loads(body); events = data.get("events", []); me.received += len(events)
                    results = [{"id": e["id"], "outcome": "duplicate" if e["id"] in me.events else "suspicious"} for e in events]
                    for e in events: me.events.setdefault(e["id"], e)
                    for o in data.get("outages", []): me.outages[o["id"]] = o
                    me.states += data.get("cameras", [])
                    if events and me.lose > 0: me.lose -= 1; self.connection.close(); return
                    me.taught = data.get("taught", me.taught)
                    answer = {**({"teach": me.teach["version"]} if me.teach else {}), "server_time": time.time(), "recordings": True, "cameras": [{"camera_id": CAM, "url": "rtsp://u:p@cam/1"}], "results": results}
                elif self.path.endswith("gateway-examples"): answer = me.teach
                else: me.clips[self.headers["x-activity-record-id"]] = body
                out = json.dumps(answer).encode(); self.send_response(200); self.send_header("content-length", str(len(out))); self.end_headers(); self.wfile.write(out)
        self.http = ThreadingHTTPServer(("127.0.0.1", port), Handler); self.port = self.http.server_port
        threading.Thread(target=self.http.serve_forever, daemon=True).start()
    def close(self): self.http.shutdown(); self.http.server_close()


def config(folder, port, **more):
    path = Path(folder) / "config.json"
    agent.write_private(path, json.dumps({"supabase_url": f"http://127.0.0.1:{port}", "gateway_id": "gw-1", "gateway_token": "t" * 40, "data_dir": str(Path(folder) / "data"), "segment_seconds": 2, "clip_seconds_around": 1, "min_free_gb": 0, **more}))
    return path


class PowerAndNetwork(unittest.TestCase):
    def test_nothing_is_lost_when_power_and_internet_fail(self):
        """Records and analyses offline, is killed like in a power cut, starts again with a clock that is three days wrong and still no internet,
        then the internet returns but the first answers get lost. Every file must have been analysed and every event must arrive once, with the right time."""
        with tempfile.TemporaryDirectory() as d:
            finder = Path(d) / "analyser.py"; finder.write_text('import json\nprint(json.dumps([{"type":"removed_unverified","offset_seconds":0.5,"confidence":0.9}]))')
            probe = Server(); port = probe.port; probe.close()                      # a port where nobody answers
            path = config(d, port, analyzer_command=[sys.executable, str(finder)]); data = Path(d) / "data"; data.mkdir()
            agent.write_private(data / "cameras.json", json.dumps({"cameras": {CAM: "rtsp://u:p@cam/1"}, "recordings": True}))
            def start(boot, shift=0): return subprocess.Popen([sys.executable, "-m", "tests.run_box", str(path)], env={**os.environ, "BOOT": boot, "SHIFT": str(shift)}, start_new_session=True, stdout=subprocess.DEVNULL)
            def cut(p): os.killpg(p.pid, signal.SIGKILL); p.wait()
            began = time.time(); box = start("aaaaaaaaaaaa"); time.sleep(12); cut(box); dark_from = time.time(); time.sleep(4)
            dark_to = time.time(); box = start("bbbbbbbbbbbb", -3 * 86400)
            try:
                time.sleep(10); offline = [json.loads(b) for b, in sqlite3.connect(data / "state.sqlite").execute("select body from events")]
                self.assertGreaterEqual(len(offline), 6, "analysed without internet, before and after the cut")
                server = Server(port, lose=2); deadline = time.time() + 60
                try:
                    while time.time() < deadline and (len(server.clips) < 6 or len(server.outages) < 2): time.sleep(0.5)
                    seen = dict(server.events)
                    self.assertGreaterEqual(len(seen), len(offline)); self.assertGreater(server.received, len(seen), "answers were lost, so some were sent twice")
                    times = sorted(datetime.fromisoformat(e["at"]).timestamp() for e in seen.values())
                    self.assertTrue(all(began - 1 < t < time.time() for t in times), "real times, although the clock was wrong")
                    before = [t for t in times if t < dark_from + 1]; after = [t for t in times if t > dark_to - 1]
                    self.assertEqual(len(before) + len(after), len(times), "nothing is dated into the dark minutes")
                    self.assertGreaterEqual(len(before), 3); self.assertGreaterEqual(len(after), 3)
                    self.assertLess(max(b - a for a, b in zip(after, after[1:])), 3.5, "no gaps while the box had power")
                    self.assertEqual({o["kind"] for o in server.outages.values()}, {"power", "network"})
                    power = next(o for o in server.outages.values() if o["kind"] == "power")
                    self.assertAlmostEqual(datetime.fromisoformat(power["from"]).timestamp(), dark_from, delta=4); self.assertAlmostEqual(datetime.fromisoformat(power["to"]).timestamp(), dark_to, delta=6.5)
                    self.assertGreaterEqual(len(server.clips), 6)
                    clip = Path(d) / "x.mp4"; clip.write_bytes(next(iter(server.clips.values()))); self.assertGreater(agent.length_of(clip), 0.5)
                    self.assertIn("online", {s["state"] for s in server.states})
                finally: server.close()
            finally: cut(box)


class Parts(unittest.TestCase):
    def box(self, d, port=9, **more): b = Box(agent.load_config(config(d, port, **more))); b.video.mkdir(parents=True, exist_ok=True); return b

    def segment(self, box, age, name="a", analysed=1):
        folder = box.video / CAM; folder.mkdir(exist_ok=True); f = folder / f"{box.clock.boot}-{name}.ts"; f.write_bytes(b"x")
        at = box.clock.since_boot() - age; box.store.run("insert into segments(path,camera,boot,begun,ended,analysed) values(?,?,?,?,?,?)", str(f), CAM, box.clock.boot, at - 20, at, analysed); return f

    def test_48_hours_are_the_limit(self):
        with tempfile.TemporaryDirectory() as d:
            box = self.box(d); box.clock.synced(time.time()); old, new = self.segment(box, 48 * 3600 + 5, "a"), self.segment(box, 47 * 3600, "b")
            box.store.run("insert into events values('e',?,?,?,'{}')", CAM, box.clock.boot, box.clock.since_boot() - 49 * 3600)
            box.clean(); self.assertFalse(old.exists()); self.assertTrue(new.exists()); self.assertEqual(box.store.all("select * from events"), [])

    def test_a_clock_in_the_future_deletes_nothing(self):
        with tempfile.TemporaryDirectory() as d:
            store = Store(Path(d)); Clock(store, "a", lambda: 100.0, lambda: 1_000_000.0)
            wrong = Clock(store, "b", lambda: 5.0, lambda: 9_000_000.0); self.assertFalse(wrong.trusted())
            wrong.synced(1_000_300.0); self.assertTrue(wrong.trusted()); self.assertAlmostEqual(wrong.now(), 1_000_300.0)
            past = Clock(store, "c", lambda: 5.0, lambda: 10.0); self.assertGreaterEqual(past.now(), 1_000_300.0, "time never goes back")

    def test_full_disk_drops_analysed_files_first(self):
        with tempfile.TemporaryDirectory() as d:
            box = self.box(d, min_free_gb=1); waiting, done = self.segment(box, 900, "a", 0), self.segment(box, 100, "b", 1); free = iter([0, 5e9, 5e9])
            real, agent.shutil.disk_usage = agent.shutil.disk_usage, lambda p: type("U", (), {"free": next(free)})
            try: box.clean()
            finally: agent.shutil.disk_usage = real
            self.assertTrue(waiting.exists()); self.assertFalse(done.exists())

    def test_a_removed_box_stops_and_forgets_the_camera_passwords(self):
        with tempfile.TemporaryDirectory() as d:
            server = Server(); box = self.box(d, server.port); box.send_step(); self.assertTrue(box.cache.exists()); self.assertEqual(box.cache.stat().st_mode & 0o077, 0)
            server.allowed = False; box.synced_at = 0; box.stopping.wait = lambda s: box.stopping.set(); box.loop("send", lambda: box.sync(), lambda _: 0)
            self.assertEqual(box.cameras, {}); self.assertFalse(box.cache.exists()); server.close()

    def test_a_broken_analyser_never_stops_the_box(self):
        with tempfile.TemporaryDirectory() as d:
            box = self.box(d, analyzer_command=["false"]); self.segment(box, 10, analysed=0)
            for _ in range(3): self.assertFalse(box.analyse_step())
            self.assertEqual(box.store.all("select analysed from segments"), [(2,)])

    def test_pictures_of_products_come_change_and_go(self):
        with tempfile.TemporaryDirectory() as d:
            server = Server(); box = self.box(d, server.port, models_dir=d); link = lambda n: f"http://127.0.0.1:{server.port}/{n}"; ids = [f"00000000-0000-4000-8000-00000000000{n}" for n in range(3)]
            product = lambda *n: [{"item": "i", "name": "Cola", "pictures": [{"id": ids[k], "state": "full", "url": link(k)} for k in n]}]
            server.pictures = {"/0": b"a", "/1": b"b"}; server.teach = {"version": "v1", "stable_ms": 3000, "products": product(0, 1)}
            box.send_step(); box.sync(); files = lambda: {f.stem for f in (box.root / "examples").glob("*.jpg")}
            self.assertEqual(files(), {ids[0], ids[1]}); self.assertIn("Cola", (box.root / "examples.json").read_text()); self.assertNotIn("http", (box.root / "examples.json").read_text())
            server.teach = {"version": "v2", "stable_ms": 3000, "products": product(1, 2)}; box.sync()             # the third picture cannot be loaded: nothing changes
            self.assertEqual(files(), {ids[0], ids[1]}); self.assertEqual(box.store.get("taught"), "v1")
            server.pictures["/2"] = b"c"; box.sync(); self.assertEqual(files(), {ids[1], ids[2]}); self.assertEqual(box.store.get("taught"), "v2")
            import hashlib
            net = lambda data, n: {"sha": hashlib.sha256(data).hexdigest(), "url": link(n)}; server.pictures["/9"] = b"network"
            server.teach = {"version": "v3", "stable_ms": 3000, "products": product(1, 2), "model": net(b"another", 9)}; box.sync(); self.assertEqual(box.store.get("taught"), "v2", "a damaged network is not used"); self.assertFalse(list(box.root.glob("network-*")))
            server.teach = {"version": "v3", "stable_ms": 3000, "products": product(1, 2), "model": net(b"network", 9)}; box.sync(); self.assertEqual(box.store.get("taught"), "v3"); self.assertIn(net(b"network", 9)["sha"], (box.root / "examples.json").read_text())
            (box.root / "network-old.onnx").write_bytes(b"x"); (box.root / "knowledge.json").write_text(json.dumps({"network": net(b"network", 9)["sha"]})); box.forget_networks(); self.assertEqual([f.name for f in box.root.glob("network-*")], [f"network-{net(b'network', 9)['sha']}.onnx"])
            server.teach = {"version": "none", "stable_ms": 3000, "products": []}; box.sync(); self.assertEqual(files(), set()); self.assertFalse((box.root / "examples.json").exists()); server.close()

    def test_the_recogniser_learns_first_and_old_hours_are_not_counted(self):
        with tempfile.TemporaryDirectory() as d:
            box = self.box(d); self.segment(box, 10, "a", 0); self.assertFalse(box.analyse_step()); self.assertEqual(box.store.all("select analysed from segments"), [(1,)], "nothing taught: not counted later either")
            told = Path(d) / "calls"; fake = Path(d) / "fake.py"
            fake.write_text(f"import sys\nopen({str(told)!r}, 'a').write(' '.join(sys.argv[1:]) + '\\n')\nprint('[]')")
            box.own_analyser = lambda: [sys.executable, str(fake), "-", "DATA", "MODELS"]; box.store.put("taught", "v1"); f = self.segment(box, 5, "b", 0)
            self.assertTrue(box.analyse_step()); self.assertFalse(box.analyse_step()); first, second = told.read_text().splitlines()
            self.assertEqual(first, "- --learn DATA MODELS"); self.assertTrue(second.startswith(f"- DATA MODELS {f} {CAM} {box.clock.boot} ")); self.assertEqual(box.store.get("looked_at"), "v1")

    def test_a_damaged_database_is_replaced(self):
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "state.sqlite").write_bytes(b"not a database" * 500); self.assertIsNone(Store(Path(d)).get("x"))


if __name__ == "__main__": unittest.main()
