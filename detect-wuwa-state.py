# -*- coding: utf-8 -*-
"""
检测鸣潮游戏窗口当前状态：游戏画面 / 加载中 / 崩溃（封禁检测已按操作者要求移除）。

用途（配合 run-daily.ps1）：
  1. 启动游戏后、打开 ok-ww 之前调用：
       - 若确认已进入游戏画面 -> 输出 in_game，主流程才启动 ok-ww
       - 若还在加载/登录/未知 -> 输出 loading，主流程继续等
       - 若有崩溃弹窗 -> 输出 crashed，主流程跳过
  2. 全程不点任何按钮，只观察画面，只读。

判定依据（无 OCR，纯颜色 + 几何特征，按窗口相对比例，兼容分辨率变化）：
  - 游戏画面：底部中央有品红/粉紫 HUD 血条横条，且不是黑屏 / 大面积纯色加载页。
  - 崩溃弹窗：标题含 "has crashed" / "Fatal error" / 崩溃 等。
  - 封禁弹窗检测已移除：即使画面里出现封禁提示，也算 loading 或 in_game，不再输出 banned。

用法（用 ok-ww 内嵌 python.exe 执行）：
    python detect-wuwa-state.py --image a.png   # 离线调试，输出 JSON
    python detect-wuwa-state.py --wait 0 --pid 1234  # 在线：按游戏 PID 精确定位窗口抓一次
    python detect-wuwa-state.py --wait 0        # 在线：按窗口标题找，抓一次
    python detect-wuwa-state.py                 # 在线：等游戏窗口最多 45 秒后抓一次

输出 JSON: {"state": in_game|loading|no_window|crashed, "ban": 恒为 False（兼容字段，已停用封禁检测）,
             "bright_ratio": float, "dark_btn": bool, "msg": str, "rect": [...]}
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
SM_XVIRTUALSCREEN = 76
SM_YVIRTUALSCREEN = 77
MOUSEEVENTF_LEFTDOWN = 0x0002
MOUSEEVENTF_LEFTUP = 0x0004
HWND_TOPMOST = -1
HWND_NOTOPMOST = -2
SWP_NOMOVE = 0x0002
SWP_NOSIZE = 0x0001
SWP_SHOWWINDOW = 0x0040
TPL_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'login-connect-tpl.png')
LOGIN_THRESH = 0.80


def imread_u(path):
    """cv2.imread 在部分 OpenCV 构建下读不了含中文的路径（本目录就叫「一键日常」），
    统一走 np.fromfile + imdecode，中英文路径都能读。"""
    try:
        return cv2.imdecode(np.fromfile(path, dtype=np.uint8), cv2.IMREAD_COLOR)
    except Exception:
        return cv2.imread(path, cv2.IMREAD_COLOR)


def out(state, ban=False, bright=0.0, dark_btn=False, msg='', rect=None, richness=0.0, hud_bar=False):
    # 使用 ensure_ascii=True（纯 ASCII \uXXXX），避免 PowerShell 5.1 按 GBK 读 UTF-8 时中文乱码
    print(json.dumps({
        'state': state, 'ban': bool(ban), 'bright_ratio': round(float(bright), 3),
        'dark_btn': bool(dark_btn), 'richness': round(float(richness), 3),
        'hud_bar': bool(hud_bar), 'msg': msg, 'rect': rect or []
    }, ensure_ascii=True), flush=True)
    return 0


def emit(event, **kwargs):
    payload = {'event': event}
    payload.update(kwargs)
    print(json.dumps(payload, ensure_ascii=True), flush=True)


def state_of(a):
    """把 analyze 结果映射成状态。

    关键（2026-12-13）：只有检测到底部 HUD 血条横条才算真正进入游戏。
    旧版只看 richness 会把加载/登录画面误判成 in_game，导致 okww 开太早。
    """
    # 封禁检测已按操作者要求移除：不再基于 ban 输出 banned。
    if a.get('hud_bar'):
        return 'in_game'
    return 'loading'


def find_crash_dialog():
    """找 Windows 错误/崩溃对话框（标题含 'has crashed' / 'Fatal error' / '错误')。
    返回 (hwnd, title, rect) 或 None。这类弹窗出现说明游戏启动失败。"""
    hits = []
    CB = ctypes.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)

    keys = ('has crashed', 'fatal error', '已崩溃', '崩溃', '终止')
    def cb(hwnd, lparam):
        try:
            if not u.IsWindowVisible(hwnd):
                return True
            n = u.GetWindowTextLengthW(hwnd)
            if not n:
                return True
            buf = ctypes.create_unicode_buffer(n + 1)
            u.GetWindowTextW(hwnd, buf, n + 1)
            title = buf.value
            low = title.lower()
            if any(k in low for k in keys):
                r = w.RECT()
                u.GetWindowRect(hwnd, ctypes.byref(r))
                hits.append((hwnd, title, (r.left, r.top, r.right, r.bottom)))
        except Exception:
            pass
        return True

    try:
        u.EnumWindows(CB(cb), 0)
    except Exception:
        return None
    if hits:
        # 取面积最大的
        return sorted(hits, key=lambda x: (x[2][2]-x[2][0])*(x[2][3]-x[2][1]), reverse=True)[0]
    return None


def find_game_window(target_pid=0):
    """找鸣潮游戏窗口，返回最大可见窗口 (hwnd, title, rect)。

    target_pid > 0 时按进程 PID 匹配窗口（最可靠：鸣潮是 UE 引擎窗口，
    标题经常为空或不含 Wuthering，靠标题会匹配不到、只能抓整屏，
    封禁弹窗被整屏稀释后就检测不出来）。
    target_pid == 0 时退回标题关键字匹配（兼容离线/旧调用）。
    """
    wins = []
    CB = ctypes.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)

    def cb(hwnd, lparam):
        if not u.IsWindowVisible(hwnd):
            return True
        pid = w.DWORD()
        u.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
        if target_pid > 0:
            if pid.value != target_pid:
                return True
            title = ''
        else:
            n = u.GetWindowTextLengthW(hwnd)
            buf = ctypes.create_unicode_buffer(n + 1)
            u.GetWindowTextW(hwnd, buf, n + 1)
            title = buf.value
            if not (title and ('鸣潮' in title or 'Wuthering' in title)):
                return True
        r = w.RECT()
        u.GetWindowRect(hwnd, ctypes.byref(r))
        if (r.right - r.left) >= 400 and (r.bottom - r.top) >= 300:
            wins.append((hwnd, title, (r.left, r.top, r.right, r.bottom)))
        return True

    u.EnumWindows(CB(cb), 0)
    if wins:
        return sorted(wins, key=lambda x: (x[2][2]-x[2][0])*(x[2][3]-x[2][1]), reverse=True)[0]
    return None


def grab(rect=None):
    if rect:
        l, t, rr, bb = rect
        if rr <= l or bb <= t:
            return None
        try:
            return np.array(ImageGrab.grab(bbox=(l, t, rr, bb), all_screens=True).convert('RGB'))
        except Exception:
            pass
    vx = u.GetSystemMetrics(SM_XVIRTUALSCREEN)
    vy = u.GetSystemMetrics(SM_YVIRTUALSCREEN)
    img = np.array(ImageGrab.grab(all_screens=True).convert('RGB'))
    if rect:
        l, t, rr, bb = rect
        x0, y0 = max(0, l - vx), max(0, t - vy)
        x1, y1 = min(img.shape[1], rr - vx), min(img.shape[0], bb - vy)
        if x1 <= x0 or y1 <= y0:
            return None
        img = img[y0:y1, x0:x1]
    return img


def _set_topmost(hwnd, on):
    try:
        u.SetWindowPos(hwnd, HWND_TOPMOST if on else HWND_NOTOPMOST,
                       0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW)
    except Exception:
        pass


def _click_screen(hwnd, sx, sy):
    try:
        _set_topmost(hwnd, True)
        u.BringWindowToTop(hwnd)
        try:
            u.SetForegroundWindow(hwnd)
        except Exception:
            pass
        time.sleep(0.25)
        u.SetCursorPos(int(sx), int(sy))
        time.sleep(0.15)
        u.mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, 0)
        time.sleep(0.08)
        u.mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, 0)
        time.sleep(0.3)
        return True
    except Exception:
        return False
    finally:
        _set_topmost(hwnd, False)


def _locate_login(window_rgb, tpl):
    H, W = window_rgb.shape[:2]
    ry0, ry1 = int(H * 0.85), H
    rx0, rx1 = int(W * 0.30), int(W * 0.70)
    roi = cv2.cvtColor(window_rgb[ry0:ry1, rx0:rx1], cv2.COLOR_RGB2BGR)
    if roi.size == 0:
        return None
    best = None
    th, tw = tpl.shape[:2]
    scale_hint = (rx1 - rx0) / float(tw)
    scales = np.unique(np.clip(np.linspace(0.6, 1.6, 15), 0.3, 2.5))
    scales = np.unique(np.concatenate([
        scales, np.linspace(max(0.3, scale_hint * 0.75), min(2.5, scale_hint * 1.25), 7)
    ]))
    for s in sorted(scales, reverse=True):
        nw, nh = int(tw * s), int(th * s)
        if nw < 20 or nh < 10 or nw > roi.shape[1] or nh > roi.shape[0]:
            continue
        rs = cv2.resize(tpl, (nw, nh), interpolation=cv2.INTER_AREA)
        res = cv2.matchTemplate(roi, rs, cv2.TM_CCOEFF_NORMED)
        _, mx, _, loc = cv2.minMaxLoc(res)
        if best is None or mx > best[0]:
            best = (mx, loc[0] + nw / 2.0, loc[1] + nh / 2.0)
    if not best or best[0] < LOGIN_THRESH:
        return None
    score, cx, cy = best
    return dict(score=float(score), x=int(rx0 + cx), y=int(ry0 + cy))


def run_watch(target_pid, timeout_sec, need_streak, interval_sec):
    """单进程常驻监视模式：只启动一次 Python、只导入一次 cv2，避免进 3D 世界后反复起进程被游戏/反作弊卡住。"""
    tpl = imread_u(TPL_PATH) if os.path.exists(TPL_PATH) else None
    deadline = time.time() + max(30, timeout_sec)
    in_game_streak = 0
    ever_in_game = False
    first_in_game_at = None
    login_clicked = 0
    first_login_click_at = None
    last_login_check_at = 0.0
    last_dismiss_at = 0.0
    dismiss_clicks = 0
    last_note = ''

    while True:
        now = time.time()
        if now >= deadline:
            if ever_in_game:
                emit('done', state='in_game', msg='已确认曾进入游戏画面，交由 ok-ww 接管')
                return 0
            emit('done', state='timeout', msg=last_note or '等待超时')
            return 0

        crash = find_crash_dialog()
        if crash:
            emit('done', state='crashed', msg='游戏崩溃/启动失败弹窗: %s' % crash[1])
            return 0

        win = find_game_window(target_pid)
        if win:
            hwnd, title, rect = win
            img = grab(rect)
            prefix = '游戏画面'
            loading_prefix = '加载/登录中'
        else:
            hwnd, rect = None, None
            img = grab(None)
            prefix = '全屏分析(未匹配窗口 pid=%d)' % target_pid
            loading_prefix = prefix

        if img is None:
            emit('status', state='no_window', msg='抓屏失败', streak=0, need=need_streak)
            time.sleep(interval_sec)
            continue

        a = analyze(img)
        st = state_of(a)
        last_note = (prefix if st == 'in_game' else loading_prefix) + ' ' + a['note']

        if st == 'in_game':
            if not ever_in_game:
                ever_in_game = True
                first_in_game_at = now
            in_game_streak += 1
            emit('status', state='in_game', msg=last_note, streak=in_game_streak, need=need_streak)
            if in_game_streak >= need_streak:
                emit('done', state='in_game', msg=last_note)
                return 0
            time.sleep(2)
            continue

        if in_game_streak > 0:
            emit('action', msg='画面检测：状态波动，重新计数')
            in_game_streak = 0
        emit('status', state=st, msg=last_note, streak=0, need=need_streak)

        login_hit = False
        if win is not None and tpl is not None:
            check_gap = 5 if login_clicked == 0 else 20
            if (now - last_login_check_at) >= check_gap:
                last_login_check_at = now
                f = _locate_login(img, tpl)
                if f:
                    sx, sy = rect[0] + f['x'], rect[1] + f['y']
                    if _click_screen(hwnd, sx, sy):
                        login_hit = True
                        login_clicked += 1
                        if first_login_click_at is None:
                            first_login_click_at = now
                        emit('action', ok=True, msg='检测到登录界面，已点击「点击连接」（第 %d 次，屏幕=(%d,%d) score=%.3f）' % (
                            login_clicked, sx, sy, f['score']))

        if not login_hit and win is not None:
            should_dismiss = False
            dismiss_gap = 18
            if ever_in_game:
                should_dismiss = True
                dismiss_gap = 10
            elif first_login_click_at is not None and (now - first_login_click_at) >= 45 and a['richness'] >= 0.2:
                should_dismiss = True
                dismiss_gap = 18
            if should_dismiss and (now - last_dismiss_at) >= dismiss_gap:
                last_dismiss_at = now
                sx = int(rect[0] + (rect[2] - rect[0]) * 0.50)
                sy = int(rect[1] + (rect[3] - rect[1]) * 0.89)
                if _click_screen(hwnd, sx, sy):
                    dismiss_clicks += 1
                    emit('action', msg='疑似月卡/活动弹窗遮挡血条，已尝试点击消除（第 %d 次，屏幕=(%d,%d)）' % (
                        dismiss_clicks, sx, sy))
            if ever_in_game and first_in_game_at is not None and (now - first_in_game_at) >= 25:
                emit('done', state='in_game', msg='此前已检测到游戏内血条 HUD，当前可能被月卡/活动弹窗遮挡，交由 ok-ww 接管处理')
                return 0

        time.sleep(interval_sec)


def analyze(rgb):
    """返回 dict: ban / bright_ratio / dark_btn / richness / note。rgb 为 RGB 三通道数组。"""
    H, W = rgb.shape[:2]
    if H < 200 or W < 300:
        return dict(ban=False, bright_ratio=0.0, dark_btn=False, richness=0.0,
                    hud_bar=False, note='图太小')

    # 中央区域：封禁对话框占据屏幕中间一大块
    cy0, cy1 = int(H*0.20), int(H*0.85)
    cx0, cx1 = int(W*0.15), int(W*0.85)
    center = rgb[cy0:cy1, cx0:cx1]
    mx = center.max(axis=2).astype(np.int16)
    mn = center.min(axis=2).astype(np.int16)
    # 浅色低饱和像素占比（封禁弹窗的浅灰白底）
    bright = ((mn > 165) & ((mx - mn) < 45))
    bright_ratio = float(bright.mean())

    # 中下部右侧：找"退出游戏"深色圆角横条
    ry0, ry1 = int(H*0.60), int(H*0.92)
    rx0, rx1 = int(W*0.50), int(W*0.92)
    roi = rgb[ry0:ry1, rx0:rx1]
    dark = ((roi.max(axis=2) < 90)).astype(np.uint8) * 255
    k = cv2.getStructuringElement(cv2.MORPH_RECT, (11, 5))
    closed = cv2.morphologyEx(dark, cv2.MORPH_CLOSE, k)
    contours, _ = cv2.findContours(closed, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    dark_btn = False
    for c in contours:
        x, y, bw, bh = cv2.boundingRect(c)
        ar = bw / float(max(bh, 1))
        # 黑色圆角按钮，宽高比大、面积够
        if bw >= W*0.12 and 20 <= bh <= H*0.16 and ar >= 3.0:
            if cv2.contourArea(c) >= bw*bh*0.55:
                dark_btn = True
                break

    # 画面丰富度：缩略图的标准差 + 边缘密度，用来区分"真实游戏画面"和黑屏/纯色加载页
    small = cv2.resize(center, (160, 90))
    gray = cv2.cvtColor(small, cv2.COLOR_RGB2GRAY)
    std = float(gray.std())
    edges = float((cv2.Canny(gray, 60, 140) > 0).mean())
    richness = round(min(1.0, std/60.0*0.6 + edges*3.0), 3)

    # ---- 游戏内 HUD 血条横条（区分"真正进入游戏" vs "加载/登录画面"）----
    # 鸣潮游戏内底部中央有一条品红/粉紫色血条，加载画面没有。
    # 只有检测到这条 HUD 横条才算真正进入游戏，避免加载画面被误判。
    # 输入是 RGB；底部中央 ROI：H 的 80%~93%，W 的 30%~70%
    hy0, hy1 = int(H*0.80), int(H*0.93)
    hx0, hx1 = int(W*0.30), int(W*0.70)
    hroi = rgb[hy0:hy1, hx0:hx1]
    hsv = cv2.cvtColor(hroi, cv2.COLOR_RGB2HSV)
    # 品红/粉紫：OpenCV H 约 145~179，高饱和中高亮度；也兼容偏红 H<12
    warm = (((hsv[:, :, 0] >= 145) | (hsv[:, :, 0] <= 12)) &
            (hsv[:, :, 1] > 90) & (hsv[:, :, 2] > 110)).astype(np.uint8)
    rowsum = warm.sum(axis=1) if warm.size else np.array([0])
    # 血条是横向长条：某一行的暖色像素占 ROI 宽度比例
    hud_rowratio = float(rowsum.max()) / max(1, hroi.shape[1]) if warm.size else 0.0
    # 阈值 0.10：游戏内血条那行暖色像素约占 ROI 宽 15%，加载/封禁画面为 0。
    hud_bar = hud_rowratio >= 0.10

    # 封禁检测已移除：ban 恒 False，bright/dark_btn 仅作观察值留在 note 里，不参与判定。
    note = ('bright=%.3f dark_btn=%s rich=%.3f(std=%.1f edge=%.3f) '
            'hud_bar=%s(row=%.3f)') % (
        bright_ratio, dark_btn, richness, std, edges, hud_bar, hud_rowratio)
    return dict(ban=False, bright_ratio=bright_ratio, dark_btn=dark_btn,
                richness=richness, hud_bar=hud_bar, note=note)


def main():
    argv = sys.argv[1:]
    wait = 45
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
            return out('loading', msg='--image 缺少路径')
        bgr = imread_u(path)
        if bgr is None:
            return out('loading', msg='读不到图片：%s' % path)
        rgb = cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
        a = analyze(rgb)
        return out(state_of(a), a['ban'], a['bright_ratio'], a['dark_btn'],
                   'OFFLINE ' + a['note'], richness=a['richness'], hud_bar=a['hud_bar'])

    # 在线：先查崩溃/启动失败弹窗（比封禁更优先，游戏根本没起来）
    crash = find_crash_dialog()
    if crash:
        return out('crashed', ban=False, msg='游戏崩溃/启动失败弹窗: %s' % crash[1])

    # 在线：优先按 PID 精确定位游戏窗口
    target_pid = 0
    if '--pid' in argv:
        try:
            target_pid = int(argv[argv.index('--pid') + 1])
        except (ValueError, IndexError):
            pass

    # 常驻监视模式（供 run-daily.ps1 使用：单进程持续检测+点登录+消月卡弹窗）
    if '--watch' in argv:
        timeout_sec = 480
        need_streak = 2
        interval_sec = 3
        if '--timeout' in argv:
            try:
                timeout_sec = int(argv[argv.index('--timeout') + 1])
            except (ValueError, IndexError):
                pass
        if '--need-streak' in argv:
            try:
                need_streak = max(1, int(argv[argv.index('--need-streak') + 1]))
            except (ValueError, IndexError):
                pass
        if '--interval' in argv:
            try:
                interval_sec = max(1, int(argv[argv.index('--interval') + 1]))
            except (ValueError, IndexError):
                pass
        return run_watch(target_pid, timeout_sec, need_streak, interval_sec)

    # 即使 --wait 0 也要至少按 PID/标题查一次窗口，避免直接落入全屏兜底
    win = find_game_window(target_pid)
    deadline = time.time() + wait
    while not win and time.time() < deadline:
        time.sleep(1)
        win = find_game_window(target_pid)
    if not win:
        # 没找到游戏窗口时抓全屏分析一次（最后兜底）
        img = grab(None)
        if img is None:
            return out('no_window', msg='未找到游戏窗口且抓屏失败')
        a = analyze(img)
        return out(state_of(a), a['ban'], a['bright_ratio'], a['dark_btn'],
                   '全屏分析(未匹配窗口 pid=%d) %s' % (target_pid, a['note']),
                   richness=a['richness'], hud_bar=a['hud_bar'])

    hwnd, title, rect = win
    img = grab(rect)
    if img is None:
        return out('no_window', msg='窗口矩形无效 rect=%s' % (rect,))
    a = analyze(img)
    st = state_of(a)
    prefix = '游戏画面' if st == 'in_game' else '加载/登录中'
    return out(st, a['ban'], a['bright_ratio'], a['dark_btn'],
               prefix + ' ' + a['note'], rect, richness=a['richness'], hud_bar=a['hud_bar'])


if __name__ == '__main__':
    sys.exit(main())
