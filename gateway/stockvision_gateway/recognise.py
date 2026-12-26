"""Finds the products on the counter in one video file and prints what happened as a JSON list.

A general detector finds bottles, cups, glasses and food. Which product it is, and whether it is full, comes from a small model that every box trains
itself from the labelled pictures of its own venue: the default dataset and the drinks added in the app. That takes seconds and needs no graphics
card. It sees with a general network and, once training/train.py has made one from the default dataset, with a trained one. The box also measures itself on pictures it did not train with. What it is not sure about gets a low confidence and is left to a person.
    python3 -m stockvision_gateway.recognise --learn <data folder> <models folder>        after the pictures have changed
    python3 -m stockvision_gateway.recognise <data folder> <models folder> <video> <camera> <boot> <begun>
"""
from __future__ import annotations
import json, os, subprocess, sys, uuid
from pathlib import Path
from typing import Any, Iterator
import cv2
import numpy as np

FPS = 2                                    # pictures looked at per second
SIDE = 640                                 # what the detector wants
KINDS = {39: "bottle", 40: "glass", 41: "cup", 45: "bowl", 46: "food", 47: "food", 48: "food", 49: "food", 50: "food", 51: "food", 52: "food", 53: "food", 54: "food", 55: "food", 75: "bottle"}
FIND, SURELY = 0.12, 0.35                   # detector: below the first it is nothing, above the second it is something; between them the taught pictures decide
GONE = 6.0                                 # seconds without being seen until something has left
BACK = 20.0                                # hidden for less than this, and its place was not seen free: still the same thing
FEATURES = "v2"                            # changes when the way pictures are compared changes


