# -*- coding: utf-8 -*-
"""
点击 ok-ww 界面右侧的蓝色「运行任务」按钮。

背景（2026-11-14 定位）：ok-ww 3.8.0 引入了 pending-task 机制，
"-t 1 -e" 传的是整数下标，_add_pending() 会忽略 int，
导致 _do_start() 末尾判定 "was cancelled while the game was starting"，
DailyTask 被丢掉、exit_after 也没设上，界面就一直停在「运行任务」按钮。
run-daily.ps1 已改用任务类名 "-t src.task.DailyTask.DailyTask -e" 绕开该 bug；
本脚本作为兜底看门狗：一旦监控发现任务没真正起来，就真的去点这个按钮。

按钮实测：窗口相对坐标 (0.920, 0.232)，尺寸 155x54，主色 RGB(0,112,208)。

用法（用 ok-ww 自带的 python.exe 执行，普通 / 管理员皆可）：
    python click-run-task.py                 # 置前窗口 + 识别按钮 + 点击
    python click-run-task.py --dry          # 只识别、只输出坐标，不点击
    python click-run-task.py --wait 60      # 最多等 60 秒直到 OK-WW 窗口出现
    python click-run-task.py --image a.png  # 离线调试：a.png 为窗口裁剪图，不点击

输出：JSON，{"ok": bool, "x": int, "y": int, "msg": str}
"""
import sys
import json
import time
import ctypes
import ctypes.wintypes as w

import cv2
import numpy as np
from PIL import ImageGrab

u = ctypes.windll.user32
u.SetProcessDPIAware()

MOUSEEVENTF_LEFTDOWN = 0x0002
MOUSEEVENTF_LEFTUP = 0x0004
SW_RESTORE = 9
HWND_TOPMOST = -1
HWND_NOTOPMOST = -2
SWP_NOMOVE = 0x0002
SWP_NOSIZE = 0x0001
SWP_SHOWWINDOW = 0x0040
SM_XVIRTUALSCREEN = 76
SM_YVIRTUALSCREEN = 77


def out(ok, x=0, y=0, msg=''):
    print(json.dumps({'ok': bool(ok), 'x': int(x), 'y': int(y), 'msg': msg}, ensure_ascii=False))
    return 0 if ok else 1


def find_okww_window():
    wins = []
    CB = ctypes.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)

    def cb(hwnd, lparam):
        if not u.IsWindowVisible(hwnd):
            return True
        n = u.GetWindowTextLengthW(hwnd)
        buf = ctypes.create_unicode_buffer(n + 1)
        u.GetWindowTextW(hwnd, buf, n + 1)
        if 'OK-WW' in buf.value:
            r = w.RECT()
            u.GetWindowRect(hwnd, ctypes.byref(r))
            rect = (r.left, r.top, r.right, r.bottom)
            if rect[2] - rect[0] >= 600 and rect[3] - rect[1] >= 400:
                wins.append((hwnd, buf.value, rect))
        return True

    u.EnumWindows(CB(cb), 0)
    return wins[0] if wins else None


def set_topmost(hwnd, on):
    """游戏窗口常常盖住 OK-WW；临时置顶才能截到并点到按钮。"""
    try:
        u.SetWindowPos(hwnd, HWND_TOPMOST if on else HWND_NOTOPMOST,
                       0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW)
        return True
    except Exception:
        return False


def bring_front(hwnd):
    if u.IsIconic(hwnd):
        u.ShowWindow(hwnd, SW_RESTORE)
    set_topmost(hwnd, True)
    u.BringWindowToTop(hwnd)
    u.SetForegroundWindow(hwnd)


def locate_button(win_rgb):
    """在窗口图像里找蓝色实心「运行任务」按钮，返回窗口内中心坐标及描述。

    win_rgb: RGB numpy 数组，仅包含 OK-WW 窗口矩形。
    注意：cv2 默认按 BGR 理解三通道，但 ImageGrab 给的是 RGB，
    必须自己按 [R,G,B] 取通道，不能用 cv2.split 后命名成 b,g,r（那会找成橙色）。
    """
    H, W = win_rgb.shape[:2]
    R = win_rgb[:, :, 0].astype(np.int16)
    G = win_rgb[:, :, 1].astype(np.int16)
    B = win_rgb[:, :, 2].astype(np.int16)
    # 亮蓝色：B 高、R 低、B 明显大于 G。主色实测 RGB(0,112,208)
    mask = ((B > 150) & (R < 130) & ((B - G) > 35)).astype(np.uint8) * 255

    # 只看右上区域，避开左侧任务条目里的蓝色小图标 / 开关
    rx0, rx1 = int(W * 0.60), W
    ry0, ry1 = int(H * 0.03), int(H * 0.40)
    roi = mask[ry0:ry1, rx0:rx1]
    if roi.size == 0:
        return None

    kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (9, 5))
    closed = cv2.morphologyEx(roi, cv2.MORPH_CLOSE, kernel)
    contours, _ = cv2.findContours(closed, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)

    candidates = []
    for c in contours:
        x, y, bw, bh = cv2.boundingRect(c)
        area = cv2.contourArea(c)
        if not (70 <= bw <= 300 and 22 <= bh <= 90):
            continue
        if area < bw * bh * 0.45:
            continue
        cx, cy = rx0 + x + bw / 2.0, ry0 + y + bh / 2.0
        relX, relY = cx / float(W), cy / float(H)
        if not (0.65 <= relX <= 0.995 and 0.03 <= relY <= 0.35):
            continue
        candidates.append((area, cx, cy, bw, bh, relX, relY))

    if candidates:
        candidates.sort(reverse=True)
        area, cx, cy, bw, bh, relX, relY = candidates[0]
        return dict(x=int(cx), y=int(cy), w=bw, h=bh,
                    relX=round(relX, 3), relY=round(relY, 3),
                    area=int(area), n=len(candidates), how='contour')

    # 兜底：颜色连通块被文字切碎时，用整块蓝色像素的包围盒
    ys, xs = np.where(roi > 0)
    if len(xs) > 500:
        bx0, bx1, by0, by1 = int(xs.min()), int(xs.max()), int(ys.min()), int(ys.max())
        bw, bh = bx1 - bx0 + 1, by1 - by0 + 1
        if 70 <= bw <= 400 and 22 <= bh <= 140:
            cx, cy = rx0 + (bx0 + bx1) / 2.0, ry0 + (by0 + by1) / 2.0
            return dict(x=int(cx), y=int(cy), w=bw, h=bh,
                        relX=round(cx / float(W), 3), relY=round(cy / float(H), 3),
                        area=int(len(xs)), n=1, how='bbox-fallback')
    return None


