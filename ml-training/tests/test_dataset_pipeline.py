import importlib.util, tempfile, unittest
from pathlib import Path
spec=importlib.util.spec_from_file_location('pipeline',Path(__file__).parents[1]/'scripts'/'dataset_pipeline.py')
pipeline=importlib.util.module_from_spec(spec); spec.loader.exec_module(pipeline)

class DatasetPipelineTests(unittest.TestCase):
    def test_group_split_keeps_groups_together(self):
        groups={f'{i}.jpg':f'scene-{i//2}' for i in range(12)}
        splits=pipeline.assign_groups(groups,{'train':.7,'val':.2,'test':.1},123)
        self.assertEqual(len(splits),6)
        for i in range(0,12,2): self.assertEqual(splits[groups[f'{i}.jpg']],splits[groups[f'{i+1}.jpg']])
    def test_split_rejects_bad_ratios(self):
        with self.assertRaises(ValueError): pipeline.assign_groups({'a':'x'},{'train':.8,'val':.3,'test':.1},1)
    def test_stratified_split_keeps_every_class_in_each_split(self):
        groups={f'{i}.jpg':f'scene-{i}' for i in range(9)}
        group_classes={f'scene-{i}': ({0,1} if i < 3 else ({0} if i < 6 else {1})) for i in range(9)}
        splits=pipeline.assign_groups(groups,{'train':.7,'val':.2,'test':.1},17,group_classes)
        for cls in (0,1):
            for split in ('train','val','test'):
                self.assertTrue(any(splits[g] == split and cls in classes for g,classes in group_classes.items()))

    def test_duplicate_image_bytes_across_groups_are_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d); (root/'images').mkdir(); (root/'labels').mkdir()
            (root/'groups.csv').write_text('image,group_id\na.jpg,scene-1\nb.jpg,scene-2\nc.jpg,scene-3\n')
            for name in ('a','b','c'):
                (root/'images'/f'{name}.jpg').write_bytes(b'identical-image-bytes' if name != 'c' else b'different-image-bytes')
                (root/'labels'/f'{name}.txt').write_text('0 0.5 0.5 0.2 0.2\n')
            with self.assertRaisesRegex(ValueError, 'duplicate image content'):
                pipeline.validate(root, {'cola':'variant-cola'})

    def test_prepare_writes_per_class_split_coverage_report(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d); raw=root/'raw'; (raw/'images').mkdir(parents=True); (raw/'labels').mkdir()
            (raw/'groups.csv').write_text('image,group_id\n' + ''.join(f'{i}.jpg,scene-{i}\n' for i in range(6)))
            classes=root/'classes.json'; classes.write_text('{"cola":"variant-cola","water":"variant-water"}')
            for i in range(6):
                (raw/'images'/f'{i}.jpg').write_bytes(f'image-{i}'.encode())
                cls=0 if i < 3 else 1
                (raw/'labels'/f'{i}.txt').write_text(f'{cls} 0.5 0.5 0.2 0.2\n')
            args=type('Args',(),{'classes':classes,'raw':raw,'output':root/'prepared','train':.7,'val':.2,'test':.1,'seed':42})()
            pipeline.prepare(args)
            import json
            report=json.loads((root/'prepared'/'dataset-report.json').read_text())
            for split in ('train','val','test'):
                self.assertEqual(set(report['classCaptureGroupsBySplit'][split].values()), {1})

    def test_class_placeholders_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            f=Path(d)/'classes.json'; f.write_text('{"cola":"REPLACE_ME"}')
            with self.assertRaises(ValueError): pipeline.load_classes(f)
    def test_every_class_needs_three_independent_capture_groups(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d); (root/'images').mkdir(); (root/'labels').mkdir()
            (root/'groups.csv').write_text('image,group_id\na.jpg,scene-1\nb.jpg,scene-2\nc.jpg,scene-3\nd.jpg,scene-1\ne.jpg,scene-2\nf.jpg,scene-3\n')
            for name in ['a','b','c','d','e','f']:
                (root/'images'/f'{name}.jpg').write_bytes(('unique-' + name).encode())
                (root/'labels'/f'{name}.txt').write_text('0 0.5 0.5 0.2 0.2\n' if name in 'ab' else '1 0.5 0.5 0.2 0.2\n')
            with self.assertRaisesRegex(ValueError, 'at least 3 independent capture groups'):
                pipeline.validate(root, {'cola':'variant-cola','water':'variant-water'})

if __name__=='__main__': unittest.main()
