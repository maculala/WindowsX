"""Exercise only our windowed shell on a private, never activated Windows desktop."""
import ctypes as c
from ctypes import wintypes as w
from pathlib import Path
import _winapi
import sys
import time
import uuid

user=c.WinDLL('user32',use_last_error=True)
user.CreateDesktopW.restype=w.HANDLE
user.SetThreadDesktop.argtypes=[w.HANDLE]
user.GetThreadDesktop.restype=w.HANDLE
user.CloseDesktop.argtypes=[w.HANDLE]
user.FindWindowW.restype=w.HWND
user.FindWindowW.argtypes=[w.LPCWSTR,w.LPCWSTR]
user.PostMessageW.argtypes=[w.HWND,w.UINT,w.WPARAM,w.LPARAM]
user.GetWindowRect.argtypes=[w.HWND,c.POINTER(w.RECT)]
name='CoreXTest'+uuid.uuid4().hex
previous=user.GetThreadDesktop(c.windll.kernel32.GetCurrentThreadId())
private=user.CreateDesktopW(name,None,None,0,0x01ff,None)
if not private or not user.SetThreadDesktop(private):
    raise c.WinError(c.get_last_error())
def find(cls,title=None):
    until=time.monotonic()+16
    while time.monotonic()<until:
        h=user.FindWindowW(cls,title)
        if h:return h
        if _winapi.WaitForSingleObject(proc.handle,0)==0:
            raise RuntimeError(f'Exited before {cls} with {_winapi.GetExitCodeProcess(proc.handle):08x}')
        time.sleep(.005 if cls=='CoreXLauncher' else .1)
    raise RuntimeError(f'Missing {cls} {title}')
def send(h,k):
    if not user.PostMessageW(h,0x100,k,0):raise c.WinError(c.get_last_error())
    time.sleep(.45)
def rect(h):
    r=w.RECT()
    if not user.GetWindowRect(h,c.byref(r)):raise c.WinError(c.get_last_error())
    return r.left,r.top,r.right,r.bottom
exe=Path(sys.argv[1]).resolve(strict=True)
class Startup(c.Structure):
    _fields_=[('cb',w.DWORD),('reserved',w.LPWSTR),('desktop',w.LPWSTR),('title',w.LPWSTR),
              ('values',w.DWORD*8),('show',w.WORD),('size',w.WORD),('reserved2',w.LPVOID),
              ('stdin',w.HANDLE),('stdout',w.HANDLE),('stderr',w.HANDLE)]
class Process(c.Structure):
    _fields_=[('handle',w.HANDLE),('thread',w.HANDLE),('pid',w.DWORD),('tid',w.DWORD)]
start=Startup()
start.cb=c.sizeof(start)
start.desktop=name
proc=Process()
try:
    args=c.create_unicode_buffer(f'"{exe}" --windowed')
    if not c.windll.kernel32.CreateProcessW(str(exe),args,None,None,False,0,None,str(exe.parent),c.byref(start),c.byref(proc)):
        raise c.WinError()
    _winapi.CloseHandle(proc.thread)
    main=find('CoreXDesktop')
    if '--idle' in sys.argv:
        import psutil
        p=psutil.Process(proc.pid)
        time.sleep(2)
        def cpu():
            t=p.cpu_times()
            return t.user+t.system
        before=cpu()
        started=time.monotonic()
        time.sleep(10)
        m=p.memory_info()
        print(exe.parent.name,'idle %.2fs CPU %.1f ms WS %.2f MiB private %.2f MiB'%(
            time.monotonic()-started,1000*(cpu()-before),m.rss/2**20,m.private/2**20))
        user.PostMessageW(main,0x10,0,0)
        assert _winapi.WaitForSingleObject(proc.handle,6000)==0
        sys.exit(0)
    # Sample the layered popup on our own private test desktop. Wall-clock
    # samples are not a frame-rate benchmark and motion can be disabled.
    user.GetLayeredWindowAttributes.argtypes=[w.HWND,c.POINTER(w.DWORD),c.POINTER(w.BYTE),c.POINTER(w.DWORD)]
    assert user.PostMessageW(main,0x100,112,0)
    launcher=find('CoreXLauncher')
    alpha=w.BYTE()
    start_time=time.monotonic()
    samples=[]
    while time.monotonic()-start_time<1.5:
        if user.GetLayeredWindowAttributes(launcher,None,c.byref(alpha),None):
            if not samples or alpha.value!=samples[-1]:samples.append(alpha.value)
            if alpha.value==255:break
        time.sleep(.005)
    assert samples and samples==sorted(samples) and samples[-1]==255,samples
    print('Grid alpha samples',samples)
    send(launcher,27)
    assert not user.FindWindowW('CoreXLauncher',None)
    # Launch the compact search via the registered hotkey's shell handler.
    assert user.PostMessageW(main,0x312,1,0)
    compact=find('CoreXLauncher')
    send(compact,27)
    assert not user.FindWindowW('CoreXLauncher',None)
    send(main,113) # F2
    files=find('CoreXTool','Файлы   ·   Core X')
    send(files,112)
    launcher=find('CoreXLauncher')
    for ch in 'проц':
        assert user.PostMessageW(launcher,0x102,ord(ch),0)
    send(launcher,13)
    tasks=find('CoreXTool','Процессы   ·   Core X')
    user.IsWindowVisible.argtypes=[w.HWND]
    assert user.IsWindowVisible(files) and user.IsWindowVisible(tasks)
    old=rect(files),rect(tasks)
    send(tasks,123) # F12
    assert not user.IsWindowVisible(files) and not user.IsWindowVisible(tasks)
    for _ in range(3):send(main,123)
    assert user.IsWindowVisible(files) and user.IsWindowVisible(tasks)
    assert (rect(files),rect(tasks))==old
    send(main,121)
    a,b=rect(files),rect(tasks)
    assert a[2]<=b[0] or a[3]<=b[1],(a,b)
    send(files,122)
    assert (rect(files),rect(tasks))==(b,a)
    send(tasks,121)
    assert (rect(files),rect(tasks))==old
    print('PASS: F1, search, files, processes, spaces, tile, swap, restore',a,b)
    user.PostMessageW(main,0x10,0,0)
    assert _winapi.WaitForSingleObject(proc.handle,6000)==0 and _winapi.GetExitCodeProcess(proc.handle)==0
finally:
    if proc.handle:
        if _winapi.WaitForSingleObject(proc.handle,0)!=0:_winapi.TerminateProcess(proc.handle,1)
        _winapi.CloseHandle(proc.handle)
    user.SetThreadDesktop(previous)
    user.CloseDesktop(private)
