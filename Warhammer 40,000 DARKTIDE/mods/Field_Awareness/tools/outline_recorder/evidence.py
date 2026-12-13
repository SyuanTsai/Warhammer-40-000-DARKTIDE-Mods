"""Measurements on game-window pixels at projected trash-enemy body regions."""
import html
import json
import math
import os
import re
from collections import Counter, defaultdict, deque
from datetime import datetime, timezone
from pathlib import Path
from statistics import median

import numpy as np
from PIL import Image, ImageDraw

PARTS = ("head", "torso", "left foot", "right foot")
MAX_BURSTS = 12
MAX_CONTROLS = 6
MAX_SKEW = .22


def parse_frame(message):
    seq, near, touch, aspect, *rest = message.split(maxsplit=4)
    targets = []
    for body in (rest[0].split(";") if rest else []):
        unit, breed, distance, owner, color, layers, *joints = body.split(",")
        if len(joints) != 4:
            raise ValueError("unexpected body regions")
        targets.append(dict(unit=int(unit), breed=breed, distance=float(distance), owner=owner,
                            rgb=None if color=="-" else list(map(float,color.split(":"))), layers=layers,
                            points=[None if p=="-" else list(map(float,p.split(":"))) for p in joints]))
    return dict(seq=int(seq), near=int(near), touch=int(touch), aspect=float(aspect), targets=targets)


def nearest(frames, stamp):
    if not frames:
        return None
    pair=min(frames,key=lambda item:abs(item[0]-stamp))
    return pair if abs(pair[0]-stamp)<=MAX_SKEW else None


def measurements(image, target):
    width,height=image.size
    points=[(int(p[0]*width),int(p[1]*height)) if p else None for p in target["points"]]
    head=points[0]
    feet=[p[1] for p in points[2:] if p]
    span=abs(head[1]-sum(feet)/len(feet)) if head and feet else height*.95/max(1,target["distance"])
    result=[]
    for part,point,factor in zip(PARTS,points,(.12,.21,.13,.13)):
        if point is None:
            continue
        radius=max(5,min(int(span*factor),int(width*.075)))
        x,y=point
        box=(max(0,x-radius),max(0,y-radius),min(width,x+radius+1),min(height,y+radius+1))
        region=np.asarray(image.crop(box)).astype(np.int16)
        red,green,blue=region.transpose(2,0,1)
        # Warm, chromatic edges in the region. Brown scenery and fire can still qualify.
        strength=red-blue
        mask=(strength>=12)&(red>=green+5)&(green>=blue+2)&((green-blue)*100<=strength*82)
        spread=np.zeros(red.shape,dtype=np.int16)
        spread[1:]=np.abs(red[1:]-red[:-1])
        spread[:,1:]=np.maximum(spread[:,1:],np.abs(red[:,1:]-red[:,:-1]))
        mask &= spread>=5
        n=int(mask.sum())
        pixels=region[mask]/255.0
        luma=None
        if n>=8:
            linear=np.where(pixels<=.04045,pixels/12.92,((pixels+.055)/1.055)**2.4)
            luma=round(float(np.median(linear @ np.array([.2126,.7152,.0722]))*100),3)
        result.append(dict(part=part,box=box,matched=n,fraction=round(n/mask.size,4),luma=luma))
    return result


def save_json(path, obj):
    temp=path.with_suffix(path.suffix+".tmp")
    temp.write_text(json.dumps(obj,indent=2,ensure_ascii=True),encoding="utf-8")
    temp.replace(path)


def export_match(folder, stats):
    exports=folder.parent/"Exports"
    exports.mkdir(exist_ok=True)
    target=exports/(folder.name+".json")
    if target.exists():
        return
    data=dict(format_version=1, evidence_directory="../"+folder.name, summary=stats)
    for key in ("measurements","unmatched"):
        path=folder/(key+".jsonl")
        data[key]=[]
        if path.exists():
            with path.open(encoding="utf-8") as rows:
                for line in rows:
                    if line.strip():
                        data[key].append(json.loads(line))
    save_json(target,data)


