import tempfile, unittest
from pathlib import Path
import dataset

JPEG = b"\xff\xd8\xff"


class Fake:
    def __init__(self): self.files, self.rows, self.asked = {}, set(), []
    def sql(self, q):
        self.asked.append(q)
        if "dataset_measured(" in q: self.measured = q; return ""
        if "library_products l where" in q: return self.library
        if "has_network(" in q: return any(f.endswith(".onnx") for f in self.files)
        if "dataset_network(" in q: self.network = q; return []
        if "dataset_product(" in q: return {"id": "L1", "pictures": sorted(self.rows), "photo": "library/products/L1.jpg" in self.files}
        import json, re
        now = {x["id"] for x in json.loads(re.search(r", '(\[.*\])'::jsonb", q)[1])}; gone = self.rows - now; self.rows = now
        return [f"library/products/L1/{g}.jpg" for g in gone]
    def upload(self, path, data): self.files[path] = data
    def download(self, path): return JPEG + path.encode()
    def remove(self, paths): [self.files.pop(p) for p in paths]


class Dataset(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory(); self.root = Path(self.t.name); self.addCleanup(self.t.cleanup)
    def put(self, path, data=JPEG): f = self.root / path; f.parent.mkdir(parents=True, exist_ok=True); f.write_bytes(data)

    def test_loads_once_and_follows_changes(self):
        for i in range(5): self.put(f"Rosé d'Or/full/{i}.jpg", JPEG + bytes([i]))
        for i in range(3): self.put(f"Rosé d'Or/empty/{i}.jpg", JPEG + bytes([9, i]))
        self.put("Rosé d'Or/photo.jpg"); self.put("Rosé d'Or/names.txt", "Roze\n\n".encode())
        p, wrong = dataset.read(self.root); self.assertEqual(wrong, []); self.assertTrue(p[0]["ready"])
        result = {'products': {p[0]['id']: {'right': 0.95, 'pictures': sorted(x['id'] for x in p[0]['pictures'])}}}; s = Fake(); dataset.sync(p, s, result); self.assertIn('0.95', s.measured); self.assertEqual(len(s.files), 9); self.assertIn("Rosé d''Or", s.asked[0])
        s.files = {k: b"" for k in s.files}; dataset.sync(p, s); self.assertEqual(set(s.files.values()), {b""})       # nothing sent twice
        (self.root / "Rosé d'Or/full/0.jpg").unlink(); dataset.sync(dataset.read(self.root)[0], s, result); self.assertEqual(len(s.files), 8); self.assertIn('null', s.measured)       # other pictures, another measurement

    def test_says_what_is_wrong(self):
        self.put("Cola/full/a.jpg", b"PNG"); self.put("Cola/b.txt"); self.put("cola /photo.jpg"); self.put("Fanta/full/1.jpg"); self.put("Fanta/empty/1.jpg")
        self.assertEqual(len(dataset.read(self.root)[1]), 4)

    def test_saves_what_was_photographed_in_the_app(self):
        a, b, gone = ("%08d-0000-4000-8000-000000000000" % n for n in (1, 2, 3)); self.put("Cola/photo.png", b"\x89PNG"); self.put(f"Cola/full/{gone}.jpg", JPEG + b"3"); self.put("Cola/full/own.jpg", JPEG + b"4")
        s = Fake(); s.library = [{"id": "L", "name": "Cola", "names": ["Kola"], "photo": True, "pictures": [{"id": a, "path": "x/1", "state": "full"}, {"id": b, "path": "x/2", "state": "empty"}]}, {"id": "M", "name": "Tea/Lemon", "names": [], "photo": True, "pictures": []}]
        for _ in range(2): dataset.fetch(s, self.root)
        p, wrong = dataset.read(self.root); self.assertEqual(wrong, []); self.assertEqual([x["name"] for x in p], ["Cola", "Tea-Lemon"])
        self.assertEqual(p[0]["photo"], b"\x89PNG"); self.assertEqual(p[0]["names"], ["Kola"]); ids = {x["id"] for x in p[0]["pictures"]}; self.assertEqual(len(ids), 3); self.assertTrue({a, b} <= ids and gone not in ids)
    def test_only_the_measured_network_goes_out(self):
        import hashlib
        f = self.root / "network.onnx"; f.write_bytes(b"net"); sha = hashlib.sha256(b"net").hexdigest(); s = Fake()
        for _ in range(2): dataset.send_network(s, *dataset.network({"network": sha}, f))
        self.assertEqual(list(s.files), [f"library/network/{sha}.onnx"]); self.assertIn(sha, s.network); self.assertEqual(dataset.network({}, f), (None, None))
        f.write_bytes(b"other"); self.assertRaises(ValueError, dataset.network, {"network": sha}, f)

if __name__ == "__main__": unittest.main()
