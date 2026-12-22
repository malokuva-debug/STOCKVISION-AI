"""The real program with a drawn test picture instead of a camera. BOOT and SHIFT pretend a new start of the machine with a wrong clock."""
import os, sys, time
from pathlib import Path
from stockvision_gateway import agent

agent.OUTAGE_SECONDS = 1
agent.boot_id = lambda: os.environ["BOOT"]
START, SHIFT = time.time(), float(os.environ.get("SHIFT", "0"))
real_clock = agent.Clock
agent.Clock = lambda store: real_clock(store, since_boot=lambda: time.time() - START + 5, wall=lambda: time.time() + SHIFT)
agent.record_command = lambda url, pattern, seconds: ["ffmpeg", "-nostdin", "-loglevel", "error", "-re", "-f", "lavfi", "-i", "testsrc=size=320x240:rate=10", "-c:v", "libx264", "-preset", "ultrafast", "-g", "10",
    "-flush_packets", "1", "-f", "segment", "-segment_format", "mpegts", "-segment_time", str(seconds), "-reset_timestamps", "1", pattern]
agent.Box(agent.load_config(Path(sys.argv[1]))).run()
