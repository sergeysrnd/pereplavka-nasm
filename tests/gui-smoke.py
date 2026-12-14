"""Exercise the native game window in a test-owned process on Windows."""

import ctypes as ct
from ctypes import wintypes as win
import subprocess
import sys
from contextlib import contextmanager
from pathlib import Path
from time import monotonic, sleep
from typing import NamedTuple


if sys.platform != "win32":
    raise SystemExit("FAIL GUI smoke requires Windows")

user32 = ct.WinDLL("user32", use_last_error=True)
gdi32 = ct.WinDLL("gdi32", use_last_error=True)

WM_CLOSE = 0x0010
WM_CANCELMODE = 0x001F
WM_KEYDOWN, WM_KEYUP = 0x0100, 0x0101
WM_KILLFOCUS, WM_SYSKEYUP = 0x0008, 0x0105
WM_LBUTTONDOWN, WM_LBUTTONUP = 0x0201, 0x0202
VK_ESCAPE, VK_SPACE, VK_LEFT, VK_P = 0x1B, 0x20, 0x25, 0x50
SMTO_ABORTIFHUNG = 2
PW_CLIENTONLY_RENDERFULLCONTENT = 3
SRCCOPY = 0x00CC0020
SWP_KEEP_POSITION_STYLE = 0x0002 | 0x0004 | 0x0010  # NOMOVE | NOZORDER | NOACTIVATE

# Client coordinates and colors from src/layout.inc and src/gui_paint.asm.
CLIENT_WIDTH, CLIENT_HEIGHT = 630, 616
BOARD_X, BOARD_Y, CELL_SIZE = 24, 88, 28
BOARD_WIDTH, BOARD_HEIGHT = 12, 18
SPAWN_COLUMN = 5
PAUSE_POINT = (495, 430)
PAUSE_COLOR_POINT = (524, 417)
RESTART_POINT = (495, 478)
RESTART_COLOR_POINT = (524, 465)
FALL_INTERVAL = 0.650


def rgb(red, green, blue):
    return red | (green << 8) | (blue << 16)


BACKGROUND = rgb(20, 27, 33)
LETTERBOX = rgb(16, 22, 28)
EMPTY = rgb(29, 40, 49)
ACTIVE = rgb(200, 135, 82)
FIXED = rgb(80, 116, 125)
BUTTON = rgb(43, 61, 72)
PAUSED = rgb(139, 87, 46)


def api(library, name, result, *args):
    function = getattr(library, name)
    function.restype = result
    function.argtypes = args
    return function


WindowVisitor = ct.WINFUNCTYPE(win.BOOL, win.HWND, win.LPARAM)
enum_windows = api(user32, "EnumWindows", win.BOOL, WindowVisitor, win.LPARAM)
visible = api(user32, "IsWindowVisible", win.BOOL, win.HWND)
window_pid = api(user32, "GetWindowThreadProcessId", win.DWORD, win.HWND, ct.POINTER(win.DWORD))
class_name = api(user32, "GetClassNameW", ct.c_int, win.HWND, win.LPWSTR, ct.c_int)
client_rect = api(user32, "GetClientRect", win.BOOL, win.HWND, ct.POINTER(win.RECT))
window_rect = api(user32, "GetWindowRect", win.BOOL, win.HWND, ct.POINTER(win.RECT))
set_window_pos = api(user32, "SetWindowPos", win.BOOL, win.HWND, win.HWND, ct.c_int,
                     ct.c_int, ct.c_int, ct.c_int, win.UINT)
show_window = api(user32, "ShowWindow", win.BOOL, win.HWND, ct.c_int)
is_minimized = api(user32, "IsIconic", win.BOOL, win.HWND)
get_dc = api(user32, "GetDC", win.HDC, win.HWND)
release_dc = api(user32, "ReleaseDC", ct.c_int, win.HWND, win.HDC)
print_window = api(user32, "PrintWindow", win.BOOL, win.HWND, win.HDC, win.UINT)
post = api(user32, "PostMessageW", win.BOOL, win.HWND, win.UINT, win.WPARAM, win.LPARAM)
send_timeout = api(user32, "SendMessageTimeoutW", win.LPARAM, win.HWND, win.UINT, win.WPARAM,
                   win.LPARAM, win.UINT, win.UINT, ct.POINTER(ct.c_size_t))
