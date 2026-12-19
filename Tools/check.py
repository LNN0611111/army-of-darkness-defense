"""Run handoff regressions on an isolated disposable copy. Python 3.9+."""
import os, sys, tempfile, shutil, subprocess, re
from pathlib import Path
base = Path(__file__).resolve().parents[1]
engine = os.environ.get("GODOT") or shutil.which("godot") or "/Applications/Godot.app/Contents/MacOS/Godot"
if not Path(engine).is_file():
    raise SystemExit("Set GODOT to the Godot 4.7.2 executable.")
with tempfile.TemporaryDirectory(prefix="aod-handoff-") as temp:
    tmp=Path(temp)
    project=tmp/"source"
    shutil.copytree(base/"Project/source",project,ignore=shutil.ignore_patterns(".godot"))
    home=tmp/"home"
    home.mkdir()
    env=dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), XDG_DATA_HOME=str(home/"data"), XDG_CONFIG_HOME=str(home/"config"), XDG_CACHE_HOME=str(home/"cache"))
    def run(label,args,expected):
        proc=subprocess.run([engine,"--headless","--path",str(project),"--log-file",str(tmp/"run.log"),*args],
            text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,env=env,timeout=240)
        out=proc.stdout
        bad=re.findall(r"^.*(?:SCRIPT ERROR|CHECK FAIL|Parse Error|\[smoke\] FAIL|ERROR: (?!\d+ resources still in use at exit)).*$",out,re.M)
        # Apple sandbox may deny certificate-store reads during offline Godot runs.
        if 'at: get_system_ca_certificates (platform/macos/os_macos.mm:' in out:
            bad=[b for b in bad if 'Condition "ret != noErr"' not in b]
            print("  macOS system certificate store unavailable in sandbox.",flush=True)
        missing=[term for term in expected if term not in out]
        if proc.returncode or bad or missing:
            print(out)
            raise SystemExit(f"{label} failed. Issues {bad[:5]}, missing {missing}")
        print(label,"PASS",*[line.strip() for line in out.splitlines() if "waves passed=" in line or "[smoke] PASS" in line],flush=True)
        if "still in use at exit" in out:
            print("  Engine reported resources in use at exit.",flush=True)
        return out
    run("Import",["--import"],[])
    run("Bone attachments",["--fixed-fps","60","-s",str(base/"Tools/motion.gd")],["Web motion parts=343 walks=33 clips=224", "issues=[]"])
    run("Fallback frames",["-s",str(base/"Tools/fallback.gd")],["Fallback frames=6077 walk sets=64 issues=[]"])
    if not (base/"QA/Cases").is_dir():
        for wave in [1,10,25]:
            run(f"Wave {wave}",["--fixed-fps","60","--quit-after","4500","--","--smoke-test",f"--wave={wave}"],[f"[smoke] PASS: wave {wave} cleared"])
        for label,flags,expected in [
            ("Keyboard",["--wave=6","--keyprobe"],"[r1305] VERDICT: PASS"),
            ("Healer",["--wave=3","--smoke-test","--healertest"],"held_behind_front=OK fail=false -> PASS"),
            ("Gate",["--wave=1","--smoke-test","--gatetest"],"[gatetest] VERDICT: PASS")]:
            run(label,["--fixed-fps","60","--quit-after","4500","--",*flags],[expected])
        print("Bundled checks passed. External QA/Cases suite not included.")
        sys.exit(0)
    if "--smoke" in sys.argv:
        run("Wave 1",["--","--smoke-test","--wave=1"],["[smoke] PASS: wave 1 cleared"])
    main=project/"scripts/main.gd"
    pause=project/"scripts/pause_menu.gd"
    original=main.read_text()
    desktop=pause.read_text()
    hook='\nfunc _ready() -> void:\n'
    mobile_method='return OS.get_name() in ["iOS", "Android"]'
    if original.count(hook)!=1 or desktop.count(mobile_method)!=1:
        raise SystemExit("Test hooks changed. Review the temporary test injection.")
    cases=[("boot",False,["CHECK startup true true true","CHECK title main_menu false false"]),
           ("stronghold",True,["CHECK OK die animation advancing","CHECK OK victory preserved"]),
           ("stronghold",False,["CHECK OK die animation advancing","CHECK OK victory preserved"]),
           ("controls", True, ["CHECK OK hold under cover","CHECK OK immediate turn","CHECK OK stationary through recovery","CHECK OK empty slot restored","CHECK OK pause display 2","CHECK OK global caps and unchanged gold"]),
           ("controls", False, ["CHECK OK hold under cover","CHECK OK immediate turn","CHECK OK stationary through recovery","CHECK OK empty slot restored","CHECK OK pause display 2","CHECK OK global caps and unchanged gold"]),
           *[("refinements", mobile, ["CHECK OK left edge","CHECK OK late pickups","CHECK OK collect once","CHECK OK torch transfer","CHECK OK enemy victory","CHECK OK quit platform","CHECK OK center upgrade","CHECK OK layout 2 arrow_volley 10"]) for mobile in (False,True)],
           ("purchase", True, ["CHECK applied true true gold 12000 level 7","CHECK operation UPGRADE level 5","CHECK reenter 5","CHECK operation DOWNGRADE level 4","CHECK reenter 4"]),
           ("touch", True, ["CHECK RETAIN 4","CHECK LAND 62.33"]),
           ("aftertaps", True, ["CHECK tab "+tab for tab in ["ash","troops","castle"]]),
           ("aftertaps", False, ["CHECK tab "+tab for tab in ["ash","troops","castle"]])]
    if "--waves" in sys.argv: cases.append(("waves",False,["CHECK waves passed=50 kills=3004"]))
    for case,mobile,checks in cases:
        injection=(base/"QA/Cases"/(case+".gd.txt")).read_text()
        main.write_text(original.replace(hook,hook+'\tcall_deferred("_suite5")\n')+"\n"+injection)
        pause.write_text(desktop.replace(mobile_method,"return true") if mobile else desktop)
        out=run(case+(" (mobile logic)" if mobile else " (desktop)"),["--fixed-fps","60","--quit-after","1400","--","--boot-check" if case=="boot" else "--wave=10"],checks+["SUITE DONE"])
        if case=="touch":
            for term in ("CHECK swipe 130 <null>","CHECK instant swordsman @","CHECK cancel <null> -1","CHECK buy arthur @"):
                if out.count(term)!=3: raise SystemExit("Unexpected touch result: "+term)
            if len(re.findall(r"CHECK rail [1-9]\d* <null>",out))!=3: raise SystemExit("Scrollbar regression")
        if case=="aftertaps" and len(re.findall(r"CHECK detail \w+ @",out))!=9:
            raise SystemExit("Expected nine detail cards")
print("All selected checks passed.")
