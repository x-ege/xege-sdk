"""Actual native X11 client screenshots on a disposable Xvfb display."""
import ctypes as C
import os, subprocess as sp, pathlib, time, hashlib, json, sys
from PIL import Image, ImageDraw, ImageFont, ImageChops
assert os.environ.get("GITHUB_ACTIONS") and os.environ.get("DISPLAY")
root=pathlib.Path(os.environ["RUNNER_TEMP"])/"xege-linux-downstream"
out=pathlib.Path.cwd()/"qa-evidence";out.mkdir(exist_ok=True)
cases=[("Sudoku",root/"Sudoku-build/Sudoku",root/"Sudoku-build","2d8324474ae51ef167c85b483b40d20c4bd6a0d1","sudoku")]
def cell_ink(file,idx):
    with Image.open(out/file) as img:
        image=img.convert("RGB")
        if image.size != (1500,930): raise RuntimeError(f"Unexpected board dimensions {image.size}")
        x=80+(idx%9)*74+18
        y=140+(idx//9)*74+14
        return sum(1 for dy in range(0,46,2) for dx in range(0,38,2)
                   if (lambda p:p[1]<170 and p[2]<210)(image.getpixel((x+dx,y+dy))))

def run(*args):
    return sp.run(args, capture_output=True,text=True,timeout=8)
def visible_ids():
    result=run("xdotool","search","--onlyvisible","--name",".*")
    return set(x for x in result.stdout.splitlines() if x.isdigit())
def window_for(before,p):
    deadline=time.monotonic()+8
    while time.monotonic()<deadline and p.poll() is None:
        for wid in visible_ids()-before:
            props=run("xprop","-id",wid,"WM_PROTOCOLS")
            if "WM_DELETE_WINDOW" not in props.stdout: continue
            geo=run("xdotool","getwindowgeometry",wid).stdout
            if "Geometry:" in geo: return wid
        time.sleep(.15)
    return None
def snap(wid,name):
    path=out/(name+".png")
    raw=path.with_suffix(".xwd")
    r=run("xwd","-silent","-id",wid,"-out",str(raw))
    if not r.returncode:
        r=run("convert",str(raw),str(path))
    raw.unlink(missing_ok=True)
    if r.returncode: raise RuntimeError("native client capture failed: "+r.stderr)
    with Image.open(path) as im:
        rgb=im.convert("RGB"); colors=rgb.getcolors(rgb.width*rgb.height)
        return dict(file=path.name,width=rgb.width,height=rgb.height,colors=len(colors),nonDominant=round(100*(1-max(c[0] for c in colors)/(rgb.width*rgb.height)),3),pixelHash=hashlib.sha256(rgb.tobytes()).hexdigest(),sha256=hashlib.sha256(path.read_bytes()).hexdigest())
def normal_close(wid):
    class MessageData(C.Union):
        _fields_=[("b",C.c_char*20),("s",C.c_short*10),("l",C.c_long*5)]
    class ClientMessage(C.Structure):
        _fields_=[("type",C.c_int),("serial",C.c_ulong),("send_event",C.c_int),
                  ("display",C.c_void_p),("window",C.c_ulong),("message_type",C.c_ulong),
                  ("format",C.c_int),("data",MessageData)]
    class Event(C.Union):
        _fields_=[("xclient",ClientMessage),("pad",C.c_long*24)]
    x=C.CDLL("libX11.so.6")
    x.XOpenDisplay.restype=C.c_void_p
    x.XOpenDisplay.argtypes=[C.c_char_p]
    x.XInternAtom.restype=C.c_ulong
    x.XInternAtom.argtypes=[C.c_void_p,C.c_char_p,C.c_int]
    x.XSendEvent.argtypes=[C.c_void_p,C.c_ulong,C.c_int,C.c_long,C.POINTER(Event)]
    x.XSendEvent.restype=C.c_int
    x.XFlush.argtypes=[C.c_void_p]
    x.XCloseDisplay.argtypes=[C.c_void_p]
    d=x.XOpenDisplay(None)
    if not d: raise RuntimeError("Cannot open test X11 display")
    try:
        e=Event()
        e.xclient.type=33
        e.xclient.send_event=1
        e.xclient.display=d
        e.xclient.window=int(wid)
        e.xclient.message_type=x.XInternAtom(d,b"WM_PROTOCOLS",0)
        e.xclient.format=32
        e.xclient.data.l[0]=x.XInternAtom(d,b"WM_DELETE_WINDOW",0)
        if not x.XSendEvent(d,int(wid),0,0,C.byref(e)): raise RuntimeError("WM_DELETE_WINDOW not sent")
        x.XFlush(d)
    finally:x.XCloseDisplay(d)
results=[]
for name,exe,cwd,commit,mode in cases:
    r={"name":name,"sourceCommit":commit,"status":"FAIL","build":exe.exists(),"frameA":None,"frameB":None,"exit":None}
    p=None; wid=None
    if not exe.exists():
        r["reason"]="No native binary; see compilation log";results.append(r);continue
    try:
        # Only one reviewed executable on isolated virtual X server. Identify
        # a newly created WM_DELETE_WINDOW client; never capture root desktop.
        before=visible_ids()
        log=(out/(name+"-runtime.log")).open("w")
        p=sp.Popen([str(exe)],cwd=cwd,stdout=log,stderr=sp.STDOUT)
        wid=window_for(before,p)
        if wid is None: raise RuntimeError("No actual native X11 window")
        r["title"]=run("xdotool","getwindowname",wid).stdout.strip()
        run("xdotool","windowactivate","--sync",wid)
        time.sleep(.9)
        r["frameA"]=snap(wid,name+"-a")
        if mode=="sudoku":
            start=time.monotonic()
            chosen=None
            while time.monotonic()-start<16:
                r["frameA"]=snap(wid,name+"-board-before")
                inks=[cell_ink(r["frameA"]["file"],i) for i in range(81)]
                empty=[i for i,v in enumerate(inks) if v==0]
                if len(empty)>=15 and sum(v>8 for v in inks)>=15:
                    chosen=empty[0];break
                time.sleep(.4)
            if chosen is None:raise RuntimeError("Fresh playable board not visible")
            r["readyAfterFirstCaptureMs"]=round(1000*(time.monotonic()-start))
            r["selectedCell"]=chosen
            x=int(80+(chosen%9+.5)*74)
            y=int(140+(chosen//9+.5)*74)
            run("xdotool","mousemove","--window",wid,str(x),str(y),"click","1")
            time.sleep(1.4)
            r["selected"]=snap(wid,name+"-selected")
            run("xdotool","key","h")
            wait=time.monotonic()
            while time.monotonic()-wait<8:
                time.sleep(.5)
                r["hint"]=snap(wid,name+"-hint")
                if cell_ink(r["hint"]["file"],chosen)>8:break
            r["hintVisibleMs"]=round(1000*(time.monotonic()-wait))
            if cell_ink(r["hint"]["file"],chosen)<=8:raise RuntimeError("Correct hint input did not fill selected blank cell")
            run("xdotool","key","Right")
            time.sleep(1.5)
            r["persist"]=snap(wid,name+"-persist")
            if cell_ink(r["persist"]["file"],chosen)<=8:raise RuntimeError("Correct hint disappeared after moving selection")
        elif mode in ("score","slide"):
            run("xdotool","key","--window",wid,"3")
            time.sleep(1.0)
            # HWND/XID remains same; project resizes the existing native window.
            r["frameA"]=snap(wid,name+"-board-before")
            if mode=="score":
                cell=r["frameA"]["height"]/4
                run("xdotool","mousemove","--window",wid,str(int(cell*.5)),str(int(cell*1.5)),"click","1")
                time.sleep(.4)
                r["score"]=snap(wid,name+"-score")
                time.sleep(2.3)
            else:
                for key in ("w","a","s","d"):
                    run("xdotool","key","--window",wid,key)
                    time.sleep(.35)
        elif mode=="redstone":
            run("xdotool","key","--window",wid,"3")
            run("xdotool","mousemove","--window",wid,"80","80","click","3")
        elif mode=="scene":
            run("xdotool","keydown","--window",wid,"Right");time.sleep(.3);run("xdotool","keyup","--window",wid,"Right")
        time.sleep(.8)
        r["frameB"]=snap(wid,name+"-b")
        if r["frameB"]["colors"]<2:
            time.sleep(3)
            r["frameB"]=snap(wid,name+"-b")
        if r["frameB"]["colors"]<2 or r["frameB"]["nonDominant"]<.02:raise RuntimeError("Unexpected blank window")
        r["changed"]=r["frameA"]["pixelHash"]!=r["frameB"]["pixelHash"]
        if mode in ("score","slide","redstone") and not r["changed"]:raise RuntimeError("Expected input did not visibly change client")
        if mode=="key":
            run("xdotool","key","--window",wid,"space")
            try:p.wait(timeout=4);r["close"]="intended getch key"
            except sp.TimeoutExpired:pass
        if p.poll() is None:
            # Virtual WM delivers the actual user-close protocol.
            normal_close(wid)
            p.wait(timeout=6);r["close"]="X11 window close"
        r["exit"]=p.returncode
        if p.returncode!=0:raise RuntimeError(f"Nonzero native exit {p.returncode}")
        r["status"]="PASS";r["reason"]="Native ELF, real X11 client capture, normal exit"
    except Exception as e:
        r["reason"]=str(e)
        if wid:
            try:r["windowInfo"]=run("xwininfo","-id",wid).stdout
            except Exception:pass
    finally:
        if p and p.poll() is None:
            p.terminate()
            try:p.wait(timeout=2)
            except sp.TimeoutExpired:p.kill();p.wait()
            r["close"]="forced cleanup of owned test process"
        if p:log.close()
    results.append(r)
    print(json.dumps(r,ensure_ascii=False),flush=True)
report={"sdk":"1a12b36cf2eeea819b7705922918a99ea1c9840a","display":os.environ["DISPLAY"],"backend":"native Linux X11/Cairo (Xvfb; no Wine)","results":results}
(out/"report.json").write_text(json.dumps(report,ensure_ascii=False,indent=2))
images=[r for r in results if r["frameB"]]
if images:
    sheet=Image.new("RGB",(640*2,430*((len(images)+1)//2)), "#1e2328")
    draw=ImageDraw.Draw(sheet);font=ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",20)
    for i,r in enumerate(images):
        im=Image.open(out/r["frameB"]["file"]).convert("RGB");im.thumbnail((622,390))
        x=(i%2)*640;y=(i//2)*430
        sheet.paste(im,(x+(640-im.width)//2,y+4))
        draw.text((x+12,y+405),f'{r["name"]} [{r["status"]}]',fill="white",font=font)
    sheet.save(out/"contact-sheet.png")
sys.exit(1 if any(r["status"]!="PASS" for r in results) else 0)