create_dc = api(gdi32, "CreateCompatibleDC", win.HDC, win.HDC)
delete_dc = api(gdi32, "DeleteDC", win.BOOL, win.HDC)
create_bitmap = api(gdi32, "CreateCompatibleBitmap", win.HBITMAP, win.HDC, ct.c_int, ct.c_int)
select = api(gdi32, "SelectObject", win.HGDIOBJ, win.HDC, win.HGDIOBJ)
delete = api(gdi32, "DeleteObject", win.BOOL, win.HGDIOBJ)
pixel = api(gdi32, "GetPixel", win.DWORD, win.HDC, ct.c_int, ct.c_int)
bit_blt = api(gdi32, "BitBlt", win.BOOL, win.HDC, ct.c_int, ct.c_int, ct.c_int, ct.c_int,
              win.HDC, ct.c_int, ct.c_int, win.DWORD)


def check(result, action):
    if not result:
        raise RuntimeError(f"{action} failed (Win32 error {ct.get_last_error()})")
    return result


def owner(hwnd):
    pid = win.DWORD()
    window_pid(hwnd, ct.byref(pid))
    return pid.value


def check_owner(hwnd, child):
    if child.poll() is not None or owner(hwnd) != child.pid:
        raise RuntimeError("Test game window closed unexpectedly")


def game_window(pid):
    matches = []

    @WindowVisitor
    def visit(hwnd, _):
        if owner(hwnd) == pid and visible(hwnd):
            name = ct.create_unicode_buffer(128)
            class_name(hwnd, name, len(name))
            if name.value == "PereplavkaGameWindow":
                matches.append(hwnd)
        return True

    check(enum_windows(visit, 0), "Enumerating windows")
    return matches[0] if matches else None


@contextmanager
def window_dpi(hwnd):
    # Match the target's logical DPI so its client coordinates also work on high-DPI displays.
    if not hasattr(user32, "GetWindowDpiAwarenessContext"):
        yield
        return
    get_context = api(user32, "GetWindowDpiAwarenessContext", win.HANDLE, win.HWND)
    set_context = api(user32, "SetThreadDpiAwarenessContext", win.HANDLE, win.HANDLE)
    context = get_context(hwnd)
    previous = set_context(context) if context else None
    try:
        yield
    finally:
        if previous:
            set_context(previous)


class Frame(NamedTuple):
    active: set
    fixed: set
    paused: bool
    bottom_visible: bool
    controls_visible: bool
    margins_visible: bool

    @property
    def top(self):
        return min((row for _, row in self.active), default=-1)

    @property
    def left(self):
        return min((column for column, _ in self.active), default=-1)


def client_size(hwnd):
    rect = win.RECT()
    check(client_rect(hwnd, ct.byref(rect)), "Getting the client size")
    return rect.right, rect.bottom


def viewport(width, height):
    if width * CLIENT_HEIGHT <= height * CLIENT_WIDTH:
        view_width = width
        view_height = width * CLIENT_HEIGHT // CLIENT_WIDTH
    else:
        view_width = height * CLIENT_WIDTH // CLIENT_HEIGHT
        view_height = height
    left = (width - view_width) // 2
    top = (height - view_height) // 2
    return left, top, view_width, view_height


def view_point(x, y, width, height):
    left, top, view_width, view_height = viewport(width, height)
    return left + x * view_width // CLIENT_WIDTH, top + y * view_height // CLIENT_HEIGHT


