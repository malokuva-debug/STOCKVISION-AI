#!/usr/bin/env python3
"""Loads the default dataset (dataset/products) into the product library. `--check` only looks at the files; `--fetch` goes the other way: what the
Super Admin photographed in the app is saved in the source code.
Runs at the end of deploy.sh with SUPABASE_ACCESS_TOKEN and PROJECT_REF. Can be repeated: only new pictures are sent."""
import hashlib, json, os, re, sys, urllib.request, uuid
from pathlib import Path

FOLDER = Path(__file__).resolve().parents[2] / "dataset" / "products"
RESULT, GOAL = FOLDER.parent / "result.json", 0.93          # written by training/train.py
NETWORK = FOLDER.parent / "network.onnx"                       # the network trained on a PC or Google Colab
STATES, SPACE, LIMIT, MOST = ("full", "half", "empty"), uuid.UUID("6e0b1c52-7f1d-5a3e-9a44-2f0f5b0c7d11"), 1_500_000, 40


def plain(name): return " ".join(name.split()).lower()


def read(folder=FOLDER):
    """The products of the folder and everything that is wrong with it."""
    products, wrong, names, seen = [], [], {}, {}
    for d in sorted(p for p in folder.iterdir() if p.is_dir()):
        name = " ".join(d.name.split())
        others = [x.strip() for x in (d / "names.txt").read_text("utf-8").splitlines() if x.strip()] if (d / "names.txt").exists() else []
        if len(others) > 30 or any(len(n) > 120 for n in [name, *others]): wrong.append(f"{name}: at most 30 other names of 120 letters")
        for n in {plain(x) for x in [name, *others]}:
            if n in names: wrong.append(f"{name}: '{n}' is already the name of {names[n]}")
            names[n] = name
        product = {"id": str(uuid.uuid5(SPACE, plain(name))), "name": name, "names": others, "photo": None, "pictures": []}
        for f in sorted(d.rglob("*")):
            if f.is_dir() or f.name.startswith(".") or f == d / "names.txt": continue
            where = f.relative_to(d).as_posix()
            state = f.parent.name if f.parent.parent == d and f.parent.name in STATES else None
            if not state and (f.parent != d or f.suffix.lower() not in (".jpg", ".jpeg", ".png") or product["photo"]): wrong.append(f"{name}/{where}: only one product image, names.txt and pictures in full, half or empty"); continue
            data = f.read_bytes()
            if data[:3] != b"\xff\xd8\xff" and (state or data[:4] != b"\x89PNG") or len(data) > LIMIT: wrong.append(f"{name}/{where}: must be a JPEG (the product image may be a PNG) of at most {LIMIT // 1000} KB"); continue
            if not state: product["photo"] = data; continue
            i = f.stem[-36:].lower() if re.fullmatch(r"(\d+-)?[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", f.stem.lower()) else str(uuid.uuid5(SPACE, product["id"] + data.hex()))
            if i in seen: wrong.append(f"{name}/{where}: the same picture as {seen[i]}"); continue
            seen[i] = where; product["pictures"].append({"id": i, "state": state, "data": data})
        count = {s: sum(p["state"] == s for p in product["pictures"]) for s in STATES}
        if max(count.values()) > MOST: wrong.append(f"{name}: at most {MOST} pictures of each kind")
        product["ready"] = count["full"] >= 5 and count["empty"] >= 3; product["count"] = count
        products.append(product)
    return products, wrong


def measured(product, result):
    """How well it is recognised, if exactly these pictures were measured."""
    r = result.get("products", {}).get(product["id"], {})
    return r["right"] if r and r["pictures"] == sorted(x["id"] for x in product["pictures"]) else None


def text(s): return "'" + s.replace("'", "''") + "'"


class Server:
    def __init__(self, project, token):
        self.project, self.token = project, token
        keys = self.call("GET", f"https://api.supabase.com/v1/projects/{project}/api-keys?reveal=true", token)
        self.key = next((k["api_key"] for k in keys if k.get("name") == "service_role"), None) or next(k["api_key"] for k in keys if k.get("type") == "secret")
        print(f"::add-mask::{self.key}")

    def call(self, method, url, key, body=None, kind="application/json", **headers):
        r = urllib.request.Request(url, body, {"Authorization": f"Bearer {key}", "Content-Type": kind, "User-Agent": "gastro-smart-deploy", **headers}, method=method)
        with urllib.request.urlopen(r, timeout=120) as a: return json.loads(a.read() or b"null")

    def sql(self, query): return self.call("POST", f"https://api.supabase.com/v1/projects/{self.project}/database/query", self.token, json.dumps({"query": query}).encode())[0]["r"]

    def upload(self, path, data): self.call("POST", f"https://{self.project}.supabase.co/storage/v1/object/reference-images/{path}", self.key, data, "image/png" if data[:4] == b"\x89PNG" else "image/jpeg" if data[:2] == b"\xff\xd8" else "application/octet-stream", **{"x-upsert": "true", "apikey": self.key})

    def download(self, path):
        r = urllib.request.Request(f"https://{self.project}.supabase.co/storage/v1/object/reference-images/{path}", headers={"Authorization": f"Bearer {self.key}", "apikey": self.key})
        with urllib.request.urlopen(r, timeout=120) as a: return a.read()

    def remove(self, paths): self.call("DELETE", f"https://{self.project}.supabase.co/storage/v1/object/reference-images", self.key, json.dumps({"prefixes": paths}).encode(), apikey=self.key)


