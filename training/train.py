#!/usr/bin/env python3
"""Trains the default dataset of Gastro Smart on a PC or on Google Colab. Not on the recorder box, not in the app.

    python training/train.py <folder>        <folder>/Coca-Cola 220ml/{full,half,empty}/*.jpg  and  Coca-Cola 220ml/Coca-Cola.png
    python training/train.py                 trains with the pictures that are already in dataset/products

1. checks the pictures, cuts them to the product and puts them into dataset/products
2. trains a network several times, each time without a part of the pictures, and measures with exactly those: nothing is tested with what it has seen
3. trains the final network with all pictures and writes
       dataset/network.onnx     the network every recorder box loads (only if it is better than the general one)
       dataset/result.json      how well every product is recognised; below 93% no venue gets it
       gastro-dataset.zip       both and the pictures, for the source code
What is measured is the program of the recorder box itself (gateway/stockvision_gateway/recognise.py)."""
import argparse, hashlib, json, re, sys, time, urllib.request, uuid, zipfile
from pathlib import Path
import cv2
import numpy as np

ROOT = Path(__file__).resolve().parents[1]; sys.path[:0] = [str(ROOT / "gateway"), str(ROOT / "backend/deploy")]
import dataset as D
from stockvision_gateway import recognise as R
RESULT, NETWORK, GOAL, SIZE = D.RESULT, D.NETWORK, D.GOAL, 640
NAMES = {"full": "full", "plot": "full", "half": "half", "gjysme": "half", "gjysmë": "half", "empty": "empty", "bosh": "empty", "zbrazet": "empty", "zbrazët": "empty"}


# ----- 1. pictures -----

def get_models(folder):
    """The two general networks of the box, from the same list with the same check sums."""
    folder.mkdir(parents=True, exist_ok=True); base = "https://media.githubusercontent.com/media/opencv/opencv_zoo/main/models/"
    for name, path, sha in re.findall(r"^get (\S+) (\S+) ([0-9a-f]{64})$", (ROOT / "gateway/models.sh").read_text(), re.M):
        file = folder / name
        if file.exists() and hashlib.sha256(file.read_bytes()).hexdigest() == sha: continue
        print("loading", name); data = urllib.request.urlopen(base + path, timeout=300).read()
        if hashlib.sha256(data).hexdigest() != sha: sys.exit(f"{name} is damaged, please try again")
        file.write_bytes(data)
    return folder


def open_image(file, clear=False):
    """Also HEIC of the iPhone, when pillow-heif is installed. Turned the way it was photographed."""
    if file.suffix.lower() in (".heic", ".heif"):
        try: import pillow_heif; from PIL import Image, ImageOps
        except ImportError: return None
        pillow_heif.register_heif_opener(); return cv2.cvtColor(np.array(ImageOps.exif_transpose(Image.open(file)).convert("RGB")), cv2.COLOR_RGB2BGR)
    data = np.frombuffer(file.read_bytes(), np.uint8); return cv2.imdecode(data, cv2.IMREAD_UNCHANGED if clear and file.suffix.lower() == ".png" else cv2.IMREAD_COLOR) if len(data) else None


