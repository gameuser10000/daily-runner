# -*- coding: utf-8 -*-
"""
点击 OneDragon(绝区零) GUI 面板右下角的蓝紫色「启动一条龙」按钮。

背景：用户希望一键日常的绝区零阶段走 GUI 面板流程——
  打开桌面「绝区零一条龙」快捷方式 -> 等面板出现 -> 点右下「启动一条龙」-> 跑完关软件+游戏。
本脚本负责其中的“等窗口 + 识别按钮 + 点击”。

按钮实测（截图 1627x1137，窗口物理像素）：
  中心约 (1415, 1056)，相对窗口 (0.87, 0.93)，尺寸约 220x66。
  主色蓝紫 RGB ~ (70, 85, 175)，白字「▶ 启动一条龙」。

用法（用带 cv2/numpy/PIL 的 python 执行）：
    python click-start-one-dragon.py                 # 等窗口 + 置前 + 识别 + 点击
    python click-start-one-dragon.py --dry           # 只识别输出坐标，不点击
    python click-start-one-dragon.py --wait 90       # 最多等 90 秒窗口出现
    python click-start-one-dragon.py --image a.png   # 离线调试：喂窗口截图，不点击

输出：JSON {"ok": bool, "x": int, "y": int, "msg": str}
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
    print(json.dumps({'ok': bool(ok), 'x': int(x), 'y': int(y), 'msg': msg}, ensure_ascii=True))
    return 0 if ok else 1


def find_window():
    """找 OneDragon GUI 面板窗口：标题含「一条龙」，且尺寸足够大。"""
    wins = []
    CB = ctypes.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)

    def cb(hwnd, lparam):
        if not u.IsWindowVisible(hwnd):
            return True
        n = u.GetWindowTextLengthW(hwnd)
        if n == 0:
            return True
        buf = ctypes.create_unicode_buffer(n + 1)
        u.GetWindowTextW(hwnd, buf, n + 1)
        title = buf.value
        if '一条龙' not in title:
            return True
        r = w.RECT()
        u.GetWindowRect(hwnd, ctypes.byref(r))
        rect = (r.left, r.top, r.right, r.bottom)
        if rect[2] - rect[0] >= 600 and rect[3] - rect[1] >= 400:
            wins.append((hwnd, title, rect))
        return True

    u.EnumWindows(CB(cb), 0)
    return wins[0] if wins else None


def set_topmost(hwnd, on):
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
    """在窗口图里找右下角蓝紫色「启动一条龙」按钮，返回窗口内中心坐标。"""
    H, W = win_rgb.shape[:2]
    R = win_rgb[:, :, 0].astype(np.int16)
    G = win_rgb[:, :, 1].astype(np.int16)
    B = win_rgb[:, :, 2].astype(np.int16)
    # 蓝紫按钮：B 很高，R/G 中低，B 明显大于 R 和 G
    mask = ((B > 150) & (R >= 40) & (R <= 130) & (G >= 50) & (G <= 140)
            & ((B - R) > 55) & ((B - G) > 45)).astype(np.uint8) * 255

    # 只看右下区域，避开左侧导航 / 中间的蓝色壁纸块
    rx0, rx1 = int(W * 0.68), W
    ry0, ry1 = int(H * 0.82), H
    roi = mask[ry0:ry1, rx0:rx1]
    if roi.size == 0:
        return None

    kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (11, 5))
    closed = cv2.morphologyEx(roi, cv2.MORPH_CLOSE, kernel)
    contours, _ = cv2.findContours(closed, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)

    candidates = []
    for c in contours:
        x, y, bw, bh = cv2.boundingRect(c)
        area = cv2.contourArea(c)
        if not (90 <= bw <= 420 and 30 <= bh <= 130):
            continue
        if area < bw * bh * 0.35:
            continue
        cx, cy = rx0 + x + bw / 2.0, ry0 + y + bh / 2.0
        relX, relY = cx / float(W), cy / float(H)
        # 实测按钮中心约 (0.864, 0.931)，避开底边/右下角壁纸误匹配（如 relY=0.983）
        if not (0.76 <= relX <= 0.94 and 0.86 <= relY <= 0.965):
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
    if len(xs) > 800:
        bx0, bx1, by0, by1 = int(xs.min()), int(xs.max()), int(ys.min()), int(ys.max())
        bw, bh = bx1 - bx0 + 1, by1 - by0 + 1
        if 90 <= bw <= 450 and 30 <= bh <= 150:
            cx, cy = rx0 + (bx0 + bx1) / 2.0, ry0 + (by0 + by1) / 2.0
            return dict(x=int(cx), y=int(cy), w=bw, h=bh,
                        relX=round(cx / float(W), 3), relY=round(cy / float(H), 3),
                        area=int(len(xs)), n=1, how='bbox-fallback')
    return None


def grab_window(rect):
    l, t, rr, bb = rect
    vx = u.GetSystemMetrics(SM_XVIRTUALSCREEN)
    vy = u.GetSystemMetrics(SM_YVIRTUALSCREEN)
    full = np.array(ImageGrab.grab(all_screens=True).convert('RGB'))
    x0, y0 = l - vx, t - vy
    x1, y1 = rr - vx, bb - vy
    x0, y0 = max(0, x0), max(0, y0)
    x1, y1 = min(full.shape[1], x1), min(full.shape[0], y1)
    if x1 <= x0 or y1 <= y0:
        return None
    return full[y0:y1, x0:x1]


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
    wait = 90
    if '--wait' in argv:
        try:
            wait = int(argv[argv.index('--wait') + 1])
        except (ValueError, IndexError):
            pass

    # 离线调试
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
            return out(False, msg='离线图未识别到「启动一条龙」按钮')
        return out(True, found['x'], found['y'],
                   'OFFLINE 识别成功 窗口内中心=(%d,%d) 尺寸=%dx%d 相对=(%s,%s) 方式=%s 候选=%d' %
                   (found['x'], found['y'], found['w'], found['h'],
                    found['relX'], found['relY'], found['how'], found['n']))

    # 在线：等窗口出现并等「启动一条龙」按钮真正渲染出来（OneDragon 刚起时还在加载 OCR/配置）
    deadline = time.time() + wait
    win = None
    found = None
    last_rect = None
    hwnd = None
    try:
        while time.time() < deadline:
            win = find_window()
            if not win:
                time.sleep(1)
                continue
            hwnd, title, rect = win
            last_rect = rect
            bring_front(hwnd)
            time.sleep(1.0)
            win_img = grab_window(rect)
            if win_img is not None:
                found = locate_button(win_img)
                if found:
                    break
            set_topmost(hwnd, False)
            time.sleep(1.5)

        if not win:
            return out(False, msg='未找到 OneDragon「一条龙」面板窗口（等待 %d 秒）' % wait)
        if not found:
            return out(False, msg='已置顶但未识别到「启动一条龙」按钮 rect=%s' % (last_rect,))

        l, t, _, _ = last_rect
        sx, sy = l + found['x'], t + found['y']
        desc = ('按钮中心 屏幕=(%d,%d) 窗口内=(%d,%d) 尺寸=%dx%d 相对=(%s,%s) 方式=%s' %
                (sx, sy, found['x'], found['y'], found['w'], found['h'],
                 found['relX'], found['relY'], found['how']))
        if dry:
            return out(True, sx, sy, 'DRY 识别成功 ' + desc)
        click(sx, sy)
        time.sleep(0.4)
        return out(True, sx, sy, '已点击「启动一条龙」按钮 ' + desc)
    except Exception as e:
        return out(False, msg='自动点击异常：%s' % e)
    finally:
        if hwnd:
            set_topmost(hwnd, False)


if __name__ == '__main__':
    sys.exit(main())
