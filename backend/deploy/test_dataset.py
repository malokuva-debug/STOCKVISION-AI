import tempfile, unittest
from pathlib import Path
import dataset

JPEG = b"\xff\xd8\xff"


class Fake:
    def __init__(self): self.files, self.rows, self.asked = {}, set(), []
    def sql(self, q):
        self.asked.append(q)
        if "dataset_product(" in q: return {"id": "L1", "pictures": sorted(self.rows), "photo": "library/products/L1.jpg" in self.files}
        import json, re
        now = {x["id"] for x in json.loads(re.search(r", '(\[.*\])'::jsonb", q)[1])}; gone = self.rows - now; self.rows = now
        return [f"library/products/L1/{g}.jpg" for g in gone]
    def upload(self, path, data): self.files[path] = data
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
        s = Fake(); dataset.sync(p, s); self.assertEqual(len(s.files), 9); self.assertIn("Rosé d''Or", s.asked[0])
        s.files = {k: b"" for k in s.files}; dataset.sync(p, s); self.assertEqual(set(s.files.values()), {b""})       # nothing sent twice
        (self.root / "Rosé d'Or/full/0.jpg").unlink(); dataset.sync(dataset.read(self.root)[0], s); self.assertEqual(len(s.files), 8)

    def test_says_what_is_wrong(self):
        self.put("Cola/full/a.jpg", b"PNG"); self.put("Cola/b.jpg"); self.put("cola /photo.jpg"); self.put("Fanta/full/1.jpg"); self.put("Fanta/empty/1.jpg")
        self.assertEqual(len(dataset.read(self.root)[1]), 4)


if __name__ == "__main__": unittest.main()
