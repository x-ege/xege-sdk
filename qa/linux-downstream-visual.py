"""Actual native X11 client screenshots on a disposable Xvfb display."""
import os, subprocess as sp, pathlib, time, hashlib, json, sys
from PIL import Image, ImageDraw, ImageFont, ImageChops
assert os.environ.get("GITHUB_ACTIONS") and os.environ.get("DISPLAY")
root=pathlib.Path(os.environ["RUNNER_TEMP"])/"xege-linux-downstream"
out=pathlib.Path.cwd()/"qa-evidence";out.mkdir(exist_ok=True)
cases=[
    ("Redstone",root/"redstone-run/redstone",root/"redstone-run","65341d1268704f45d67dd57fe3b9dd3b2731c530","redstone"),
    ("tutorial-12",root/"tutorial-build/bin/Release/ege__12_Advanced_drawing",root/"tutorial-build/bin/Release","9f614643d625e48ee45ff1fd6b20e136e873dc24","key"),
    ("tutorial-15",root/"tutorial-build/bin/Release/ege__15_Text_style",root/"tutorial-build/bin/Release","9f614643d625e48ee45ff1fd6b20e136e873dc24","key"),
    ("SceneRoaming",root/"scene-run/scene",root/"scene-run","07aa98bb81523cb6f71e6430ee6e54debff44dd6","scene"),
]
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
    r=run("import","-window",wid,str(path))
    if r.returncode: raise RuntimeError("native client capture failed: "+r.stderr)
    with Image.open(path) as im:
        rgb=im.convert("RGB"); colors=rgb.getcolors(rgb.width*rgb.height)
        return dict(file=path.name,width=rgb.width,height=rgb.height,colors=len(colors),nonDominant=round(100*(1-max(c[0] for c in colors)/(rgb.width*rgb.height)),3),pixelHash=hashlib.sha256(rgb.tobytes()).hexdigest(),sha256=hashlib.sha256(path.read_bytes()).hexdigest())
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
        if mode=="redstone":
            run("xdotool","key","--window",wid,"3")
            run("xdotool","mousemove","--window",wid,"80","80","click","3")
        elif mode=="scene":
            run("xdotool","keydown","--window",wid,"Right");time.sleep(.3);run("xdotool","keyup","--window",wid,"Right")
        time.sleep(.8)
        r["frameB"]=snap(wid,name+"-b")
        if r["frameB"]["colors"]<2 or r["frameB"]["nonDominant"]<.02:raise RuntimeError("Unexpected blank window")
        r["changed"]=r["frameA"]["pixelHash"]!=r["frameB"]["pixelHash"]
        if mode=="redstone" and not r["changed"]:raise RuntimeError("Redstone block placement did not visibly change client")
        if mode=="key":
            run("xdotool","key","--window",wid,"space")
            try:p.wait(timeout=4);r["close"]="intended getch key"
            except sp.TimeoutExpired:pass
        if p.poll() is None:
            # Virtual WM delivers the actual user-close protocol.
            run("xdotool","windowclose",wid)
            p.wait(timeout=6);r["close"]="X11 window close"
        r["exit"]=p.returncode
        if p.returncode!=0:raise RuntimeError(f"Nonzero native exit {p.returncode}")
        r["status"]="PASS";r["reason"]="Native ELF, real X11 client capture, normal exit"
    except Exception as e:
        r["reason"]=str(e)
    finally:
        if p and p.poll() is None:
            p.terminate()
            try:p.wait(timeout=2)
            except sp.TimeoutExpired:p.kill();p.wait()
            r["close"]="forced cleanup of owned test process"
        if p:log.close()
    results.append(r)
    print(json.dumps(r,ensure_ascii=False),flush=True)
report={"sdk":"4ea909f8854cf578e2a4935166f3d1fbe889327c","display":os.environ["DISPLAY"],"backend":"native Linux X11/Cairo (Xvfb; no Wine)","results":results}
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
