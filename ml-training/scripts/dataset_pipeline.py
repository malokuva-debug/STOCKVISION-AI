#!/usr/bin/env python3
"""Offline-first YOLO dataset validator/splitter for STOCKVISION AI.

Input: raw/images/*, raw/labels/*.txt, raw/groups.csv (image,group_id).
Splits are group-based to reduce near-duplicate leakage.
"""
from __future__ import annotations
import argparse, csv, json, random, shutil, sys
from collections import Counter, defaultdict
from pathlib import Path

IMAGE_EXTS = {'.jpg', '.jpeg', '.png', '.webp', '.bmp'}

def load_classes(path: Path):
    data = json.loads(path.read_text(encoding='utf-8'))
    if not isinstance(data, dict) or not data:
        raise ValueError('classes JSON must be a non-empty {model_label: active_variant_id} object')
    if list(data.keys()) != sorted(data.keys()):
        raise ValueError('class keys must be alphabetically sorted; YOLO class_id follows this exact order')
    for label, variant in data.items():
        if not isinstance(label, str) or not label.strip() or not isinstance(variant, str) or not variant.strip():
            raise ValueError('class labels and variant IDs must be non-empty strings')
        if variant.startswith('REPLACE_'):
            raise ValueError(f'placeholder variant ID for class {label!r}; replace with a real active variant ID')
    return data

def read_groups(path: Path):
    with path.open(newline='', encoding='utf-8-sig') as f:
        reader = csv.DictReader(f)
        if not {'image', 'group_id'}.issubset(reader.fieldnames or []):
            raise ValueError('groups.csv requires image,group_id columns')
        rows = {}
        for row in reader:
            image = Path(row['image']).name
            group = row['group_id'].strip()
            if not image or not group:
                raise ValueError('groups.csv contains an empty image or group_id')
            if image in rows and rows[image] != group:
                raise ValueError(f'image {image} assigned to multiple groups')
            rows[image] = group
        return rows

def validate(raw: Path, classes: dict, require_groups=True):
    image_dir, label_dir = raw/'images', raw/'labels'
    if not image_dir.is_dir() or not label_dir.is_dir():
        raise ValueError('expected raw/images and raw/labels directories')
    images = sorted(p for p in image_dir.iterdir() if p.is_file() and p.suffix.lower() in IMAGE_EXTS)
    if not images:
        raise ValueError('no supported images found in raw/images')
    label_names = {p.name for p in label_dir.glob('*.txt')}
    errors, class_counts, group_map = [], Counter(), {}
    groups_file = raw/'groups.csv'
    groups = read_groups(groups_file) if groups_file.exists() else {}
    if require_groups and not groups:
        errors.append('raw/groups.csv is required for leakage-safe splitting')
    expected_class_count = len(classes)
    for image in images:
        label = label_dir/(image.stem+'.txt')
        if not label.exists():
            errors.append(f'missing label file: {label.name}')
            continue
        if groups and image.name not in groups:
            errors.append(f'missing group_id for image: {image.name}')
        elif image.name in groups:
            group_map[image.name] = groups[image.name]
        lines = [line.strip() for line in label.read_text(encoding='utf-8').splitlines() if line.strip()]
        if not lines:
            errors.append(f'empty annotation: {label.name} (use an empty file only if verified as a true negative; pipeline currently requires positive labels)')
        for n, line in enumerate(lines, 1):
            parts = line.split()
            if len(parts) != 5:
                errors.append(f'{label.name}:{n}: expected 5 YOLO fields, got {len(parts)}')
                continue
            try:
                cls = int(parts[0]); coords = [float(x) for x in parts[1:]]
            except ValueError:
                errors.append(f'{label.name}:{n}: non-numeric annotation')
                continue
            if cls < 0 or cls >= expected_class_count:
                errors.append(f'{label.name}:{n}: class_id {cls} outside 0..{expected_class_count-1}')
            if any(not (0.0 < x <= 1.0) for x in coords):
                errors.append(f'{label.name}:{n}: normalized x/y/w/h must be >0 and <=1')
            if coords[2] <= 0 or coords[3] <= 0 or coords[0]-coords[2]/2 < 0 or coords[1]-coords[3]/2 < 0 or coords[0]+coords[2]/2 > 1 or coords[1]+coords[3]/2 > 1:
                errors.append(f'{label.name}:{n}: box is degenerate or extends outside image')
            class_counts[cls] += 1
    extra = label_names - {p.stem+'.txt' for p in images}
    for name in sorted(extra): errors.append(f'orphan label file: {name}')
    if require_groups and len(set(groups.values())) < 3:
        errors.append('at least three distinct capture groups are required for train/val/test')
    if errors:
        raise ValueError('\n'.join(errors))
    missing_classes = [i for i in range(expected_class_count) if class_counts[i] == 0]
    if missing_classes:
        raise ValueError(f'no labeled instances for class IDs: {missing_classes}')
    return images, group_map, class_counts