def prepare(source, eyes):
    """Blurred pictures, copies and unreadable files are named and left out."""
    before, bad = [], 0
    def out(why, f): nonlocal bad; bad += 1; print(f"  left out, {why}: {f.relative_to(source)}")
    for d in sorted(p for p in source.iterdir() if p.is_dir() and not p.name.startswith((".", "__"))):
        target = D.FOLDER / " ".join(d.name.split()); counts = {}
        for f in sorted(d.rglob("*")):
            if f.is_dir() or f.name.startswith("."): continue
            state = NAMES.get(f.parent.name.lower()) if f.parent != d else None; target.mkdir(parents=True, exist_ok=True)
            if f.name.lower() == "names.txt": (target / "names.txt").write_bytes(f.read_bytes()); continue
            if f.parent != d and not state: out("its folder must be called full, half or empty", f); continue
            image = open_image(f, clear=not state)
            if image is None: out("cannot be read", f); continue
            if not state:
                k = min(1.0, 900 / max(image.shape[:2])); image = cv2.resize(image, None, fx=k, fy=k, interpolation=cv2.INTER_AREA); clear = image.ndim == 3 and image.shape[2] == 4
                for old in [x for x in target.iterdir() if x.is_file() and x.suffix.lower() in (".png", ".jpg", ".jpeg")]: old.unlink()
                cv2.imencode(".png" if clear else ".jpg", image)[1].tofile(str(target / ("photo.png" if clear else "photo.jpg"))); counts["product image"] = 1; continue
            image = R.Knowledge.fitting(image); box, found = R.Knowledge.box_of(image, eyes); h, w = image.shape[:2]
            tiny = cv2.resize(cv2.cvtColor(image, cv2.COLOR_BGR2GRAY), (24, 24), interpolation=cv2.INTER_AREA).astype(int); x1, y1, x2, y2 = (int(v) for v in box)
            if any(np.abs(tiny - b).mean() < 1.5 for b in before): out("the same picture twice", f); continue
            if cv2.Laplacian(cv2.cvtColor(image[y1:y2, x1:x2], cv2.COLOR_BGR2GRAY), cv2.CV_64F).var() < 8: out("blurred", f); continue
            before.append(tiny)
            if found: mx, my = (x2 - x1) * 0.3, (y2 - y1) * 0.3; image = image[int(max(0, y1 - my)):int(min(h, y2 + my)), int(max(0, x1 - mx)):int(min(w, x2 + mx))]          # the product and a little around it
            else: print(f"  please look at it, the product is hard to find: {f.relative_to(source)}")
            k = min(1.0, SIZE / max(image.shape[:2])); image = cv2.resize(image, None, fx=k, fy=k, interpolation=cv2.INTER_AREA)
            # the number keeps the order of the camera roll: neighbours are tested together
            counts[state] = counts.get(state, 0) + 1; (target / state).mkdir(exist_ok=True)
            cv2.imencode(".jpg", image, [cv2.IMWRITE_JPEG_QUALITY, 86])[1].tofile(str(target / state / f"{counts[state]:03}-{uuid.uuid5(D.SPACE, f.name + tiny.tobytes().hex()).hex[:8]}.jpg"))
        print(f"{target.name}: " + (", ".join(f"{v} {k}" for k, v in counts.items()) or "no pictures"))
    return bad


# ----- 2. how the camera sees it -----

class Cuts:
    """Takes the place of the box's eyes: finds the product the same way, but keeps the cut out picture instead of describing it."""
    def __init__(self, eyes): self.eyes = eyes
    def find(self, *a): return self.eyes.find(*a)
    def look(self, image, box): return self.eyes.cutout(image, box)


def far_looks(image, box, cuts, seed):
    """For the test: 90, 140 and 220 pixels high, noise, compression, other light, not cut out perfectly."""
    r = np.random.default_rng(seed); out = []; bw, bh = box[2] - box[0], box[3] - box[1]
    for size in (90, 140, 220):
        k = min(1.0, size / max(bw, bh)); small = cv2.convertScaleAbs(cv2.resize(image, None, fx=k, fy=k, interpolation=cv2.INTER_AREA), alpha=r.uniform(0.7, 1.25))
        small = np.clip(small + r.normal(0, 4, small.shape), 0, 255).astype(np.uint8); small = cv2.imdecode(cv2.imencode(".jpg", small, [cv2.IMWRITE_JPEG_QUALITY, 60])[1], 1)
        d = r.uniform(-0.06, 0.06, 4); cut = [(box[0] + d[0] * bw) * k, (box[1] + d[1] * bh) * k, (box[2] + d[2] * bw) * k, (box[3] + d[3] * bh) * k]
        out.append(cuts.look(small, [max(0, cut[0]), max(0, cut[1]), min(small.shape[1], cut[2]), min(small.shape[0], cut[3])]))
    return out


