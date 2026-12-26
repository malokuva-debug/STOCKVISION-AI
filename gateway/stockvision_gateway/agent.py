"""Gastro Smart camera box: records at the venue first, talks to the internet second.

Recording and analysis never wait for the network. What they produce goes into a small database on disk that survives a power cut, and is sent
when there is a connection: events first, then the video clips that belong to them. Sending twice is harmless, forgetting is not allowed:
a row is only deleted after the server has answered for it. Nothing is kept longer than 48 hours.
"""
from __future__ import annotations
import hashlib
import fcntl, importlib.util, json, os, re, shutil, socket, sqlite3, subprocess, sys, threading, time, urllib.error, urllib.request, uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable

VERSION = "0.8.0"
KEEP_SECONDS = 48 * 3600
OUTAGE_SECONDS = 60                                                  # shorter interruptions are not worth a message
SPACE = uuid.UUID("5f0c1f56-3a0b-4c0e-9a53-6a7f5f0b7a11")          # event ids are computed, so analysing a file again gives the same ids


def log(*words: Any) -> None: print(*words, flush=True)
def iso(t: float) -> str: return datetime.fromtimestamp(t, timezone.utc).isoformat()
def boottime() -> float: return time.clock_gettime(time.CLOCK_BOOTTIME)
def boot_id() -> str: return Path("/proc/sys/kernel/random/boot_id").read_text().strip().replace("-", "")[:12]