def fetch(server, folder=FOLDER):
    """Library -> source code. Pictures deleted in the app are deleted here too; those that were never loaded stay."""
    have = {p["id"]: p for p in read(folder)[0]}; dirs = {plain(d.name): d for d in folder.iterdir() if d.is_dir()}
    for l in server.sql("""select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'names', l.other_names, 'photo', exists (select 1 from storage.objects where bucket_id = 'reference-images' and name = 'library/products/' || l.id || '.jpg'),
        'pictures', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'path', p.storage_path, 'state', p.state) order by p.created_at, p.id), '[]') from public.library_pictures p where p.library_id = l.id)) order by l.name), '[]') as r from public.library_products l where l.is_active"""):
        d = dirs.get(plain(l["name"])) or folder / re.sub(r'[/\\:*?"<>|\x00-\x1f]', "-", l["name"]).strip(". "); d.mkdir(parents=True, exist_ok=True); new = 0
        if l["names"]: (d / "names.txt").write_text("\n".join(l["names"]) + "\n", "utf-8")
        if l["photo"] and not any(f.is_file() and f.suffix.lower() in (".jpg", ".jpeg", ".png") for f in d.iterdir()): data = server.download(f"library/products/{l['id']}.jpg"); (d / ("photo.png" if data[:4] == b"\x89PNG" else "photo.jpg")).write_bytes(data)
        there = {x["id"] for p in have.values() if plain(p["name"]) == plain(d.name) for x in p["pictures"]}; wanted = {x["id"] for x in l["pictures"]}
        for n, x in enumerate(l["pictures"]):
            if x["id"] in there: continue
            (d / x["state"]).mkdir(exist_ok=True); (d / x["state"] / f"{n + 1:03}-{x['id']}.jpg").write_bytes(server.download(x["path"])); new += 1
        for f in d.glob("*/*.jpg"):
            if re.fullmatch(r"(\d+-)?[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}", f.stem) and f.stem[-36:] not in wanted: f.unlink()
        print(f"{l['name']}: {new} new pictures")


def sync(products, server, result=None):
    for p in products:
        names = "array[" + ",".join(map(text, p["names"])) + "]::text[]"
        there = server.sql(f"select private.dataset_product({text(p['id'])}, {text(p['name'])}, {names}) as r")
        if there is None: print(f"{p['name']}: removed from the library in the app, left alone"); continue
        folder, new = f"library/products/{there['id']}", [x for x in p["pictures"] if x["id"] not in there["pictures"]]
        if p["photo"] and not there["photo"]: server.upload(folder + ".jpg", p["photo"])
        for x in new: server.upload(f"{folder}/{x['id']}.jpg", x["data"])
        gone = server.sql(f"select private.dataset_pictures({text(there['id'])}, {text(json.dumps([{'id': x['id'], 'state': x['state']} for x in p['pictures']]))}::jsonb) as r")
        if gone: server.remove(gone)
        m = measured(p, result or {}); server.sql(f"select to_jsonb(private.dataset_measured({text(there['id'])}, {'null' if m is None else m})::text) as r")
        print(f"{p['name']}: {len(new)} new, {len(gone)} removed, " + ("not ready yet: at least 5 full and 3 empty" if not p["ready"] else "not measured yet" if m is None else f"recognised {m:.1%}" + ("" if m >= GOAL else ", below 93%, venues do not get it")))


def network(result, file=NETWORK):
    """The trained network, if it is the one that was measured."""
    if not result.get("network"): return None, None
    data = file.read_bytes() if file.exists() else b""; sha = hashlib.sha256(data).hexdigest()
    if sha != result["network"]: raise ValueError("dataset/network.onnx is not the network that was measured. Take result.json and network.onnx from the same training.")
    return sha, data


def send_network(server, sha, data):
    """First the file, then the word that it is there."""
    if sha and not server.sql(f"select to_jsonb(private.has_network({text(sha)})) as r"): server.upload(f"library/network/{sha}.onnx", data)
    old = server.sql(f"select private.dataset_network({text(sha) if sha else 'null'}) as r")
    if old: server.remove(old)
    print("Trained network: " + (f"{len(data) / 1e6:.0f} MB, every recorder box loads it" if sha else "none, the boxes use the general one"))


def connect(): return Server(os.environ["PROJECT_REF"], os.environ["SUPABASE_ACCESS_TOKEN"])


if __name__ == "__main__":
    if "--fetch" in sys.argv: fetch(connect())
    products, wrong = read(); result = json.loads(RESULT.read_text("utf-8")) if RESULT.exists() else {}
    for w in wrong: print(f"::error::{w}")
    if wrong: sys.exit(1)
    sha, data = network(result)
    print(f"Default dataset: {len(products)} products, {sum(p['ready'] for p in products)} with enough pictures, {sum((measured(p, result) or 0) >= GOAL for p in products)} recognised at 93% or better")
    if not {"--check", "--fetch"} & set(sys.argv) and (products or sha): server = connect(); send_network(server, sha, data); sync(products, server, result)
