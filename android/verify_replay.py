"""Verify replay, controls and lifecycle on the isolated handset fixture, without screenshots."""
import re
import subprocess
import time

from verify_player import ADB, bounds, nodes, shell, tap, tree, widget

PACKAGE = 'com.cineinsight.viewer'


def until(check, seconds=18):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        value = check(tree())
        if value is not None and value is not False:
            return value
        time.sleep(.15)
    raise RuntimeError('未到达预期界面')


def first(root, *labels):
    return next((node for name in labels for node in nodes(root, name)), None)


def click(*labels):
    tap(until(lambda root: first(root, *labels)))


def events(pid):
    raw = subprocess.check_output([ADB, '-d', 'logcat', '-d', '--pid='+pid, '-v', 'raw', '-s', 'CineInsightPerf:I'])
    return [(line.split(' ',1)[0], {key: float(value) for key,value in re.findall(r'(\w+)=([\d.]+)',line)}) for line in raw.decode(errors='replace').splitlines() if 'elapsed_ms=' in line]


def event(pid, name, start=0, timeout=15):
    deadline = time.monotonic()+timeout
    while time.monotonic()<deadline:
        found = [stats for key,stats in events(pid)[start:] if key==name]
        if found:return found[-1]
        time.sleep(.25)
    raise RuntimeError('未观察到 '+name)


def launch():
    shell('am','start','-W','-n',PACKAGE+'/.ViewerActivity')
    return shell('pidof',PACKAGE).decode().strip()