def write_private(path: Path, text: str) -> None:
    temporary = path.with_suffix(".tmp")
    with os.fdopen(os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        f.write(text); f.flush(); os.fsync(f.fileno())
    os.replace(temporary, path)


def load_config(path: Path) -> dict[str, Any]:
    if path.stat().st_mode & 0o077: raise PermissionError("the config file must be private (chmod 600)")
    config = json.loads(path.read_text())
    if any(not config.get(k) for k in ("supabase_url", "gateway_id", "gateway_token", "data_dir")): raise ValueError("config needs supabase_url, gateway_id, gateway_token and data_dir")
    return config


class Store:
    """The memory of the box. FULL sync: when a write returns, it is on the disk, also if the power goes the next moment."""
    def __init__(self, folder: Path):
        folder.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.lock = threading.RLock()
        path = folder / "state.sqlite"
        try: self._open(path)
        except sqlite3.DatabaseError:                  # damaged disk: start fresh, the recordings themselves are found again on disk
            log("state database damaged, starting a new one")
            for extra in ("", "-wal", "-shm"): Path(str(path) + extra).unlink(missing_ok=True)
            self._open(path)

    def _open(self, path: Path) -> None:
        self.db = sqlite3.connect(path, check_same_thread=False, isolation_level=None)
        self.db.execute("pragma journal_mode=wal"); self.db.execute("pragma synchronous=full")
        if self.db.execute("pragma quick_check").fetchone()[0] != "ok": raise sqlite3.DatabaseError("damaged")
        self.db.executescript("""
            create table if not exists meta(k text primary key, v text not null);
            create table if not exists segments(path text primary key, camera text not null, boot text not null, begun real not null, ended real not null, analysed int not null default 0, tries int not null default 0);
            create table if not exists events(id text primary key, camera text not null, boot text not null, at real not null, body text not null);
            create table if not exists clips(id text primary key, camera text not null, at real not null, tries int not null default 0, next real not null default 0);
            create table if not exists outages(id text primary key, kind text not null, begun real not null, ended real not null);""")

    def all(self, sql: str, *args: Any) -> list[tuple]:
        with self.lock: return self.db.execute(sql, args).fetchall()
    def run(self, sql: str, *args: Any) -> None:
        with self.lock: self.db.execute(sql, args)
    def together(self, *statements: tuple) -> None:
        with self.lock:
            self.db.execute("begin immediate")
            try:
                for sql, *args in statements: self.db.execute(sql, args)
                self.db.execute("commit")
            except BaseException: self.db.execute("rollback"); raise
    def get(self, key: str, default: Any = None) -> Any:
        row = self.all("select v from meta where k = ?", key)
        return json.loads(row[0][0]) if row else default
    def put(self, key: str, value: Any) -> None: self.run("insert into meta values(?,?) on conflict(k) do update set v = excluded.v", key, json.dumps(value))


class Clock:
    """A small computer without a battery clock wakes up with the wrong time after a power cut. So moments are remembered as "seconds since this
    start of the machine" and turned into real time with the server's clock, also for what was recorded before the connection came back."""
    def __init__(self, store: Store, boot: str | None = None, since_boot: Callable[[], float] = boottime, wall: Callable[[], float] = time.time):
        self.store, self.boot, self.since_boot, self.wall = store, boot or boot_id(), since_boot, wall
        self.offsets: dict[str, dict[str, float]] = store.get("boots", {})
        self.floor = self.first_floor = store.get("last_time", 0.0)                    # real time never goes back behind this
        self.tick()

    def tick(self) -> None:
        b = self.offsets.setdefault(self.boot, {})
        if "server" not in b:
            guess = self.wall() - self.since_boot()
            b["guess"] = guess if self.wall() >= self.floor else max(b.get("guess", 0.0), self.floor - self.since_boot())
        if len(self.offsets) > 50: self.offsets = {k: self.offsets[k] for k in list(self.offsets)[-50:]}
        self.store.put("boots", self.offsets); self.store.put("last_time", self.now())

    def trusted(self) -> bool:
        """False in the first hour after a start that claims to be days later, until the server has confirmed the time."""
        return "server" in self.offsets[self.boot] or not self.first_floor or self.now() - self.first_floor < KEEP_SECONDS or self.since_boot() > 3600
    def synced(self, server_time: float) -> None: self.offsets[self.boot]["server"] = server_time - self.since_boot(); self.tick()
    def real(self, boot: str, moment: float) -> float:
        b = self.offsets.get(boot, {})
        return moment + b.get("server", b.get("guess", self.wall() - self.since_boot()))
    def now(self) -> float: return self.real(self.boot, self.since_boot())


# ----- recording -----

def record_command(url: str, pattern: str, seconds: int) -> list[str]:
    # No sound. Copies the camera's own picture data: cheap for the CPU. .ts files stay playable when the power goes in the middle of one.
    return ["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-rtsp_transport", "tcp", "-i", url, "-map", "0:v:0", "-an", "-c", "copy",
            "-f", "segment", "-segment_format", "mpegts", "-segment_time", str(seconds), "-reset_timestamps", "1", pattern]


class Recorder:
    def __init__(self, camera: str, url: str, folder: Path, seconds: int, clock: Clock):
        self.camera, self.url, self.folder, self.seconds, self.clock = camera, url, folder / camera, seconds, clock
        self.folder.mkdir(parents=True, exist_ok=True)
        self.process: subprocess.Popen | None = None
        self.prefix = "none"
        self.state, self.error = "connecting", None
        self.wait, self.not_before, self.size, self.moved = 2.0, 0.0, (None, 0), 0.0
        self.good_since: float | None = None

    def newest(self) -> Path | None: return max(self.folder.glob(self.prefix + "*.ts"), key=lambda p: p.name, default=None)

    def step(self) -> None:
        now = self.clock.since_boot()
        if self.process is None:
            if now < self.not_before: return
            # name sorts by time within a start of the machine and is unique across them
            self.prefix = f"{self.clock.boot}-{int(now * 10):012d}-"
            pattern = str(self.folder / (self.prefix + "%06d.ts"))
            self.process = subprocess.Popen(record_command(self.url, pattern, self.seconds), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            self.moved, self.size, self.good_since = now, (None, 0), None
            return
        file = self.newest(); size = (file, file.stat().st_size if file else 0)
        if size != self.size: self.size, self.moved = size, now
        if self.process.poll() is not None: self.failed("STREAM_ENDED", now)
        elif now - self.moved > 25: self.failed("NO_PICTURES", now)
        elif file and (self.size[1] > 0 or not file.name.endswith("-000000.ts")) and now - self.moved < 15:       # something arrived, and lately
            self.good_since = self.good_since or now; self.state, self.error = "online", None
            if now - self.good_since > 60: self.wait = 2.0

    def failed(self, error: str, now: float) -> None:
        self.stop(); self.state, self.error = "offline", error
        self.not_before = now + self.wait; self.wait = min(30.0, self.wait * 2)

    def stop(self) -> None:
        if self.process is None: return
        self.process.terminate()
        try: self.process.wait(8)
        except subprocess.TimeoutExpired: self.process.kill(); self.process.wait()
        self.process = None


def length_of(file: Path) -> float | None:
    try: return float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(file)], capture_output=True, text=True, timeout=20).stdout.strip())
    except (ValueError, OSError, subprocess.SubprocessError): return None


