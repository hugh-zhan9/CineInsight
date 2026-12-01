"""Exercise the installed native UI over USB; all application traffic stays on Wi-Fi."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import time
import xml.etree.ElementTree as ET

ADB = str(Path(os.getenv('ANDROID_HOME', Path.home() / 'Library/Android/sdk')) / 'platform-tools/adb')
TABS = ['首页', '发现', '探索', '视频', '人物', '作品集', '图片', '片单', '回顾']


def shell(*args):
    return subprocess.check_output([ADB, '-d', 'shell', *map(str, args)], timeout=25)


def require_fixture():
    if not re.search(rb'versionName=\S+-fixture\s', shell('dumpsys','package','com.cineinsight.viewer')):
        raise RuntimeError('请先安装隔离测试版；不在正式片库执行此项测试')


def tree():
    path = '/data/local/tmp/cineinsight-verify.xml'
    for _ in range(3):
        shell('rm', '-f', path)
        if b'dumped to' in shell('uiautomator', 'dump', path):
            return ET.fromstring(shell('cat', path))
    raise RuntimeError('当前页面一直在变化，未取得新的界面快照')


def nodes(root, text, button=False):
    return [node for node in root.iter('node') if node.get('text') == text and (not button or node.get('class') == 'android.widget.Button')]


def bounds(node):
    return list(map(int, re.findall(r'\d+', node.get('bounds'))))


def tap(node):
    left, top, right, bottom = bounds(node)
    shell('input', 'tap', (left + right) // 2, (top + bottom) // 2)


def wait_for(condition, seconds=35):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        root = tree()
        result = condition(root)
        if result:
            return result
        errors = [node.get('text', '') for node in root.iter('node') if node.get('text', '').startswith(('读取失败', '无法打开'))]
        if errors:
            raise RuntimeError(errors[0])
        time.sleep(.3)
    raise RuntimeError('未到达预期原生界面')


def tab(name):
    for attempt in range(7):
        root = tree()
        candidates = nodes(root, name, True)
        if candidates:
            tap(candidates[0]); break
        rail = next(node for node in root.iter('node') if node.get('class') == 'android.widget.HorizontalScrollView')
        left, top, right, bottom = bounds(rail)
        start, end = right - 15, left + 15
        if TABS.index(name) < 4:
            start, end = end, start
        shell('input', 'swipe', start, (top+bottom)//2, end, (top+bottom)//2, 320)
    else:
        raise RuntimeError('无法找到页签：'+name)
    result = wait_for(lambda root: any(node.get('class') == 'android.widget.TextView' for node in nodes(root, name)) and any('已显示 ' in node.get('text','') or '暂无内容' in node.get('text','') for node in root.iter('node')) and root)
    print(name, 'OK', flush=True)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fixture', action='store_true', help='只在合成片库验证媒体与回写')
    args = parser.parse_args()
    if args.fixture:
        require_fixture()
    shell('am', 'force-stop', 'com.cineinsight.viewer')
    shell('am', 'start', '-W', '-n', 'com.cineinsight.viewer/.ViewerActivity')
    for name in TABS:
        root = tab(name)
        if not args.fixture:
            continue
        if name in ('视频','图片'):
            media = 'LanTest.mp4' if name=='视频' else 'LanPhoto.png'
            tap(nodes(root, media)[0]); marker='局域网播放 · ' if name=='视频' else '图片已加载'
            if name == '视频':
                tap(wait_for(lambda current: nodes(current, '播放原片', True) or nodes(current, '继续播放', True))[0])
                for _ in range(30):
                    pid = shell('pidof','com.cineinsight.viewer').decode().strip()
                    stats = subprocess.check_output([ADB, '-d', 'logcat', '-d', '--pid='+pid, '-s', 'CineInsightPerf:I']).decode(errors='replace')
                    if re.search(r'first_frame [^\n]*rendered=[1-9]',stats):
                        break
                    time.sleep(.5)
                else:
                    raise RuntimeError('原生播放器未解码出视频帧')
            else:
                wait_for(lambda current:any(node.get('text','').startswith(marker) for node in current.iter('node')))
            print(name,'real media decoded',flush=True)
            if name=='图片':
                tap(nodes(tree(),'☆ 收藏',True)[0]);wait_for(lambda current:nodes(current,'★ 已收藏',True));print('收藏回写 OK',flush=True)
            shell('input','keyevent','4')
            if name=='视频':
                wait_for(lambda current:nodes(current,'视频详情'));shell('input','keyevent','4')
        if name in ('人物','作品集'):
            tap(nodes(root,'LanArtist' if name=='人物' else 'LanSeries')[0]);wait_for(lambda current:nodes(current,'LanTest.mp4'));shell('input','keyevent','4');print(name,'下钻 OK',flush=True)
    tab('首页')


if __name__ == '__main__':
    try:
        main()
    finally:
        shell('rm','-f','/data/local/tmp/cineinsight-verify.xml')
