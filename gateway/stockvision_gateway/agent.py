"""Small Linux gateway agent. Secrets stay in a local, permission-restricted file."""
from __future__ import annotations
import json, os, socket, subprocess, time, urllib.request, urllib.error, uuid, hashlib, shutil, tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any

VERSION = "0.5.0"

@dataclass(frozen=True)
class Camera:
    camera_id: str
    gateway_id: str
    credential_ref: str
    protocol: str
    segment_seconds: int = 60


def load_config(path: Path) -> tuple[dict[str, Any], list[Camera]]:
    if os.name != "nt" and path.stat().st_mode & 0o077:
        raise PermissionError("gateway config must be private (chmod 600)")
    raw = json.loads(path.read_text())
    # Cameras normally come from the server, where the Super Admin sets them up. A local "cameras" list replaces that.
    required = ("supabase_url", "gateway_id", "recording_dir") + (("secret_store",) if raw.get("cameras") else ())
    raw["gateway_token"] = os.environ.get("STOCKVISION_GATEWAY_TOKEN", raw.get("gateway_token", ""))
    if any(not raw.get(k) for k in required) or not raw["gateway_token"]:
        raise ValueError("missing required gateway configuration")
    cameras = []
    for item in raw.get("cameras", []):
        if item.get("protocol") not in ("rtsp", "onvif"):
            raise ValueError("unsupported camera protocol")
        if item.get("gateway_id") != raw["gateway_id"]:
            raise ValueError("camera gateway_id mismatch")
        cameras.append(Camera(item["camera_id"], item["gateway_id"], item["credential_ref"], item["protocol"], int(item.get("segment_seconds", 60))))
    return raw, cameras


def fetch_remote_config(config: dict[str, Any]) -> tuple[list[Camera], dict[str, str], bool]:
    """Cameras and their addresses from the server. The addresses stay in memory and are never written to disk or logged."""
    url = config["supabase_url"].rstrip("/") + "/functions/v1/gateway-config"
    request = urllib.request.Request(url, headers={"x-camera-gateway-token": config["gateway_token"], "x-gateway-id": config["gateway_id"], "x-gateway-version": VERSION})
    with urllib.request.urlopen(request, timeout=20) as response:
        payload = json.loads(response.read().decode("utf-8"))
    cameras, streams = [], {}
    for item in payload["cameras"]:
        camera_id = str(uuid.UUID(str(item["camera_id"])))
        if not str(item["url"]).startswith(("rtsp://", "rtsps://")):
            continue
        cameras.append(Camera(camera_id, config["gateway_id"], camera_id, str(item["protocol"]), int(config.get("segment_seconds", 60))))
        streams[camera_id] = str(item["url"])
    return cameras, streams, payload.get("recordings") is True


def receiving(config: dict[str, Any], camera: Camera, now: float | None = None) -> bool:
    """True while pictures really arrive: the newest segment file is still growing."""
    root = Path(config["recording_dir"]) / camera.camera_id
    newest = max((p.stat().st_mtime for p in root.glob("*.ts")), default=0) if root.exists() else 0
    return (time.time() if now is None else now) - newest < 45


def stop(process: subprocess.Popen) -> None:
    process.terminate()
    try: process.wait(timeout=10)
    except subprocess.TimeoutExpired: process.kill()


def resolve_stream(camera: Camera, secret_store: dict[str, str]) -> str:
    value = secret_store.get(camera.credential_ref)
    if not value or not value.startswith(("rtsp://", "rtsps://")):
        raise ValueError("credential reference missing or invalid")
    return value


def post_heartbeat(config: dict[str, Any], camera: Camera, state: str, error_code: str | None = None) -> None:
    body = {"cameraId": camera.camera_id, "gatewayId": camera.gateway_id, "state": state, "gatewayVersion": VERSION}
    if error_code:
        body["errorCode"] = error_code[:80]
    url = config["supabase_url"].rstrip("/") + "/functions/v1/camera-gateway-heartbeat"
    request = urllib.request.Request(url, data=json.dumps(body).encode(), headers={"content-type": "application/json", "x-camera-gateway-token": config["gateway_token"]}, method="POST")
    with urllib.request.urlopen(request, timeout=10) as response:
        if response.status < 200 or response.status >= 300:
            raise RuntimeError("heartbeat rejected")



