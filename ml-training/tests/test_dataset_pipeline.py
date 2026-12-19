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
    def test_class_placeholders_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            f=Path(d)/'classes.json'; f.write_text('{"cola":"REPLACE_ME"}')
            with self.assertRaises(ValueError): pipeline.load_classes(f)

if __name__=='__main__': unittest.main()
