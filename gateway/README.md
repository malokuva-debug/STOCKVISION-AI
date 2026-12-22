# STOCKVISION GO recorder

One server on the internet that reads the stream links of all cameras. Nothing is installed at the venue: the Super Admin pastes a link, that is all.

**Set up or update:** rent a small Ubuntu server, add the repository secrets `RECORDER_HOST` and `RECORDER_PASSWORD` (or `RECORDER_SSH_KEY`), then Actions > *Set up recorder* > Run workflow.
One 4 Mbit/s camera needs about 90 GB for 48 hours and 1.3 TB of traffic a month. With less disk the oldest video goes earlier.

## Links

`rtsps://` and `https://` (HLS) are encrypted. `rtsp://` works too, but the picture travels unencrypted. Addresses inside the venue (192.168…, 10…) cannot be reached and are refused.
If the link needs an open port in the venue's router, open only the stream port, allow only the recorder's address, and use a camera user that can only watch.

Links are encrypted in Supabase Vault, never shown again, and given only to the recorder. It keeps them in `/var/lib/stockvision/cameras.json`, readable only by its own system user. It opens no port.

## What it can and cannot do

| What fails | What happens |
|---|---|
| Our server's connection to Supabase | Recording goes on, events and clips are sent afterwards. |
| The server restarts | It records again by itself with the last known links. |
| **Internet or power at the venue** | **The stream stops, so this time is missing.** Only a recorder at the venue (the DVR's own disk) has it. |

Nothing is kept longer than 48 hours.

## Analyser

Recognition is a separate program. In `/etc/stockvision/config.json`: `"analyzer_command": ["/opt/analyser/run"]`. It is called with `<video file> <camera id>` and prints a JSON list:

`[{"type": "placed", "offset_seconds": 3.2, "confidence": 0.94, "item": "<product id or null>", "track": "<id of this object>", "fill": "full", "stable_ms": 4000}]`

Types: placed, picked_up, moved, returned, removed_unverified, unknown_product. `track` must stay the same for one object across files and never be reused, because the server counts one sale per track.
**No analyser is installed yet**: until then it records and reports the cameras, but finds no sales or suspicious activity.

Tests: `python3 -m unittest discover -s tests` (needs ffmpeg).
