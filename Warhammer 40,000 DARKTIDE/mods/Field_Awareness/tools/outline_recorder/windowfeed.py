import ctypes as ct
from ctypes import wintypes as wt
from pathlib import Path
import multiprocessing as mp
import zlib
from collections import deque
import threading
import time

from PIL import Image

user=ct.WinDLL("user32",use_last_error=True)
kernel=ct.WinDLL("kernel32",use_last_error=True)
dwm=ct.WinDLL("dwmapi")
user.GetForegroundWindow.restype=wt.HWND
user.GetWindowThreadProcessId.argtypes=[wt.HWND,ct.POINTER(wt.DWORD)]
kernel.OpenProcess.argtypes=[wt.DWORD,wt.BOOL,wt.DWORD]
kernel.OpenProcess.restype=wt.HANDLE
kernel.QueryFullProcessImageNameW.argtypes=[wt.HANDLE,wt.DWORD,wt.LPWSTR,ct.POINTER(wt.DWORD)]
kernel.CloseHandle.argtypes=[wt.HANDLE]
user.GetClientRect.argtypes=[wt.HWND,ct.POINTER(wt.RECT)]
user.GetWindowRect.argtypes=[wt.HWND,ct.POINTER(wt.RECT)]
user.ClientToScreen.argtypes=[wt.HWND,ct.POINTER(wt.POINT)]
dwm.DwmGetWindowAttribute.argtypes=[wt.HWND,wt.DWORD,ct.c_void_p,wt.DWORD]
user.SetProcessDpiAwarenessContext.argtypes=[ct.c_void_p]
user.SetProcessDpiAwarenessContext(ct.c_void_p(-4))
GAME = Path(__file__).resolve().parents[4] / "binaries/Darktide.exe"


def foreground_game():
    hwnd=user.GetForegroundWindow()
    if not hwnd:return None
    pid=wt.DWORD()
    user.GetWindowThreadProcessId(hwnd,ct.byref(pid))
    handle=kernel.OpenProcess(0x1000,False,pid.value)
    if not handle:return None
    try:
        chars=wt.DWORD(32768); name=ct.create_unicode_buffer(chars.value)
        if kernel.QueryFullProcessImageNameW(handle,0,name,ct.byref(chars)) and Path(name.value)==GAME:return hwnd
    finally:kernel.CloseHandle(handle)
    return None


def client_crop(hwnd,w,h):
    client=wt.RECT(); origin=wt.POINT()
    if not user.GetClientRect(hwnd,ct.byref(client)) or not user.ClientToScreen(hwnd,ct.byref(origin)):return None
    cw,ch=client.right,client.bottom
    if cw<64 or ch<64:return None
    if (cw,ch)==(w,h):return (0,0,w,h)
    for kind in ("dwm","window"):
        outer=wt.RECT()
        valid=(dwm.DwmGetWindowAttribute(hwnd,9,ct.byref(outer),ct.sizeof(outer))==0 if kind=="dwm"
               else user.GetWindowRect(hwnd,ct.byref(outer)))
        if valid and abs(outer.right-outer.left-w)<=1 and abs(outer.bottom-outer.top-h)<=1:
            x,y=origin.x-outer.left,origin.y-outer.top
            if x>=0 and y>=0 and x+cw<=w and y+ch<=h:return x,y,x+cw,y+ch
    return None