def iou(a: Any, b: Any) -> float:
    w, h = min(a[2], b[2]) - max(a[0], b[0]), min(a[3], b[3]) - max(a[1], b[1])
    if w <= 0 or h <= 0: return 0.0
    return w * h / ((a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - w * h)

def apart(a: Any, b: Any) -> float:
    """Distance of the centres, measured in sizes of the thing."""
    size = max(((a[2] - a[0]) * (a[3] - a[1])) ** 0.5, ((b[2] - b[0]) * (b[3] - b[1])) ** 0.5, 1.0)
    return float(np.hypot((a[0] + a[2] - b[0] - b[2]) / 2, (a[1] + a[3] - b[1] - b[3]) / 2)) / size


class Eyes:
    def __init__(self, models: Path, trained: Path | None = None):
        cv2.setNumThreads(max(1, (os.cpu_count() or 2) - 1))                  # recording comes first
        self.detector, self.features = (cv2.dnn.readNetFromONNX(str(models / m)) for m in ("detector.onnx", "features.onnx"))
        self.trained = cv2.dnn.readNetFromONNX(str(trained)) if trained else None          # made by training/train.py from the default dataset
        points = [np.stack(np.meshgrid(np.arange(SIDE // s), np.arange(SIDE // s)), -1).reshape(-1, 2) for s in (8, 16, 32)]
        self.grid = np.concatenate(points).astype(np.float32); self.step = np.concatenate([np.full((len(p), 1), s, np.float32) for p, s in zip(points, (8, 16, 32))])

    def find(self, image: np.ndarray, least: float = FIND) -> list[dict[str, Any]]:
        """Things that can be a product. People are not looked for."""
        h, w = image.shape[:2]; r = min(SIDE / h, SIDE / w); paper = np.full((SIDE, SIDE, 3), 114, np.uint8)
        small = cv2.resize(image, (max(1, round(w * r)), max(1, round(h * r)))); paper[:small.shape[0], :small.shape[1]] = small
        self.detector.setInput(cv2.dnn.blobFromImage(paper)); out = self.detector.forward().reshape(-1, 85)
        centre, size = (out[:, :2] + self.grid) * self.step, np.exp(out[:, 2:4]) * self.step
        scores = out[:, 4:5] * out[:, 5:]
        wanted = list(KINDS); s = scores[:, wanted]; best = s.max(1); rows = np.flatnonzero(best > least)
        if not len(rows): return []
        corner = (centre[rows] - size[rows] / 2) / r; wh = size[rows] / r
        keep = np.array(cv2.dnn.NMSBoxes(np.hstack([corner, wh]).tolist(), best[rows].tolist(), least, 0.5)).reshape(-1)
        found = [{"box": [float(max(0, corner[k, 0])), float(max(0, corner[k, 1])), float(min(w, corner[k, 0] + wh[k, 0])), float(min(h, corner[k, 1] + wh[k, 1]))], "kind": KINDS[wanted[int(s[rows[k]].argmax())]], "score": float(best[rows[k]])} for k in keep]
        return [t for t in found if t["box"][2] - t["box"][0] >= 12 and t["box"][3] - t["box"][1] >= 12]

    @staticmethod
    def cutout(image: np.ndarray, box: list[float]) -> tuple[np.ndarray, np.ndarray]:
        """The thing on a grey square of 224 pixels (RGB), and its colours from top to bottom."""
        h, w = image.shape[:2]; mx, my = (box[2] - box[0]) * 0.06, (box[3] - box[1]) * 0.06
        cut = image[int(max(0, box[1] - my)):int(min(h, box[3] + my)) + 1, int(max(0, box[0] - mx)):int(min(w, box[2] + mx)) + 1]
        ch, cw = cut.shape[:2]; side = max(ch, cw); square = np.full((side, side, 3), 124, np.uint8); square[(side - ch) // 2:(side - ch) // 2 + ch, (side - cw) // 2:(side - cw) // 2 + cw] = cut
        core = cv2.resize(cut[:, int(cw * 0.15):max(int(cw * 0.85), int(cw * 0.15) + 1)], (48, 96), interpolation=cv2.INTER_AREA); hsv = cv2.cvtColor(core, cv2.COLOR_BGR2HSV); colours = []
        for band in np.array_split(hsv, 4):
            paint, grey = band[band[:, :, 1] >= 60], band[band[:, :, 1] < 60]                   # a colour counts by its hue, grey by its brightness
            colours += [np.histogram(paint[:, 0], 12, (0, 180))[0], np.histogram(grey[:, 2], 4, (0, 256))[0]]
        return cv2.resize(square, (224, 224), interpolation=cv2.INTER_AREA)[:, :, ::-1].copy(), np.sqrt(np.concatenate(colours).astype(np.float32))

    @staticmethod
    def blob(square: np.ndarray) -> np.ndarray: return ((square.astype(np.float32) / 255 - (0.485, 0.456, 0.406)) / (0.229, 0.224, 0.225)).astype(np.float32).transpose(2, 0, 1)[None]

    def general(self, square: np.ndarray) -> np.ndarray: self.features.setInput(self.blob(square)); return self.features.forward("save_infer_model/scale_1.tmp_0").reshape(-1)

    @staticmethod
    def mix(general: np.ndarray, colour: np.ndarray, trained: np.ndarray | None = None) -> np.ndarray:
        """A dot product of two of these is the weighted mean of how alike shape, colours and, with a trained network, its own view are. The general
        network stays in: it also knows the drinks a venue added itself, and that something is none of them."""
        unit = lambda v: v / max(float(np.linalg.norm(v)), 1e-6)
        return np.concatenate([unit(v) * w ** 0.5 for v, w in (((general, 0.3), (colour, 0.3), (trained, 0.4)) if trained is not None else ((general, 0.6), (colour, 0.4)))]).astype(np.float32)

    def look(self, image: np.ndarray, box: list[float]) -> np.ndarray:
        """What it looks like, as numbers."""
        square, colour = self.cutout(image, box); own = None
        if self.trained is not None: self.trained.setInput(self.blob(square)); own = self.trained.forward().reshape(-1)
        return self.mix(self.general(square), colour, own)


STATES = ("full", "half", "empty")
FAR = 1                                     # which of the views of a picture is as small and blurred as the camera sees it


class Model:
    """Trained from pictures: `views` (picture, view, numbers), whose product and which state each one shows. Two ways of looking are weighed against
    each other: how much something resembles single pictures, and a linear model that has learned what tells the products apart. How much the second one
    counts, and how far ahead the first place must be, is decided with pictures that were left out of the training."""
    WEIGHTS, AHEAD, RIDGE = (0.0, 0.15, 0.35, 0.7), (0.02, 0.03, 0.05, 0.08, 0.12), 3.0

    def __init__(self, views: np.ndarray, owner: np.ndarray, state: np.ndarray):
        self.views, self.owner, self.state = views, owner, state                                     # state: index in STATES
        self.classes = np.unique(np.stack([owner, state], 1), axis=0); self.of = np.array([int(np.flatnonzero((self.classes == (o, t)).all(1))[0]) for o, t in zip(owner, state)])
        self.linear, self.weight, self.ahead = np.zeros((0, 0), np.float32), 0.0, 0.05

    @property
    def empties(self) -> np.ndarray: return self.classes[:, 1] == 2

    def fit(self) -> np.ndarray:
        """Least squares with every class counting the same. Solved exactly, so the same pictures always give the same model."""
        n, v, d = self.views.shape; x = self.views.reshape(-1, d).astype(np.float64); k = np.repeat(self.of, v); size = np.bincount(k, minlength=len(self.classes))
        weight = np.sqrt(len(k) / (len(size) * size[k])); y = (k[:, None] == np.arange(len(size))).astype(np.float64) - 1 / len(size)
        if len(x) < d: a = np.linalg.solve((x * weight[:, None]) @ (x * weight[:, None]).T + self.RIDGE * np.eye(len(x)), y * weight[:, None]); w = (x * weight[:, None]).T @ a
        else: w = np.linalg.solve((x * weight[:, None] ** 2).T @ x + self.RIDGE * np.eye(d), (x * weight[:, None] ** 2).T @ y)
        return w.T.astype(np.float32)

    def alike(self, seen: np.ndarray) -> np.ndarray:
        """Per class the most similar picture. `seen` (things, numbers) -> (things, classes)."""
        each = np.einsum("pvd,nd->npv", self.views, seen, optimize=True).max(2); return np.stack([each[:, self.of == c].max(1) for c in range(len(self.classes))], 1)

    def scores(self, seen: np.ndarray, weight: float | None = None) -> tuple[np.ndarray, np.ndarray]:
        like = self.alike(seen); w = self.weight if weight is None else weight
        return like, like + w * (seen @ self.linear.T) if w else like

    def folds(self, count: int = 4) -> np.ndarray:
        """Neighbouring pictures were taken one after the other and look alike, so they are left out together."""
        fold = np.zeros(len(self.of), int)
        for c in range(len(self.classes)): mine = np.flatnonzero(self.of == c); fold[mine] = np.arange(len(mine)) * min(count, len(mine)) // max(1, len(mine))
        return fold

    def lead(self, score: np.ndarray, c: np.ndarray) -> np.ndarray:
        """How far the class is ahead of the best one that would mean something else."""
        o, t = self.classes[:, 0], self.classes[:, 1]; out = np.full(len(score), 1.0)
        for n, k in enumerate(c):
            rivals = np.flatnonzero(t != 2) if t[k] == 2 else np.flatnonzero((o != o[k]) | (t != t[k])) if t[k] == 0 else np.flatnonzero((o != o[k]) & (t != 2) | (t == 0) & (o == o[k]))
            if len(rivals): out[n] = score[n, k] - score[n, rivals].max()
        return out

    def train(self) -> "Model":
        """Tries every weight on left out pictures, takes the best and trains again with all."""
        self.linear = self.fit(); fold = self.folds()
        many = np.array([(self.of == c).sum() for c in self.of]) > 1
        if len(self.classes) < 2 or not many.any(): return self
        seen, truth, tests = [], [], {w: [] for w in self.WEIGHTS}
        for f in range(int(fold.max()) + 1):
            out = np.flatnonzero((fold == f) & many); rest = np.setdiff1d(np.arange(len(fold)), out)
            if not len(out) or len(np.unique(self.of[rest])) < len(self.classes): continue
            part = Model(self.views[rest], self.owner[rest], self.state[rest]); part.linear = part.fit()
            for w in self.WEIGHTS: tests[w].append(part.scores(self.views[out, FAR], w)[1])
            truth.append(self.of[out])
        if not truth: return self
        t = np.concatenate(truth); best = (-1.0, 0.0)
        for w in self.WEIGHTS:
            score = np.concatenate(tests[w]); right = self.same(score.argmax(1), t); value = float(right.mean())
            if value > best[0] + 0.004: best = (value, w); lead = self.lead(score, score.argmax(1)); good = right
        self.weight = best[1]
        # as close a race as possible, as long as at most 2 of 100 of what is called sure is wrong. Few pictures prove little: then the careful middle
        if len(t) >= 40: self.ahead = next((a for a in self.AHEAD if (lead >= a).any() and (~good[lead >= a]).mean() <= 0.02), self.AHEAD[-1])
        return self

    def same(self, a: np.ndarray, b: np.ndarray) -> np.ndarray:
        """The same product in the same state. An empty one is an empty one, whose it is does not matter."""
        return (a == b) | self.empties[a] & self.empties[b]


class Knowledge:
    """What the box has learned. How sure it can be is measured on the pictures themselves: how much do those of one product resemble each other, and how
    much another product."""
    def __init__(self, folder: Path):
        with np.load(folder / "knowledge.npz") as f: self.set({k: f[k] for k in f.files})
        listing = json.loads((folder / "knowledge.json").read_text()); self.items, self.stable, self.network = listing["items"], listing["stable"], listing.get("network")

    def set(self, a: dict[str, np.ndarray]) -> None:
        self.model = m = Model(a["views"], a["owner"], a["state"]); m.linear, m.weight, m.ahead = a["linear"], float(a["weight"]), float(a["ahead"]); self.same, self.other = a["same"], a["other"]
        has = lambda o, *t: bool(((m.owner == o) & np.isin(m.state, t)).any()); self.judges_fill = np.array([has(o, 2) and has(o, 0, 1) for o in range(int(m.owner.max()) + 1)])

    @classmethod
    def of(cls, views: np.ndarray, owner: np.ndarray, state: np.ndarray) -> "Knowledge":
        """Trains without files. The measuring tool does the same as the box."""
        k = cls.__new__(cls); k.set(cls.train(views, owner, state)); k.items = list(range(int(owner.max()) + 1)); k.stable = 3.0; return k

    @staticmethod
    def train(v: np.ndarray, o: np.ndarray, st: np.ndarray) -> dict[str, np.ndarray]:
        model = Model(v, o, st).train(); flat = v.reshape(-1, v.shape[2]); full = st != 2
        like = (v[:, FAR] @ flat.T).reshape(len(v), len(v), -1).max(2)                       # each picture, as the camera sees it, against every other one
        same, other = [], []
        for n in range(int(o.max()) + 1):
            mine = np.flatnonzero((o == n) & full); strangers = full & (o != n)                     # empty ones look alike everywhere
            alone = [like[i, [k for k in mine if k != i and st[k] == st[i]]].max() for i in mine if (st[mine] == st[i]).sum() > 1]
            same.append(float(np.quantile(alone, 0.2)) if alone else 0.9)          # four of five looks at the product are at least as much alike
            other.append(float(np.quantile(like[np.ix_(mine, strangers)].max(1), 0.9)) if len(mine) and strangers.any() else 0.0)
        return {"views": v, "owner": o, "state": st, "linear": model.linear, "weight": np.array(model.weight), "ahead": np.array(model.ahead), "same": np.array(same), "other": np.array(other)}

    @classmethod
    def measure(cls, v: np.ndarray, o: np.ndarray, st: np.ndarray, looks: Any = None, count: int = 5) -> dict[int, dict[str, float]]:
        """Trains with four fifths of the pictures and asks for the rest, five times over. Per product, of its pictures in every state: `right` are
        recognised, `sure` are recognised and counted by itself, `wrong` are called something else with certainty. `looks(picture)`: how the camera sees it."""
        fold = Model(v, o, st).folds(count); found: dict[int, list[tuple[bool, bool, bool]]] = {int(n): [] for n in np.unique(o)}
        for f in range(int(fold.max()) + 1):
            out = np.flatnonzero(fold == f); rest = np.setdiff1d(np.arange(len(o)), out)
            if not len(rest) or len(np.unique(o[rest])) < len(found): continue
            k = cls.of(v[rest], o[rest], st[rest])
            for i in out:
                found[int(o[i])] += [k.answer(seen, int(o[i]), int(st[i])) for seen in (looks(i) if looks else [v[i, FAR]])]
        return cls.summary(found)

    def answer(self, seen: np.ndarray, owner: int, state: int) -> tuple[bool, bool, bool]:
        item, sure, fill = self.who(seen); fill = {"partial": "half"}.get(fill, fill); right = fill == STATES[state] and (item == owner or fill == "empty"); counted = sure >= 0.9 and fill in STATES
        return right, right and counted, counted and not right

    @staticmethod
    def summary(found: dict[int, list[tuple[bool, bool, bool]]]) -> dict[int, dict[str, float]]:
        return {n: dict(zip(("right", "sure", "wrong"), (round(float(x), 3) for x in np.mean(r, 0)))) | {"looks": len(r)} for n, r in found.items() if r}

    @classmethod
    def learn(cls, folder: Path, eyes: Eyes) -> None:
        """Looks at every new picture once. Goes on where it stopped when the power went."""
        listing = json.loads((folder / "examples.json").read_text()); network = listing.get("network"); features = f"{FEATURES}-{network or 'general'}"
        if network: eyes.trained = cv2.dnn.readNetFromONNX(str(folder / f"network-{network}.onnx"))
        store = folder / "looks.npz"; known: dict[str, np.ndarray] = {}
        try:
            with np.load(store) as f: known = {k: f[k] for k in f.files}
        except (OSError, ValueError): pass
        def save(name: Path, **arrays: np.ndarray) -> None: temporary = name.with_suffix(".tmp.npz"); np.savez(temporary, **arrays); os.replace(temporary, name)
        views, owner, state, items, used, fresh = [], [], [], [], {}, 0
        for product in listing["products"]:
            found = 0
            for picture in product["pictures"]:
                key = f"{features}-{uuid.UUID(picture['id'])}"
                if key not in known:
                    image = cv2.imread(str(folder / "examples" / f"{uuid.UUID(picture['id'])}.jpg"))
                    known[key] = np.zeros((0, 1), np.float32) if image is None else np.stack(cls.views_of(image, eyes)); fresh += 1
                    if fresh % 25 == 0: save(store, **known)
                used[key] = known[key]
                if len(known[key]): views.append(known[key]); owner.append(len(items)); state.append(STATES.index(picture["state"])); found += 1
            if found: items.append(product["item"])
        save(store, **(used or {"none": np.zeros((0, 1), np.float32)}))
        if not items: raise ValueError("no readable picture")
        v, o, st = np.stack(views), np.array(owner), np.array(state); save(folder / "knowledge.npz", **cls.train(v, o, st))
        for name, what in (("knowledge.json", {"items": items, "stable": listing.get("stable_ms", 3000) / 1000, "network": network}), ("quality.json", {items[n]: q for n, q in cls.measure(v, o, st).items()})):
            temporary = folder / (name + ".tmp"); temporary.write_text(json.dumps(what)); os.replace(temporary, folder / name)

    @staticmethod
    def box_of(image: np.ndarray, eyes: Eyes) -> tuple[list[float], bool]:
        """The biggest thing near the middle; without one the picture itself, somebody aimed at the product. And whether something was found."""
        h, w = image.shape[:2]; things = eyes.find(image, 0.2); middle = [w / 2, h / 2]
        value = lambda t: (t["box"][2] - t["box"][0]) * (t["box"][3] - t["box"][1]) * (1.5 if t["box"][0] < middle[0] < t["box"][2] and t["box"][1] < middle[1] < t["box"][3] else 1)
        return (max(things, key=value)["box"], True) if things else ([w * 0.1, h * 0.05, w * 0.9, h * 0.95], False)

    @staticmethod
    def fitting(image: np.ndarray) -> np.ndarray:
        k = 1280 / max(image.shape[:2]); return cv2.resize(image, None, fx=k, fy=k, interpolation=cv2.INTER_AREA) if k < 1 else image

    @classmethod
    def views_of(cls, image: np.ndarray, eyes: Eyes) -> list[np.ndarray]:
        image = cls.fitting(image); h, w = image.shape[:2]; box, _ = cls.box_of(image, eyes)
        def light(gain: float) -> np.ndarray: return cv2.convertScaleAbs(image, alpha=gain)
        # as sharp as the camera sees it: far away and compressed
        scale = min(1.0, 160 / max(box[2] - box[0], box[3] - box[1], 1)); far = cv2.resize(cv2.resize(image, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA), (w, h), interpolation=cv2.INTER_LINEAR)
        return [eyes.look(i, box) for i in (image, far, light(0.7), light(1.25))]

    def who(self, seen: np.ndarray) -> tuple[str, float, str]:
        """Product, how sure (0 to 1), and full / partial / empty."""
        m = self.model; like, score = (x[0] for x in m.scores(seen[None])); top = int(score.argmax()); first, state = (int(x) for x in m.classes[top]); best = float(like[top]); same, other = float(self.same[first]), float(self.other[first])
        # 0.5 at the point where it could as well be another product or none, 0.95 where the product's own pictures are
        floor = min(max(other, same - 0.22), same - 0.04); own = 0.5 + 0.45 * (best - floor) / (same - 0.02 - floor)
        if state == 2: return self.items[first], float(np.clip(own, 0, 0.99)), "empty"                 # whose empty one it is does not matter
        strangers = score[(m.classes[:, 0] != first) & ~m.empties]; lead = 0.5 + 0.45 * (float(score[top]) - float(strangers.max())) / m.ahead if len(strangers) else 1.0      # clearly ahead of the next product
        # without pictures of the empty one nobody can say that this is full
        fill = "unknown" if not self.judges_fill[first] else "partial" if state == 1 else "full"
        if fill == "full" and float(score[top]) - float(score[m.empties].max()) < 0.01: fill = "unknown"
        return self.items[first], float(np.clip(min(own, lead), 0, 0.99)), fill


def frames(video: Path) -> Iterator[tuple[float, np.ndarray]]:
    size = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0:s=x", str(video)], capture_output=True, text=True, timeout=30).stdout.split()
    w, h = (int(x) for x in size[0].split("x")[:2]); k = min(1.0, 1280 / max(w, h)); w, h = (max(2, round(x * k / 2) * 2) for x in (w, h))
    with subprocess.Popen(["ffmpeg", "-nostdin", "-loglevel", "error", "-threads", "2", "-i", str(video), "-an", "-vf", f"fps={FPS},scale={w}:{h}", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], stdout=subprocess.PIPE, stdin=subprocess.DEVNULL) as p:
        n = 0
        while len(raw := p.stdout.read(w * h * 3)) == w * h * 3: yield n / FPS, np.frombuffer(raw, np.uint8).reshape(h, w, 3)[:, :, ::-1].copy(); n += 1


class Counter:
    """What stands on one counter, remembered from file to file."""
    def __init__(self, path: Path, boot: str, begun: float, stable: float):
        self.path, self.stable, self.events = path, stable, []
        self.tracks: list[dict[str, Any]] = []; self.first = True
        try:
            old = json.loads(path.read_text())
            if old["boot"] == boot and 0 <= begun - old["until"] < BACK: self.tracks, self.first = old["tracks"], False
        except (OSError, ValueError, KeyError): pass
        self.boot = boot

    def save(self, until: float) -> None:
        temporary = self.path.with_suffix(".tmp"); temporary.write_text(json.dumps({"boot": self.boot, "until": until, "tracks": self.tracks})); os.replace(temporary, self.path)

    def tell(self, kind: str, at: float, t: dict[str, Any], **more: Any) -> None:
        self.events.append({"type": kind, "at": at, "confidence": round(t["sure"], 3), "item": t["item"], "track": t["id"], "fill": t["fill"], "stable_ms": 0, **more})

    def step(self, now: float, things: list[dict[str, Any]], still_there: Any) -> None:
        """`things`: box, kind, item, sure, fill. `still_there(track)`: the picture at its place has not changed."""
        open_things = list(range(len(things))); pairs = []
        for n, t in enumerate(self.tracks):
            quiet = now - t["seen"]
            for k in open_things:
                x = things[k]; near = apart(t["box"], x["box"]); same = t["item"] is not None and t["item"] == x["item"]
                if t.get("clear", 0) >= 3 and near < 0.6: continue                      # its place was free in between: this is another one
                # followed by place; after a break only the same product close by
                if quiet <= 1.5 and near < (1.6 if same else 0.7) or same and quiet <= BACK and near < 0.6 or same and quiet <= 3 and near < 2.5: pairs.append((near + (0 if same else 0.5) + quiet * 0.02, n, k))
        taken: set[int] = set()
        for _, n, k in sorted(pairs):
            if n in taken or k not in open_things: continue
            taken.add(n); open_things.remove(k); self.meet(self.tracks[n], things[k], now)
        for n, t in enumerate(self.tracks):
            if n not in taken and still_there(t): t["seen"] = now; t["gone"] = False                # the detector blinked, the thing is there
        for k in open_things:
            x = things[k]; overlap = max((iou(x["box"], t["box"]) for t in self.tracks if now - t["seen"] < 1), default=0)
            if overlap < 0.45: self.tracks.append({"id": uuid.uuid4().hex, "box": x["box"], "kind": x["kind"], "begun": now, "since": now, "came": now, "seen": now, "votes": [], "item": None, "sure": 0.0, "fill": "unknown", "told": self.first, "gone": False}); self.meet(self.tracks[-1], x, now)
        for t in self.tracks: self.judge(t, now)
        self.tracks = [t for t in self.tracks if now - t["seen"] <= BACK]
        self.first = False

    def meet(self, t: dict[str, Any], x: dict[str, Any], now: float) -> None:
        if apart(t["box"], x["box"]) > 0.25: t["since"] = now; t["came"] = now if now - t["seen"] <= 1.5 else 0                 # moved
        elif now - t["seen"] > 1.5: t["since"] = now
        t["box"], t["kind"], t["seen"], t["gone"], t["clear"] = x["box"], x["kind"], now, False, 0
        t["votes"] = (t["votes"] + [[x["item"], x["sure"], x["fill"]]])[-16:]
        # an empty or half one does not fill up: a full one in its place for two seconds is the next order. So is another product.
        last = t["votes"][-2 * FPS:]
        if len(last) == 2 * FPS and all(v[1] >= 0.8 and v[2] == "full" and v[0] == last[0][0] for v in last) and len(t["votes"]) > len(last) and (t["fill"] in ("empty", "partial") or t["item"] != last[0][0] and t["sure"] >= 0.8):
            t.update(id=uuid.uuid4().hex, votes=last, told=False, begun=now, since=now)
        by: dict[Any, list[float]] = {}
        for item, sure, _ in t["votes"]: by.setdefault(item, []).append(sure)
        item = max(by, key=lambda i: sum(by[i])); mine = [v for v in t["votes"] if v[0] == item]
        # sure is what most looks agree on, and less when they do not agree
        t["item"], t["sure"] = item, float(np.median([v[1] for v in mine]) * min(1.0, len(mine) / len(t["votes"]) + 0.1))
        fills = [v[2] for v in mine]; t["fill"] = max(set(fills), key=fills.count)

    def judge(self, t: dict[str, Any], now: float) -> None:
        rest = t["seen"] - t["since"]
        if not t["told"] and not t["gone"] and rest >= self.stable and len(t["votes"]) >= 4:
            sure = t["sure"] >= 0.9
            if t["fill"] == "full" and (sure or rest >= self.stable + 5):                   # unsure: look a little longer first
                # an unknown glass or cup is nothing to report, it stands there with every order
                if t["sure"] >= 0.5: t["told"] = True; self.tell("placed", now, t, stable_ms=int(rest * 1000))
            if not t["told"] and t["sure"] < 0.5 and t["kind"] == "bottle" and t["fill"] not in ("empty", "partial") and rest >= self.stable + 5:
                t["told"] = True; self.tell("unknown_product", now, t, item=None, fill="unknown", stable_ms=int(rest * 1000))
            elif t["fill"] in ("empty", "partial") and sure: t["told"] = True                # came back empty, or is being drunk: never a sale
        if not t["gone"] and now - t["seen"] >= GONE:
            t["gone"] = True
            # taken away complete before it could count; the server decides whether a sale explains it
            if not t["told"] and t["fill"] == "full" and t["sure"] >= 0.9 and t["seen"] - t["begun"] >= 1: self.tell("picked_up", t["seen"], t)


class Before:
    """How the counter looked in the last minutes. What is new there is worth a look, also when the detector does not know such a thing."""
    def __init__(self, path: Path, fresh: bool):
        self.path = path; old = None if fresh or not path.exists() else cv2.imread(str(path)); self.bare = None if old is None else old.astype(np.float32)
    def small(self, image: np.ndarray) -> np.ndarray: return cv2.GaussianBlur(cv2.resize(image, (320, max(2, round(320 * image.shape[0] / image.shape[1]))), interpolation=cv2.INTER_AREA), (5, 5), 0).astype(np.float32)
    def new_things(self, image: np.ndarray, known: list[list[float]]) -> list[dict[str, Any]]:
        now = self.small(image)
        if self.bare is None or self.bare.shape != now.shape: self.bare = now; return []
        mask = (np.abs(now - self.bare).max(2) > 24).astype(np.uint8); mask = cv2.morphologyEx(cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((3, 3))), cv2.MORPH_CLOSE, np.ones((7, 7)))
        k = image.shape[1] / 320; out = []
        for x, y, w, h, area in cv2.connectedComponentsWithStats(mask)[2][1:]:
            box = [x * k, y * k, (x + w) * k, (y + h) * k]
            if area < 60 or w > 160 or h > 0.8 * now.shape[0] or not 0.2 < w / h < 5: continue
            if any(iou(box, b) > 0.3 or b[0] <= (box[0] + box[2]) / 2 <= b[2] and b[1] <= (box[1] + box[3]) / 2 <= b[3] for b in known): continue
            out.append({"box": [float(v) for v in box], "kind": "new", "score": 0.0})
        return sorted(out, key=lambda t: -(t["box"][2] - t["box"][0]) * (t["box"][3] - t["box"][1]))[:8]
    def pass_time(self, image: np.ndarray, seconds: float) -> None:
        if self.bare is not None: cv2.accumulateWeighted(self.small(image), self.bare, min(0.3, seconds / 90))          # what stays belongs to the counter after a while
    def save(self) -> None:
        if self.bare is not None: temporary = self.path.with_suffix(".tmp.png"); cv2.imwrite(str(temporary), self.bare.clip(0, 255).astype(np.uint8)); os.replace(temporary, self.path)


def patch(image: np.ndarray, box: list[float]) -> np.ndarray:
    h, w = image.shape[:2]; x1, y1, x2, y2 = int(max(0, box[0])), int(max(0, box[1])), int(min(w, box[2])), int(min(h, box[3]))
    if x2 - x1 < 4 or y2 - y1 < 4: return np.zeros((24, 24), np.int16)
    return cv2.GaussianBlur(cv2.resize(cv2.cvtColor(image[y1:y2, x1:x2], cv2.COLOR_BGR2GRAY), (24, 24), interpolation=cv2.INTER_AREA), (3, 3), 0).astype(np.int16)


def watch(data: Path, models: Path, video: Path, camera: str, boot: str, begun: float) -> list[dict[str, Any]]:
    knowledge = Knowledge(data); eyes = Eyes(models, data / f"network-{knowledge.network}.onnx" if knowledge.network else None)          # the one it was learned with
    folder = data / "counters"; folder.mkdir(exist_ok=True, mode=0o700)
    counter = Counter(folder / f"{uuid.UUID(camera)}.json", boot, begun, knowledge.stable)
    ground = Before(folder / f"{uuid.UUID(camera)}.png", counter.first)
    recent: list[np.ndarray] = []                                   # the last two seconds, to know what a place looks like without the thing
    before = None; things: list[dict[str, Any]] = []; age = 99; end = begun
    for n, (offset, image) in enumerate(frames(video)):
        now = begun + offset; end = now
        tiny = cv2.GaussianBlur(cv2.resize(cv2.cvtColor(image, cv2.COLOR_BGR2GRAY), (160, 90), interpolation=cv2.INTER_AREA), (3, 3), 0).astype(np.int16)
        # nothing moves most of the day: only look again when something changed, and now and then anyway
        if before is None or age >= 10 or np.count_nonzero(np.abs(tiny - before) > 14) >= 6:
            found = eyes.find(image); earlier, things = things, []
            found = sorted(found, key=lambda x: -x["score"])[:30]; found += ground.new_things(image, [x["box"] for x in found if x["score"] >= SURELY])
            for x in found:
                x["face"] = patch(image, x["box"]); old = next((t for t in earlier if iou(t["box"], x["box"]) > 0.85 and np.abs(t["face"] - x["face"]).mean() < 5), None)
                item, sure, fill = (old["item"], old["sure"], old["fill"]) if old else knowledge.who(eyes.look(image, x["box"]))          # looked at a moment ago
                if x["score"] >= SURELY or sure >= 0.8:
                    if all(iou(x["box"], t["box"]) < 0.4 for t in things): things.append({**x, "item": item, "sure": sure, "fill": fill})
            before, age = tiny, 0
        else: age += 1
        def like(t: dict[str, Any], what: str) -> bool: return what in t and float(np.abs(patch(image, t["box"]) - np.array(t[what], np.int16)).mean()) < 7
        def still_there(t: dict[str, Any]) -> bool: return t.get("clear", 0) < 3 and like(t, "patch")
        counter.step(now, things, still_there)
        for t in counter.tracks:
            if t["seen"] == now:
                if any(iou(t["box"], x["box"]) > 0.95 for x in things): t["patch"] = patch(image, t["box"]).tolist()
                if t["came"] == now and recent: t["free"] = patch(recent[0], t["box"]).tolist()               # it has just come here
            elif like(t, "free") and not like(t, "patch"): t["clear"] = t.get("clear", 0) + 1                # the bare counter again
        counter.tracks = [t for t in counter.tracks if t.get("clear", 0) < 3 or not t["gone"]]
        recent = (recent + [image])[-2 * FPS:]
        if n % (5 * FPS) == 0: ground.pass_time(image, 5)
    counter.save(end + 1 / FPS); ground.save()
    return [{**{k: v for k, v in e.items() if k != "at"}, "offset_seconds": round(e["at"] - begun, 3)} for e in counter.events]


if __name__ == "__main__":
    if sys.argv[1] == "--learn": Knowledge.learn(Path(sys.argv[2]), Eyes(Path(sys.argv[3]))); sys.exit()
    data, models, video, camera, boot, begun = sys.argv[1:7]
    print(json.dumps(watch(Path(data), Path(models), Path(video), camera, boot, float(begun))))
