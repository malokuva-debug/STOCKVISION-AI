"""Teaches three drinks with pictures and films orders. Needs the two models (tests/models or MODELS) and opencv; without them it is skipped."""
import json, os, tempfile, time, unittest, uuid
from functools import lru_cache
from pathlib import Path
MODELS = Path(os.environ.get("MODELS", Path(__file__).parent / "models"))
try:
    import cv2
    import numpy as np
    from tests import scene as S
    from stockvision_gateway import recognise as R
    READY = all((MODELS / m).exists() for m in ("detector.onnx", "features.onnx"))
except ImportError: READY = False
DRINKS = ("espresso", "matcha", "berry")


@unittest.skipUnless(READY, "needs opencv and the models")
class Counter(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(); cls.folder = Path(cls.tmp.name); (cls.folder / "examples").mkdir(); products = []
        S.cup = lru_cache(None)(S.cup)
        for p in DRINKS:
            pictures = []
            for state, count in (("full", 10), ("empty", 5)):                        # as many as the app recommends
                for n in range(count): u = str(uuid.uuid4()); S.picture(cls.folder / "examples" / f"{u}.jpg", p, state, n); pictures.append({"id": u, "state": state})
            products.append({"item": p, "name": p, "pictures": pictures})
        (cls.folder / "examples.json").write_text(json.dumps({"version": "1", "stable_ms": 3000, "products": products})); R.Knowledge.learn(cls.folder, R.Eyes(MODELS))
        start = time.time(); R.Knowledge.learn(cls.folder, R.Eyes(MODELS)); cls.again = time.time() - start
    @classmethod
    def tearDownClass(cls): cls.tmp.cleanup()

    def film(self, seconds, draw):
        """In files of ten seconds, each looked at by a new start of the program, like on the box."""
        camera, out = str(uuid.uuid4()), []
        for k in range(0, seconds, 10):
            S.film(self.folder / "v.ts", 10, lambda s, t: draw(s, t + k))
            out += [(round(k + e["offset_seconds"], 1), e["type"], e["item"], e["fill"], e["confidence"] >= 0.9) for e in R.watch(self.folder, MODELS, self.folder / "v.ts", camera, "boot", 1000.0 + k)]
        return out
    def sales(self, events): return [(round(at), item) for at, kind, item, fill, sure in events if kind == "placed" and fill == "full" and sure]

    def test_learns_every_picture_only_once(self): self.assertLess(self.again, 5)

    def test_every_order_counts_once(self):
        def orders(s, t):
            if 2 <= t < 24: S.put(s, S.cup("espresso"), 200 + 90 * min(1, max(0, t - 15)), 300)       # pushed aside after 15 seconds
            if 9 <= t < 13: S.hand(s, 230, 300)                                                      # covered by a hand
            if t >= 5: S.put(s, S.cup("matcha", "empty"), 520, 300, 165, 20)                         # an empty one comes back
            if t >= 17: S.put(s, S.cup("berry"), 760, 280, 160, -15)
        self.assertEqual(self.sales(self.film(30, orders)), [(5, "espresso"), (20, "berry")])

    def test_the_same_drink_again_is_another_sale(self):
        def orders(s, t):
            if 2 <= t < 9 or t >= 14: S.put(s, S.cup("espresso"), 300, 300)
            if t >= 12: S.put(s, S.cup("espresso"), 620, 300, 165, 25)
        self.assertEqual([i for _, i in self.sales(self.film(20, orders))], ["espresso"] * 3)

    def test_drinking_it_is_not_a_sale_but_the_next_one_is(self):
        def orders(s, t):
            if 2 <= t < 9 or t >= 16: S.put(s, S.cup("espresso"), 400, 300)
            if 9 <= t < 16: S.put(s, S.cup("espresso", "empty"), 400, 300)
        self.assertEqual([i for _, i in self.sales(self.film(30, orders))], ["espresso"] * 2)

    def test_what_nobody_taught_is_never_a_sale(self):
        image, alpha = S.cut(); hsv = cv2.cvtColor(image, cv2.COLOR_BGR2HSV); drink = (hsv[:, :, 1] > 90) & (alpha > 128); hsv[drink, 0] = 110; blue = (cv2.cvtColor(hsv, cv2.COLOR_HSV2BGR), alpha)
        self.assertEqual(self.sales(self.film(20, lambda s, t: S.put(s, blue, 400, 300) if t >= 2 else None)), [])

    def test_taken_away_before_it_counted(self):
        self.assertEqual([(k, i) for _, k, i, _, _ in self.film(20, lambda s, t: S.put(s, S.cup("matcha"), 400, 300) if 3 <= t < 5.4 else None)], [("picked_up", "matcha")])


if __name__ == "__main__": unittest.main()