class Box:
    def __init__(self, config: dict[str, Any]):
        self.config = config
        self.root = Path(config["data_dir"]); self.video = self.root / "video"
        self.store = Store(self.root); self.clock = Clock(self.store)
        self.seconds = int(config.get("segment_seconds", 20))
        self.recorders: dict[str, Recorder] = {}
        self.cameras: dict[str, str] = {}; self.recordings = True
        self.cache = self.root / "cameras.json"
        self.offline_since: float | None = None                      # seconds since machine start
        self.alive: dict[str, float] = {}
        self.synced_at: float | None = None
        self.stopping = threading.Event()
        self.learn_after = 0.0
        try:                                                         # power is back, the internet maybe not: record with the last known cameras
            saved = json.loads(self.cache.read_text()); self.cameras, self.recordings = saved["cameras"], saved["recordings"]
        except (OSError, ValueError, KeyError): pass
        last = self.store.get("alive")
        if last and last["boot"] != self.clock.boot: self.store.put("power_cuts", self.store.get("power_cuts", []) + [{"from": last, "to": {"boot": self.clock.boot, "at": self.clock.since_boot()}}])

    # --- 1. record: needs nothing but the cameras ---

    def record_step(self) -> None:
        for camera, recorder in list(self.recorders.items()):
            if self.cameras.get(camera) != recorder.url: recorder.stop(); del self.recorders[camera]
        for camera, url in self.cameras.items():
            if camera not in self.recorders: self.recorders[camera] = Recorder(camera, url, self.video, self.seconds, self.clock)
            try: self.recorders[camera].step()
            except OSError as error: log("recorder", camera, type(error).__name__)
        self.collect()
        self.store.put("alive", {"boot": self.clock.boot, "at": self.clock.since_boot()})

    def collect(self) -> None:
        """Notes every finished file, also those left behind by a power cut."""
        known = {row[0] for row in self.store.all("select path from segments")}
        for folder in (p for p in self.video.glob("*") if p.is_dir()):
            recorder = self.recorders.get(folder.name)
            files = sorted(folder.glob("*.ts"))
            busy = recorder.newest() if recorder and recorder.process else None
            for file in files:
                if str(file) in known or file == busy: continue
                length = length_of(file) if file.stat().st_size else None
                if not length: file.unlink(missing_ok=True); continue          # nothing playable in it
                boot = file.name.split("-")[0]
                with open(file, "rb") as f: os.fsync(f.fileno())
                changed = file.stat().st_mtime
                if boot == self.clock.boot: ended = min(self.clock.since_boot(), self.clock.since_boot() - (self.clock.wall() - changed))
                else: ended = changed - self.clock.offsets.get(boot, {}).get("guess", 0.0)
                before = self.store.all("select max(ended) from segments where camera = ? and boot = ?", folder.name, boot)[0][0]
                begun = max(ended - length, before or 0.0)                   # the clock may have jumped while this file was written
                self.store.run("insert or ignore into segments(path, camera, boot, begun, ended) values(?,?,?,?,?)", str(file), folder.name, boot, begun, max(ended, begun))

    def clean(self) -> None:
        now = self.clock.now()
        rows = [(path, analysed, self.clock.real(boot, ended)) for path, analysed, boot, ended in self.store.all("select path, analysed, boot, ended from segments")]
        if not self.clock.trusted(): return                          # a wrong clock must not delete good recordings
        old = [r for r in rows if r[2] < now - KEEP_SECONDS]
        for path, _, _ in old: self.forget(path)
        limit = float(self.config.get("min_free_gb", 5)) * 1e9
        for path, _, _ in sorted((r for r in rows if r not in old), key=lambda r: (r[1] == 0, r[2])):       # full disk: oldest first, unanalysed last
            if shutil.disk_usage(self.video).free >= limit: break
            self.forget(path)
        for name, boot, at in self.store.all("select id, boot, at from events"):
            if self.clock.real(boot, at) < now - KEEP_SECONDS: self.store.run("delete from events where id = ?", name)
        self.store.run("delete from clips where at < ?", now - KEEP_SECONDS)
        self.store.run("delete from outages where ended < ?", now - KEEP_SECONDS)

    def forget(self, path: str) -> None: Path(path).unlink(missing_ok=True); self.store.run("delete from segments where path = ?", path)

    # --- 2. analyse: on this computer, so it also works without internet ---

    def analyse_step(self) -> bool:
        """One file, oldest first. The analyser is a separate program: it gets the file and prints a JSON list of events."""
        command = self.config.get("analyzer_command") or self.own_analyser()
        if command is None: self.store.run("update segments set analysed = 1 where analysed = 0")          # nothing is taught: do not count old hours as soon as the first product is
        if command and not self.config.get("analyzer_command") and (self.store.get("looked_at") != self.store.get("taught") or self.store.get("looked_with") != VERSION):
            # new pictures: look at them once. Recording goes on, the files wait. A few minutes for many products.
            if time.monotonic() < self.learn_after: return False
            version, self.learn_after = self.store.get("taught"), time.monotonic() + 300                       # after a failure try again, but not all the time
            subprocess.run([*command[:3], "--learn", *command[3:]], check=True, timeout=7200, stdin=subprocess.DEVNULL); self.store.put("looked_at", version); self.store.put("looked_with", VERSION); self.forget_networks(); self.learn_after = 0.0; log("pictures learned")
        row = self.store.all("select path, camera, boot, begun, tries from segments where analysed = 0 order by rowid limit 1") if command else []
        if not row: return False
        path, camera, boot, begun, tries = row[0]
        try:
            extra = [] if self.config.get("analyzer_command") else [boot, repr(begun)]
            done = subprocess.run([*command, path, camera, *extra], capture_output=True, text=True, timeout=float(self.config.get("analyzer_timeout", 300)), check=True)
            found = json.loads(done.stdout or "[]")
            statements = []
            for e in found:
                offset = float(e["offset_seconds"])
                body = {"type": str(e["type"]), "confidence": float(e["confidence"]), "item": e.get("item"), "track": e.get("track"), "fill": e.get("fill", "unknown"), "stable_ms": int(e.get("stable_ms", 0))}
                name = str(uuid.uuid5(SPACE, "|".join((camera, Path(path).name, f"{offset:.3f}", body["type"], str(body["track"])))))
                statements.append(("insert or ignore into events values(?,?,?,?,?)", name, camera, boot, begun + offset, json.dumps(body)))
        except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
            log("analysis failed:", type(error).__name__)
            self.store.run("update segments set tries = tries + 1, analysed = ? where path = ?", 2 if tries >= 2 or not Path(path).exists() else 0, path)
            return False
        self.store.together(*statements, ("update segments set analysed = 1 where path = ?", path))      # both or neither
        return True

    def own_analyser(self) -> list[str] | None:
        """The recogniser that comes with the box: when its models are installed and at least one product has pictures."""
        models = Path(self.config.get("models_dir", "/opt/stockvision/models"))
        if not (self.root / "examples.json").exists() or not all((models / m).exists() for m in ("detector.onnx", "features.onnx")) or not importlib.util.find_spec("cv2"): return None
        return [sys.executable, "-m", "stockvision_gateway.recognise", str(self.root), str(models)]

    def quality(self) -> dict[str, Any]:
        """How well the box recognises each product, measured by itself after learning."""
        try: return json.loads((self.root / "quality.json").read_text())
        except (OSError, ValueError): return {}

    def learn(self, version: str) -> None:
        """Gets the pictures of the products when somebody changed them in the app. Until all are here the old ones stay in use."""
        listing = self.root / "examples.json"
        if version == self.store.get("taught", "none"): return
        answer = self.call("gateway-examples", b"{}", timeout=60)
        network = answer.pop("model", None) or {}
        if network.get("sha"): answer["network"] = self.load_network(str(network["sha"]), str(network.get("url") or ""))
        folder = self.root / "examples"; folder.mkdir(exist_ok=True, mode=0o700); wanted = set()
        for product in answer["products"]:
            for picture in product["pictures"]:
                name = str(uuid.UUID(picture["id"])) + ".jpg"; url = picture.pop("url", None)
                if not (folder / name).exists():
                    if not url: continue                              # the file is gone on the server
                    if not re.match(r"https?://", url): raise ValueError("strange link")
                    with urllib.request.urlopen(url, timeout=60) as r: data = r.read(8_000_001)
                    if len(data) > 8_000_000: continue
                    (folder / name).with_suffix(".tmp").write_bytes(data); os.replace((folder / name).with_suffix(".tmp"), folder / name)
                wanted.add(name)
            product["pictures"] = [p for p in product["pictures"] if str(uuid.UUID(p["id"])) + ".jpg" in wanted]
        if wanted: write_private(listing, json.dumps(answer))
        else: listing.unlink(missing_ok=True); (self.root / "quality.json").unlink(missing_ok=True)
        for f in folder.glob("*"):
            if f.name not in wanted: f.unlink(missing_ok=True)
        self.store.put("taught", answer["version"]); log("products taught:", len(answer["products"]))

    def load_network(self, sha: str, url: str) -> str:
        """The network trained from the default dataset. The name says what must be in it; anything else is thrown away."""
        if not re.fullmatch(r"[0-9a-f]{64}", sha): raise ValueError("strange network")
        file = self.root / f"network-{sha}.onnx"
        if not file.exists():
            if not re.match(r"https?://", url): raise ValueError("strange link")
            with urllib.request.urlopen(url, timeout=300) as r: data = r.read(60_000_001)
            if hashlib.sha256(data).hexdigest() != sha: raise ValueError("damaged network")
            file.with_suffix(".tmp").write_bytes(data); os.replace(file.with_suffix(".tmp"), file); log("trained network loaded")
        return sha

    def forget_networks(self) -> None:
        """After learning only the newest is needed."""
        try: keep = json.loads((self.root / "knowledge.json").read_text()).get("network")
        except (OSError, ValueError): return
        for f in self.root.glob("network-*.onnx"):
            if f.name != f"network-{keep}.onnx": f.unlink(missing_ok=True)

    def try_to_learn(self, answer: dict[str, Any]) -> None:
        if "teach" not in answer: return
        try: self.learn(str(answer["teach"]))
        except (OSError, ValueError, KeyError, TypeError) as error: log("pictures not loaded yet:", type(error).__name__)      # again at the next contact; everything else goes on

    # --- 3. send: whenever there is a connection ---

    def call(self, function: str, body: bytes | None = None, headers: dict[str, str] | None = None, timeout: float = 20) -> dict[str, Any]:
        request = urllib.request.Request(self.config["supabase_url"].rstrip("/") + "/functions/v1/" + function, data=body, method="GET" if body is None else "POST",
            headers={"content-type": "application/json", "x-camera-gateway-token": self.config["gateway_token"], "x-gateway-id": self.config["gateway_id"], "x-gateway-version": VERSION, **(headers or {})})
        with urllib.request.urlopen(request, timeout=timeout) as response: return json.loads(response.read() or b"{}")

    def apply(self, answer: dict[str, Any]) -> None:
        self.clock.synced(float(answer["server_time"]))
        cameras = {str(uuid.UUID(c["camera_id"])): c["url"] for c in answer["cameras"] if str(c["url"]).startswith(("rtsp://", "rtsps://"))}
        if (cameras, answer["recordings"]) != (self.cameras, self.recordings) or not self.cache.exists():
            write_private(self.cache, json.dumps({"cameras": cameras, "recordings": answer["recordings"]}))
        self.cameras, self.recordings = cameras, bool(answer["recordings"])

    def back_online(self) -> None:
        cuts = self.store.get("power_cuts", [])
        statements: list[tuple] = []
        def outage(kind: str, begun: float, ended: float) -> None:
            if ended - begun >= OUTAGE_SECONDS: statements.append(("insert or ignore into outages values(?,?,?,?)", str(uuid.uuid5(SPACE, f"{kind}|{begun:.0f}|{self.config['gateway_id']}")), kind, begun, ended))
        for cut in cuts: outage("power", self.clock.real(cut["from"]["boot"], cut["from"]["at"]), self.clock.real(cut["to"]["boot"], cut["to"]["at"]))
        if cuts: statements.append(("delete from meta where k = 'power_cuts'",))
        if self.offline_since is not None: outage("network", self.clock.real(self.clock.boot, self.offline_since), self.clock.now())
        if statements: self.store.together(*statements)
        self.offline_since = None

    def sync(self) -> int:
        """Everything in one call. Returns how many events the server answered for."""
        self.synced_at = time.monotonic()
        states = [{"camera_id": c, "state": r.state, "error": r.error} for c, r in list(self.recorders.items())]
        events = self.store.all("select id, camera, boot, at, body from events")
        events = sorted(({"id": i, "camera_id": c, "at": iso(self.clock.real(b, t)), **json.loads(body)} for i, c, b, t, body in events), key=lambda e: e["at"])[:100]
        outages = [{"id": i, "kind": k, "from": iso(a), "to": iso(b)} for i, k, a, b in self.store.all("select id, kind, begun, ended from outages limit 100")]
        answer = self.call("gateway-sync", json.dumps({"events": events, "outages": outages, "cameras": states, "taught": self.store.get("looked_at", "none") if self.own_analyser() else "none", "quality": self.quality()}).encode(), timeout=60)
        self.apply(answer); self.back_online()
        results = {r["id"]: r for r in answer["results"]}
        statements: list[tuple] = [("delete from outages where id = ?", o["id"]) for o in outages]
        for e in events:
            if e["id"] not in results: continue                     # no answer, no delete
            if results[e["id"]]["outcome"] in ("confirmed_sale", "suspicious", "action_required"):
                statements.append(("insert or ignore into clips(id, camera, at) values(?,?,?)", e["id"], e["camera_id"], datetime.fromisoformat(e["at"]).timestamp()))
            statements.append(("delete from events where id = ?", e["id"]))
        self.store.together(*statements)
        self.try_to_learn(answer)
        return sum(e["id"] in results for e in events)

    def send_clip(self) -> bool:
        now = self.clock.now()
        row = self.store.all("select id, camera, at, tries from clips where next <= ? order by at limit 1", now)
        if not row: return False
        activity, camera, at, tries = row[0]
        if not self.recordings: self.store.run("delete from clips where id = ?", activity); return True
        around = float(self.config.get("clip_seconds_around", 15))
        clip = self.root / "clip.mp4"
        span = self.cut_clip(camera, at - around, at + around, clip)
        later = lambda: self.store.run("update clips set tries = tries + 1, next = ? where id = ?", now + min(600, 20 * 2 ** tries), activity)
        if span is None:
            if now - at > 600: self.store.run("delete from clips where id = ?", activity)         # no pictures exist from that moment
            else: later()
            return True
        try:
            self.call("camera-recording-ingest", clip.read_bytes(), {"content-type": "video/mp4", "x-camera-id": camera, "x-segment-id": str(uuid.uuid5(SPACE, "clip|" + activity)), "x-started-at": iso(span[0]), "x-ended-at": iso(span[1]),
                "x-activity-record-id": activity, "x-recording-kind": "event_clip"}, timeout=180)
            self.store.run("delete from clips where id = ?", activity)
        except urllib.error.HTTPError as error:
            if error.code in (400, 403, 413): log("clip refused:", error.code); self.store.run("delete from clips where id = ?", activity)
            else: later()
        except OSError: later(); raise
        finally: clip.unlink(missing_ok=True)
        return True

    def cut_clip(self, camera: str, begin: float, end: float, target: Path) -> tuple[float, float] | None:
        parts = sorted((self.clock.real(b, s), self.clock.real(b, e), p) for p, b, s, e in self.store.all("select path, boot, begun, ended from segments where camera = ?", camera))
        parts = [p for p in parts if p[1] > begin and p[0] < end and Path(p[2]).exists()]
        if not parts or (parts[-1][1] < end and self.clock.now() - end < 90): return None                        # the end is still being recorded
        listing = target.with_suffix(".txt"); listing.write_text("".join(f"file '{Path(p).resolve()}'\n" for _, _, p in parts))
        start = max(begin, parts[0][0]); length = min(end, parts[-1][1]) - start
        try:
            subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", str(listing), "-ss", f"{start - parts[0][0]:.2f}", "-t", f"{length:.2f}", "-an", "-vf", "scale='min(1280,iw)':-2",
                            "-c:v", "libx264", "-preset", "veryfast", "-crf", "26", "-pix_fmt", "yuv420p", "-movflags", "+faststart", "-y", str(target)], check=True, timeout=180, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except (OSError, subprocess.SubprocessError): return None
        finally: listing.unlink(missing_ok=True)
        return (start, start + length) if target.exists() and target.stat().st_size else None

    def send_step(self) -> None:
        """New events leave within seconds. With nothing to say the box reports every 45 seconds."""
        if self.synced_at is None:                                  # first contact: get the real time before any event is dated with it
            self.apply(self.call("gateway-sync", b"{}")); self.back_online()
        elif self.offline_since is None and not self.store.all("select 1 from events limit 1") and time.monotonic() - self.synced_at < 45: self.send_clip(); return
        while self.sync() == 100: pass
        until = time.monotonic() + 25                                # then clips, but look after events again soon
        while time.monotonic() < until and self.send_clip():
            if self.store.all("select 1 from events limit 1"): break

    # --- running ---

    def loop(self, name: str, step: Callable[[], Any], pause: Callable[[Any], float]) -> None:
        while not self.stopping.is_set():
            result = None
            try: result = step()
            except urllib.error.HTTPError as error:
                log(name, "HTTP", error.code)
                if error.code == 401 and name == "send": self.cameras = {}; self.cache.unlink(missing_ok=True)       # this box was removed in the app
            except OSError as error:
                if name == "send" and self.offline_since is None: self.offline_since = self.clock.since_boot(); log("offline:", type(error).__name__, "- recording goes on")
                elif name != "send": log(name, type(error).__name__, error)
            except Exception as error: log(name, "failed:", type(error).__name__, error)
            self.alive[name] = time.monotonic()
            self.stopping.wait(pause(result))

    def run(self) -> None:
        self.video.mkdir(parents=True, exist_ok=True)
        lock = open(self.root / "lock", "w"); fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)                          # never two at once
        self.clean()
        for name, step, pause in (("record", self.record_step, lambda _: 2), ("analyse", self.analyse_step, lambda more: 0 if more else 3), ("send", self.send_step, lambda _: 3 if self.offline_since is None else 10), ("clean", lambda: (self.clock.tick(), self.clean()), lambda _: 30)):
            self.alive[name] = time.monotonic(); threading.Thread(target=self.loop, args=(name, step, pause), daemon=True).start()
        log("Gastro Smart camera box", VERSION, "- recognition", "ready" if self.config.get("analyzer_command") or self.own_analyser() else "waits for products with pictures")
        notify("READY=1")
        while True:                                                  # systemd restarts the box when this stops, for example because recording hangs
            time.sleep(10)
            if time.monotonic() - self.alive["record"] < 120: notify("WATCHDOG=1")


def notify(text: str) -> None:
    address = os.environ.get("NOTIFY_SOCKET")
    if not address: return
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as s: s.sendto(text.encode(), "\0" + address[1:] if address.startswith("@") else address)


if __name__ == "__main__":
    Box(load_config(Path(sys.argv[1] if len(sys.argv) > 1 else "/etc/stockvision/config.json"))).run()