def upload_finalized_segments(config: dict[str, Any], camera: Camera, now: float | None = None) -> int:
    """Upload closed local segments; delete locally only after an acknowledged, idempotent upload."""
    root = Path(config["recording_dir"]) / camera.camera_id
    if not root.exists():
        return 0
    uploaded = 0
    current = time.time() if now is None else now
    for segment in sorted(root.glob("*.ts")):
        try:
            stat = segment.stat()
            if current - stat.st_mtime < camera.segment_seconds + float(config.get("upload_stability_seconds", 4)):
                continue
            if stat.st_size <= 0 or stat.st_size > int(config.get("max_segment_bytes", 250 * 1024 * 1024)):
                continue
            # FFmpeg closes a segment before the next one is written. Use the file mtime
            # as the end marker and configured segment duration for a conservative interval.
            ended = __import__("datetime").datetime.fromtimestamp(stat.st_mtime, __import__("datetime").timezone.utc)
            started = ended - __import__("datetime").timedelta(seconds=camera.segment_seconds)
            digest_hash = hashlib.sha256((camera.camera_id + ":" + segment.name + ":").encode())
            digest_hash.update(segment.read_bytes())
            digest = digest_hash.hexdigest()
            segment_id = str(uuid.UUID(digest[:32]))
            url = config["supabase_url"].rstrip("/") + "/functions/v1/camera-recording-ingest"
            headers = {
                "content-type": "video/mp2t", "x-camera-gateway-token": config["gateway_token"],
                "x-camera-id": camera.camera_id, "x-gateway-id": camera.gateway_id,
                "x-segment-id": segment_id, "x-started-at": started.isoformat(), "x-ended-at": ended.isoformat(),
            }
            request = urllib.request.Request(url, data=segment.read_bytes(), headers=headers, method="POST")
            with urllib.request.urlopen(request, timeout=int(config.get("upload_timeout_seconds", 120))) as response:
                if response.status not in (200, 201, 202):
                    continue
                payload = json.loads(response.read().decode("utf-8"))
                if payload.get("accepted") is not True:
                    continue
            archive_root = Path(config.get("archive_dir", str(Path(config.get("recording_dir", ".")) / "uploaded-archive"))) / camera.camera_id
            archive_root.mkdir(parents=True, exist_ok=True)
            archived = archive_root / segment.name
            if archived.exists():
                archived = archive_root / f"{segment.stem}-{segment_id[:8]}{segment.suffix}"
            shutil.move(str(segment), str(archived))
            uploaded += 1
        except (OSError, ValueError, urllib.error.URLError, json.JSONDecodeError):
            # Keep the segment for a later retry. Never delete on timeout or rejection.
            continue
    return uploaded