def assign_groups(groups, ratios, seed):
    if abs(sum(ratios.values()) - 1.0) > 1e-6 or any(v <= 0 for v in ratios.values()):
        raise ValueError('split ratios must be positive and sum to 1.0')
    unique = sorted(set(groups.values()))
    if len(unique) < len(ratios):
        raise ValueError('need at least three distinct capture groups for train/val/test separation')
    random.Random(seed).shuffle(unique)
    targets = {k: ratios[k]*len(unique) for k in ratios}
    assigned, counts = {}, Counter()
    # Seed every split with one independent capture group, then balance remaining groups.
    for split, group in zip(ratios.keys(), unique[:len(ratios)]):
        assigned[group] = split; counts[split] += 1
    for group in unique[len(ratios):]:
        split = min(ratios, key=lambda k: (counts[k]-targets[k], counts[k]/max(targets[k], 1e-9)))
        assigned[group] = split; counts[split] += 1
    return assigned

def prepare(args):
    classes = load_classes(args.classes)
    images, groups, counts = validate(args.raw, classes, True)
    ratios = {'train': args.train, 'val': args.val, 'test': args.test}
    group_splits = assign_groups(groups, ratios, args.seed)
    out = args.output
    if out.exists() and any(out.iterdir()):
        raise ValueError(f'output directory is not empty: {out}; choose a new directory or clear it explicitly')
    for split in ratios:
        (out/'images'/split).mkdir(parents=True, exist_ok=True)
        (out/'labels'/split).mkdir(parents=True, exist_ok=True)
    split_images = Counter()
    for image in images:
        split = group_splits[groups[image.name]]
        shutil.copy2(image, out/'images'/split/image.name)
        shutil.copy2(args.raw/'labels'/(image.stem+'.txt'), out/'labels'/split/(image.stem+'.txt'))
        split_images[split] += 1
    names = [k for k, _ in sorted(classes.items(), key=lambda kv: kv[0])]
    # Class IDs are defined by alphabetic label order; validate/rewrite raw IDs accordingly.
    # Input class IDs must already follow this order to avoid silently relabeling boxes.
    yaml = 'path: '+str(out.resolve()).replace('\\','/')+'\ntrain: images/train\nval: images/val\ntest: images/test\nnames:\n'
    for i, name in enumerate(names): yaml += f'  {i}: {json.dumps(name)}\n'
    (out/'data.yaml').write_text(yaml, encoding='utf-8')
    (out/'class-map.json').write_text(json.dumps({str(i): {'label': name, 'variantId': classes[name]} for i, name in enumerate(names)}, indent=2), encoding='utf-8')
    report = {'imageCount': len(images), 'groupCount': len(set(groups.values())), 'splitImages': dict(split_images), 'classInstancesById': dict(counts), 'classOrder': names, 'seed': args.seed, 'groupSplit': group_splits}
    (out/'dataset-report.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
    print(json.dumps({k:v for k,v in report.items() if k != 'groupSplit'}, indent=2))

def main():
    p=argparse.ArgumentParser(); sub=p.add_subparsers(dest='cmd', required=True)
    v=sub.add_parser('validate'); v.add_argument('--raw',type=Path,default=Path('raw')); v.add_argument('--classes',type=Path,default=Path('config/classes.json'))
    s=sub.add_parser('prepare'); s.add_argument('--raw',type=Path,default=Path('raw')); s.add_argument('--classes',type=Path,default=Path('config/classes.json')); s.add_argument('--output',type=Path,default=Path('prepared')); s.add_argument('--train',type=float,default=.70); s.add_argument('--val',type=float,default=.20); s.add_argument('--test',type=float,default=.10); s.add_argument('--seed',type=int,default=2026)
    a=p.parse_args()
    try:
        if a.cmd=='validate':
            c=load_classes(a.classes); imgs, groups, counts=validate(a.raw,c,True); print(f'VALID: {len(imgs)} images, {len(set(groups.values()))} capture groups, {sum(counts.values())} labeled objects')
        else: prepare(a)
    except Exception as e:
        print(f'ERROR: {e}',file=sys.stderr); return 2
    return 0
if __name__=='__main__': raise SystemExit(main())
