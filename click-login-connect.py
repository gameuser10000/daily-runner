# -*- coding: utf-8 -*-
"""
识别并点击鸣潮登录界面的「点击连接」按钮（解锁进游戏）。

背景（2026-12-13）：鸣潮启动后停在登录界面（左侧角色立绘 + 右侧竖排菜单
退出/公告/工具/账号/设置 + 底部「✧ 点击连接 ✧」），必须点一下「点击连接」
才会真正进入游戏。脚本此前只等血条 HUD，登录界面永远没血条 -> 一直卡住。
本脚本在开 okww 前的画面检测阶段被调用：识别到登录界面就点一下，然后继续等血条。

识别方式：多尺度模板匹配 login-connect-tpl.png（从 1920x1080 登录截图底部裁剪），
适配不同游戏窗口分辨率。只在底部中央区域搜索，避免误匹配。
阈值 0.80：实测 login≈0.95+，游戏内≈0.34，纯加载≈0.25。
并且调用前主流程已排除封禁/崩溃/血条状态，不会误点。

用法（ok-ww 内嵌 python.exe）：
    python click-login-connect.py --pid 1234            # 按游戏 PID 找窗口 + 点击
    python click-login-connect.py --pid 1234 --dry      # 只识别不点击
    python click-login-connect.py --image a.png --dry   # 离线调试（a.png 为窗口裁剪图）
    python click-login-connect.py --pid 1234            # 不传 --dry 默认点击

输出 JSON：{"ok": bool, "clicked": bool, "x": int, "y": int, "score": float, "msg": str}
"""
import sys
import os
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

TPL_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'login-connect-tpl.png')
THRESH = 0.80


def imread_u(path):
    """cv2.imread 在部分 OpenCV 构建下读不了含中文的路径（本目录就叫「一键日常」），
    统一走 np.fromfile + imdecode，中英文路径都能读。"""
    try:
        return cv2.imdecode(np.fromfile(path, dtype=np.uint8), cv2.IMREAD_COLOR)
    except Exception:
        return cv2.imread(path, cv2.IMREAD_COLOR)


def out(ok, clicked=False, x=0, y=0, score=0.0, msg=''):
    print(json.dumps({'ok': bool(ok), 'clicked': bool(clicked), 'x': int(x),
                      'y': int(y), 'score': round(float(score), 3),
                      'msg': msg}, ensure_ascii=False))
    return 0 if ok else 1


def find_game_window(target_pid=0):
    """按 PID 找游戏窗口（或标题含鸣潮/Wuthering）；返回 (hwnd, title, rect)。"""
    wins = []
    CB = ctypes.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)

    def cb(hwnd, lparam):
        if not u.IsWindowVisible(hwnd):
            return True
        n = u.GetWindowTextLengthW(hwnd)
        buf = ctypes.create_unicode_buffer(n + 1)
        u.GetWindowTextW(hwnd, buf, n + 1)
        title = buf.value
        pid = w.DWORD()
        u.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        if target_pid > 0:
            matched = (pid.value == target_pid)
        else:
            matched = bool(title and ('鸣潮' in title or 'Wuthering' in title))
        if matched:
            r = w.RECT()
            u.GetWindowRect(hwnd, ctypes.byref(r))
            if (r.right - r.left) >= 400 and (r.bottom - r.top) >= 300:
                wins.append((hwnd, title, (r.left, r.top, r.right, r.bottom)))
        return True

    u.EnumWindows(CB(cb), 0)
    if wins:
        return sorted(wins, key=lambda x: (x[2][2]-x[2][0])*(x[2][3]-x[2][1]), reverse=True)[0]
    return None


def grab_window(rect):
    l, t, rr, bb = rect
    vx = u.GetSystemMetrics(SM_XVIRTUALSCREEN)
    vy = u.GetSystemMetrics(SM_YVIRTUALSCREEN)
    full = np.array(ImageGrab.grab(all_screens=True).convert('RGB'))
    x0, y0 = max(0, l - vx), max(0, t - vy)
    x1, y1 = min(full.shape[1], rr - vx), min(full.shape[0], bb - vy)
    if x1 <= x0 or y1 <= y0:
        return None
    return cv2.cvtColor(full[y0:y1, x0:x1], cv2.COLOR_RGB2BGR)