def page(path, title, content):
    markup='<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><title>'+html.escape(title)+'</title><style>body{background:#141820;color:#e4e7e9;font:16px/1.55 system-ui;max-width:1060px;margin:2em auto;padding:0 1em}a{color:#9cd9ef}img{width:min(100%,590px);height:auto}section{border-top:1px solid #46515c;padding:1em 0}summary{cursor:pointer}small{color:#b7c1c9}li{margin:.35em 0}</style><h1>'+html.escape(title)+'</h1>'+content
    t=path.with_suffix(".html.tmp")
    t.write_text(markup,encoding="utf-8")
    t.replace(path)


class Mission:
    def __init__(self, folder, name, start):
        self.folder=folder
        folder.mkdir(parents=True,exist_ok=False)
        self.stats=dict(name=name, start=start, state="Recording", samples=0, bursts=0, controls=0,
                        saved=0, missing_frame=0, unusable_frame=0, max_near=0, max_touch=0, events=[], errors={})
        self.history=deque()
        self.event=None
        self.last_burst=self.last_control=-math.inf
        self.budget_exhausted=False
        self.persist()

    def persist(self):
        save_json(self.folder/"mission.json",self.stats)
        sections=[]
        for ev in self.stats["events"]:
            frames=ev["frames"]
            preview=ev.get("preview")
            pic=('<a href="'+preview+'"><img loading="lazy" src="'+preview+'"></a>') if preview else ''
            links=' · '.join('<a href="'+f+'">'+f.removesuffix('.png')+'</a>' for f in frames)
            sections.append(f'<section><strong>{ev["kind"]} {ev["number"]}</strong> · {ev["near"]} within 8 m, {ev["touch"]} within 3 m<br>{pic}<details><summary>Frames and measurements ({len(frames)})</summary>{links}<p><a href="measurements.jsonl">Full measurements and projected regions</a></p></details></section>')
        s=self.stats
        if s["state"]=="Match finished":
            sections.insert(0,'<p><a href="../Exports/'+self.folder.name+'.json" download>Download match analysis data (JSON)</a></p>')
        page(self.folder/"index.html", "Mission outline review",f'<p>{html.escape(s["name"])} · {s["state"]}</p><p>{s["bursts"]} horde bursts · {s["controls"]} quiet comparisons · {s["saved"]} frames · peak {s["max_near"]} trash enemies within 8 m. Missing synchronized frames: {s["missing_frame"]}. Rejected frames: {s["unusable_frame"]}.</p><p>Boxes mark projected body regions. Measurements describe warm edges inside each region, including any overlapping bodies or scenery. Raw frames have no overlay.</p>'+''.join(sections))

    def save(self, stamp, data, frames):
        e=self.event
        if stamp-e["last"]<.44:
            return
        e["last"]=stamp
        pair=nearest(frames,stamp)
        if pair is None:
            self.stats["missing_frame"]+=1
            self.log_skip(stamp,data,"No synchronized game frame")
            return
        ft,image=pair
        if callable(image):image=image()
        w,h=image.size
        thumbnail=np.asarray(image.resize((48,27)))
        if abs(w/h/data["aspect"]-1)>.035 or float(thumbnail.std())<2:
            self.stats["unusable_frame"]+=1
            self.log_skip(stamp,data,"Frame dark/flat or client aspect mismatch")
            return
        record=dict(utc=stamp,trigger_utc=e["trigger"],skew_ms=round((ft-stamp)*1000),event=e["number"],kind=e["kind"],**data)
        for t in data["targets"]:
            t["regions"]=measurements(image,t)
        for t in data["targets"]:
            for region in t["regions"]:
                x,y,r,b=region["box"]
                region["nearby_projected_units"]=[other["unit"] for other in data["targets"] if other is not t
                    and any(max(x,a)<min(r,c) and max(y,d)<min(b,e) for a,d,c,e in (p["box"] for p in other["regions"]))]
        name=f'{e["number"]:02d}-{data["seq"]:06d}.png'
        disk=os.path.join(self.folder,name)
        image.save(disk,compress_level=2)
        record["file"]=name
        with (self.folder/"measurements.jsonl").open("a",encoding="utf-8") as out:
            out.write(json.dumps(record,separators=(",",":"))+"\n")
        e["frames"].append(name)
        self.stats["saved"]+=1
        if "preview" not in e or ("preview_peak" not in e and stamp>=e["trigger"]):
            marked=image.copy()
            draw=ImageDraw.Draw(marked)
            for t in data["targets"]:
                for r in t["regions"]:
                    draw.rectangle(r["box"],outline="#64e0df",width=1)
                if t["regions"]:
                    draw.text(t["regions"][0]["box"][:2],str(t["unit"]),fill="white",stroke_width=1,stroke_fill="black")
            e["preview"]=f'event-{e["number"]:02d}.jpg'
            marked.thumbnail((800,600));marked.save(self.folder/e["preview"],quality=86)
            if stamp>=e["trigger"]:e["preview_peak"]=True
        self.persist()

    def log_skip(self,stamp,data,reason):
        with (self.folder/"unmatched.jsonl").open("a",encoding="utf-8") as out:
            out.write(json.dumps(dict(utc=stamp,reason=reason,**data),separators=(",",":"))+"\n")

    def feed(self,stamp,data,frames,space_ok=True):
        s=self.stats
        s["samples"]+=1
        s["max_near"]=max(s["max_near"],data["near"])
        s["max_touch"]=max(s["max_touch"],data["touch"])
        self.history.append((stamp,data))
        while self.history and stamp-self.history[0][0]>1.6:self.history.popleft()
        if not space_ok:
            self.budget_exhausted=True
            s["storage_limit"]=True
            self.event=None
            return
        if self.event is not None and stamp>self.event["until"]:
            self.event=None
            self.persist()
        hot=data["near"]>=6 or data["touch"]>=3
        if self.event and self.event["kind"]=="Quiet" and hot:self.event=None
        if not self.event:
            kind=None
            if hot and s["bursts"]<MAX_BURSTS and stamp-self.last_burst>=22:
                kind="Horde"; self.last_burst=stamp; s["bursts"]+=1
            elif not hot and 1<=data["near"]<=2 and data["targets"] and s["controls"]<MAX_CONTROLS and stamp-self.last_control>=45 and stamp-self.last_burst>10:
                kind="Quiet";self.last_control=stamp;s["controls"]+=1
            if kind:
                e=dict(number=len(s["events"])+1,kind=kind,near=data["near"],touch=data["touch"],
                       trigger=stamp,until=stamp+(3 if hot else .8),last=stamp-10,frames=[])
                self.event=e;s["events"].append(e)
                self.persist()
                if hot:
                    for older,obs in list(self.history)[:-1]:self.save(older,obs,frames)
        if self.event:self.save(stamp,data,frames)

    def close(self,reason,stamp=None):
        self.stats["state"]=reason
        if stamp is not None:self.stats["ended_utc"]=stamp
        self.persist()


