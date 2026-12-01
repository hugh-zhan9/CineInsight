"""Exercise the stock player on an authorized handset and the isolated UHD fixture."""
from pathlib import Path
import argparse
import base64
import os
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from verify_phone import ADB, bounds, nodes, require_fixture, shell, tab, tap, wait_for as wait_phone


def tree():
    for _ in range(3):
        result = shell('am', 'instrument', '-w', '-r', 'com.cineinsight.handsetcheck/.Snapshot')
        match = re.search(rb'INSTRUMENTATION_RESULT: snapshot=([^\s]+)', result)
        if match:
            return ET.fromstring(base64.b64decode(match[1]))
        time.sleep(.2)
    raise RuntimeError('未能读取当前播放器视图')


def wait_for(check):
    for _ in range(6):
        value = check(tree())
        if value: return value
        time.sleep(.2)
    raise RuntimeError('未到达预期播放界面')


def widget(root, name):
    return next((node for node in root.iter('node') if node.get('resource-id', '').endswith(':id/' + name)), None)


def button(name):
    node = widget(tree(), name)
    if node is None:
        raise RuntimeError('没有找到控件：' + name)
    return node


def snap(directory, name):
    with (directory / (name + '.png')).open('wb') as out:
        subprocess.run([ADB, '-d', 'exec-out', 'screencap', '-p'], stdout=out, check=True)


def metric(log, event, seconds, after=0):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        for line in reversed(log.read_bytes()[after:].decode(errors='replace').splitlines()):
            if 'CineInsightPerf: ' + event + ' ' in line:
                return {key: float(value) for key, value in re.findall(r'(\w+)=([\d.]+)', line)}
        time.sleep(.1)
    raise RuntimeError('播放器未报告 ' + event)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fixture', required=True, action='store_true')
    parser.add_argument('--controls', action='store_true', help='测全屏、拖动、快进和菜单，而非连续播放')
    parser.add_argument('--output', type=Path, default=Path(__file__).parent / 'out/performance')
    args = parser.parse_args()
    require_fixture()
    directory = args.output
    directory.mkdir(parents=True, exist_ok=True)
    if subprocess.check_output([ADB, '-d', 'reverse', '--list']).strip():
        raise RuntimeError('请先移除 USB 端口转发')
    if args.controls:
        project = Path(__file__).resolve().parent
        env = os.environ.copy()
        env.setdefault('ANDROID_HOME', str(Path(ADB).parent.parent))
        subprocess.run([os.getenv('GRADLE_BIN', str(project/'gradlew')), ':qa:assembleDebug', '--quiet'], cwd=project, env=env, check=True)
        subprocess.run([ADB, '-d','install','-t','-r',str(project/'qa/build/outputs/apk/debug/qa-debug.apk')],check=True)
    shell('am', 'force-stop', 'com.cineinsight.viewer')
    shell('am', 'start', '-W', '-n', 'com.cineinsight.viewer/.ViewerActivity')
    card = nodes(tab('视频'), 'LanTest.mp4')[0]
    pid = shell('pidof', 'com.cineinsight.viewer').decode().strip()
    log = directory / ('controls.txt' if args.controls else 'playback.txt')
    with log.open('wb') as output:
        proc = subprocess.Popen([ADB, '-d', 'logcat', '-T', '1', '--pid=' + pid, '-s', 'CineInsightPerf:I'], stdout=output)
        try:
            tap(card)
            tap(wait_phone(lambda root: nodes(root, '播放原片', True) or nodes(root, '继续播放', True))[0])
            first = metric(log, 'first_frame', 12)
            started = metric(log, 'playback_started', 12)
            metric(log, 'caption_visible', 12)
            if args.controls:
                controls(directory, log)
            else:
                time.sleep(5)
                snap(directory, 'opening-caption')
                time.sleep(20)
                snap(directory, 'second-caption')
                final = metric(log, 'completed', 100)
                assert first['elapsed_ms'] < 2500 and final['rendered'] >= 2995 and final['dropped'] <= 5
                assert final['stalls'] == 0 and 99500 <= final['position_ms'] <= 100500
                assert started['elapsed_ms'] < 5000 and final['elapsed_ms'] - started['elapsed_ms'] < 102000
                print('100 秒 4K 原片整段通过', first, started, final)
        finally:
            proc.terminate()
            proc.wait()
            shell('rm', '-f', '/data/local/tmp/cineinsight-verify.xml')
            if args.controls:
                subprocess.run([ADB, '-d','uninstall','com.cineinsight.handsetcheck'],check=True)