def _utc_parse(value: str):
    from datetime import datetime, timezone
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def create_event_clip(config: dict[str, Any], camera: Camera, event: dict[str, Any]) -> Path | None:
    """Build a bounded MP4 clip from retained TS segments around an activity timestamp."""
    activity_id = str(event.get("activity_record_id", ""))
    try: uuid.UUID(activity_id)
    except ValueError: raise ValueError("activity_record_id must be a UUID")
    if event.get("camera_id") != camera.camera_id:
        raise ValueError("event camera does not match configured camera")
    occurred = _utc_parse(str(event["occurred_at"]))
    pre = max(0, min(int(event.get("pre_seconds", 15)), 120))
    post = max(0, min(int(event.get("post_seconds", 15)), 120))
    start, end = occurred.timestamp() - pre, occurred.timestamp() + post
    # Wait until the post-event window has been fully segmented before creating evidence.
    if time.time() < end + camera.segment_seconds:
        return None
    roots = [Path(config.get("archive_dir", str(Path(config.get("recording_dir", ".")) / "uploaded-archive"))) / camera.camera_id,
             Path(config["recording_dir"]) / camera.camera_id]
    candidates = []
    for root in roots:
        if root.exists():
            candidates.extend(root.glob("*.ts"))
    selected = []
    for path in set(candidates):
        try:
            mtime = path.stat().st_mtime
            seg_start, seg_end = mtime-camera.segment_seconds, mtime
            if seg_end >= start and seg_start <= end:
                selected.append((seg_start, path))
        except OSError:
            continue
    selected.sort(key=lambda item: item[0])
    if not selected:
        return None
    out_root = Path(config.get("event_clip_dir", str(Path(config.get("recording_dir", ".")) / "event-clips"))) / camera.camera_id
    out_root.mkdir(parents=True, exist_ok=True)
    output = out_root / f"{activity_id}.mp4"
    with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False, encoding="utf-8") as listing:
        list_path = Path(listing.name)
        for _, segment in selected:
            # ffmpeg concat demuxer escaping for local filenames.
            escaped = str(segment.resolve()).replace("'", "'\''")
            listing.write(f"file '{escaped}'\n")
    try:
        command = ["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", str(list_path),
                   "-ss", str(max(0, occurred.timestamp()-selected[0][0]-pre)), "-t", str(pre+post),
                   "-map", "0:v:0", "-an", "-c:v", "libx264", "-preset", "veryfast", "-movflags", "+faststart", "-y", str(output)]
        subprocess.run(command, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=int(config.get("clip_timeout_seconds", 180)))
    finally:
        list_path.unlink(missing_ok=True)
    if not output.exists() or output.stat().st_size <= 0:
        output.unlink(missing_ok=True)
        return None
    return output


def upload_event_clip(config: dict[str, Any], camera: Camera, event: dict[str, Any], clip: Path) -> bool:
    from datetime import timedelta
    occurred = _utc_parse(str(event["occurred_at"]))
    pre = max(0, min(int(event.get("pre_seconds", 15)), 120))
    post = max(0, min(int(event.get("post_seconds", 15)), 120))
    activity_id = str(event["activity_record_id"])
    digest = hashlib.sha256((activity_id + ":" + hashlib.sha256(clip.read_bytes()).hexdigest()).encode()).hexdigest()
    segment_id = str(uuid.UUID(digest[:32]))
    url = config["supabase_url"].rstrip("/") + "/functions/v1/camera-recording-ingest"
    headers = {"content-type":"video/mp4", "x-camera-gateway-token":config["gateway_token"],
        "x-camera-id":camera.camera_id, "x-gateway-id":camera.gateway_id, "x-segment-id":segment_id,
        "x-started-at":(occurred-timedelta(seconds=pre)).isoformat(), "x-ended-at":(occurred+timedelta(seconds=post)).isoformat(),
        "x-activity-record-id":activity_id, "x-recording-kind":"event_clip"}
    request = urllib.request.Request(url, data=clip.read_bytes(), headers=headers, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=int(config.get("upload_timeout_seconds", 120))) as response:
            payload = json.loads(response.read().decode("utf-8"))
            return response.status in (200,201,202) and payload.get("accepted") is True
    except (OSError, ValueError, urllib.error.URLError, json.JSONDecodeError):
        return False



