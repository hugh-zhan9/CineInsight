"""Check actual counterclockwise pixels using only the synthetic handset fixture, in memory."""
import io
import subprocess
import time

from PIL import Image, ImageChops, ImageStat
from verify_phone import require_fixture
from verify_replay import ADB, PACKAGE, bounds, click, event, events, first, launch, reveal, shell, tap, tree, until, widget


def picture():
    root = tree()
    if first(root, 'LanTest.mp4') is None:
        raise RuntimeError('只检查隔离合成色卡')
    area = bounds(widget(root, 'exo_content_frame'))
    frame = subprocess.check_output([ADB, '-d', 'exec-out', 'screencap', '-p'])
    return Image.open(io.BytesIO(frame)).crop(area).convert('RGB').resize((64, 64))


def distance(first_image, second_image):
    return sum(ImageStat.Stat(ImageChops.difference(first_image, second_image)).mean) / 3


def main():
    require_fixture()
    shell('am', 'force-stop', PACKAGE)
    pid = launch(); click('LanTest.mp4'); click('播放原片','继续播放'); event(pid, 'playback_started')
    time.sleep(3.6); original = picture(); reveal(); mark = len(events(pid))
    tap(until(lambda root: next((node for node in root.iter('node') if node.get('content-desc') == '画面向左旋转 90°'), None)))
    assert event(pid, 'picture_rotation', mark)['degrees'] == 270
    time.sleep(3.5); rotated = picture()
    left = distance(rotated, original.transpose(Image.Transpose.ROTATE_90))
    right = distance(rotated, original.transpose(Image.Transpose.ROTATE_270))
    unchanged = distance(rotated, original)
    if left >= min(right, unchanged)*.7:
        raise AssertionError(f'色卡方向不符：左转 {left:.1f} / 右转 {right:.1f} / 未转 {unchanged:.1f}')
    print(f'合成色卡像素验证左转 90°：左转误差 {left:.1f}、右转 {right:.1f}、未转 {unchanged:.1f}，未保存截图')


if __name__ == '__main__':
    main()
