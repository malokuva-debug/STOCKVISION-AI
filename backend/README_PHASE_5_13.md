# Phase 5.13 — DVR/NVR gateway foundation

This phase adds camera health telemetry and a worker-facing camera status screen. It does **not** claim to implement an RTSP decoder, ONVIF discovery daemon, or video recorder. Those processes must run on a trusted gateway host with network access to the venue's camera LAN.

## Security boundary

- Never send RTSP URLs, ONVIF passwords, or camera credentials to iOS or store them in `cameras.config`.
- `cameras.credential_ref` is an opaque reference resolved only by the gateway's secret store.
- Provision `cameras.gateway_id` and `credential_ref` through a trusted administrative backend. Authenticated clients cannot change gateway-managed fields after migration `0010`.
- The heartbeat Edge Function accepts only the shared gateway token and a camera ID assigned to the supplied gateway ID. Keep `CAMERA_GATEWAY_SHARED_TOKEN` secret and rotate it if exposed.
- The function uses the service role only after authenticating the gateway; never embed that key in the app or gateway image.

## Deploy

1. Apply `backend/supabase/migrations/0010_camera_gateway_foundation.sql` after the existing migrations.
2. Set Edge Function secrets `CAMERA_GATEWAY_SHARED_TOKEN`, `SUPABASE_URL`, and `SUPABASE_SERVICE_ROLE_KEY`.
3. Deploy `camera-gateway-heartbeat`.
4. Provision each camera's `gateway_id`, `credential_ref`, `protocol` and `kind` via a trusted owner-management service. Do not write secrets into `config`.
5. Run a gateway agent on a machine with private LAN access to the cameras. The agent should resolve credentials locally, perform ONVIF discovery/RTSP health checks, and POST health only to `/functions/v1/camera-gateway-heartbeat` with `x-camera-gateway-token`.

## Heartbeat request

```json
{
  "cameraId": "00000000-0000-0000-0000-000000000000",
  "gatewayId": "venue-gateway-01",
  "state": "online",
  "gatewayVersion": "0.1.0"
}
```

Allowed states: `connecting`, `online`, `offline`, `error`. Optional `errorCode` is a short machine-readable code, never a URL or credential. The endpoint rejects unknown camera/gateway pairings.

## Not included yet

- ONVIF WS-Discovery and profile/stream selection.
- RTSP ingest, segmenter, event clip extraction, and resilient reconnect loop.
- Secret provisioning UI and gateway enrollment/rotation workflow.
- Uploading finalized clips to the private `event-recordings` bucket and linking rows to `activity_records`.
- End-to-end tests against a physical NVR/camera and a deployed Supabase project.

The iOS worker camera screen reads only the cameras allowed by the existing venue-scoped RLS policy and displays gateway health; it does not connect to camera LAN addresses.