def poll_activity_events(config: dict[str, Any], cameras: list[Camera]) -> int:
    """Poll the trusted event feed and durably spool each activity before advancing cursor."""
    if not cameras:
        return 0
    cursor_path = Path(config.get("event_cursor_file", str(Path(config.get("recording_dir", ".")) / "event-cursor.json")))
    queue = Path(config.get("event_queue_dir", str(Path(config.get("recording_dir", ".")) / "event-queue")))
    queue.mkdir(parents=True, exist_ok=True)
    cursor = None
    try:
        saved = json.loads(cursor_path.read_text())
        cursor = saved.get("cursor")
    except FileNotFoundError:
        pass
    except (OSError, ValueError, json.JSONDecodeError):
        # A damaged cursor must not skip events; restart from the bounded server default.
        cursor = None
    query = ""
    if cursor:
        from urllib.parse import urlencode
        query = "?" + urlencode({"cursor": cursor})
    url = config["supabase_url"].rstrip("/") + "/functions/v1/camera-event-poll" + query
    request = urllib.request.Request(url, headers={"x-camera-gateway-token": config["gateway_token"], "x-gateway-id": config["gateway_id"]}, method="GET")
    try:
        with urllib.request.urlopen(request, timeout=int(config.get("event_poll_timeout_seconds", 20))) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except (OSError, ValueError, urllib.error.URLError, json.JSONDecodeError):
        return 0
    if not isinstance(payload, dict) or not isinstance(payload.get("events", []), list):
        return 0
    by_id = {camera.camera_id: camera for camera in cameras}
    written = 0
    for event in payload.get("events", []):
        if not isinstance(event, dict):
            return written
        camera = by_id.get(str(event.get("camera_id", "")))
        try:
            activity_id = str(uuid.UUID(str(event.get("activity_record_id", ""))))
            occurred = _utc_parse(str(event.get("occurred_at", "")))
            if camera is None:
                continue
        except (ValueError, TypeError):
            return written
        target = queue / f"{activity_id}.json"
        if not target.exists():
            event_request = {
                "activity_record_id": activity_id,
                "camera_id": camera.camera_id,
                "occurred_at": occurred.isoformat(),
                "pre_seconds": max(0, min(int(config.get("event_pre_seconds", 15)), 120)),
                "post_seconds": max(0, min(int(config.get("event_post_seconds", 15)), 120)),
            }
            fd, temporary = tempfile.mkstemp(prefix=".event-", suffix=".tmp", dir=str(queue))
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as handle:
                    json.dump(event_request, handle)
                    handle.flush()
                    os.fsync(handle.fileno())
                os.replace(temporary, target)
            finally:
                Path(temporary).unlink(missing_ok=True)
        written += 1
    next_cursor = payload.get("nextCursor")
    if next_cursor:
        cursor_path.parent.mkdir(parents=True, exist_ok=True)
        fd, temporary = tempfile.mkstemp(prefix=".cursor-", suffix=".tmp", dir=str(cursor_path.parent))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump({"cursor": next_cursor}, handle)
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temporary, cursor_path)
        finally:
            Path(temporary).unlink(missing_ok=True)
    return written

def process_event_queue(config: dict[str, Any], cameras: list[Camera]) -> int:
    """Process trusted local event request JSON files; keep failed requests for retry."""
    queue = Path(config.get("event_queue_dir", str(Path(config.get("recording_dir", ".")) / "event-queue")))
    if not queue.exists(): return 0
    by_id = {camera.camera_id: camera for camera in cameras}
    completed = 0
    for request_path in sorted(queue.glob("*.json")):
        try:
            event = json.loads(request_path.read_text())
            camera = by_id.get(str(event.get("camera_id", "")))
            if camera is None: continue
            clip = create_event_clip(config, camera, event)
            if clip is None: continue
            if upload_event_clip(config, camera, event, clip):
                request_path.unlink(missing_ok=True)
                clip.unlink(missing_ok=True)
                completed += 1
        except (OSError, ValueError, KeyError, json.JSONDecodeError, subprocess.SubprocessError):
            continue
    return completed


def prune_local_archive(config: dict[str, Any], now: float | None = None) -> int:
    """Bound local archive retention; cloud copy is authoritative after upload acknowledgement."""
    hours = max(1, min(int(config.get("local_archive_retention_hours", 48)), 48))     # never longer than 48 hours, also not at the venue
    cutoff = (time.time() if now is None else now) - hours * 3600
    root = Path(config.get("archive_dir", str(Path(config.get("recording_dir", ".")) / "uploaded-archive")))
    removed = 0
    if root.exists():
        for item in root.glob("*/*.ts"):
            try:
                if item.stat().st_mtime < cutoff:
                    item.unlink(); removed += 1
            except OSError: pass
    return removed


def discover_onvif(timeout: float = 3.0) -> list[str]:
    """WS-Discovery probe; returns discovered XAddrs, not credentials or stream URLs."""
    message_id = "urn:uuid:" + str(uuid.uuid4())
    probe = f'''<?xml version="1.0" encoding="UTF-8"?><e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:dn="http://www.onvif.org/ver10/network/wsdl"><e:Header><w:MessageID>{message_id}</w:MessageID><w:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To><w:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header><e:Body><d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe></e:Body></e:Envelope>'''.encode()
    found: set[str] = set()
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 2)
    sock.settimeout(timeout)
    try:
        sock.sendto(probe, ("239.255.255.250", 3702))
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            try:
                packet, _ = sock.recvfrom(65535)
            except socket.timeout:
                break
            import re
            found.update(re.findall(rb"<[^>]*XAddrs[^>]*>(.*?)</[^>]*XAddrs>", packet, re.I) and [x.decode(errors="ignore") for x in re.findall(rb"https?://[^\s<]+", packet)])
    finally:
        sock.close()
    return sorted(found)