class _NativeFeed:
    def __init__(self):
        self.hwnd=None
        self.generation=None
        self.control=None
        self.frames=deque(maxlen=44)
        self.lock=threading.Lock()
        self.error=None
        self.closed=False
        self.next_try=0

    def snapshot(self):
        with self.lock:return list(self.frames)

    def stop(self):
        current,self.control=self.control,None
        self.generation=None
        self.hwnd=None
        if current:
            try:current.stop()
            except Exception as e:self.error=str(e)
        with self.lock:self.frames.clear()

    def watch(self,hwnd):
        if self.control and hwnd==self.hwnd and not self.closed:return
        if self.control:self.stop()
        if not hwnd or time.monotonic()<self.next_try:return
        self.next_try=time.monotonic()+3
        self.hwnd=hwnd;self.closed=False
        generation=self.generation=object()
        from windows_capture import WindowsCapture
        capture=self.capture=WindowsCapture(cursor_capture=False,draw_border=None,minimum_update_interval=160,window_hwnd=hwnd)
        last=[0.]
        @capture.event
        def on_frame_arrived(frame, control):
            try:
                now=time.perf_counter()
                if now-last[0]<.14 or self.hwnd!=hwnd or user.GetForegroundWindow()!=hwnd:return
                last[0]=now
                age=now-frame.timespan/1e7
                if not -.04<=age<=1.0:
                    self.error="Capture timestamp outside the matching window";return
                stamp=time.time()-age
                box=client_crop(hwnd,frame.width,frame.height)
                if not box:
                    self.error="Could not match window frame to game client";return
                x,y,r,b=box
                data=frame.frame_buffer[y:b,x:r,:]
                width=min(r-x,1280)
                height=max(1,round((b-y)*width/(r-x)))
                image=Image.frombytes("RGB", (r-x,b-y), data.tobytes(), "raw", "BGRX").resize((width,height), Image.Resampling.NEAREST)
                with self.lock:
                    if self.generation is generation:
                        self.frames.append((stamp,image))
                        self.error=None
            except Exception as e:self.error=str(e)
        @capture.event
        def on_closed():
            if self.generation is generation:self.closed=True
        try:self.control=capture.start_free_threaded()
        except Exception as e:self.error=str(e);self.hwnd=None


gdi=ct.WinDLL("gdi32",use_last_error=True)
gdi.CreateCompatibleDC.argtypes=[wt.HDC]
gdi.CreateCompatibleDC.restype=wt.HDC
gdi.CreateDIBSection.argtypes=[wt.HDC,ct.c_void_p,wt.UINT,ct.POINTER(ct.c_void_p),wt.HANDLE,wt.DWORD]
gdi.CreateDIBSection.restype=wt.HBITMAP
gdi.SelectObject.argtypes=[wt.HDC,wt.HGDIOBJ]
gdi.SelectObject.restype=wt.HGDIOBJ
gdi.DeleteObject.argtypes=[wt.HGDIOBJ]
gdi.DeleteDC.argtypes=[wt.HDC]
user.PrintWindow.argtypes=[wt.HWND,wt.HDC,wt.UINT]


def _window_image(hwnd):
    import struct
    started=time.time()
    rect=wt.RECT()
    if not user.GetClientRect(hwnd,ct.byref(rect)):return None
    width,height=rect.right,rect.bottom
    if min(width,height)<64 or width*height>33554432:return None
    dc=gdi.CreateCompatibleDC(None)
    if not dc:return None
    bits=ct.c_void_p()
    header=struct.pack("<IiiHHIIiiII",40,width,-height,1,32,0,0,0,0,0,0)
    bitmap=gdi.CreateDIBSection(dc,header,0,ct.byref(bits),None,0)
    prior=None
    try:
        if not bitmap or not bits.value:return None
        prior=gdi.SelectObject(dc,bitmap)
        # PW_CLIENTONLY | PW_RENDERFULLCONTENT. No desktop DC is opened.
        if not user.PrintWindow(hwnd,dc,3):return None
        gdi.GdiFlush()
        image=Image.frombytes("RGB",(width,height),ct.string_at(bits,width*height*4),"raw","BGRX")
    finally:
        if prior:gdi.SelectObject(dc,prior)
        if bitmap:gdi.DeleteObject(bitmap)
        gdi.DeleteDC(dc)
    image.thumbnail((1280,1280),Image.Resampling.NEAREST)
    ended=time.time()
    if ended-started>.35:return None
    return (started+ended)/2,image


