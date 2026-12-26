"""Exercise the actual preparation flow with an isolated fake system helper."""
import contextlib
from io import StringIO
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from translation_assets import open_language_settings, prepare_pairs


@contextlib.contextmanager
def simulated_wait(interactive):
    elapsed = 0

    def advance(seconds):
        nonlocal elapsed
        elapsed += seconds

    with contextlib.redirect_stdout(StringIO()) as output, \
         patch("translation_assets.sys.stdin.isatty", return_value=interactive), \
         patch.object(output, "isatty", return_value=interactive), \
         patch("translation_assets.time") as clock, \
         patch("translation_assets.open_language_settings") as settings:
        clock.monotonic.side_effect = lambda: elapsed
        clock.sleep.side_effect = advance
        yield output, settings


class TranslationAssetTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.log = root / "log"
        self.config = root / "config.json"
        self.helper = root / "helper"
        self.helper.write_text(f"#!{sys.executable}\n" + """
import json, pathlib, sys
request = json.load(sys.stdin)
assert set(request) == {'operation', 'source', 'target'}
operation, source, target = (request[k] for k in ('operation', 'source', 'target'))
assert target == 'zh'
root = pathlib.Path(__file__).parent
log = root / 'log'
event = f'{operation}:{source}'
history = log.read_text().splitlines() if log.exists() else []
with log.open('a') as f: print(event, file=f)
mode = json.loads((root / 'config.json').read_text()).get(source, 'installed')
if operation == 'translation_status':
    prepared = f'prepare_translation:{source}' in history
    if mode == 'legacy': print(json.dumps({'error':'apple_invalid_request'}))
    else:
        status = 'installed' if mode == 'installed' or mode == 'delayed' and prepared and history.count(event) >= 2 else (
            'unsupported' if mode == 'unsupported' else 'supported')
        print(json.dumps({'translationStatus':status}))
elif operation == 'prepare_translation':
    print(json.dumps({'error':'cancelled'} if mode == 'cancelled' else {'supported':True}))
else: raise AssertionError(operation)
""")
        self.helper.chmod(0o755)

    def run_prepare(self, **modes):
        self.config.write_text(json.dumps(modes))
        with contextlib.redirect_stdout(StringIO()) as self.output:
            prepare_pairs(str(self.helper), timeout=3, poll=0.01)
        return self.log.read_text().splitlines()

    def test_installed_does_not_request_download(self):
        self.assertEqual(self.run_prepare(), [
            "translation_status:ja", "translation_status:ko", "translation_status:en",
        ])

    def test_missing_requests_once_and_rechecks_until_installed(self):
        self.assertEqual(self.run_prepare(ja="delayed"), [
            "translation_status:ja", "prepare_translation:ja", "translation_status:ja",
            "translation_status:ja", "translation_status:ko", "translation_status:en",
        ])
        self.assertIn("可能不会弹窗", self.output.getvalue())
        self.assertIn("正在自动复查", self.output.getvalue())
        self.assertNotIn("缺少翻译资源", self.output.getvalue())

    def test_delayed_download_opens_settings_once_and_keeps_checking(self):
        # Two slow pairs in the same invocation should not repeatedly take focus.
        with simulated_wait(interactive=True) as (_, settings), \
             patch("translation_assets.pair_status", side_effect=[
                 "supported", "supported", "supported", "supported", "installed",
                 "supported", "supported", "supported", "installed", "installed",
             ]), patch("translation_assets.helper_request", return_value={"supported": True}) as prepare:
            prepare_pairs("unused", timeout=90, poll=15)
        settings.assert_called_once_with()
        self.assertEqual(prepare.call_count, 2)

    def test_quick_download_does_not_open_settings(self):
        with simulated_wait(interactive=True) as (_, settings), \
             patch("translation_assets.pair_status", side_effect=[
                 "supported", "supported", "installed", "installed", "installed",
             ]), patch("translation_assets.helper_request", return_value={"supported": True}):
            prepare_pairs("unused")
        settings.assert_not_called()

    def test_settings_launch_failure_prints_manual_path(self):
        with patch("translation_assets.subprocess.run", side_effect=subprocess.TimeoutExpired("open", 5)), \
             contextlib.redirect_stdout(StringIO()) as output:
            open_language_settings()
        self.assertIn("手动前往", output.getvalue())
        self.assertIn("翻译语言", output.getvalue())

    def test_unsupported_does_not_open_download(self):
        with self.assertRaisesRegex(RuntimeError, "不支持"):
            self.run_prepare(ja="unsupported")
        self.assertEqual(self.log.read_text().splitlines(), ["translation_status:ja"])

    def test_cancelled_does_not_try_other_pairs(self):
        with self.assertRaisesRegex(RuntimeError, "已取消"):
            self.run_prepare(ja="cancelled")
        self.assertEqual(self.log.read_text().splitlines(), ["translation_status:ja", "prepare_translation:ja"])

    def test_legacy_helper_requests_rebuild(self):
        with self.assertRaisesRegex(RuntimeError, "--skip-build"):
            self.run_prepare(ja="legacy")

    def test_second_probe_required_before_success(self):
        with simulated_wait(interactive=False) as (output, settings), \
             patch("translation_assets.helper_request", return_value={"supported": True}), \
             patch("translation_assets.pair_status", return_value="supported"):
            with self.assertRaisesRegex(RuntimeError, "超时"):
                prepare_pairs("unused", timeout=65, poll=5)
        settings.assert_not_called()
        self.assertEqual(output.getvalue().count("正在自动复查"), 3)
        self.assertNotIn("已确认安装完成", output.getvalue())


if __name__ == "__main__":
    unittest.main()
