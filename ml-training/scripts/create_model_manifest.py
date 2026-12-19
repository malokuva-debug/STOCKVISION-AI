#!/usr/bin/env python3
"""Create an integrity manifest from an exported artifact and class-map."""
import argparse, hashlib, json
from pathlib import Path

def main():
    p=argparse.ArgumentParser(); p.add_argument('--artifact',type=Path,required=True); p.add_argument('--class-map',type=Path,default=Path('prepared/class-map.json')); p.add_argument('--format',choices=['tflite','coreml'],required=True); p.add_argument('--model-id',required=True); p.add_argument('--version',required=True); p.add_argument('--width',type=int,default=640); p.add_argument('--height',type=int,default=640); p.add_argument('--output',type=Path,required=True); p.add_argument('--min-object',type=float,default=.55); p.add_argument('--min-match',type=float,default=.80); p.add_argument('--min-margin',type=float,default=0.0)
    a=p.parse_args()
    if not a.artifact.exists(): p.error('artifact not found')
    if a.width<1 or a.height<1: p.error('input dimensions must be positive')
    for x in (a.min_object,a.min_match,a.min_margin):
        if not 0<=x<=1: p.error('thresholds must be in [0,1]')
    cm=json.loads(a.class_map.read_text(encoding='utf-8'))
    ordered=[v for _,v in sorted(cm.items(),key=lambda kv:int(kv[0]))]
    labels={v['label']:v['variantId'] for v in ordered}
    class_order=[v['label'] for v in ordered]
    if not labels or any(not k or not v or 'REPLACE_' in v for k,v in labels.items()): p.error('class-map contains empty or placeholder variant IDs')
    digest=hashlib.sha256(a.artifact.read_bytes()).hexdigest()
    output_contract='yolo_nms_xyxy_v1' if a.format=='tflite' else 'vision_object_detector_v1'
    if a.min_margin != 0: p.error('this export contract does not expose runner-up class scores; use --min-margin 0')
    manifest={'outputContract':output_contract,'classOrder':class_order,'modelId':a.model_id,'version':a.version,'format':a.format,'artifactFile':a.artifact.name,'sha256':digest,'inputWidth':a.width,'inputHeight':a.height,'labels':labels,'minimumObjectConfidence':a.min_object,'minimumMatchConfidence':a.min_match,'minimumTopTwoMargin':a.min_margin}
    a.output.parent.mkdir(parents=True,exist_ok=True); a.output.write_text(json.dumps(manifest,indent=2)+'\n',encoding='utf-8')
    print(f'Wrote {a.output} SHA-256={digest}')
    print('IMPORTANT: a valid hash proves file integrity only. Validate tensor/output decoder compatibility and run device tests before bundling.')
if __name__=='__main__': main()