@contextmanager
def capture_frames(hwnd, child):
    check_owner(hwnd, child)
    width, height = client_size(hwnd)

    tiles = [(column, row, view_point(BOARD_X + column * CELL_SIZE + CELL_SIZE // 2,
                                      BOARD_Y + row * CELL_SIZE + CELL_SIZE // 2,
                                      width, height))
             for row in range(BOARD_HEIGHT) for column in range(BOARD_WIDTH)]
    background = view_point(3, 3, width, height)
    pause_button = view_point(*PAUSE_COLOR_POINT, width, height)
    restart_button = view_point(*RESTART_COLOR_POINT, width, height)
    left, top, _, _ = viewport(width, height)
    margins = []
    if left:
        margins = [(0, height // 2), (width - 1, height // 2)]
    elif top:
        margins = [(width // 2, 0), (width // 2, height - 1)]

    source = check(get_dc(hwnd), "Opening the client DC")
    target = bitmap = old = None
    try:
        target = check(create_dc(source), "Allocating a capture DC")
        bitmap = check(create_bitmap(source, width, height), "Allocating a capture bitmap")
        old = check(select(target, bitmap), "Selecting the capture bitmap")

        def capture():
            check_owner(hwnd, child)
            if (not print_window(hwnd, target, PW_CLIENTONLY_RENDERFULLCONTENT)
                    or pixel(target, *background) != BACKGROUND):
                check(bit_blt(target, 0, 0, width, height, source, 0, 0, SRCCOPY),
                      "Capturing the game client")
            active, fixed = set(), set()
            bottom_visible = True
            for column, row, point in tiles:
                color = pixel(target, *point)
                if color == ACTIVE:
                    active.add((column, row))
                elif color == FIXED:
                    fixed.add((column, row))
                elif row == BOARD_HEIGHT - 1 and color != EMPTY:
                    bottom_visible = False
            pause_color = pixel(target, *pause_button)
            controls_visible = pause_color in (BUTTON, PAUSED) and pixel(target, *restart_button) == BUTTON
            margins_visible = all(pixel(target, *point) == LETTERBOX for point in margins)
            return Frame(active, fixed, pause_color == PAUSED, bottom_visible, controls_visible, margins_visible)

        yield capture
    finally:
        if old:
            select(target, old)
        if bitmap:
            delete(bitmap)
        if target:
            delete_dc(target)
        release_dc(hwnd, source)


def wait_for(description, read, condition=bool, timeout=1.6):
    deadline = monotonic() + timeout
    while monotonic() < deadline:
        value = read()
        if condition(value):
            return value
        sleep(0.015)
    raise RuntimeError(f"Timed out waiting for {description}")


def send(hwnd, child, message, wparam, lparam=0):
    check_owner(hwnd, child)
    result = ct.c_size_t()
    check(send_timeout(hwnd, message, wparam, lparam, SMTO_ABORTIFHUNG, 500, ct.byref(result)),
          f"Sending message {message:#06x} to the test game")


def press(hwnd, child, code, count=1):
    send(hwnd, child, WM_KEYDOWN, code, count)
    if code != VK_ESCAPE:  # The window closes on key down.
        send(hwnd, child, WM_KEYUP, code, 1 | (3 << 30))


def mouse(hwnd, child, message, point):
    x, y = view_point(*point, *client_size(hwnd))
    send(hwnd, child, message, int(message == WM_LBUTTONDOWN), x | (y << 16))


def resize_client(hwnd, child, width, height):
    check_owner(hwnd, child)
    bounds = win.RECT()
    check(window_rect(hwnd, ct.byref(bounds)), "Getting the game window bounds")
    old_width, old_height = client_size(hwnd)
    window_width = width + bounds.right - bounds.left - old_width
    window_height = height + bounds.bottom - bounds.top - old_height
    check(set_window_pos(hwnd, None, 0, 0, window_width, window_height, SWP_KEEP_POSITION_STYLE),
          "Resizing the game client")
    wait_for(f"client size {width}x{height}", lambda: client_size(hwnd),
             lambda size: size == (width, height))


def restart(hwnd, child, frame):
    mouse(hwnd, child, WM_LBUTTONDOWN, RESTART_POINT)
    mouse(hwnd, child, WM_LBUTTONUP, RESTART_POINT)
    wait_for("a clean restarted board", frame, lambda state: state.top == 0 and not state.fixed)


def check_ignored_release(frame, fixed, gesture):
    # Give WM_PAINT time to expose an unintended pause or reset.
    until = monotonic() + 0.10
    while monotonic() < until:
        state = frame()
        if state.fixed != fixed or state.paused:
            raise RuntimeError(f"{gesture} changed the board or pause state")
        sleep(0.01)


def smoke(executable):
    child = subprocess.Popen([str(executable)], cwd=executable.parent)
    hwnd = None
    try:
        def find():
            if child.poll() is not None:
                raise RuntimeError(f"Game exited before creating a window, code {child.returncode}")
            return game_window(child.pid)

        hwnd = wait_for("the game window", find, timeout=3)
        with window_dpi(hwnd):
            with capture_frames(hwnd, child) as frame:
                initial = wait_for("a rendered opening piece", frame,
                                   lambda state: state.active and not state.fixed)
                print("PASS GUI window and opening frame")
                falling = wait_for("gravity without input", frame, lambda state: state.top > initial.top)
                print("PASS GUI falls without input")

                if falling.left != SPAWN_COLUMN:
                    raise RuntimeError(f"Opening piece starts at column {falling.left}, expected {SPAWN_COLUMN}")
                press(hwnd, child, VK_LEFT, count=5)
                wait_for("one Left key event with repeat count 5 to reach column 0", frame,
                         lambda state: state.left == 0)
                print("PASS GUI Left honors a repeat count of five in one message")

                press(hwnd, child, VK_P)
                paused = wait_for("the paused frame", frame, lambda state: state.paused and state.active)
                sleep(FALL_INTERVAL + 0.13)
                if frame() != paused:
                    raise RuntimeError("The paused frame changed across a gravity interval")
                press(hwnd, child, VK_P)
                wait_for("gravity after resuming", frame, lambda state: not state.paused and state.top > paused.top)
                print("PASS GUI pause holds the piece and resumes gravity")

                send(hwnd, child, WM_KEYDOWN, VK_P, 1)
                wait_for("pause before releasing P with Alt", frame, lambda state: state.paused)
                send(hwnd, child, WM_SYSKEYUP, VK_P, 1 | (7 << 29))
                press(hwnd, child, VK_P)
                wait_for("first P after a system key release", frame, lambda state: not state.paused)
                send(hwnd, child, WM_KILLFOCUS, 0)
                lost = wait_for("focus loss to pause", frame, lambda state: state.paused)
                show_window(hwnd, 6)  # SW_MINIMIZE
                wait_for("minimization", lambda: is_minimized(hwnd))
                show_window(hwnd, 9)  # SW_RESTORE
                wait_for("restoring an already paused game", frame, lambda state: state == lost)
                press(hwnd, child, VK_P)
                running = wait_for("resuming after restore", frame, lambda state: not state.paused)
                show_window(hwnd, 6)
                wait_for("minimization while playing", lambda: is_minimized(hwnd))
                sleep(2 * FALL_INTERVAL + 0.12)
                show_window(hwnd, 9)
                restored = wait_for("auto-pause after restore", frame, lambda state: state.paused)
                if restored.active != running.active:
                    raise RuntimeError("The piece moved while the window was minimized")
                press(hwnd, child, VK_P)
                wait_for("manual resume", frame, lambda state: not state.paused)
                print("PASS GUI system key release, focus loss and minimize preserve pause and position")

                press(hwnd, child, VK_SPACE)
                locked = wait_for("a locked piece", frame, lambda state: state.fixed)
                mouse(hwnd, child, WM_LBUTTONDOWN, (150, 400))
                mouse(hwnd, child, WM_LBUTTONUP, RESTART_POINT)
                check_ignored_release(frame, locked.fixed, "Pressing the board and releasing over Restart")
                mouse(hwnd, child, WM_LBUTTONDOWN, PAUSE_POINT)
                mouse(hwnd, child, WM_LBUTTONUP, RESTART_POINT)
                check_ignored_release(frame, locked.fixed, "Pressing Pause and releasing over Restart")
                mouse(hwnd, child, WM_LBUTTONDOWN, RESTART_POINT)
                send(hwnd, child, WM_CANCELMODE, 0)
                mouse(hwnd, child, WM_LBUTTONUP, RESTART_POINT)
                check_ignored_release(frame, locked.fixed, "Releasing Restart after canceled capture")
                print("PASS GUI ignores mismatched and canceled button presses")
                restart(hwnd, child, frame)
                print("PASS GUI restart button resets the board")

            resize_client(hwnd, child, 752, 736)
            with capture_frames(hwnd, child) as frame:
                press(hwnd, child, VK_SPACE)
                locked = wait_for("a locked piece at fractional scale", frame, lambda state: state.fixed)
                outside_restart = 723 | (548 << 16)
                send(hwnd, child, WM_LBUTTONDOWN, 1, outside_restart)
                send(hwnd, child, WM_LBUTTONUP, 0, outside_restart)
                check_ignored_release(frame, locked.fixed, "Clicking just outside scaled Restart")
            print("PASS GUI click outside the scaled button keeps the board")

            for width, height in ((430, 445), (780, 420)):
                resize_client(hwnd, child, width, height)
                with capture_frames(hwnd, child) as frame:
                    wait_for("the bottom row, controls and centered viewport in the resized client", frame,
                             lambda state: state.active and state.bottom_visible
                             and state.controls_visible and state.margins_visible)
                    press(hwnd, child, VK_SPACE)
                    wait_for("a locked piece in the resized client", frame, lambda state: state.fixed)
                    restart(hwnd, child, frame)
                print(f"PASS GUI bottom row and controls are visible and Restart works at {width}x{height}")

        press(hwnd, child, VK_ESCAPE)
        code = child.wait(timeout=2)
        if code != 0:
            raise RuntimeError(f"Escape exit code was {code}")
        print("PASS GUI Escape exits with code 0")
    finally:
        if child.poll() is None:
            if hwnd and owner(hwnd) == child.pid:
                post(hwnd, WM_CLOSE, 0, 0)
            try:
                child.wait(timeout=0.5)
            except subprocess.TimeoutExpired:
                child.terminate()
                child.wait(timeout=2)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("FAIL GUI smoke usage: gui-smoke.py path-to-game-gui.exe")
    try:
        smoke(Path(sys.argv[1]).resolve(strict=True))
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
        raise SystemExit(f"FAIL GUI smoke: {error}")
