# STOCKVISION GO camera gateway

A small program for a computer at the venue (Linux, always on, same network as the DVR or cameras). It reads the camera streams, reports
their real state, and uploads recordings. It opens no port and needs no router settings.

## Setup

1. In the app, Super Admin > tenant > venue: **Add gateway**. Copy the id and the token (the token is shown once).
2. Same screen: **Add camera**, with its `rtsp://user:password@address/...` address. The address is stored encrypted on the server and only this gateway can read it.
3. On the venue computer: `sudo apt install ffmpeg python3`, copy `gateway/` to `/opt/stockvision`, copy `config.example.json` to
   `/etc/stockvision-gateway/config.json`, fill in id and token, `chmod 600` it.
4. Start: `cd /opt/stockvision && python3 -m stockvision_gateway.agent` (use a systemd service with `Restart=always` for daily use).

Cameras added or changed in the app are picked up within a minute. A camera is reported online only while pictures arrive.
Nothing is kept longer than 48 hours, on the server or here. A local `cameras` list with a `secret_store` file still works and replaces the server's list.

Not included: recognising products or a live picture in the app. Tests: `python3 -m unittest tests.test_agent`.