def reveal():
    root=tree(); button=widget(root,'exo_play_pause');frame=widget(root,'exo_content_frame')
    left,top,right,bottom=bounds(frame)
    if button is None:
        shell('input','tap',(left+right)//2,top+(bottom-top)//5)
    return until(lambda current:widget(current,'exo_play_pause'))


def vertical_gestures(box):
    left,top,right,bottom=box
    def swipe(fraction, upward):
        x=left+int((right-left)*fraction)
        a,b=(top+(bottom-top)*3//5,top+(bottom-top)//4)
        shell('input','swipe',x,a if upward else b,x,b if upward else a,450)
    def brightness():
        return re.search(rb'mWindowManagerBrightnessOverride=([^\s]+)',shell('dumpsys','display'))[1]
    def volume():
        return int(re.search(rb'volume is (\d+)',shell('cmd','media_session','volume','--stream','3','--get'))[1])
    before=volume()
    try:
        swipe(.25,True);time.sleep(.3);bright=brightness()
        swipe(.25,False);time.sleep(.3);assert float(bright)>float(brightness())
        swipe(.75,before<10);time.sleep(.3);assert volume()!=before
    finally:
        shell('cmd','media_session','volume','--stream','3','--set',before)


def open_removal():
    for step in range(8):
        root=tree()
        if first(root,'删除视频…') is not None:break
        left,top,right,bottom=bounds(root);shell('input','swipe',(left+right)//2,3*bottom//4,(left+right)//2,bottom//3,400)
    click('删除视频…')


def fixture_actions(pid):
    open_removal();click('仅从片库移除（保留原文件）');click('取消');until(lambda root:first(root,'视频详情','删除视频…'))
    shell('input','keyevent','4');click('探索');click('LanTest.mp4');click('预览 15 秒');until(lambda root:first(root,'预览结束 · 播放完整视频'),30)
    mark=len(events(pid));click('预览结束 · 播放完整视频');event(pid,'playing',mark)
    print('15 秒探索预览结束后可播放完整版',flush=True)
    shell('input','keyevent','4');open_removal();click('仅从片库移除（保留原文件）');click('仅移除记录');click('首页');until(lambda root:next((node for node in root.iter('node') if '暂无内容' in node.get('text','')),None))
    print('隔离测试片：删除可取消，确认后从片库消失',flush=True)


def find_detail(label):
    root=tree();found=first(root,label)
    if found is not None:return found
    left,top,right,bottom=bounds(root)
    for step in range(3):shell('input','swipe',(left+right)//2,bottom//3,(left+right)//2,4*bottom//5,230)
    for step in range(8):
        root=tree();found=first(root,label)
        if found is not None:return found
        left,top,right,bottom=bounds(root);shell('input','swipe',(left+right)//2,3*bottom//4,(left+right)//2,bottom//3,300)
    raise RuntimeError('未找到详情操作')


def fixture_metadata():
    tap(find_detail('＋ 添加标签'));click('搜索 / 新建标签…');tap(until(lambda r:next((n for n in r.iter('node') if n.get('class')=='android.widget.EditText'),None)));shell('input','text','MobileQA');until(lambda r:first(r,'MobileQA'));click('确定');click('新建并添加：MobileQA');click('MobileQA');until(lambda r:first(r,'LanTest.mp4'));shell('input','keyevent','4');until(lambda r:first(r,'视频详情'))
    tap(find_detail('管理关联…'));click('MobileQA');click('移除关联');until(lambda r:first(r,'＋ 添加标签') if not nodes(r,'MobileQA') else None)
    tap(find_detail('评分 · 未评分'));click('4.5 分');until(lambda r:first(r,'评分 · 4.5 分'));tap(find_detail('标记已看'));until(lambda r:first(r,'已看 · 标为未看'))
    shell('input','keyevent','4');click('LanTest.mp4');print('隔离详情：新建/添加/筛选/移除标签、评分与已看通过',flush=True)


def main():
    version=shell('dumpsys','package',PACKAGE)
    if not re.search(rb'versionName=\S+-fixture\s',version) or subprocess.check_output([ADB,'-d','reverse','--list']).strip():
        raise RuntimeError('仅接受隔离测试版，无 USB 转发')
    shell('am','force-stop',PACKAGE);pid=launch()
    click('LanTest.mp4');until(lambda root:first(root,'视频详情'));fixture_metadata();click('播放原片','继续播放')
    start=event(pid,'playback_started');ended=event(pid,'completed',timeout=45)
    assert ended['bytes']+ended['cache_read']>0 and ended['rendered']>100 and ended['position_ms']>20000
    print('首次播完:', {key:ended[key] for key in ('bytes','rendered','dropped','stalls')},flush=True)
    mark=len(events(pid));tap(reveal());time.sleep(2)
    replay=event(pid,'playing',mark);assert replay['bytes']==ended['bytes'] and replay['position_ms']<15000 and replay['cache_read']>ended['cache_read']
    print('同页重播：新增网络视频字节 0',flush=True)
    shell('am','force-stop',PACKAGE);pid=launch();click('LanTest.mp4');click('播放原片','继续播放');warm=event(pid,'playing');assert warm['bytes']==0
    shell('input','keyevent','3');pause=event(pid,'pause');assert pause['position_ms']>=0
    mark=len(events(pid));launch();event(pid,'resume',mark);event(pid,'playing',mark)
    tap(reveal());mark=len(events(pid));shell('input','keyevent','3');launch();time.sleep(1);assert not any(key=='resume' for key,_ in events(pid)[mark:])
    tap(reveal());box=bounds(until(lambda root:widget(root,'exo_content_frame')));left,top,right,bottom=box;mid=top+(bottom-top)//5
    mark=len(events(pid));shell('input','swipe',left+(right-left)*2//5,mid,left+(right-left)*3//5,mid,600);event(pid,'seek_frame',mark)
    reveal();mark=len(events(pid));tap(until(lambda r:next((n for n in r.iter('node') if n.get('content-desc')=='画面向左旋转 90°'),None)));assert event(pid,'picture_rotation',mark)['degrees']==270
    left,top,right,bottom=bounds(until(lambda root:widget(root,'exo_content_frame')));assert bottom-top>right-left
    print('控制栏单击左转 90°、有效画幅变为竖向',flush=True)
    click('屏幕方向');click('竖屏');time.sleep(.8);left,top,right,bottom=bounds(tree());assert bottom-top>right-left
    shell('input','keyevent','4');click('屏幕方向');click('横屏');time.sleep(.8);left,top,right,bottom=bounds(tree());assert right-left>bottom-top
    vertical_gestures((left,top,right,bottom))
    shell('input','keyevent','4');shell('input','keyevent','4');until(lambda root:first(root,'视频详情'));mark=len(events(pid));click('播放原片','继续播放');warm=event(pid,'playing',mark,timeout=12);assert warm['bytes']==0
    print('进程重开、返回重进：新增网络视频字节 0；生命周期恢复、手动暂停、横滑、亮度、音量、横竖屏通过',flush=True)
    shell('input','keyevent','4');fixture_actions(pid)


if __name__=='__main__':
    main()
