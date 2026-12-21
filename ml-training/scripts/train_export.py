#!/usr/bin/env python3
"""Train/evaluate/export a YOLO SKU detector using an explicitly local checkpoint."""
import argparse, json, sys
from pathlib import Path

def main():
    p=argparse.ArgumentParser()
    p.add_argument('--data',type=Path,default=Path('prepared/data.yaml'))
    p.add_argument('--weights',type=Path,required=True,help='Local pretrained .pt checkpoint; no implicit download')
    p.add_argument('--epochs',type=int,default=100); p.add_argument('--imgsz',type=int,default=640)
    p.add_argument('--batch',type=int,default=8); p.add_argument('--device',default='0')
    p.add_argument('--project',type=Path,default=Path('runs/stockvision'))
    p.add_argument('--name',default='sku-v1'); p.add_argument('--export',choices=['tflite','coreml','both','none'],default='both')
    a=p.parse_args()
    if not a.weights.is_file(): p.error(f'local checkpoint not found: {a.weights}; obtain a licensed checkpoint separately')
    if not a.data.is_file(): p.error(f'dataset YAML not found: {a.data}')
    if a.epochs<1 or a.imgsz<320 or a.batch<1: p.error('epochs/batch must be positive and imgsz >= 320')
    try:
        from ultralytics import YOLO
    except ImportError:
        print('Install dependencies: python -m pip install -r requirements.txt',file=sys.stderr); return 2
    model=YOLO(str(a.weights))
    train=model.train(data=str(a.data),epochs=a.epochs,imgsz=a.imgsz,batch=a.batch,device=a.device,project=str(a.project),name=a.name,exist_ok=False,plots=True,save=True,patience=25)
    best=Path(train.save_dir)/'weights'/'best.pt'
    if not best.is_file(): raise RuntimeError(f'best checkpoint not produced: {best}')
    evaluated=YOLO(str(best)).val(data=str(a.data),split='test',imgsz=a.imgsz,device=a.device,plots=True)
    metrics={'checkpoint':str(best.resolve()),'test_metrics':{k:float(v) for k,v in evaluated.results_dict.items()},'warning':'Review per-class precision/recall and count error; aggregate mAP is not sufficient for stock counting.'}
    (Path(train.save_dir)/'stockvision-evaluation.json').write_text(json.dumps(metrics,indent=2),encoding='utf-8')
    if a.export in ('tflite','both'):
        print('Exporting TFLite; inspect output tensor contract before using the current native adapter.')
        YOLO(str(best)).export(format='tflite',imgsz=a.imgsz,nms=True)
    if a.export in ('coreml','both'):
        print('Exporting Core ML; verify it produces Vision-compatible VNRecognizedObjectObservation outputs.')
        YOLO(str(best)).export(format='coreml',imgsz=a.imgsz,nms=True)
    print(json.dumps(metrics,indent=2)); return 0
if __name__=='__main__': raise SystemExit(main())
