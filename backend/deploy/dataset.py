#!/usr/bin/env python3
"""Loads the default dataset (dataset/products) into the product library. `--check` only looks at the files.
Runs at the end of deploy.sh with SUPABASE_ACCESS_TOKEN and PROJECT_REF. Can be repeated: only new pictures are sent."""
import json, os, sys, urllib.request, uuid
from pathlib import Path

FOLDER = Path(__file__).resolve().parents[2] / "dataset" / "products"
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
            if where != "photo.jpg" and not state: wrong.append(f"{name}/{where}: only photo.jpg, names.txt and pictures in full, half or empty"); continue
            data = f.read_bytes()
            if data[:3] != b"\xff\xd8\xff" or len(data) > LIMIT: wrong.append(f"{name}/{where}: must be a JPEG of at most {LIMIT // 1000} KB"); continue
            if not state: product["photo"] = data; continue
            i = str(uuid.uuid5(SPACE, product["id"] + data.hex()))
            if i in seen: wrong.append(f"{name}/{where}: the same picture as {seen[i]}"); continue
            seen[i] = where; product["pictures"].append({"id": i, "state": state, "data": data})
        count = {s: sum(p["state"] == s for p in product["pictures"]) for s in STATES}
        if max(count.values()) > MOST: wrong.append(f"{name}: at most {MOST} pictures of each kind")
        product["ready"] = count["full"] >= 5 and count["empty"] >= 3; product["count"] = count
        products.append(product)
    return products, wrong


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

    def upload(self, path, data): self.call("POST", f"https://{self.project}.supabase.co/storage/v1/object/reference-images/{path}", self.key, data, "image/jpeg", **{"x-upsert": "true", "apikey": self.key})

    def remove(self, paths): self.call("DELETE", f"https://{self.project}.supabase.co/storage/v1/object/reference-images", self.key, json.dumps({"prefixes": paths}).encode(), apikey=self.key)


def sync(products, server):
    for p in products:
        names = "array[" + ",".join(map(text, p["names"])) + "]::text[]"
        there = server.sql(f"select private.dataset_product({text(p['id'])}, {text(p['name'])}, {names}) as r")
        if there is None: print(f"{p['name']}: removed from the library in the app, left alone"); continue
        folder, new = f"library/products/{there['id']}", [x for x in p["pictures"] if x["id"] not in there["pictures"]]
        if p["photo"] and not there["photo"]: server.upload(folder + ".jpg", p["photo"])
        for x in new: server.upload(f"{folder}/{x['id']}.jpg", x["data"])
        gone = server.sql(f"select private.dataset_pictures({text(there['id'])}, {text(json.dumps([{'id': x['id'], 'state': x['state']} for x in p['pictures']]))}::jsonb) as r")
        if gone: server.remove(gone)
        print(f"{p['name']}: {len(new)} new, {len(gone)} removed, {'ready' if p['ready'] else 'not ready yet: at least 5 full and 3 empty'}")


if __name__ == "__main__":
    products, wrong = read()
    for w in wrong: print(f"::error::{w}")
    if wrong: sys.exit(1)
    print(f"Default dataset: {len(products)} products, {sum(p['ready'] for p in products)} ready")
    if "--check" not in sys.argv and products: sync(products, Server(os.environ["PROJECT_REF"], os.environ["SUPABASE_ACCESS_TOKEN"]))