def controls(directory, log):
    time.sleep(3)
    root = tree()
    frame = widget(root, 'exo_content_frame')
    left, top, right, bottom = bounds(frame)
    if widget(root, 'exo_play_pause') is None:
        shell('input', 'tap', (left+right)//2, top+(bottom-top)//6)
        time.sleep(.5)
    shell('input', 'tap', (left+right)//2, (top+bottom)//2)
    metric(log,'pause',4)
    time.sleep(.4)
    root = tree()
    full = widget(root, 'exo_fullscreen')
    if full is None:
        raise RuntimeError('单击未显示播放控制条')
    snap(directory, 'portrait-controls')
    tap(full)
    time.sleep(.8)
    root = tree()
    frame = widget(root, 'exo_content_frame')
    left, top, right, bottom = bounds(frame)
    if right-left <= bottom-top or nodes(root, 'LanTest.mp4'):
        raise RuntimeError('未进入沉浸横屏')
    snap(directory, 'landscape-controls')
    bar = widget(root, 'exo_progress')
    start, bar_top, end, bar_bottom = bounds(bar)
    shell('input', 'tap', start + (end-start)*64//100, (bar_top+bar_bottom)//2)
    seek = metric(log, 'seek_frame', 6)
    if not 60000 <= seek['position_ms'] <= 68000:
        raise RuntimeError('跳转位置不符：' + str(seek))
    wait_for(lambda root: any('跳转后字幕\nSeek verified' == node.get('content-desc') for node in root.iter('node')))
    snap(directory, 'seek-caption')
    marker = log.stat().st_size
    x, y = left+(right-left)*4//5, top+(bottom-top)//5
    shell('input','tap',x,y); shell('input','tap',x,y)
    forward = metric(log,'seek_frame',6,marker)
    if abs(forward['position_ms'] - seek['position_ms'] - 10000) > 750:
        raise RuntimeError('双击快进位置不符')
    tap(button('exo_subtitle'))
    menu = wait_for(lambda root: root if nodes(root, '同名 SRT · 双语') else None)
    snap(directory, 'subtitle-menu')
    off = next(node for node in menu.iter('node') if node.get('resource-id','').endswith('/exo_text') and node.get('text') != '同名 SRT · 双语')
    marker=log.stat().st_size; tap(off); assert metric(log,'tracks',5,marker)['captions']==0
    tap(button('exo_subtitle')); marker=log.stat().st_size; tap(wait_for(lambda root: nodes(root,'同名 SRT · 双语'))[0]); assert metric(log,'tracks',5,marker)['captions']==1
    tap(button('exo_settings'))
    snap(directory, 'settings-menu')
    tap(button('exo_main_text'))
    speed=wait_for(lambda root: next((node for node in root.iter('node') if re.fullmatch(r'1[.,]5(?:x|×|倍)?',node.get('text',''))), None) is not None and root)
    option=next(node for node in speed.iter('node') if re.fullmatch(r'1[.,]5(?:x|×|倍)?',node.get('text','')))
    marker=log.stat().st_size; tap(option); assert metric(log,'speed',5,marker)['factor']==1.5
    shell('input', 'keyevent', '4')
    wait_for(lambda root: nodes(root, 'LanTest.mp4'))
    print('竖屏控件、横屏全屏、拖动出帧、双击快进、字幕关开、1.5× 与返回竖屏通过', seek)


if __name__ == '__main__':
    main()