def grab_window(rect):
    """抓整屏后裁出窗口矩形；兼容多显示器负坐标。"""
    l, t, rr, bb = rect
    vx = u.GetSystemMetrics(SM_XVIRTUALSCREEN)
    vy = u.GetSystemMetrics(SM_YVIRTUALSCREEN)
    full = np.array(ImageGrab.grab(all_screens=True).convert('RGB'))
    x0, y0 = l - vx, t - vy
    x1, y1 = rr - vx, bb - vy
    x0, y0 = max(0, x0), max(0, y0)
    x1, y1 = min(full.shape[1], x1), min(full.shape[0], y1)
    if x1 <= x0 or y1 <= y0:
        return None, (vx, vy)
    return full[y0:y1, x0:x1], (vx, vy)


def click(x, y):
    u.SetCursorPos(x, y)
    time.sleep(0.25)
    u.mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, 0)
    time.sleep(0.08)
    u.mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, 0)
    return True


def main():
    argv = sys.argv[1:]
    dry = '--dry' in argv
    wait = 45
    if '--wait' in argv:
        try:
            wait = int(argv[argv.index('--wait') + 1])
        except (ValueError, IndexError):
            pass

    # ---------- 离线调试：直接喂一张窗口裁剪图 ----------
    if '--image' in argv:
        try:
            path = argv[argv.index('--image') + 1]
        except IndexError:
            return out(False, msg='--image 缺少路径')
        bgr = cv2.imread(path, cv2.IMREAD_COLOR)
        if bgr is None:
            return out(False, msg='读不到图片：%s' % path)
        win = cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
        found = locate_button(win)
        if not found:
            return out(False, msg='离线图中未识别到蓝色「运行任务」按钮')
        return out(True, found['x'], found['y'],
                   'OFFLINE 识别成功 窗口内中心=(%d,%d) 尺寸=%dx%d 相对=(%s,%s) 方式=%s 候选=%d' %
                   (found['x'], found['y'], found['w'], found['h'],
                    found['relX'], found['relY'], found['how'], found['n']))

    # ---------- 在线：找窗口 ----------
    win = None
    deadline = time.time() + wait
    while time.time() < deadline:
        win = find_okww_window()
        if win:
            break
        time.sleep(1)
    if not win:
        return out(False, msg='未找到 OK-WW 窗口（等待 %d 秒）' % wait)

    hwnd, title, rect = win
    l, t, rr, bb = rect
    bring_front(hwnd)
    time.sleep(0.8)

    # 无论识别成功与否、哪怕中途抛异常，都必须取消置顶：
    # OK-WW 一直压在游戏上面会让 WGC 抓不到画面，每日任务就永远起不来。
    try:
        win_img, _ = grab_window(rect)
        if win_img is None:
            return out(False, msg='窗口矩形无效 / 抓屏失败 rect=%s' % (rect,))

        found = locate_button(win_img)
        if not found:
            return out(False, msg='窗口已置顶但未识别到蓝色「运行任务」按钮 rect=%s（可能任务已在运行/界面变了）' % (rect,))

        # 窗口内坐标 -> 屏幕绝对坐标
        sx, sy = l + found['x'], t + found['y']
        desc = ('按钮中心 屏幕=(%d,%d) 窗口内=(%d,%d) 尺寸=%dx%d 相对=(%s,%s) 方式=%s' %
                (sx, sy, found['x'], found['y'], found['w'], found['h'],
                 found['relX'], found['relY'], found['how']))

        if dry:
            return out(True, sx, sy, 'DRY 识别成功 ' + desc)

        click(sx, sy)
        time.sleep(0.4)
        return out(True, sx, sy, '已点击「运行任务」按钮 ' + desc)
    except Exception as e:
        return out(False, msg='自动点击异常：%s' % e)
    finally:
        set_topmost(hwnd, False)


if __name__ == '__main__':
    sys.exit(main())
