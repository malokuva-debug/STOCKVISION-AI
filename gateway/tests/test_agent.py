import json, os, tempfile, unittest, time
from unittest.mock import patch
from io import BytesIO
from pathlib import Path
from stockvision_gateway.agent import Camera, load_config, resolve_stream, upload_finalized_segments, prune_local_archive, create_event_clip, poll_activity_events, fetch_remote_config, run_once

class GatewayTests(unittest.TestCase):
    def test_cameras_come_from_the_server(self):
        cam = '00000000-0000-0000-0000-000000000000'
        class Response:
            def __enter__(self): return self
            def __exit__(self, *args): return False
            def read(self): return json.dumps({'recordings': False, 'cameras': [{'camera_id': cam, 'protocol': 'rtsp', 'url': 'rtsp://u:p@cam/1'}, {'camera_id': cam, 'protocol': 'rtsp', 'url': 'file:///etc/passwd'}]}).encode()
        with patch('stockvision_gateway.agent.urllib.request.urlopen', return_value=Response()):
            cameras, streams, recordings = fetch_remote_config({'supabase_url': 'https://e', 'gateway_token': 't', 'gateway_id': 'gw-1'})
        self.assertEqual([c.camera_id for c in cameras], [cam]); self.assertEqual(streams, {cam: 'rtsp://u:p@cam/1'}); self.assertFalse(recordings)

    def test_reports_online_only_while_pictures_arrive(self):
        cam = Camera('00000000-0000-0000-0000-000000000000', 'gw-1', '00000000-0000-0000-0000-000000000000', 'rtsp')
        class Process:
            stopped = False
            def poll(self): return None
            def terminate(self): self.stopped = True
            def wait(self, timeout=None): return 0
        with tempfile.TemporaryDirectory() as d:
            config, states, started, processes = {'recording_dir': d}, [], [], {}
            def start(*a): started.append(Process()); return started[-1]
            with patch('stockvision_gateway.agent.post_heartbeat', side_effect=lambda c, k, state, err=None: states.append((state, err))), patch('stockvision_gateway.agent.start_recording', side_effect=start):
                now = time.time(); streams = {cam.camera_id: 'rtsp://a'}
                run_once(config, [cam], streams, False, processes, now)
                folder = Path(d) / cam.camera_id; folder.mkdir(); (folder / 'a.ts').write_bytes(b'x')
                run_once(config, [cam], streams, False, processes, now + 15)
                run_once(config, [cam], streams, False, processes, now + 300)
                self.assertEqual(states, [('connecting', None), ('online', None), ('offline', 'NO_PICTURES')])
                self.assertTrue(started[0].stopped)
                run_once(config, [cam], streams, False, processes, now + 315)
                run_once(config, [cam], {cam.camera_id: 'rtsp://b'}, False, processes, now + 316)
                self.assertEqual(len(started), 3, 'a new address restarts the recorder'); self.assertTrue(started[1].stopped)
                run_once(config, [], {}, False, processes, now + 330)
                self.assertTrue(started[2].stopped); self.assertEqual(processes, {})

    def test_load_and_secret_resolution(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / 'config.json'
            p.write_text(json.dumps({'supabase_url':'https://example.supabase.co','gateway_token':'x','gateway_id':'gw-1','secret_store':'secrets.json','recording_dir':'clips','cameras':[{'camera_id':'00000000-0000-0000-0000-000000000000','gateway_id':'gw-1','credential_ref':'cam-a','protocol':'rtsp'}]}))
            os.chmod(p, 0o600)
            cfg, cams = load_config(p)
            self.assertEqual(cams[0].protocol, 'rtsp')
            self.assertEqual(resolve_stream(cams[0], {'cam-a':'rtsp://camera.local/live'}), 'rtsp://camera.local/live')
    def test_upload_deletes_only_after_server_ack(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d) / '00000000-0000-0000-0000-000000000000'; root.mkdir()
            clip = root / 'segment.ts'; clip.write_bytes(b'fake-ts')
            old = time.time() - 120; os.utime(clip, (old, old))
            camera = Camera('00000000-0000-0000-0000-000000000000', 'gw-1', 'ref', 'rtsp', 60)
            config = {'recording_dir': d, 'supabase_url': 'https://example.supabase.co', 'gateway_token': 'secret', 'upload_stability_seconds': 4}
            class Response:
                status = 201
                def __enter__(self): return self
                def __exit__(self, *args): return False
                def read(self): return b'{"accepted":true}'
            with patch('stockvision_gateway.agent.urllib.request.urlopen', return_value=Response()):
                self.assertEqual(upload_finalized_segments(config, camera), 1)
            self.assertFalse(clip.exists())
            archived = Path(d) / 'uploaded-archive' / '00000000-0000-0000-0000-000000000000' / 'segment.ts'
            self.assertTrue(archived.exists())

    def test_upload_keeps_segment_on_failure(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d) / '00000000-0000-0000-0000-000000000000'; root.mkdir()
            clip = root / 'segment.ts'; clip.write_bytes(b'fake-ts')
            old = time.time() - 120; os.utime(clip, (old, old))
            camera = Camera('00000000-0000-0000-0000-000000000000', 'gw-1', 'ref', 'rtsp', 60)
            config = {'recording_dir': d, 'supabase_url': 'https://example.supabase.co', 'gateway_token': 'secret', 'upload_stability_seconds': 4}
            with patch('stockvision_gateway.agent.urllib.request.urlopen', side_effect=OSError('network down')):
                self.assertEqual(upload_finalized_segments(config, camera), 0)
            self.assertTrue(clip.exists())


    def test_event_clip_is_bounded_and_uses_ffmpeg(self):
        with tempfile.TemporaryDirectory() as d:
            cam_id = '00000000-0000-0000-0000-000000000000'
            root = Path(d) / 'archive' / cam_id; root.mkdir(parents=True)
            seg = root / 'seg.ts'; seg.write_bytes(b'fake-ts')
            # Event at segment mtime; segment is treated as the preceding 60-second interval.
            occurred = time.time() - 200
            os.utime(seg, (occurred+20, occurred+20))
            camera = Camera(cam_id, 'gw-1', 'ref', 'rtsp', 60)
            config = {'archive_dir':str(Path(d)/'archive'), 'event_clip_dir':str(Path(d)/'clips'), 'recording_dir':str(Path(d)/'live')}
            event = {'activity_record_id':'11111111-1111-1111-1111-111111111111','camera_id':cam_id,
                     'occurred_at':__import__('datetime').datetime.fromtimestamp(occurred, __import__('datetime').timezone.utc).isoformat(),
                     'pre_seconds':10,'post_seconds':10}
            def fake_run(command, **kwargs):
                Path(command[-1]).write_bytes(b'fake-mp4')
            with patch('stockvision_gateway.agent.subprocess.run', side_effect=fake_run) as mocked:
                result = create_event_clip(config, camera, event)
            self.assertTrue(result and result.exists())
            self.assertIn('20', mocked.call_args.args[0])

    def test_archive_retention_prunes_old_files(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d) / 'archive' / 'cam'; root.mkdir(parents=True)
            old = root / 'old.ts'; old.write_bytes(b'x')
            os.utime(old, (100,100))
            removed = prune_local_archive({'archive_dir':str(Path(d)/'archive'),'local_archive_retention_hours':48}, now=100+49*3600)
            self.assertEqual(removed, 1)
            self.assertFalse(old.exists())


    def test_poll_activity_events_spools_and_persists_cursor(self):
        with tempfile.TemporaryDirectory() as d:
            cam_id = '00000000-0000-0000-0000-000000000000'
            activity_id = '11111111-1111-1111-1111-111111111111'
            camera = Camera(cam_id, 'gw-1', 'ref', 'rtsp', 60)
            cursor = 'eyJhdCI6IjIwMjYtMTItMjFUMTI6MDA6MDBaIiwiaWQiOiIxMTExMTExMS0xMTExLTExMTEtMTExMS0xMTExMTExMTExMTEifQ=='
            payload = {'events':[{'activity_record_id':activity_id,'camera_id':cam_id,'occurred_at':'2026-12-21T12:00:00+00:00'}], 'nextCursor':cursor}
            class Response:
                def __enter__(self): return self
                def __exit__(self, *args): return False
                def read(self): return json.dumps(payload).encode()
            config = {'recording_dir':d,'event_queue_dir':str(Path(d)/'queue'),'event_cursor_file':str(Path(d)/'cursor.json'),
                      'supabase_url':'https://example.supabase.co','gateway_token':'secret','gateway_id':'gw-1'}
            with patch('stockvision_gateway.agent.urllib.request.urlopen', return_value=Response()):
                self.assertEqual(poll_activity_events(config, [camera]), 1)
            queued = json.loads((Path(d)/'queue'/f'{activity_id}.json').read_text())
            self.assertEqual(queued['camera_id'], cam_id)
            self.assertEqual(json.loads((Path(d)/'cursor.json').read_text())['cursor'], cursor)

    def test_poll_failure_does_not_advance_cursor(self):
        with tempfile.TemporaryDirectory() as d:
            camera = Camera('00000000-0000-0000-0000-000000000000', 'gw-1', 'ref', 'rtsp', 60)
            config = {'recording_dir':d,'event_queue_dir':str(Path(d)/'queue'),'event_cursor_file':str(Path(d)/'cursor.json'),
                      'supabase_url':'https://example.supabase.co','gateway_token':'secret','gateway_id':'gw-1'}
            with patch('stockvision_gateway.agent.urllib.request.urlopen', side_effect=OSError('offline')):
                self.assertEqual(poll_activity_events(config, [camera]), 0)
            self.assertFalse((Path(d)/'cursor.json').exists())

    def test_rejects_gateway_mismatch(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / 'config.json'
            p.write_text(json.dumps({'supabase_url':'x','gateway_token':'x','gateway_id':'gw-a','secret_store':'s','recording_dir':'r','cameras':[{'camera_id':'x','gateway_id':'gw-b','credential_ref':'x','protocol':'rtsp'}]}))
            os.chmod(p, 0o600)
            with self.assertRaises(ValueError): load_config(p)

if __name__ == '__main__': unittest.main()
