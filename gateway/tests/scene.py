"""A counter filmed from above, put together from one real photo of a cup (skimage.data.coffee, CC0): other drinks are the same cup with another
colour inside and outside, an empty one shows the bottom of the cup."""
import subprocess
from pathlib import Path
import cv2
import numpy as np
from skimage import data as samples

CUP = (118, 40, 480, 385)                  # where cup and saucer are in the photo

def cut() -> tuple[np.ndarray, np.ndarray]:
    photo = cv2.cvtColor(samples.coffee(), cv2.COLOR_RGB2BGR); mask = np.zeros(photo.shape[:2], np.uint8); x1, y1, x2, y2 = CUP
    cv2.grabCut(photo, mask, (x1, y1, x2 - x1, y2 - y1), np.zeros((1, 65)), np.zeros((1, 65)), 6, cv2.GC_INIT_WITH_RECT)
    alpha = cv2.GaussianBlur(np.where((mask == 1) | (mask == 3), 255, 0).astype(np.uint8), (5, 5), 0)
    return photo[y1:y2, x1:x2], alpha[y1:y2, x1:x2]

def cup(product: str, state: str = "full") -> tuple[np.ndarray, np.ndarray]:
    image, alpha = cut(); hsv = cv2.cvtColor(image, cv2.COLOR_BGR2HSV); drink = (hsv[:, :, 1] > 90) & (alpha > 128)
    drink = cv2.morphologyEx(drink.astype(np.uint8), cv2.MORPH_CLOSE, np.ones((9, 9))) > 0; hsv = hsv.astype(int)
    if state == "empty": hsv[drink, 1] = 12; hsv[drink, 2] = np.clip(hsv[drink, 2] * 0.35 + 150, 0, 255)
    elif product == "matcha": hsv[drink, 0] = 48
    elif product == "berry": hsv[drink, 0] = 165; hsv[drink, 1] = np.clip(hsv[drink, 1] + 40, 0, 255)
    return cv2.cvtColor(hsv.astype(np.uint8), cv2.COLOR_HSV2BGR), alpha

def table(w=960, h=540, seed=1, light=1.0) -> np.ndarray:
    r = np.random.default_rng(seed); grain = cv2.resize(r.normal(0, 14, (h // 6, 8)).astype(np.float32), (w, h), interpolation=cv2.INTER_CUBIC)
    return np.clip((np.array([92, 118, 140], np.float32) + grain[:, :, None]) * light, 0, 255).astype(np.uint8)

def put(scene: np.ndarray, thing: tuple[np.ndarray, np.ndarray], x: float, y: float, size: float = 170, turn: float = 0, light: float = 1.0) -> None:
    """Centre at x, y; `size` is the width in pixels."""
    image, alpha = thing; h, w = image.shape[:2]; m = cv2.getRotationMatrix2D((w / 2, h / 2), turn, size / w); m[:, 2] += (x - w / 2, y - h / 2); shape = scene.shape[1::-1]
    a = cv2.warpAffine(alpha, m, shape, flags=cv2.INTER_AREA)[:, :, None].astype(np.float32) / 255; i = np.clip(cv2.warpAffine(image, m, shape, flags=cv2.INTER_AREA).astype(np.float32) * light, 0, 255)
    scene[:] = (scene * (1 - a) + i * a).astype(np.uint8)

def hand(scene: np.ndarray, x: float, y: float) -> None: cv2.ellipse(scene, (int(x), int(y)), (130, 105), 20, 0, 360, (120, 150, 205), -1); cv2.line(scene, (int(x), int(y)), (int(x) + 60, 540), (120, 150, 205), 110)

def picture(path: Path, product: str, state: str, n: int) -> None:
    """Taken by hand: other distance, turn, light and table every time."""
    r = np.random.default_rng([n, *product.encode(), *state.encode()]); light = r.uniform(0.75, 1.2); scene = table(900, 900, 100 + n, light)
    put(scene, cup(product, state), 450 + r.uniform(-60, 60), 450 + r.uniform(-60, 60), r.uniform(380, 620), r.uniform(-60, 60), light); cv2.imwrite(str(path), scene, [cv2.IMWRITE_JPEG_QUALITY, 85])

def film(path: Path, seconds: float, draw, fps: int = 10, noise: float = 2.5) -> None:
    r = np.random.default_rng(5); base = table()
    p = subprocess.Popen(["ffmpeg", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "960x540", "-r", str(fps), "-i", "-", "-c:v", "libx264", "-preset", "veryfast", "-crf", "27", "-pix_fmt", "yuv420p", "-f", "mpegts", "-y", str(path)], stdin=subprocess.PIPE)
    for n in range(round(seconds * fps)):
        scene = base.copy(); draw(scene, n / fps); scene = np.clip(scene + r.normal(0, noise, scene.shape[:2])[:, :, None], 0, 255).astype(np.uint8); p.stdin.write(scene[:, :, ::-1].tobytes())
    p.stdin.close(); p.wait()
