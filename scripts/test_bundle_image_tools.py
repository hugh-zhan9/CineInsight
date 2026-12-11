#!/usr/bin/env python3
import importlib.util
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('bundle_image_tools', Path(__file__).with_name('bundle_image_tools.py'))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class ImageToolPackagingTests(unittest.TestCase):
    def test_rejects_a_tool_requiring_a_newer_macos_without_touching_the_bundle(self):
        with tempfile.TemporaryDirectory(prefix='cineinsight-image-tools-') as directory:
            app = Path(directory) / 'Fixture.app'
            target = app / 'Contents/Resources/image-tools'
            target.mkdir(parents=True)
            sentinel = target / 'existing'
            sentinel.write_text('keep')
            original_run = module.run
            for too_new_name in ('jpegtran', 'library', 'cjxl', 'djxl'):
                with self.subTest(component=too_new_name):
                    def too_new(*args):
                        path = Path(args[-1])
                        component = 'library' if path.suffix == '.dylib' else path.name
                        if args[:3] == ('/usr/bin/xcrun', 'vtool', '-show-build') and component == too_new_name:
                            return 'platform MACOS\nminos 15.0.1\n'
                        return original_run(*args)
                    with patch.object(module, 'run', side_effect=too_new):
                        with self.assertRaisesRegex(ValueError, 'must target macOS 15 or earlier'):
                            module.bundle(app)
                    self.assertEqual(sentinel.read_text(), 'keep')

    def test_rejects_unexpected_jxl_dylibs_without_touching_the_bundle(self):
        with tempfile.TemporaryDirectory(prefix='cineinsight-image-tools-') as directory:
            app = Path(directory) / 'Fixture.app'
            target = app / 'Contents/Resources/image-tools'
            target.mkdir(parents=True)
            sentinel = target / 'existing'
            sentinel.write_text('keep')
            original_run = module.run
            for name, dependency in (
                ('cjxl', '/opt/homebrew/lib/libbrotlidec.dylib'),
                ('djxl', '@rpath/libjxl.dylib'),
            ):
                with self.subTest(tool=name, dependency=dependency):
                    def unexpected(*args):
                        output = original_run(*args)
                        if args[:2] == ('/usr/bin/otool', '-L') and Path(args[-1]).name == name:
                            output += f'\t{dependency} (compatibility version 1.0.0, current version 1.0.0)\n'
                        return output
                    with patch.object(module, 'run', side_effect=unexpected):
                        with self.assertRaisesRegex(ValueError, f'Unexpected {name} dependency'):
                            module.bundle(app)
                    self.assertEqual(sentinel.read_text(), 'keep')

    def test_real_relocated_tool_and_notices(self):
        with tempfile.TemporaryDirectory(prefix='cineinsight-image-tools-') as directory:
            app = Path(directory) / 'Fixture.app'
            app.mkdir()
            with patch.object(module, 'run', wraps=module.run) as calls:
                target = module.bundle(app)
            self.assertTrue((target / 'jpegtran').is_file())
            self.assertFalse((target / 'libjpeg.8.dylib').is_symlink())
            self.assertTrue((target / 'licenses' / 'README.ijg').is_file())
            dependencies = module.run('/usr/bin/otool', '-L', str(target / 'jpegtran'))
            self.assertIn('@loader_path/libjpeg.8.dylib', dependencies)
            self.assertNotIn('/opt/homebrew', dependencies)
            subprocess.run([str(target / 'jpegtran'), '-version'], check=True, capture_output=True)
            self.assertEqual(
                [Path(args[0]).name for args, _ in calls.call_args_list if args[1:] == ('--version',)],
                ['cjxl', 'djxl'],
            )
            for name in ('cjxl', 'djxl'):
                self.assertEqual((target / name).stat().st_mode & 0o777, 0o755)
            for notice in ('LICENSE', 'AUTHORS', 'PATENTS', 'LICENSE.brotli', 'LICENSE.highway', 'LICENSE.lcms'):
                self.assertTrue((target / 'licenses/libjxl' / notice).is_file())

    def test_custom_prefix_and_jxl_override(self):
        with tempfile.TemporaryDirectory(prefix='cineinsight-image-tools-') as directory:
            root = Path(directory)
            app = root / 'Fixture.app'
            app.mkdir()
            prefix = root / 'prefix'
            shutil.copytree(Path(module.__file__).resolve().parents[1] / 'build/image-tools', prefix, symlinks=True)
            override = (prefix / 'bin/cjxl').rename(root / 'custom-cjxl')
            with patch.object(module, 'run', wraps=module.run) as calls:
                module.bundle(app, prefix / 'bin/jpegtran', cjxl=override)
            for path in (override, prefix / 'bin/djxl'):
                calls.assert_any_call('/usr/bin/xcrun', 'vtool', '-show-build', str(path.resolve()))

    def test_missing_tool_keeps_existing_bundle(self):
        with tempfile.TemporaryDirectory(prefix='cineinsight-image-tools-') as directory:
            app = Path(directory) / 'Fixture.app'
            target = app / 'Contents/Resources/image-tools'
            target.mkdir(parents=True)
            sentinel = target / 'existing'
            sentinel.write_text('keep')
            with self.assertRaises(ValueError):
                module.bundle(app, Path(directory) / 'missing')
            self.assertEqual(sentinel.read_text(), 'keep')

    def test_rejects_resource_symlink_and_non_bundle(self):
        with tempfile.TemporaryDirectory(prefix='cineinsight-image-tools-') as directory:
            app = Path(directory) / 'Fixture.app'
            (app / 'Contents').mkdir(parents=True)
            outside = Path(directory) / 'outside'
            outside.mkdir()
            (app / 'Contents/Resources').symlink_to(outside, target_is_directory=True)
            with self.assertRaises(ValueError):
                module.bundle(app)
            self.assertEqual(list(outside.iterdir()), [])
            with self.assertRaises(ValueError):
                module.bundle(outside)


if __name__ == '__main__':
    unittest.main()
