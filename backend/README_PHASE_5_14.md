# Phase 5.14 — Gateway agent

Added a Linux gateway reference agent with local secret-reference resolution, RTSP-over-TCP segmented recording via ffmpeg, process restart/reconnect loop, authenticated camera health callbacks, and ONVIF WS-Discovery probe support.

This is a local recording foundation only. It does not yet upload to Supabase Storage, insert `recordings` metadata, link event clips, or enforce 48-hour local deletion. Keep the gateway on the trusted venue LAN and run it as an unprivileged service account. See `gateway/README.md`.
