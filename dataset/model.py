#!/usr/bin/env python3
"""The default dataset as a model: prepares labelled pictures and measures how well the products are recognised.

    python3 dataset/model.py prepare <folder>      <folder>/Coca-Cola 220ml/{full,half,empty}/*.jpg and Coca-Cola 220ml/Coca-Cola.png  ->  dataset/products
    python3 dataset/model.py measure               trains and tests with pictures left out; writes dataset/result.json. Fails below 93%.
It uses the program of the recorder box itself, so what is measured is what runs at the venue. MODELS = folder with the two models (gateway/models.sh)."""
import json, os, sys, uuid
from pathlib import Path
import cv2
import numpy as np

ROOT = Path(__file__).resolve().parents[1]; sys.path[:0] = [str(ROOT / "gateway"), str(ROOT / "backend/deploy")]
import dataset as D
from stockvision_gateway import recognise as R
RESULT, GOAL = ROOT / "dataset" / "result.json", 0.93


def looks(image, box, eyes, seed):
    """As the camera sees it: 90 to 220 pixels high, noise, compression, other light, not cut out perfectly."""
    r = np.random.default_rng(seed); out = []; h, w = image.shape[:2]; bw, bh = box[2] - box[0], box[3] - box[1]
    for size in (90, 140, 220):
        k = min(1.0, size / max(bw, bh)); small = cv2.convertScaleAbs(cv2.resize(image, None, fx=k, fy=k, interpolation=cv2.INTER_AREA), alpha=r.uniform(0.7, 1.25))
        small = np.clip(small + r.normal(0, 4, small.shape), 0, 255).astype(np.uint8); small = cv2.imdecode(cv2.imencode(".jpg", small, [cv2.IMWRITE_JPEG_QUALITY, 60])[1], 1)
        d = r.uniform(-0.06, 0.06, 4); cut = [(box[0] + d[0] * bw) * k, (box[1] + d[1] * bh) * k, (box[2] + d[2] * bw) * k, (box[3] + d[3] * bh) * k]
        out.append(eyes.look(small, [max(0, cut[0]), max(0, cut[1]), min(small.shape[1], cut[2]), min(small.shape[0], cut[3])]))
    return out


def measure(folder, models, say=print):
    products, wrong = D.read(folder); eyes = R.Eyes(models); views, owner, state, seen, names = [], [], [], [], []
    for w in wrong: say("wrong:", w)
    if wrong: return None
    for p in (p for p in products if p["ready"]):
        for x in p["pictures"]:
            image = R.Knowledge.fitting(cv2.imdecode(np.frombuffer(x["data"], np.uint8), 1)); box, _ = R.Knowledge.box_of(image, eyes)
            views.append(np.stack(R.Knowledge.views_of(image, eyes))); owner.append(len(names)); state.append(R.STATES.index(x["state"])); seen.append(looks(image, box, eyes, len(seen)))
        names.append(p); say(f"looked at {p['name']}")
    if not names: say("no product has 5 full and 3 empty pictures yet"); return None
    q = R.Knowledge.measure(np.stack(views), np.array(owner), np.array(state), lambda i: seen[i])
    rows = {names[n]["id"]: {"name": names[n]["name"], **q[n], "pictures": sorted(x["id"] for x in names[n]["pictures"])} for n in sorted(q)}
    total = sum(r["looks"] for r in rows.values()); every = {k: round(sum(r[k] * r["looks"] for r in rows.values()) / total, 3) for k in ("right", "sure", "wrong")}
    say(f"\n{'':32}recognised   by itself   wrongly")
    for r in [*sorted(rows.values(), key=lambda r: r["right"]), {"name": "TOGETHER", **every}]: say(f"{r['name'][:30]:32}{r['right']:>9.1%}{r['sure']:>12.1%}{r['wrong']:>10.1%}{'' if r['right'] >= GOAL else '   below 93%: take more pictures'}")
    return {"goal": GOAL, **every, "looks": total, "products": rows}


def prepare(source, models):
    """Turns, shrinks and checks the pictures. Blurred ones, copies and those without a visible product are named and left out."""
    eyes, before = R.Eyes(models), []
    for d in sorted(p for p in source.iterdir() if p.is_dir() and not p.name.startswith((".", "__"))):
        target = D.FOLDER / " ".join(d.name.split()); counts = {}
        for f in sorted(d.rglob("*")):
            if f.is_dir() or f.name.startswith("."): continue
            if f.name.lower() in ("names.txt",): (target).mkdir(parents=True, exist_ok=True); (target / "names.txt").write_bytes(f.read_bytes()); continue
            state = f.parent.name.lower(); image = cv2.imread(str(f), cv2.IMREAD_UNCHANGED if state not in R.STATES else cv2.IMREAD_COLOR)
            if image is None: print(f"left out, cannot be read (HEIC? choose 'Most Compatible' in iPhone Settings > Camera > Formats): {f}"); continue
            k = min(1.0, (1000 if state in R.STATES else 900) / max(image.shape[:2])); image = cv2.resize(image, None, fx=k, fy=k, interpolation=cv2.INTER_AREA) if k < 1 else image
            if state not in R.STATES:
                target.mkdir(parents=True, exist_ok=True); clear = image.ndim == 3 and image.shape[2] == 4; [x.unlink() for x in target.glob("photo.*")]
                cv2.imwrite(str(target / ("photo.png" if clear else "photo.jpg")), image, [] if clear else [cv2.IMWRITE_JPEG_QUALITY, 88]); counts["photo"] = 1; continue
            tiny = cv2.resize(cv2.cvtColor(image, cv2.COLOR_BGR2GRAY), (24, 24), interpolation=cv2.INTER_AREA).astype(int)
            if any(np.abs(tiny - b).mean() < 1.5 for b in before): print(f"left out, the same picture twice: {f}"); continue
            box, found = R.Knowledge.box_of(image, eyes); x1, y1, x2, y2 = (int(v) for v in box)
            if cv2.Laplacian(cv2.cvtColor(image[y1:y2, x1:x2], cv2.COLOR_BGR2GRAY), cv2.CV_64F).var() < 25: print(f"left out, blurred: {f}"); continue
            if not found: print(f"please check, the product is hard to see: {f}")
            before.append(tiny); (target / state).mkdir(parents=True, exist_ok=True); counts[state] = counts.get(state, 0) + 1
            cv2.imwrite(str(target / state / f"{uuid.uuid5(D.SPACE, f.name + tiny.tobytes().hex())}.jpg"), image, [cv2.IMWRITE_JPEG_QUALITY, 88])
        print(f"{target.name}: " + ", ".join(f"{v} {k}" for k, v in counts.items()))


if __name__ == "__main__":
    models = Path(os.environ.get("MODELS", ROOT / "gateway/tests/models"))
    if sys.argv[1:2] == ["prepare"]: prepare(Path(sys.argv[2]), models)
    elif sys.argv[1:] == ["measure"]:
        result = measure(D.FOLDER, models)
        if result: RESULT.write_text(json.dumps(result, indent=1, ensure_ascii=False) + "\n")
        sys.exit(0 if result and result["right"] >= GOAL and all(r["right"] >= GOAL for r in result["products"].values()) else 1)
    else: sys.exit(__doc__)
