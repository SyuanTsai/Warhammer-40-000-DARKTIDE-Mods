"""Run locally before playing. Only the Darktide window is a capture target."""
import ctypes
import json
import os
from pathlib import Path
from collections import deque
import re
import shutil
import sys
import time
import traceback
from datetime import datetime, timezone

BASE=Path(__file__).resolve().parent

from evidence import Mission, export_match, parse_frame, review, save_json
from windowfeed import WindowFeed, foreground_game

DATA=Path(os.environ["LOCALAPPDATA"])/"Field Awareness"/"Outline recordings"
LOGS=Path(os.environ["APPDATA"])/"Fatshark/Darktide/console_logs"
SETTINGS=LOGS.parent/"user_settings.config"
LINE=re.compile(rb"^(\d\d):(\d\d):(\d\d)\.(\d{3}).*?\[HORDE_PIX\] (.*)$")
LIMIT=1400*1024**2


def saved_recording_enabled(path=SETTINGS):
    try:
        settings=path.read_bytes()
    except OSError:
        return False
    field=re.search(rb"^\tField_Awareness = \{\r?\n(.*?)^\t\}",settings,re.M|re.S)
    return bool(field and re.search(rb"^\t\thorde_outline_recording_enabled = true\r?$",field[1],re.M))


def log_time(parts,now):
    h,m,s,ms=map(int,parts)
    midnight=int(now//86400)*86400
    stamp=midnight+3600*h+60*m+s+ms/1000
    return min((stamp-86400,stamp,stamp+86400),key=lambda t:abs(now-t))


class Worker:
    def __init__(self):
        self.feed=WindowFeed()
        self.enabled=saved_recording_enabled()
        self.session=None
        self.active=None
        self.stream=None
        self.pending=deque()
        self.partial=b''
        self.last_active=0
        self.next_log=0
        self.seen=set()
        self.next_disk=0
        self.next_status=0
        self.disk=True
        self.last_error=""
        self.initial=True
        self.quota_seen=False
        self.pending_exports={}
        self.next_export_retry=0

    def status(self,mode):
        save_json(DATA/"status.json",dict(state=mode,pid=os.getpid(),utc=datetime.now(timezone.utc).isoformat(),
                  recording_enabled=self.enabled,
                  capture_backend=self.feed.backend,
                  mission=self.session.folder.name if self.session else None,
                  frames_in_memory=len(self.feed.snapshot()),capture_error=self.feed.error or self.last_error))

    def end(self,reason,stamp=None):
        if self.session:
            session,self.session=self.session,None
            session.close(reason,stamp)
            if reason=="Match finished":
                self.pending_exports[session.folder]=session.stats
                self.export_finished()
            review(DATA)
        self.feed.stop();self.last_active=0

    def export_finished(self):
        for folder,stats in list(self.pending_exports.items()):
            try:
                export_match(folder,stats)
            except (OSError,ValueError) as exc:
                self.last_error="Match export pending: "+str(exc)
            else:
                del self.pending_exports[folder]
        if not self.pending_exports and self.last_error.startswith("Match export pending:"):
            self.last_error=""
        self.next_export_retry=time.monotonic()+30

    def select_log(self):
        files=sorted(LOGS.glob("console-*.log"))
        if not files:return
        newest=files[-1]
        if newest==self.active:return
        if self.stream:
            self.read()
            self.flush(float("inf"))
            self.end("Game log rotated")
            self.stream.close()
        self.active=newest;self.stream=newest.open("rb");self.partial=b''
        if self.initial:self.stream.seek(0,2)
        self.initial=False

    def read(self):
        if not self.stream:return
        chunk=self.stream.read(1024*1024)
        if not chunk:return
        lines=(self.partial+chunk).split(b'\n')
        self.partial=lines.pop()
        now=time.time()
        for line in lines:
            m=LINE.match(line.rstrip(b'\r'))
            if not m:continue
            stamp=log_time(m.groups()[:4],now)
            # Darktide sometimes writes a complete block more than 30s late.
            # Preserve ordered controls and telemetry. Pixels are matched only
            # by their original timestamps in Mission.save, within 220 ms.
            msg=m[5].decode("utf-8","replace")
            self.receive(stamp,msg,now)

    def receive(self,stamp,msg,now):
        if msg=="STATE ON":
            self.enabled=True
            return
        if msg in ("STATE OFF","STATE IDLE"):
            self.pending.clear()
            self.end("Recording switched off" if msg=="STATE OFF" else "Game probe unloaded")
            self.enabled=msg=="STATE IDLE" and saved_recording_enabled()
            self.next_status=0
            return
        if self.enabled:
            if msg=="MATCH_END":
                self.flush(float("inf"))
                if not self.session:self.begin("Unknown mission",stamp)
                self.end("Match finished",stamp)
                return
            if msg.startswith(("FRAME ","BEGIN ")):self.last_active=stamp
            self.pending.append((stamp,msg))

    def begin(self,name,stamp):
        self.end("Mission context changed")
        self.last_active=stamp
        tag=datetime.fromtimestamp(stamp,timezone.utc).strftime("%Y%m%d-%H%M%S-%f")
        dest=DATA/tag
        if dest.exists():dest=DATA/(tag+"-"+str(time.time_ns()))
        self.session=Mission(dest,name,stamp)
        review(DATA)

    def flush(self,until):
        while self.pending and self.pending[0][0]<=until:
            stamp,msg=self.pending.popleft()
            if msg.startswith("BEGIN "):self.begin(msg[6:],stamp);continue
            if msg.startswith(("PARTIAL ","END ")):self.end("Left before scoreboard");continue
            if msg.startswith("ERROR "):
                self.last_error=msg[:240]
                if self.session:
                    counts=self.session.stats["errors"];counts[msg[:150]]=1+counts.get(msg[:150],0)
                continue
            if not msg.startswith("FRAME "):continue
            if not self.session:self.begin("Joined mid-mission",stamp)
            try:data=parse_frame(msg[6:])
            except (ValueError,IndexError) as e:
                self.last_error="Invalid probe frame: "+str(e);continue
            self.session.feed(stamp,data,self.feed.snapshot(),self.disk)
    
    def run(self):
        review(DATA)
        for path in DATA.glob("*/mission.json"):
            stats=json.loads(path.read_text(encoding="utf-8"))
            if stats["state"]=="Match finished" and not (DATA/"Exports"/(path.parent.name+".json")).exists():
                self.pending_exports[path.parent]=stats
        while not (DATA/"stop.request").exists():
            now=time.time()
            if self.pending_exports and time.monotonic()>=self.next_export_retry:self.export_finished()
            if now>=self.next_log:
                self.select_log();self.next_log=now+1
            self.read()
            self.feed.watch(foreground_game() if self.enabled and 0<=now-self.last_active<90 else None)
            if now>=self.next_disk:
                used=sum(p.stat().st_size for p in DATA.rglob('*') if p.is_file())
                self.disk=used<LIMIT and shutil.disk_usage(DATA).free>1024**3
                self.next_disk=now+5
            self.flush(now-.23)
            if self.session and now-self.last_active>90 and not foreground_game():
                self.end("Signal lost; partial session")
            if now>=self.next_status:
                mode="Waiting for mission" if not self.session else "Tracking mission"
                if not self.disk:mode="Capture paused: storage limit"
                if not self.enabled:mode="Recording switched off"
                self.status(mode);self.next_status=now+3
            time.sleep(.09)
        self.flush(float("inf"));self.end("Recorder stopped")
        self.status("Stopped")


def main():
    DATA.mkdir(parents=True, exist_ok=True)
    mutex=ctypes.windll.kernel32.CreateMutexW
    mutex.argtypes=[ctypes.c_void_p,ctypes.c_int,ctypes.c_wchar_p]
    mutex.restype=ctypes.c_void_p
    handle=mutex(None,False,"Local\\DarktideFieldAwarenessOutlineRecorder")
    if not handle:raise OSError("Cannot acquire recorder lock")
    if ctypes.windll.kernel32.GetLastError()==183:return
    (DATA/"stop.request").unlink(missing_ok=True)
    for path in DATA.glob("*/mission.json"):
        old=json.loads(path.read_text(encoding="utf-8"))
        if old.get("state")=="Recording":
            obj=Mission.__new__(Mission);obj.folder=path.parent;obj.stats=old;obj.close("Interrupted; partial session")
    worker=Worker()
    try:worker.run()
    except Exception:
        (DATA/"error.txt").write_text(traceback.format_exc(),encoding="utf-8")
        worker.end("Recorder error");worker.status("Recorder error");raise
    finally:
        worker.feed.stop()
        if worker.stream:worker.stream.close()
        ctypes.windll.kernel32.CloseHandle(ctypes.c_void_p(handle))


if __name__=="__main__":main()