def other_look(image, box, r):
    """For the training: every time another distance, turn, light, colour, sharpness and something in front of it."""
    h, w = image.shape[:2]; bw, bh = box[2] - box[0], box[3] - box[1]; middle = ((box[0] + box[2]) / 2, (box[1] + box[3]) / 2); size = np.exp(r.uniform(np.log(60), np.log(300))); k = min(1.5, size / max(bw, bh))
    m = cv2.getRotationMatrix2D(middle, r.normal(0, 9), k); side = int(max(bw, bh) * k * 1.5) + 8; m[:, 2] += side / 2 - np.array(middle); m[0, 1] += r.normal(0, 0.05) * k; m[1, 0] += r.normal(0, 0.05) * k
    small = cv2.warpAffine(image, m, (side, side), flags=cv2.INTER_AREA if k < 1 else cv2.INTER_LINEAR, borderMode=cv2.BORDER_REFLECT_101)
    if r.random() < 0.5: hsv = cv2.cvtColor(small, cv2.COLOR_BGR2HSV).astype(np.int16); hsv[:, :, 0] = (hsv[:, :, 0] + r.integers(-3, 4)) % 180; hsv[:, :, 1] = np.clip(hsv[:, :, 1] * r.uniform(0.75, 1.25), 0, 255); small = cv2.cvtColor(hsv.astype(np.uint8), cv2.COLOR_HSV2BGR)
    small = cv2.convertScaleAbs(small, alpha=r.uniform(0.6, 1.35), beta=r.uniform(-12, 12))
    if r.random() < 0.3: n = int(r.integers(2, 5)); line = np.zeros((n, n), np.float32); line[n // 2] = 1 / n; small = cv2.filter2D(small, -1, line if r.random() < 0.5 else line.T)
    small = np.clip(small + r.normal(0, r.uniform(0, 7), small.shape), 0, 255).astype(np.uint8); small = cv2.imdecode(cv2.imencode(".jpg", small, [cv2.IMWRITE_JPEG_QUALITY, int(r.integers(35, 92))])[1], 1)
    d = r.uniform(-0.1, 0.1, 4); half = (bw * k / 2, bh * k / 2); cut = [side / 2 - half[0] * (1 + d[0]), side / 2 - half[1] * (1 + d[1]), side / 2 + half[0] * (1 + d[2]), side / 2 + half[1] * (1 + d[3])]
    if r.random() < 0.3:          # a hand or a glass in front of it
        pw, ph = (cut[2] - cut[0]) * r.uniform(0.15, 0.45), (cut[3] - cut[1]) * r.uniform(0.15, 0.45); px, py = r.uniform(cut[0], cut[2] - pw), r.uniform(cut[1], cut[3] - ph); cv2.rectangle(small, (int(px), int(py)), (int(px + pw), int(py + ph)), [int(v) for v in r.integers(0, 256, 3)], -1)
    return R.Eyes.cutout(small, [max(0, cut[0]), max(0, cut[1]), min(side, cut[2]), min(side, cut[3])])[0]


# ----- 3. training -----

def network():
    import torch, torchvision
    class Net(torch.nn.Module):
        def __init__(self):
            super().__init__(); base = torchvision.models.mobilenet_v3_large(weights="IMAGENET1K_V2"); self.features = base.features; self.short = torch.nn.Linear(960, 256)
        def forward(self, x): x = self.features(x).mean((2, 3)); return torch.nn.functional.normalize(self.short(x), dim=1)
    return Net()


def fit(images, boxes, classes, steps, batch, seed, say):
    """Small and quick on the box, trained so that the same thing gives the same numbers and another one others (cosine classes with a margin)."""
    import torch
    from concurrent.futures import ThreadPoolExecutor
    torch.manual_seed(seed); r = np.random.default_rng(seed); gpu = torch.cuda.is_available(); device = torch.device("cuda" if gpu else "cpu"); net = network().to(device); count = int(classes.max()) + 1
    centres = torch.nn.Parameter(torch.randn(count, 256, device=device)); groups = [np.flatnonzero(classes == c) for c in range(count)]
    best = torch.optim.AdamW([{"params": net.features.parameters(), "lr": 4e-4}, {"params": [*net.short.parameters(), centres], "lr": 3e-3}], weight_decay=0.02)
    plan = torch.optim.lr_scheduler.OneCycleLR(best, max_lr=[4e-4, 3e-3], total_steps=steps, pct_start=0.15); scale = torch.amp.GradScaler("cuda", enabled=gpu); start, total = time.time(), 0.0
    def make(seed_step):
        q = np.random.default_rng(seed_step); chosen = [int(q.choice(groups[c])) for c in q.integers(0, count, batch)]          # every class equally often
        return np.concatenate([R.Eyes.blob(other_look(images[i], boxes[i], q)) for i in chosen]), classes[chosen]
    seeds = r.integers(0, 2 ** 62, steps)
    with ThreadPoolExecutor(8) as pool:
        waiting = [pool.submit(make, int(s)) for s in seeds[:12]]; net.train()
        for n in range(steps):
            x, y = waiting.pop(0).result()
            if n + 12 < steps: waiting.append(pool.submit(make, int(seeds[n + 12])))
            x, y = torch.from_numpy(x).to(device), torch.from_numpy(y).long().to(device)
            with torch.autocast("cuda", enabled=gpu): cos = net(x).float() @ torch.nn.functional.normalize(centres, dim=1).T
            loss = torch.nn.functional.cross_entropy(20 * (cos - 0.15 * torch.nn.functional.one_hot(y, count)), y, label_smoothing=0.05)
            best.zero_grad(); scale.scale(loss).backward(); scale.step(best); scale.update(); plan.step(); total += float(loss)
            if (n + 1) % max(1, steps // 4) == 0: say(f"    step {n + 1} of {steps}, error {total / max(1, steps // 4):.2f}, {time.time() - start:.0f} s"); total = 0.0
    return net.eval()


def describe(net, squares):
    import torch
    device = next(net.parameters()).device; out = []
    with torch.no_grad():
        for i in range(0, len(squares), 128): out.append(net(torch.from_numpy(np.concatenate([R.Eyes.blob(s) for s in squares[i:i + 128]])).to(device)).float().cpu().numpy())
    return np.concatenate(out)


def export(net, file):
    """For the box, which has no PyTorch. Must give the same numbers there."""
    import torch
    net = net.cpu(); x = torch.from_numpy(R.Eyes.blob(np.random.default_rng(1).integers(0, 256, (224, 224, 3), dtype=np.uint8)))
    torch.onnx.export(net, x, str(file), input_names=["picture"], output_names=["view"], opset_version=14, dynamo=False)
    box = cv2.dnn.readNetFromONNX(str(file)); box.setInput(x.numpy()); away = float(np.abs(box.forward().reshape(-1) - net(x).detach().numpy().reshape(-1)).max())
    if away > 0.01: raise RuntimeError(f"the network behaves differently on the box ({away:.3f})")


def together(rows):
    total = sum(r["looks"] for r in rows.values()); return {k: round(sum(r[k] * r["looks"] for r in rows.values()) / total, 3) for k in ("right", "sure", "wrong")}


def table(rows, names, say):
    say(f"\n{'':32}recognised   by itself   wrongly")
    for n, r in sorted(rows.items(), key=lambda x: x[1]["right"]): say(f"{names[n][:30]:32}{r['right']:>9.1%}{r['sure']:>12.1%}{r['wrong']:>10.1%}{'' if r['right'] >= GOAL else '   below 93%: more and other pictures'}")
    t = together(rows); say(f"{'TOGETHER':32}{t['right']:>9.1%}{t['sure']:>12.1%}{t['wrong']:>10.1%}\n")


def train(models, steps=None, folds=4, batch=48, say=print):
    products, wrong = D.read(D.FOLDER)
    for w in wrong: say("wrong:", w)
    for p in products:
        if not p["ready"]: say(f"{p['name']}: left out, needs at least 5 full and 3 empty pictures (has {p['count']['full']} and {p['count']['empty']})")
    products = [p for p in products if p["ready"]]
    if wrong or not products: sys.exit("Nothing to train.")
    eyes = R.Eyes(models); cuts = Cuts(eyes); images, boxes, owner, state, near, far = [], [], [], [], [], []
    for n, p in enumerate(products):
        for x in p["pictures"]:
            image = R.Knowledge.fitting(cv2.imdecode(np.frombuffer(x["data"], np.uint8), 1)); box, _ = R.Knowledge.box_of(image, eyes)
            near.append(R.Knowledge.views_of(image, cuts)); far.append(far_looks(image, box, cuts, len(far))); images.append(image); boxes.append(box); owner.append(n); state.append(R.STATES.index(x["state"]))
        say(f"{p['name']}: {len(p['pictures'])} pictures")
    o, s = np.array(owner), np.array(state); looks = [near, far]; squares = [q for part in looks for pic in part for q, _ in pic]; colours = [c for part in looks for pic in part for _, c in pic]
    say(f"\nLooking at {len(squares)} views with the general network"); general = np.stack([eyes.general(q) for q in squares]); split, each, more = len(near) * len(near[0]), len(near[0]), len(far[0])
    def views(own):
        v = np.stack([eyes.mix(general[i], colours[i], None if own is None else own[i]) for i in range(len(squares))]); return v[:split].reshape(len(near), each, -1), v[split:].reshape(len(far), more, -1)
    classes = np.unique(o * 3 + s, return_inverse=True)[1]; whole = R.Model(np.zeros((len(o), 1, 1), np.float32), o, s); fold = whole.folds(folds); found = {k: {n: [] for n in range(len(products))} for k in ("general", "trained")}
    steps = steps or int(np.clip(len(o) * 30 / batch, 250, 2500)); general_views = views(None)
    import torch; say(f"Training on {'the graphics card ' + torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'the processor, slowly. On Colab: Runtime > Change runtime type > T4 GPU'}: {len(o)} pictures, {len(products)} products, {folds} tests")
    for f in range(int(fold.max()) + 1):
        out = np.flatnonzero(fold == f); rest = np.setdiff1d(np.arange(len(o)), out)
        if len(np.unique(classes[rest])) <= classes.max(): continue
        say(f"  test {f + 1}: {len(rest)} pictures to learn, {len(out)} it never sees"); net = fit([images[i] for i in rest], [boxes[i] for i in rest], classes[rest], steps, batch, f, say); own = views(describe(net, squares))
        for kind, (v, l) in (("general", general_views), ("trained", own)):
            k = R.Knowledge.of(v[rest], o[rest], s[rest])
            for i in out: found[kind][int(o[i])] += [k.answer(q, int(o[i]), int(s[i])) for q in l[i]]
    rows = {k: R.Knowledge.summary(v) for k, v in found.items()}; t = {k: together(v) for k, v in rows.items()}; say(f"\nGeneral network: {t['general']['right']:.1%} recognised, {t['general']['sure']:.1%} by itself. Trained: {t['trained']['right']:.1%} and {t['trained']['sure']:.1%}.")
    better = t["trained"]["right"] * 2 + t["trained"]["sure"] - 4 * t["trained"]["wrong"] > t["general"]["right"] * 2 + t["general"]["sure"] - 4 * t["general"]["wrong"]; use = rows["trained" if better else "general"]; sha = None
    if better: say("Final network, with all pictures"); export(fit(images, boxes, classes, steps, batch, 99, say), NETWORK); sha = hashlib.sha256(NETWORK.read_bytes()).hexdigest()
    else: say("The general network is at least as good with these pictures, so the boxes keep it. More and more varied pictures change that."); NETWORK.unlink(missing_ok=True)
    table(use, [p["name"] for p in products], say)
    result = {"goal": GOAL, "network": sha, **together(use), "products": {products[n]["id"]: {"name": products[n]["name"], **r, "pictures": sorted(x["id"] for x in products[n]["pictures"])} for n, r in use.items()}}
    RESULT.write_text(json.dumps(result, indent=1, ensure_ascii=False) + "\n", "utf-8"); return result


def pack(file):
    with zipfile.ZipFile(file, "w", zipfile.ZIP_STORED) as z:
        for f in sorted((ROOT / "dataset").rglob("*")):
            if f.is_file() and f.name not in (".gitkeep", "README.md"): z.write(f, f.relative_to(ROOT).as_posix())
    return file.stat().st_size / 1e6


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter); a.add_argument("folder", nargs="?", type=Path); a.add_argument("--models", type=Path, default=ROOT / "gateway/tests/models")
    a.add_argument("--steps", type=int); a.add_argument("--tests", type=int, default=4); a.add_argument("--batch", type=int, default=48); a.add_argument("--new", action="store_true", help="forget the pictures of dataset/products first"); a.add_argument("--check", action="store_true", help="only check the pictures, do not train"); args = a.parse_args()
    models = get_models(args.models)
    if args.new:
        import shutil
        for d in [x for x in D.FOLDER.iterdir() if x.is_dir()]: shutil.rmtree(d)
    if args.folder: prepare(args.folder, R.Eyes(models))
    if args.check: sys.exit()
    result = train(models, args.steps, args.tests, args.batch); weak = [p["name"] for p in result["products"].values() if p["right"] < GOAL]
    print(f"gastro-dataset.zip: {pack(ROOT / 'gastro-dataset.zip'):.0f} MB"); print("Every product reaches 93%." if not weak else f"Below 93%, no venue gets them yet: {', '.join(weak)}")