def review(root):
    sessions=[]
    for p in sorted(root.glob("*/mission.json")):
        sessions.append((p.parent,json.loads(p.read_text(encoding="utf-8"))))
    refs=defaultdict(lambda:defaultdict(list)); crowded=[]
    completed=0
    ended=0
    for folder,s in sessions:
        training=any(word in s["name"].lower() for word in ("training","shooting_range","psykanium","psykhanium","prologue","tutorial","joined mid","none"))
        if s["state"] in ("Mission segment ended","Match finished") and not training:
            ended+=1
            if any(e["kind"]=="Horde" and e["frames"] for e in s["events"]):completed+=1
        path=folder/"measurements.jsonl"
        if not path.exists():continue
        for line in path.read_text(encoding="utf-8").splitlines():
            try:d=json.loads(line)
            except ValueError:continue
            for t in d["targets"]:
                if t["owner"]!="field_awareness_local" or not t["rgb"] or t["layers"]!="minion_outline":continue
                for r in t["regions"]:
                    if r["luma"] is None:continue
                    key=(s["name"],t["breed"],tuple(t["rgb"]),r["part"],int(t["distance"]//3))
                    if d["kind"]=="Quiet":refs[key][(folder.name,d["file"])].append(r["luma"])
                    elif d["utc"]>=d.get("trigger_utc",float("inf")):
                        crowded.append((key,r["luma"],folder.name+'/'+d["file"],t["unit"],bool(r.get("nearby_projected_units"))))
    ranked=[]
    for key,value,file,unit,overlap in crowded:
        baseline=refs.get(key,{})
        if len(baseline)<3:continue
        by_frame={frame:median(values) for frame,values in baseline.items()}
        ref=median(by_frame.values())
        if ref<.15:continue
        quiet='/'.join(min(by_frame,key=lambda frame:abs(by_frame[frame]-ref)))
        ranked.append(((value+.05)/(ref+.05),value,ref,file,unit,key,overlap,quiet))
    ranked.sort(key=lambda v:v[0])
    suggestions=[]
    if ended>=2:
        if completed<2:
            failed=sum(s["missing_frame"]+s["unusable_frame"] for _,s in sessions)
            suggestions.append("Check capture timing, foreground state and frame geometry first." if failed else "Check the recorded proximity peaks before adjusting the horde trigger.")
        elif not ranked:
            suggestions.append('Collect more quiet controls with matching breed, distance, body region and requested color. There are too few comparable samples to separate a lighting change from an outline change.')
        else:
            lower=[row for row in ranked if row[0]<.65]
            if lower:
                parts=Counter(row[5][3] for row in lower)
                suggestions.append(f'Inspect the raw frames for {parts.most_common(1)[0][0]} regions first. {len(lower)} matched region samples measured below 65% of the quiet reference. Check overlapping bodies and scenery before testing a material fix.')
                overlapping=sum(row[6] for row in lower)
                if overlapping:
                    suggestions.append(f'{overlapping} of those regions intersect another tracked enemy’s projected region. Compare isolated and overlapping frames before attributing a change to a body material.')
            else:suggestions.append('The matched samples show no large darkening by this measure. Inspect close overlap and compare warm-edge coverage for effects this brightness threshold misses.')
    abstract=f'<p>{ended} completed gameplay segments · {completed} with horde frames · {len(ranked)} comparable warm-edge measurements. Quiet references match map, breed, body region, distance band and requested RGB across at least three frames. Lighting and overlapping objects still affect the samples.</p>'
    links=[]
    for folder,s in reversed(sessions):
        export="Exports/"+folder.name+".json"
        download=' · <a href="'+export+'" download>Analysis JSON</a>' if (root/export).is_file() else ''
        links.append('<li><a href="'+folder.name+'/index.html">'+html.escape(s["name"])+' · '+folder.name+'</a> · '+s["state"]+f' · {s["saved"]} frames'+download+'</li>')
    links=''.join(links)
    unique={}
    for row in ranked:unique.setdefault(row[3],row)
    samples=''.join(f'<li><a href="{row[3]}">Horde frame</a> · <a href="{row[7]}">Quiet reference</a> · unit {row[4]} · {row[5][3]} · {row[1]:.2f} versus quiet {row[2]:.2f} (relative luminance × 100)</li>' for row in list(unique.values())[:8])
    page(root/"index.html","Trash outline recordings",abstract+'<h2>Missions</h2><ul>'+links+'</ul>'+('<h2>Frames to inspect</h2><ul>'+samples+'</ul>' if samples else '')+('<h2>Next diagnostic check</h2><p>'+html.escape(' '.join(suggestions))+'</p>' if suggestions else '<p>After two completed gameplay segments with horde frames, this report will suggest a next check from the collected measurements.</p>'))
    return completed

