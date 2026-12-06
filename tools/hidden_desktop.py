#!/usr/bin/env python3
"""Run a command on a separate Windows desktop that is never shown, and wait for it.

    python tools/hidden_desktop.py <program> [args...]

Windows the program opens (a Godot capture run, say) render as usual but never appear on the screen, take focus
or catch the mouse of whoever is using the machine. Standard input, output and error pass through, and the exit
code is the program's. Windows only; tools/ui_capture.py uses it unless --visible is given.
"""
import ctypes
import subprocess
import sys
from ctypes import wintypes

DESKTOP_NAME = "keepfall_hidden"
GENERIC_ALL = 0x10000000
STARTF_USESTDHANDLES = 0x00000100
INFINITE = 0xFFFFFFFF


class StartupInfo(ctypes.Structure):
    _fields_ = [("cb", wintypes.DWORD), ("lpReserved", wintypes.LPWSTR), ("lpDesktop", wintypes.LPWSTR),
                ("lpTitle", wintypes.LPWSTR), ("dwX", wintypes.DWORD), ("dwY", wintypes.DWORD),
                ("dwXSize", wintypes.DWORD), ("dwYSize", wintypes.DWORD), ("dwXCountChars", wintypes.DWORD),
                ("dwYCountChars", wintypes.DWORD), ("dwFillAttribute", wintypes.DWORD), ("dwFlags", wintypes.DWORD),
                ("wShowWindow", wintypes.WORD), ("cbReserved2", wintypes.WORD), ("lpReserved2", ctypes.c_void_p),
                ("hStdInput", wintypes.HANDLE), ("hStdOutput", wintypes.HANDLE), ("hStdError", wintypes.HANDLE)]


class ProcessInfo(ctypes.Structure):
    _fields_ = [("hProcess", wintypes.HANDLE), ("hThread", wintypes.HANDLE), ("dwProcessId", wintypes.DWORD),
                ("dwThreadId", wintypes.DWORD)]


def run(command: list) -> int:
    user32 = ctypes.WinDLL("user32", use_last_error=True)
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    user32.CreateDesktopW.restype = wintypes.HANDLE
    kernel32.GetStdHandle.restype = wintypes.HANDLE
    desktop = user32.CreateDesktopW(DESKTOP_NAME, None, None, 0, GENERIC_ALL, None)
    if not desktop:
        raise OSError("CreateDesktop failed (%d)" % ctypes.get_last_error())
    try:
        startup = StartupInfo()
        startup.cb = ctypes.sizeof(StartupInfo)
        startup.lpDesktop = "winsta0\\" + DESKTOP_NAME
        # Hand over our own standard handles: a GUI program (Godot's windowed build) gets none otherwise.
        startup.dwFlags = STARTF_USESTDHANDLES
        startup.hStdInput, startup.hStdOutput, startup.hStdError = (kernel32.GetStdHandle(n) for n in (-10, -11, -12))
        process = ProcessInfo()
        line = ctypes.create_unicode_buffer(subprocess.list2cmdline(command))
        if not kernel32.CreateProcessW(None, line, None, None, True, 0, None, None, ctypes.byref(startup),
                                       ctypes.byref(process)):
            raise OSError("CreateProcess failed (%d): %s" % (ctypes.get_last_error(), command[0]))
        kernel32.WaitForSingleObject(process.hProcess, INFINITE)
        code = wintypes.DWORD()
        kernel32.GetExitCodeProcess(process.hProcess, ctypes.byref(code))
        kernel32.CloseHandle(process.hThread)
        kernel32.CloseHandle(process.hProcess)
        return code.value
    finally:
        user32.CloseDesktop(desktop)


if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.platform != "win32":
        print(__doc__)
        sys.exit(2)
    sys.exit(run(sys.argv[1:]))
