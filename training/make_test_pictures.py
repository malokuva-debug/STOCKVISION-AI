"""Six similar drinks put together from one free photo of a cup, to try the training without real pictures.  python training/make_test_pictures.py <folder>"""
import sys
from functools import lru_cache
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "gateway"))
import cv2
import numpy as np
from tests import scene as S

HUES = {"Espresso": None, "Matcha": 48, "Berry": 165, "Mango": 25, "Cherry": 175, "Violet": 140}; BASE = S.cut()

@lru_cache(None)
def cup(name, state="full"):
    image, alpha = BASE; hsv = cv2.cvtColor(image, cv2.COLOR_BGR2HSV); drink = cv2.morphologyEx(((hsv[:, :, 1] > 90) & (alpha > 128)).astype(np.uint8), cv2.MORPH_CLOSE, np.ones((9, 9))) > 0; hsv = hsv.astype(int)
    if state == "empty": hsv[drink, 1] = 12; hsv[drink, 2] = np.clip(hsv[drink, 2] * 0.35 + 150, 0, 255)
    elif HUES[name]: hsv[drink, 0] = HUES[name]
    return cv2.cvtColor(hsv.astype(np.uint8), cv2.COLOR_HSV2BGR), alpha

S.cup = cup; out = Path(sys.argv[1])
for name in HUES:
    for state, folder, count in (("full", "full", 12), ("empty", "bosh", 6)):
        (out / name / folder).mkdir(parents=True, exist_ok=True)
        for n in range(count): S.picture(out / name / folder / f"IMG_{n:04}.jpg", name, state, n)
    cv2.imwrite(str(out / name / f"{name}.png"), np.dstack(cup(name)))