def _capture_game(hwnd,backend,pixels,sequence,metadata,running):
    """Only this child loads the native capture library. The reporter owns the logs."""
    native=None
    try:
        if backend=="Graphics Capture":
            native=_NativeFeed()
        previous=0
        while running.value:
            if foreground_game()!=hwnd:break
            if native:
                native.watch(hwnd)
                frames=native.snapshot()
                pair=frames[-1] if frames else None
            else:
                pair=_window_image(hwnd)
            if pair and pair[0]>previous and foreground_game()==hwnd:
                previous,image=pair
                # Ignore black/flat frames (common for unsupported GPU window capture).
                if max(hi-lo for lo,hi in image.resize((48,27)).getextrema())>=8:
                    raw=image.tobytes()
                    if len(raw)<=ct.sizeof(pixels):
                        sequence.value+=1
                        ct.memmove(ct.addressof(pixels),raw,len(raw))
                        metadata[:]=[previous,image.width,image.height]
                        sequence.value+=1
            time.sleep(.15)
    finally:
        if native:native.stop()


class WindowFeed:
    def __init__(self):
        self.frames=deque(maxlen=180)
        self.error=None
        self.process=None
        self.hwnd=None
        self.received=0
        self.last_frame=0
        self.next_try=0
        self.backend="Window capture"
        self.failed=set()
        self.pixels=None

    def snapshot(self):
        return list(self.frames)

    def stop(self):
        if self.process:
            self.running.value=0
            self.process.join(.25)
            if self.process.is_alive():
                self.process.terminate()
                self.process.join(1)
            self.process.close()
            self.process=None
        self.hwnd=None
        self.frames.clear()

    def _retry(self,reason):
        self.error=f"{self.backend}: {reason}"
        self.failed.add(self.backend)
        self.stop()
        alternative="Graphics Capture" if self.backend=="Window capture" else "Window capture"
        if alternative not in self.failed:
            self.backend=alternative
            self.next_try=time.monotonic()+.4
        else:
            self.failed.clear()
            self.backend="Window capture"
            self.next_try=time.monotonic()+8

    def _receive(self):
        seq=self.sequence.value
        if seq==self.received or seq%2:return
        stamp,width,height=self.metadata[:]
        size=int(width),int(height)
        n=size[0]*size[1]*3
        if not (0<n<=ct.sizeof(self.pixels) and -.05<=time.time()-stamp<=1):return
        raw=ct.string_at(ct.addressof(self.pixels),n)
        if seq!=self.sequence.value:return
        self.received=seq
        # The game can flush several seconds of console telemetry together.
        # Preserve the original pixel values while keeping a longer time window.
        packed=zlib.compress(raw,1)
        self.frames.append((stamp,lambda:Image.frombytes("RGB",size,zlib.decompress(packed))))
        while self.frames and stamp-self.frames[0][0]>25:self.frames.popleft()
        self.last_frame=time.monotonic()
        self.error=None

    def watch(self,hwnd):
        if self.hwnd!=hwnd:self.stop()
        if not hwnd:return
        now=time.monotonic()
        if self.process:
            if not self.process.is_alive():
                self._retry(f"capture worker exited ({self.process.exitcode})")
            elif now-self.last_frame>6:
                self._retry("no usable game-window frames")
            else:
                self._receive()
            return
        if now<self.next_try:return
        if self.pixels is None:
            self.pixels=mp.RawArray(ct.c_ubyte,1280*1280*3)
        self.sequence=mp.RawValue(ct.c_ulonglong,0)
        self.metadata=mp.RawArray(ct.c_double,3)
        self.running=mp.RawValue(ct.c_int,1)
        args=hwnd,self.backend,self.pixels,self.sequence,self.metadata,self.running
        self.process=mp.Process(target=_capture_game,args=args,daemon=True)
        self.process.start()
        self.hwnd=hwnd
        self.received=0
        self.last_frame=now