def start_recording(config: dict[str, Any], camera: Camera, stream_url: str) -> subprocess.Popen:
    root = Path(config["recording_dir"]) / camera.camera_id
    root.mkdir(parents=True, exist_ok=True)
    # Segment locally; no public exposure. Upload is intentionally delegated to a separately
    # authenticated uploader, not implemented with a Supabase service-role key here.
    output = str(root / "%Y%m%dT%H%M%S.ts")
    return subprocess.Popen(["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-rtsp_transport", "tcp", "-i", stream_url, "-an", "-c", "copy", "-f", "segment", "-segment_time", str(camera.segment_seconds), "-reset_timestamps", "1", "-strftime", "1", output], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def run_once(config: dict[str, Any], cameras: list[Camera], streams: dict[str, str], recordings: bool,
             processes: dict[str, tuple[str, float, subprocess.Popen]], now: float | None = None) -> None:
    """One round: start, restart or stop recorders, report the real state of every camera, upload finished files."""
    current = time.time() if now is None else now
    wanted = {camera.camera_id: camera for camera in cameras}
    for camera_id, (url, _, process) in list(processes.items()):
        if camera_id not in wanted or streams.get(camera_id) != url:
            stop(process); del processes[camera_id]
    for camera in cameras:
        state, error = "connecting", None
        entry = processes.get(camera.camera_id)
        try:
            if entry is None or entry[2].poll() is not None:
                if entry is not None: state, error = "error", "STREAM_ENDED"
                stream = resolve_stream(camera, streams)
                processes[camera.camera_id] = (stream, current, start_recording(config, camera, stream))
            elif receiving(config, camera, current): state = "online"
            elif current - entry[1] > 60:
                state, error = "offline", "NO_PICTURES"
                stop(entry[2]); del processes[camera.camera_id]          # started again in the next round
        except (OSError, ValueError, RuntimeError):
            state, error = "error", "STREAM_START_FAILED"
        try: post_heartbeat(config, camera, state, error)
        except (OSError, ValueError, RuntimeError): pass
        if recordings: upload_finalized_segments(config, camera)
    if recordings:
        poll_activity_events(config, cameras)
        process_event_queue(config, cameras)
    prune_local_archive(config)
    prune_unsent(config, current - (48 * 3600 if recordings else 600))


def prune_unsent(config: dict[str, Any], cutoff: float) -> None:
    """Files that could not be uploaded do not stay longer than 48 hours either; without the recordings service, 10 minutes."""
    for item in Path(config["recording_dir"]).glob("*/*.ts"):
        try:
            if item.stat().st_mtime < cutoff: item.unlink()
        except OSError: pass


def run(config_path: Path) -> None:
    config, cameras = load_config(config_path)
    remote = not cameras
    streams: dict[str, str] = {} if remote else json.loads(Path(config["secret_store"]).read_text())
    recordings, fetched = True, 0.0
    processes: dict[str, tuple[str, float, subprocess.Popen]] = {}
    while True:
        try:
            if remote and time.time() - fetched >= 60:
                cameras, streams, recordings = fetch_remote_config(config)
                fetched = time.time()
        except (OSError, ValueError, KeyError, TypeError) as error:
            print("configuration not loaded:", type(error).__name__, flush=True)      # keep working with the last one
        try: run_once(config, cameras, streams, recordings, processes)
        except Exception as error: print("round failed:", type(error).__name__, flush=True)
        time.sleep(15)

if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description="STOCKVISION GO camera gateway")
    parser.add_argument("--config", type=Path, default=Path("/etc/stockvision-gateway/config.json"))
    args = parser.parse_args()
    run(args.config)