def locate_login(window_bgr, tpl):
    """多尺度模板匹配，返回窗口内按钮中心 (x,y) 与得分，未命中返回 None。"""
    H, W = window_bgr.shape[:2]
    # 只在底部中央区域搜：y 0.85~1.0, x 0.30~0.70
    ry0, ry1 = int(H*0.85), H
    rx0, rx1 = int(W*0.30), int(W*0.70)
    roi = window_bgr[ry0:ry1, rx0:rx1]
    if roi.size == 0:
        return None
    best = None
    th, tw = tpl.shape[:2]
    # 依据窗口宽度相对模板宽度的比例，做多尺度
    scale_hint = (rx1 - rx0) / float(tw)
    scales = np.unique(np.clip(np.linspace(0.6, 1.6, 21), 0.3, 2.5))
    # 把 scale_hint 附近也纳入
    scales = np.unique(np.concatenate([scales, np.linspace(max(0.3, scale_hint*0.7), min(2.5, scale_hint*1.3), 9)]))
    for s in sorted(scales, reverse=True):
        nw, nh = int(tw*s), int(th*s)
        if nw < 20 or nh < 10 or nw > roi.shape[1] or nh > roi.shape[0]:
            continue
        rs = cv2.resize(tpl, (nw, nh), interpolation=cv2.INTER_AREA)
        res = cv2.matchTemplate(roi, rs, cv2.TM_CCOEFF_NORMED)
        _, mx, _, loc = cv2.minMaxLoc(res)
        if best is None or mx > best[0]:
            best = (mx, loc[0] + nw/2.0, loc[1] + nh/2.0, nw, nh)
    if not best or best[0] < THRESH:
        return None
    score, cx, cy, nw, nh = best
    return dict(score=float(score), x=int(rx0 + cx), y=int(ry0 + cy), w=int(nw), h=int(nh))


def set_topmost(hwnd, on):
    try:
        u.SetWindowPos(hwnd, HWND_TOPMOST if on else HWND_NOTOPMOST,
                       0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW)
        return True
    except Exception:
        return False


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
    dismiss_popup = '--dismiss-popup' in argv
    pid = 0
    if '--pid' in argv:
        try:
            pid = int(argv[argv.index('--pid') + 1])
        except (ValueError, IndexError):
            pass

    # 进游戏后月卡/每日弹窗消除模式：点窗口底部中央空白处 (0.50, 0.89)，与 ok-ww 一致
    if dismiss_popup:
        win = find_game_window(pid)
        if not win:
            return out(False, msg='未找到游戏窗口（pid=%d）' % pid)
        hwnd, title, rect = win
        l, t, rr, bb = rect
        sx = int(l + (rr - l) * 0.50)
        sy = int(t + (bb - t) * 0.89)
        if dry:
            return out(True, clicked=False, x=sx, y=sy,
                       msg='DRY 消除弹窗坐标=(%d,%d)' % (sx, sy))
        try:
            set_topmost(hwnd, True)
            u.BringWindowToTop(hwnd)
            try:
                u.SetForegroundWindow(hwnd)
            except Exception:
                pass
            time.sleep(0.3)
            click(sx, sy)
            time.sleep(0.4)
            return out(True, clicked=True, x=sx, y=sy,
                       msg='已点击空白处消除月卡/弹窗 屏幕=(%d,%d)' % (sx, sy))
        except Exception as e:
            return out(False, msg='消除弹窗点击异常：%s' % e)
        finally:
            set_topmost(hwnd, False)

    if not os.path.exists(TPL_PATH):
        return out(False, msg='模板缺失：%s' % TPL_PATH)
    tpl = imread_u(TPL_PATH)
    if tpl is None:
        return out(False, msg='模板读取失败')

    # 离线调试
    if '--image' in argv:
        try:
            path = argv[argv.index('--image') + 1]
        except IndexError:
            return out(False, msg='--image 缺少路径')
        bgr = imread_u(path)
        if bgr is None:
            return out(False, msg='读不到图片')
        f = locate_login(bgr, tpl)
        if not f:
            return out(False, score=0.0, msg='离线图未识别到「点击连接」（非登录界面）')
        return out(True, score=f['score'], x=f['x'], y=f['y'],
                   msg='OFFLINE 识别到「点击连接」 score=%.3f 中心=(%d,%d)' % (f['score'], f['x'], f['y']))

    # 在线
    win = find_game_window(pid)
    if not win:
        return out(False, msg='未找到游戏窗口（pid=%d）' % pid)
    hwnd, title, rect = win
    l, t, _, _ = rect
    try:
        img = grab_window(rect)
        if img is None:
            return out(False, msg='抓游戏窗口失败 rect=%s' % (rect,))
        f = locate_login(img, tpl)
        if not f:
            return out(False, msg='当前不是登录界面（未识别到「点击连接」）')
        if dry:
            return out(True, score=f['score'], x=f['x'], y=f['y'],
                       msg='DRY 识别到「点击连接」 score=%.3f 窗口内=(%d,%d)' % (f['score'], f['x'], f['y']))
        # 置顶窗口再点，保证点在游戏上
        set_topmost(hwnd, True)
        u.BringWindowToTop(hwnd)
        try:
            u.SetForegroundWindow(hwnd)
        except Exception:
            pass
        time.sleep(0.4)
        # 置顶后重新抓一次，坐标更准
        img2 = grab_window(rect)
        f2 = locate_login(img2, tpl) if img2 is not None else None
        use = f2 or f
        sx, sy = l + use['x'], t + use['y']
        click(sx, sy)
        time.sleep(0.5)
        return out(True, clicked=True, score=use['score'], x=sx, y=sy,
                   msg='已点击「点击连接」 屏幕=(%d,%d) score=%.3f' % (sx, sy, use['score']))
    except Exception as e:
        return out(False, msg='点击登录异常：%s' % e)
    finally:
        set_topmost(hwnd, False)


if __name__ == '__main__':
    sys.exit(main())
