# Gastro Smart camera box

A small computer at the venue (always on, same network as the DVR or cameras) that records first and talks to the internet second.
It opens no port and needs no router settings.

| What fails | What happens |
|---|---|
| Internet | Recording and analysis go on. Afterwards events are sent first, then their video clips, with the time they really happened. |
| Power | Recording stops with the cameras. The box starts by itself, records again with the last known cameras even without internet, and picks up the files from before the cut. At most the last seconds are lost. |
| Clock wrong after a power cut | Moments are kept relative to the start of the machine and corrected with the server's time. |
| Answer from the server lost | The same event is sent again; the server recognises its id, so nothing is counted twice. |
| Camera or program hangs | The stream is restarted; systemd restarts the program. |
| Disk full | The oldest files that are already analysed go first. |

Nothing is kept longer than 48 hours, so an interruption of the internet longer than that loses its oldest part.

## Hardware

- Mini PC or Raspberry Pi 5 with an **SSD** (no SD card). One 4 Mbit/s camera needs about 90 GB for 48 hours.
- In the BIOS: "restore on AC power loss = power on".
- **UPS for the cameras, their switch, this box and the router.** Without power a camera sees nothing; no software can change that. Choose it for the length of your usual power cuts.
- A 4G router as second internet connection is useful, not necessary.

## Setup

1. App, Super Admin > tenant > venue: **Add gateway**, copy id and token (shown once), then **Add camera** with its `rtsp://user:password@address/...`.
2. On the box: `sudo bash gateway/install.sh`, paste id and token.
3. The app shows the camera online within a minute. Logs: `journalctl -u stockvision -f`.

The camera addresses are cached in `/var/lib/stockvision/cameras.json`, readable only by the service, because the box must be able to start without internet.
Deleting the gateway in the app makes the box delete that file at its next contact.

## Recognition

There is no common dataset and no training. Every customer teaches the own products in the app (product > **Teach the camera**): at least 5 pictures full and
3 empty, better 10 and 5, taken from where the camera looks. The box loads them within a minute and compares (`stockvision_gateway/recognise.py`):

1. A general detector (YOLOX-S) and a comparison with how the counter looked before find things on the counter.
2. PP-ResNet50 and a colour comparison say which taught product it looks like, how sure that is, and whether it is full, half full or empty.
3. It is followed until it leaves. Full, recognised and still for 3 seconds = one sale. A hand in front of it or pushing it aside does not count twice.
   Unsure = "needs review". Empty = nothing. Something nobody taught is never a sale.

`install.sh` installs opencv and downloads both models (Apache 2.0, `models.sh`, checked by hash). Without them the box only records.
Another program can be used instead: `"analyzer_command": ["/opt/analyser/run"]` in `/etc/stockvision/config.json`. It is called with `<video file> <camera id>` and prints

`[{"type": "placed", "offset_seconds": 3.2, "confidence": 0.94, "item": "<item id or null>", "track": "<id of this object>", "fill": "full", "stable_ms": 4000}]`

Types: placed, picked_up, moved, returned, removed_unverified, unknown_product. `track` must stay the same for one object across files and never be reused.

**Tested so far only with films put together on a computer** (`tests/scene.py`), not with a real counter. Measure it there before relying on the numbers.
On two CPU cores 20 seconds of a quiet counter take about 3 seconds, with constant movement about 35: then it falls behind and catches up later.

Tests: `bash models.sh tests/models && python3 -m unittest discover -s tests` (needs ffmpeg, opencv and scikit-image for the recognition; pretends a power cut, a wrong clock, missing internet and lost answers against the real program).
