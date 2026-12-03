"""Checks of Terra Nauvis under vanilla PvP and Team Competition (issue 53): surfaces, city picks, rounds, saves.

Every game run goes through the workspace's tools/fh.py (isolated instance and modset, RESULT isolated=yes), with the
probe mods under tools/mods/tnp-*/ staged beside a spec.lua this script writes. Worlds are made from the zip's own
presets: a data dump of the zip at the startup settings the world needs (scale, spawn city, Exact coastlines), its
preset's basic_settings written as a full --map-gen-settings file, and the run's modset set to the same settings in one
--set, read back before the run. The city service's own lines are read from the game log, between the probes'
round and case markers.

    python tools/pvp_gates.py gate1 --zip <terra-nauvis zip> --out <new dir>
    python tools/pvp_gates.py gate2 --zip ... --out ...      (b, c and d)
    python tools/pvp_gates.py gate3 --zip ... --out ...      (also the per-team ore table, key b3)
    python tools/pvp_gates.py gate4 --zip ... --out ...
    python tools/pvp_gates.py gate6 --zip ... --out ...

gate1 checks the Team Competition surfaces, gate2 the city service's picks, gate3 PvP rounds team by team,
gate4 the city state after a reroll changes the city (g4control runs its controls), gate6 save and load
determinism, and saves makes the round saves for the review shots.
Each writes <out>/gate<N>.json with every measurement and prints `RESULT gate<N> ok|fail ...` and its failing rows.
A check that needs the city service reports `n/a: no Terra Nauvis teams line` when the zip has none (1.2.0).
"""
import argparse
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
MODS = HERE / "mods"


def find_ws():
    env = os.environ.get("FACTORIO_WS")
    if env and (Path(env) / "tools" / "fh.py").exists():
        return Path(env)
    for p in HERE.parents:
        if (p / "tools" / "fh.py").exists() and (p / "test-instance").exists():
            return p
    sys.exit("RESULT fail cannot find the workspace (tools/fh.py), set FACTORIO_WS")


WS = find_ws()
FH = WS / "tools" / "fh.py"
ZIPS = WS / "previews" / "p130" / "h" / "zips"
CACHE = WS / "previews" / "p130" / "h" / "cache"
RELEASED = ZIPS / "771cf8af" / "terra-nauvis_1.2.0.zip"
PREFIX = "p130h"
INSTANCE = os.environ.get("P130H_INSTANCE", PREFIX + "-1")
# a second concurrent caller (instance p130h-2) gets modsets of its own: two runs must never share a mod directory
MS_TAG = "" if INSTANCE == PREFIX + "-1" else "-" + INSTANCE.rsplit("-", 1)[-1]
EXPANSION = "elevated-rails,quality,recycler,space-age"
ID = "terra-nauvis"
PRESET = {"europe": ID + "-europe", "atlantic": ID + "-atlantic", "olde_world": ID + "-old-world"}
CITY_SETTING = {"europe": ID + "-spawn-city-europe", "atlantic": ID + "-spawn-city-atlantic",
                "olde_world": ID + "-spawn-city-old-world"}
CITY_KEY = {"europe": "tn_city_europe", "atlantic": "tn_city_atlantic", "olde_world": "tn_city_olde_world"}
MAP_LABEL = {"europe": "Europe", "atlantic": "Atlantic", "olde_world": "Old World"}
ORES = ["iron-ore", "copper-ore", "coal", "stone"]
TEAMS_RE = re.compile(r"Terra Nauvis teams: (.*)$")
NOFIT_RE = re.compile(r"Terra Nauvis teams nofit: (.*)$")
ORE_RE = re.compile(r"Terra Nauvis teams ore: (.*)$")
WET_RE = re.compile(r"Terra Nauvis teams wet: (.*)$")
TIME_RE = re.compile(r"Terra Nauvis teams time: index=(\S+) Duration: ([0-9.]+)ms")
MARK_RE = re.compile(r"tnp-gate (round \d+|tc \S+) (begin|end)")
NA = "n/a: no Terra Nauvis teams line"
SERVER_SETTINGS = {"name": "p130h loopback", "description": "loopback only", "tags": [], "max_players": 0,
                   "visibility": {"public": False, "lan": False}, "username": "", "password": "", "token": "",
                   "game_password": "", "require_user_verification": False, "auto_pause": False,
                   "auto_pause_when_players_connect": False, "autosave_interval": 0, "autosave_slots": 1,
                   "allow_commands": "admins-only", "only_admins_can_pause_the_game": True}


class GateError(Exception):
    pass


# ------------------------------------------------------------------------------------------------ fh.py and files

def stamp():
    return time.strftime("%H:%M:%S")


def say(*a):
    print(stamp(), *a, flush=True)


def fh(args, timeout=7200):
    """One fh.py call. Returns (RESULT line, full stdout)."""
    cp = subprocess.run([sys.executable, "-B", str(FH)] + [str(a) for a in args], capture_output=True, text=True,
                        encoding="utf-8", errors="replace", cwd=str(WS), timeout=timeout)
    text = cp.stdout + cp.stderr
    res = [l for l in text.splitlines() if l.startswith("RESULT")]
    return (res[-1] if res else "RESULT none " + text.strip()[-300:]), text


MIN_FREE_GB = float(os.environ.get("P130H_MIN_FREE_GB", "6"))
LAUNCHES = ("scenario", "run", "dump-data", "preview", "sample")


def free_gb():
    cp = subprocess.run(["powershell", "-NoProfile", "-Command",
                         "(Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory"],
                        capture_output=True, text=True)
    try:
        return int(cp.stdout.strip()) / (1024 * 1024)
    except ValueError:
        return None


def wait_memory():
    """Before a game launch: wait (up to 30 minutes) until MIN_FREE_GB of RAM is free."""
    t0 = time.time()
    while True:
        gb = free_gb()
        if gb is None or gb >= MIN_FREE_GB:
            return gb
        if time.time() - t0 > 1800:
            raise GateError(f"only {gb:.1f} GB free after 30 minutes, need {MIN_FREE_GB}")
        say(f"   WAIT {gb:.1f} GB free, need {MIN_FREE_GB}")
        time.sleep(20)


def fh_ok(args, timeout=7200, allow_timeout=False):
    if args and args[0] in LAUNCHES:
        wait_memory()
    line, text = fh(args, timeout)
    good = line.startswith("RESULT ok") or (allow_timeout and "exit=timeout" in line)
    if "isolated=NO" in line or "fail-NOT-ISOLATED" in line:
        raise GateError(f"not isolated: {line}")
    if not good:
        raise GateError(f"fh.py {' '.join(str(a) for a in args[:3])}: {line}\n{text[-1500:]}")
    if "exit=" in line and "isolated=yes" not in line:
        raise GateError(f"no isolation proof: {line}")
    say("   ", line[:220])
    return line, text


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def take_zip(path):
    """The zip under test, copied to ZIPS/<sha8>/ and used from there, never from the folder it was built in."""
    p = Path(path).resolve()
    if not p.exists():
        raise GateError(f"zip {p} missing")
    sha = sha256(p)
    dest = ZIPS / sha[:8] / p.name
    if not dest.exists():
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(p, dest)
    if sha256(dest) != sha:
        raise GateError(f"copy of {p} does not match its sha256")
    with zipfile.ZipFile(dest) as z:
        info = next(n for n in z.namelist() if n.endswith("/info.json") and n.count("/") == 1)
        meta = json.loads(z.read(info).decode("utf-8"))
    return {"path": dest, "sha": sha, "sha8": sha[:8], "version": meta["version"], "name": meta["name"]}


def lua_lit(v, ind=""):
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        return json.dumps(v)
    if isinstance(v, (list, tuple)):
        return "{" + ", ".join(lua_lit(x, ind) for x in v) + "}"
    if isinstance(v, dict):
        parts = []
        for k, x in v.items():
            key = k if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", str(k)) else "[" + json.dumps(str(k)) + "]"
            parts.append(f"{key} = {lua_lit(x, ind)}")
        return "{" + ", ".join(parts) + "}"
    raise TypeError(type(v))


def stage_probe(out, name, spec):
    """A copy of tools/mods/<name> with spec.lua beside its control.lua."""
    dst = out / "stage" / name
    if dst.exists():
        raise GateError(f"stage {dst} exists")
    shutil.copytree(MODS / name, dst)
    (dst / "spec.lua").write_text("return " + lua_lit(spec) + "\n", encoding="utf-8", newline="\n")
    return dst


BF_PROBE = '''
-- appended by tools/pvp_gates.py to a staged test copy (never shipped): the band fix's pending tiles over a square of
-- chunks of one surface, through a remote interface the gate probes call (bandfix.lua M.pending, 0 once the handler ran)
do
  local tnp_bf = require("scripts.bandfix")
  remote.add_interface("tnp_bf", {
    pending = function(surface_index, cx0, cy0, cx1, cy1)
      local s = game.get_surface(surface_index)
      local total, chunks, nonzero = 0, 0, 0
      if not (s and tnp_bf.pending) then
        return {error = "no surface or no bandfix.pending"}
      end
      for cy = cy0, cy1 do
        for cx = cx0, cx1 do
          if s.is_chunk_generated({cx, cy}) then
            chunks = chunks + 1
            local n = tnp_bf.pending(s, cx, cy) or 0
            total = total + n
            if n > 0 then
              nonzero = nonzero + 1
            end
          end
        end
      end
      return {chunks = chunks, pending = total, chunks_with_pending = nonzero}
    end,
  })
end
'''


def stage_bf_copy(out, z):
    """The zip unpacked into a test-only folder with BF_PROBE appended to its control.lua (the tnp_bf interface)."""
    dst = out / "stage" / ID
    if dst.exists():
        raise GateError(f"stage {dst} exists")
    tmp = out / "stage" / "unzip"
    with zipfile.ZipFile(z["path"]) as zf:
        zf.extractall(tmp)
    top = next(p for p in tmp.iterdir() if p.is_dir())
    shutil.move(str(top), str(dst))
    ctl = dst / "control.lua"
    ctl.write_text(ctl.read_text(encoding="utf-8") + "\n" + BF_PROBE, encoding="utf-8", newline="\n")
    return dst


# ------------------------------------------------------------------------------------------------ settings and worlds

def settings_args(s):
    city = s.get("city") or {}
    args = [f"startup.{ID}-scale={s.get('scale', '6')}"]
    for mk in ("europe", "atlantic", "olde_world"):
        args.append(f"startup.{CITY_SETTING[mk]}={city.get(mk, 'random')}")
    args.append(f"runtime-global.{ID}-city-markers={'true' if s.get('markers', False) else 'false'}")
    return args


def settings_key(s):
    """A dump depends on the startup settings only: scale and spawn cities (Exact coastlines is hidden and pinned on
    since 1.0.0, so a world with it off is the preset with its key removed, see world_mgs)."""
    keep = {"scale": str(s.get("scale", "6")), "city": dict(sorted((s.get("city") or {}).items()))}
    return hashlib.sha256(json.dumps(keep, sort_keys=True).encode()).hexdigest()[:10]


def modset(name, adds, sa=False, dat_from=None):
    fh_ok(["modset", name, "--add"] + [str(a) for a in adds] + ["--expansion", EXPANSION if sa else "none"])
    ms = WS / "test-instance" / "modsets" / name
    if dat_from is not None and not (ms / "mod-settings.dat").exists():
        src = WS / "test-instance" / "modsets" / dat_from / "mod-settings.dat"
        if src.exists():
            shutil.copy2(src, ms / "mod-settings.dat")
    return name


def apply_settings(ms, s):
    """All Terra Nauvis settings in one --set, then read back."""
    args = settings_args(s)
    fh_ok(["settings", ms, "--set"] + args)
    _, text = fh(["settings", ms, "--show"])
    doc = json.loads(text[text.index("{"):text.rindex("}") + 1])
    for a in args:
        scope, rest = a.split(".", 1)
        name, value = rest.split("=", 1)
        got = (((doc.get(scope) or {}).get(name)) or {}).get("value")
        if str(got).lower() != value.lower():
            raise GateError(f"settings readback {ms}: {scope}.{name} is {got!r}, want {value!r}")


def dump_modset(z, sa):
    return modset(f"{PREFIX}-dump-{z['sha8']}{'-sa' if sa else ''}{MS_TAG}", [z["path"]], sa)


def preset_dump(z, sa, s):
    """The zip's presets at startup settings s: a cached data dump. Returns the data-raw-dump's map-gen-presets and
    the city setting's allowed values."""
    key = f"{z['sha8']}{'-sa' if sa else ''}-{settings_key(s)}"
    d = CACHE / "dumps" / key
    f = d / "presets.json"
    if f.exists():
        return json.loads(f.read_text(encoding="utf-8"))
    ms = dump_modset(z, sa)
    msdir = WS / "test-instance" / "modsets" / ms
    if not (msdir / "mod-settings.dat").exists():
        fh_ok(["dump-data", "--instance", INSTANCE, "--modset", ms, "--out", CACHE / "dumps" / (key + "-first")])
    apply_settings(ms, s)
    fh_ok(["dump-data", "--instance", INSTANCE, "--modset", ms, "--out", d / "run"])
    raw = json.loads((d / "run" / "data-raw-dump.json").read_text(encoding="utf-8"))
    sd = json.loads((d / "run" / "mod-settings-dump.json").read_text(encoding="utf-8"))
    allowed = {mk: sd["string-setting"][CITY_SETTING[mk]]["allowed_values"] for mk in CITY_SETTING}
    keep = {"presets": {k: v for k, v in raw["map-gen-presets"]["default"].items() if k.startswith(ID)},
            "allowed": allowed, "settings": s, "zip": z["sha"], "space_age": sa}
    f.write_text(json.dumps(keep, indent=1), encoding="utf-8")
    return keep


def world_mgs(z, sa, s, mk, out, label, extra=None):
    """A full --map-gen-settings file of map mk's preset at settings s, checked against the settings."""
    dump = preset_dump(z, sa, s)
    p = dump["presets"].get(PRESET[mk])
    if not p:
        raise GateError(f"the dump of {z['sha8']} holds no preset {PRESET[mk]}")
    bs = p["basic_settings"]
    pen = bs.get("property_expression_names") or {}
    if str(pen.get("tn_scale")) != str(s.get("scale", "6")):
        raise GateError(f"preset {PRESET[mk]} bakes tn_scale {pen.get('tn_scale')}, want {s.get('scale', '6')}")
    want_city = (s.get("city") or {}).get(mk, "random")
    idx = dump["allowed"][mk].index(want_city)
    if pen.get(CITY_KEY[mk]) != idx:
        raise GateError(f"preset {PRESET[mk]} bakes {CITY_KEY[mk]}={pen.get(CITY_KEY[mk])}, want {idx} ({want_city})")
    if not s.get("exact_coast", True):
        # a world made with Exact coastlines off (before 1.0.0 pinned it on) holds no band-fix key
        bs = json.loads(json.dumps(bs))
        bs["property_expression_names"].pop("tn_bandfix", None)
        pen = bs["property_expression_names"]
    if extra:
        bs = dict(json.loads(json.dumps(bs)), **extra)
    f = out / "mgs" / f"{label}.json"
    f.parent.mkdir(parents=True, exist_ok=True)
    f.write_text(json.dumps(bs, indent=1, sort_keys=True), encoding="utf-8")
    return f, pen, dump


def run_modset(gate, z, sa, s, adds, tag=""):
    """The run's modset (zip or staged copy plus staged probes), its settings set to s and read back."""
    ms = f"{PREFIX}-{gate}-{z['sha8']}{'-sa' if sa else ''}{tag}{MS_TAG}"
    modset(ms, adds, sa, dat_from=dump_modset(z, sa))
    apply_settings(ms, s)
    return ms


def scenario(ms, mgs, seed, ticks, out, save=None, timeout=5400):
    args = ["scenario", "--instance", INSTANCE, "--modset", ms, "--ticks", ticks, "--out", out, "--timeout", timeout]
    if save:
        args += ["--save", save]
    else:
        args += ["--seed", seed] + (["--map-gen-settings", mgs] if mgs else [])
    t0 = time.time()
    line, _ = fh_ok(args, timeout=timeout * 2 + 60)
    return {"result": line, "seconds": round(time.time() - t0, 1), "out": str(out)}


def reused(args, out, rel, z):
    """With --reuse <earlier out dir>, the earlier run directory for rel when it holds a finished run of the same zip
    (its scenario.zip or run.json), else None: a stopped check re-derives its rows without running the game again."""
    src = getattr(args, "reuse", None)
    if not src:
        return None
    d = Path(src).resolve() / rel
    if not (d / "run" / "run.json").exists():
        return None
    made = d / "mgs"
    meta = json.loads((d / "run" / "run.json").read_text(encoding="utf-8"))
    cmd = " ".join(str(x) for x in (meta.get("create") or {}).get("cmd", []) + (meta.get("bench") or {}).get("cmd", []))
    if z["sha8"] not in cmd:
        raise GateError(f"--reuse {d}: the run was not made with zip {z['sha8']}")
    say(f"   reusing {d / 'run'}")
    return d


def script_out(run, probe):
    d = Path(run) / "script-output" / probe
    return {p.stem: json.loads(p.read_text(encoding="utf-8")) for p in sorted(d.glob("*.json"))} if d.exists() else {}


def logs_of(run):
    """Log text of a scenario run's create and bench steps (or a plain run), in order."""
    run = Path(run)
    parts = []
    for sub in ("create", "bench", "."):
        f = run / sub / "factorio-current.log"
        if f.exists():
            parts.append(f.read_text(encoding="utf-8", errors="replace"))
    return "\n".join(parts)


def team_lines(text):
    """The service's lines in log order, each with the gate marker it falls under."""
    rows, mark = [], None
    for line in text.splitlines():
        m = MARK_RE.search(line)
        if m:
            mark = m.group(1) if m.group(2) == "begin" else None
            continue
        m = TIME_RE.search(line)
        if m:
            # the pick's timing line (`Terra Nauvis teams time:`): read into its pick, never counted as one
            if rows and rows[-1].get("index") == m.group(1):
                rows[-1]["time_ms"] = float(m.group(2))
            continue
        m = TEAMS_RE.search(line)
        # the timing line and the start ore pass's line are never picks
        if m and "nofit:" not in line and "teams time:" not in line and "teams ore:" not in line:
            kv = dict(t.split("=", 1) for t in m.group(1).split() if "=" in t)
            kv["_mark"] = mark
            rows.append(kv)
            continue
        m = NOFIT_RE.search(line)
        if m and rows:
            rows[-1]["nofit_text"] = m.group(1)
    return rows


def side_lines(text):
    """The service's other lines, neither picks nor their timing, each with the gate
    marker it falls under: `Terra Nauvis teams ore:` (one per team after PvP's round start: what the start ore pass
    placed) and `Terra Nauvis teams wet:` (no candidate reached the dry bar). Never picks."""
    out, mark = {"ore": [], "wet": []}, None
    for line in text.splitlines():
        m = MARK_RE.search(line)
        if m:
            mark = m.group(1) if m.group(2) == "begin" else None
            continue
        for key, rx in (("ore", ORE_RE), ("wet", WET_RE)):
            m = rx.search(line)
            if m:
                kv = dict(t.split("=", 1) for t in m.group(1).split() if "=" in t)
                kv["_mark"] = mark
                out[key].append(kv)
    return out


def server(ms, save, out, port, timeout):
    """A loopback server on `save` until fh.py's timeout stops it (exit=timeout is expected)."""
    wd = WS / "test-instance" / "instances" / INSTANCE / "write-data" / "saves"
    wd.mkdir(parents=True, exist_ok=True)
    out.mkdir(parents=True, exist_ok=True)
    ss = out / "server-settings.json"
    ss.write_text(json.dumps(SERVER_SETTINGS), encoding="utf-8")
    line, _ = fh_ok(["run", "--instance", INSTANCE, "--modset", ms, "--out", out / "server", "--timeout", timeout,
                     "--", "--start-server", Path(save).resolve(), "--server-settings", ss.resolve(), "--port", port,
                     "--bind", "127.0.0.1"], timeout=timeout + 120, allow_timeout=True)
    return line, wd


def take_server_save(wd, name, dest, since):
    f = wd / f"{name}.zip"
    if not f.exists() or f.stat().st_mtime < since:
        raise GateError(f"server save {f} missing or stale")
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(f, dest)
    return dest


def bench_checksums(run):
    j = json.loads((Path(run) / "run.json").read_text(encoding="utf-8"))
    return j.get("bench_checksums") or []


def rows_equal(a, b):
    """Tile-by-tile comparison of two probe tile dumps (palette-coded rows over the same square)."""
    if a["size"] != b["size"] or a["x0"] != b["x0"] or a["y0"] != b["y0"]:
        return {"error": "different squares"}
    pa, pb = a["palette"], b["palette"]
    alpha = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&()*+,-./:<=>?@[]^_{|}~"
    na = {alpha[i]: n for i, n in enumerate(pa)}
    nb = {alpha[i]: n for i, n in enumerate(pb)}
    water = re.compile(r"water|deepwater")
    diff, wl, samples, border = 0, 0, [], 0
    for j, (ra, rb) in enumerate(zip(a["rows"], b["rows"])):
        for i, (ca, cb) in enumerate(zip(ra, rb)):
            ta, tb = na[ca], nb[cb]
            if ta != tb:
                diff += 1
                x, y = a["x0"] + i, a["y0"] + j
                on_border = x % 32 in (0, 31) or y % 32 in (0, 31)
                border += on_border
                if len(samples) < 40:
                    samples.append([x, y, ta, tb])
                if bool(water.search(ta)) != bool(water.search(tb)):
                    wl += 1
    return {"differ": diff, "water_land_differ": wl, "compared": a["size"] * a["size"], "on_chunk_border": border,
            "samples": samples}


def finish(gate, out, rows, meas, extra=""):
    fails = [r for r in rows if r["status"] == "fail"]
    nas = [r for r in rows if r["status"] == "n/a"]
    doc = {"gate": gate, "rows": rows, "measurements": meas, "ws": str(WS)}
    (out / f"{gate}.json").write_text(json.dumps(doc, indent=1, default=str), encoding="utf-8")
    status = "ok" if not fails else "fail"
    print(f"RESULT {gate} {status} rows={len(rows)} failed={len(fails)} na={len(nas)} {extra}out={out}")
    for r in fails[:60]:
        print(f"  FAIL {r['row']}: {r['detail']}")
    for r in nas[:20]:
        print(f"  N/A  {r['row']}: {r['detail']}")
    return 0 if not fails else 1


def row(rows, name, ok, detail):
    status = "n/a" if ok is None else ("ok" if ok else "fail")
    rows.append({"row": name, "status": status, "detail": detail})


def new_out(path):
    out = Path(path).resolve()
    if out.exists() and any(out.iterdir()):
        sys.exit(f"RESULT fail --out {out} is not new")
    out.mkdir(parents=True, exist_ok=True)
    return out


def default_settings(**kw):
    s = {"scale": "6", "city": {}, "exact_coast": True, "markers": False}
    s.update(kw)
    return s


# ------------------------------------------------------------------------------------------------ surfaces

RING_2400 = [{"x": -2400, "y": 0}, {"x": 2400, "y": 0}]


def gate1(z, out, args):
    rows, meas = [], {"zip": z["sha"], "surfaces": {}, "stripped": {}}
    for sa in (False, True):
        for ec in (True, False):
            tag = f"{'sa' if sa else 'base'}-{'econ' if ec else 'ecoff'}"
            say(f"gate1 surface {tag}")
            s = default_settings(city={"atlantic": "prague"}, exact_coast=ec)
            run = out / f"surface-{tag}"
            run.mkdir(parents=True)
            mgs, pen, _ = world_mgs(z, sa, s, "atlantic", run, "atlantic-6-prague")
            spec = {"label": "g1", "mode": "surface", "ring": RING_2400, "r": 6}
            ms = run_modset("g1", z, sa, s, [z["path"], stage_probe(run, "tnp-tc-surface-probe", spec)])
            sc = scenario(ms, mgs, 1000, 8, run / "run")
            j = script_out(run / "run", "tnp-tc-surface-probe").get("g1")
            if not j:
                raise GateError(f"gate1 {tag}: no probe output")
            lines = team_lines(logs_of(run / "run"))
            meas["surfaces"][tag] = {"run": sc, "probe": j, "team_lines": lines}
            nv, tc, tca, lob = j["nauvis"], j["tc_after"], j["tc_at_create"], j["lobby_after"]
            kept = tc["tn_keys"] == nv["tn_keys"] and tc.get("geo") is not None
            row(rows, f"{tag} Earth keys kept", kept,
                f"TC surface {tc['tn_keys']} tn keys after (at creation {tca['tn_keys']}), Nauvis {nv['tn_keys']}, "
                f"tn_geo {tc.get('geo')}, planet {tc.get('planet')}")
            cmp_ = j["compare"]
            row(rows, f"{tag} tiles equal to Nauvis", cmp_["differ"] == 0,
                f"{cmp_['differ']} of {cmp_['compared']} tiles differ ({cmp_['water_land_differ']} water against land), "
                f"city Nauvis {nv.get('city')} TC {tc.get('city')}")
            if sa:
                row(rows, f"{tag} planet association", tc.get("planet") == "tcx_nauvis", f"planet {tc.get('planet')}")
            van = lobby_reference(sa)
            text = logs_of(run / "run")
            lob_lines = [l for l in lines if l.get("surface") == "Lobby"]
            named = [l.strip()[-160:] for l in text.splitlines()
                     if "Terra Nauvis" in l and re.search(r"Lobby", l)]
            same = lob.get("pen") == van.get("pen") and lob.get("width") == van.get("width") and                 lob.get("height") == van.get("height")
            row(rows, f"{tag} partial-table surface untouched", same and not named,
                f"Lobby property_expression_names {len(lob.get('pen') or {})} entries, equal to a base-game world's "
                f"Lobby made the same way: {lob.get('pen') == van.get('pen')}, size {lob.get('width')} x "
                f"{lob.get('height')} (base game {van.get('width')} x {van.get('height')}), Terra Nauvis log lines "
                f"naming it {named[:2]}, teams lines {len(lob_lines)}")
            tcl = [l for l in lines if l.get("surface") == "game_surface"]
            row(rows, f"{tag} service line for the TC surface", None if not lines else len(tcl) == 1,
                NA if not lines else f"{len(tcl)} lines: {tcl[:1]}")
    gate1_stripped(z, out, rows, meas)
    return finish("gate1", out, rows, meas)


def lobby_reference(sa):
    """The Lobby that the probe's partial table gives in a base-game world without Terra Nauvis (cached)."""
    d = CACHE / "lobby" / ("sa" if sa else "base")
    f = d / "lobby.json"
    if f.exists():
        return json.loads(f.read_text(encoding="utf-8"))
    d.mkdir(parents=True, exist_ok=True)
    spec = {"label": "g1", "mode": "surface", "ring": RING_2400, "r": 1}
    ms = f"{PREFIX}-g1van{'-sa' if sa else ''}{MS_TAG}"
    modset(ms, [stage_probe(d, "tnp-tc-surface-probe", spec)], sa)
    scenario(ms, None, 1000, 8, d / "run")
    j = script_out(d / "run", "tnp-tc-surface-probe").get("g1")
    if not j:
        raise GateError("gate1 lobby reference: no probe output")
    lob = j["lobby_after"]
    f.write_text(json.dumps(lob, indent=1), encoding="utf-8")
    return lob


def stripped_save():
    """A 1.2.0 save holding a stripped Team Competition surface with generated chunks (made once, cached)."""
    z0 = take_zip(RELEASED)
    d = CACHE / "stripped" / z0["sha8"]
    save = d / "stripped.zip"
    if save.exists():
        return save, json.loads((d / "made.json").read_text(encoding="utf-8"))
    d.mkdir(parents=True, exist_ok=True)
    s = default_settings(city={"atlantic": "prague"})
    mgs, _, _ = world_mgs(z0, False, s, "atlantic", d, "atlantic-6-prague")
    spec = {"label": "make", "mode": "make_stripped", "ring": RING_2400, "save": f"{PREFIX}-stripped"}
    ms = run_modset("g1mk", z0, False, s, [z0["path"], stage_probe(d, "tnp-tc-surface-probe", spec)])
    created = d / "created.zip"
    fh_ok(["run", "--instance", INSTANCE, "--modset", ms, "--out", d / "create", "--", "--create", created,
           "--map-gen-seed", 1000, "--map-gen-settings", mgs])
    since = time.time()
    server(ms, created, d / "srv", 34531, 75)
    take_server_save(WS / "test-instance" / "instances" / INSTANCE / "write-data" / "saves", f"{PREFIX}-stripped",
                     save, since)
    made = {"save": str(save), "sha256": sha256(save), "zip": z0["sha"],
            "server_log": logs_of(d / "srv" / "server")[-3000:]}
    (d / "made.json").write_text(json.dumps(made, indent=1), encoding="utf-8")
    return save, made


def load_stripped(z, save, out, label):
    s = default_settings(city={"atlantic": "prague"})
    run = out / label
    run.mkdir(parents=True)
    spec = {"label": "load", "mode": "load_stripped", "r": 8}
    ms = run_modset("g1ld", z, False, s, [z["path"], stage_probe(run, "tnp-tc-surface-probe", spec)])
    sc = scenario(ms, None, None, 6, run / "run", save=save)
    j = script_out(run / "run", "tnp-tc-surface-probe").get("load")
    if not j:
        raise GateError(f"gate1 {label}: no probe output")
    return sc, j, team_lines(logs_of(run / "run"))


def gate1_stripped(z, out, rows, meas):
    say("gate1 stripped save")
    save, made = stripped_save()
    z0 = take_zip(RELEASED)
    ref_dir = CACHE / "stripped" / z0["sha8"] / "ref"
    ref_f = ref_dir / "ref.json"
    if ref_f.exists():
        ref = json.loads(ref_f.read_text(encoding="utf-8"))
    else:
        ref_dir.mkdir(parents=True, exist_ok=True)
        sc0, j0, _ = load_stripped(z0, save, ref_dir, "load-120")
        ref = {"run": sc0, "probe": j0}
        ref_f.write_text(json.dumps(ref), encoding="utf-8")
    sc, j, lines = load_stripped(z, save, out, "load-stripped")
    cmp_ = rows_equal(ref["probe"]["tiles"], j["tiles"])
    found, ref_found = j["found"], ref["probe"]["found"]
    meas["stripped"] = {"made": made, "ref_run": ref["run"], "run": sc, "found": found, "after": j["after"],
                        "compare": cmp_, "entities": j["entities"], "ref_entities": ref["probe"]["entities"],
                        "team_lines": lines}
    row(rows, "stripped save: surface as saved", found["tn_keys"] == ref_found["tn_keys"] and
        j["after"]["tn_keys"] == found["tn_keys"],
        f"tn keys found {found['tn_keys']} (1.2.0 load {ref_found['tn_keys']}), after new chunks "
        f"{j['after']['tn_keys']}, generated chunks at load {found['generated_chunks']}")
    row(rows, "stripped save: next chunks unchanged", cmp_.get("differ") == 0 and
        j["entities"] == ref["probe"]["entities"],
        f"{cmp_.get('differ')} of {cmp_.get('compared')} tiles differ from the same save loaded by 1.2.0, entity "
        f"counts equal {j['entities'] == ref['probe']['entities']}")
    row(rows, "stripped save: no service line", not lines, f"{len(lines)} teams lines")


# ------------------------------------------------------------------------------------------------ city service

G2_RINGS = [320, 1200, 2400, 4800]
G2_COUNTS = [2, 4, 8]
G2_D = {"atlantic": [(2400, 2), (2400, 4)], "olde_world": [(2400, 2), (2400, 4)], "europe": [(1200, 2)]}
G2_C = (2400, 2)
G2_C_SEEDS = [2003 + 7919 * i for i in range(20)]


def gate2_cases(mk, writeback):
    cases = []
    dset = set(G2_D[mk])
    for ring in G2_RINGS:
        for n in G2_COUNTS:
            d = (ring, n) in dset
            cases.append({"name": f"b-{ring}-{n}", "ring": ring, "teams": n, "seed": "nauvis", "generate": d,
                          "measure": d, "writeback": writeback})
    for i, sd in enumerate(G2_C_SEEDS):
        cases.append({"name": f"c-{i + 1:02d}", "ring": G2_C[0], "teams": G2_C[1], "seed": sd, "writeback": writeback})
    cases.append({"name": "c-01-again", "ring": G2_C[0], "teams": G2_C[1], "seed": G2_C_SEEDS[0],
                  "writeback": writeback})
    return cases


def gate2(z, out, args):
    rows, meas = [], {"zip": z["sha"], "maps": {}, "writeback": args.writeback}
    maps = args.maps.split(",") if args.maps else ["europe", "atlantic", "olde_world"]
    for mk in maps:
        say(f"gate2 {mk}")
        s = default_settings()
        run = out / mk
        run.mkdir(parents=True)
        mgs, pen, dump = world_mgs(z, False, s, mk, run, f"{mk}-6")
        old_run = reused(args, out, mk, z)
        if old_run:
            run, sc = old_run, {"reused": str(old_run / "run")}
        else:
            fit_spec = {"label": "fit", "runs": [{"preset": PRESET[mk], "scale": 6}]}
            tc_spec = {"label": "tc", "tick": 3, "cases": gate2_cases(mk, args.writeback)}
            ms = run_modset("g2", z, False, s, [z["path"], stage_probe(run, "tnp-city-fit3-probe", fit_spec),
                                                stage_probe(run, "tnp-tc-start-probe", tc_spec)])
            sc = scenario(ms, mgs, 1000, 60, run / "run")
        fit = script_out(run / "run", "tnp-city-fit3-probe").get("fit")
        tc = script_out(run / "run", "tnp-tc-start-probe")
        if not fit or "tc-done" not in tc:
            raise GateError(f"gate2 {mk}: probe output missing ({list(tc)[:5]})")
        lines = team_lines(logs_of(run / "run"))
        by_surface = {}
        for l in lines:
            by_surface.setdefault(l.get("surface"), []).append(l)
        allowed = dump["allowed"][mk]
        fr = fit["runs"][0]
        num = {c["name"]: c["n"] for c in fr["cities"]}
        fitting = {(int(d), int(n)): sorted(num[x] for x in lst) for d, per in fr["tc_fit"].items()
                   for n, lst in per.items()}
        meas["maps"][mk] = {"run": sc, "fit3": {f"{d}-{n}": v for (d, n), v in fitting.items()},
                            "cases": {k: v for k, v in tc.items() if k != "tc-done"},
                            "team_lines": lines}
        gate2_rows(mk, rows, tc, by_surface, fitting, allowed, lines)
    return finish("gate2", out, rows, meas)


def city_number(c):
    """The city a surface holds: its city key's number (a string or a number in the readback), else, for the
    setting's random (0), the city the noise resolves at the origin."""
    c = c or {}
    try:
        v = int(float(c.get("key_value")))
    except (TypeError, ValueError):
        v = 0
    return v if v != 0 else c.get("resolved")


def city_num(case):
    return city_number(case.get("city"))


def gate2_rows(mk, rows, tc, by_surface, fitting, allowed, lines):
    label = MAP_LABEL[mk]
    for ring in G2_RINGS:
        for n in G2_COUNTS:
            name = f"b-{ring}-{n}"
            case = tc.get(f"tc-{name}")
            want = fitting.get((ring, n), [])
            ls = by_surface.get(name, [])
            if not lines:
                row(rows, f"2b {label} 6 ring {ring} teams {n}", None,
                    f"{NA} (fit3 lists {len(want)} cities, the surface holds {case['city'].get('tn_keys')} tn keys, "
                    f"city {city_num(case)})")
                continue
            if len(ls) != 1:
                row(rows, f"2b {label} 6 ring {ring} teams {n}", False, f"{len(ls)} teams lines for surface {name}")
                continue
            l = ls[0]
            got = int(l.get("city", -1))
            on_surface = city_num(case)
            if l.get("result") == "nofit":
                ok = not want and "nofit_text" in l
                det = f"nofit, fit3 lists {len(want)}: {want[:6]}, printed line {'yes' if 'nofit_text' in l else 'no'}"
            else:
                solid = all(sl["solid"] for sl in case["slots"])
                ok = got in want and on_surface == got and solid
                det = (f"city {got} ({l.get('name')}), on the surface {on_surface}, in fit3's {len(want)}: "
                       f"{got in want}, every slot solid on the surface itself: {solid}, fitting={l.get('fitting')} "
                       f"tested={l.get('tested')}")
            row(rows, f"2b {label} 6 ring {ring} teams {n}", ok, det)
    c_cases = [tc.get(f"tc-c-{i + 1:02d}") for i in range(len(G2_C_SEEDS))]
    again = tc.get("tc-c-01-again")
    count = len(fitting.get(G2_C, []))
    if not lines:
        cities = sorted({city_num(c) for c in c_cases if c})
        row(rows, f"2c {label} 6 same seed twice", None, f"{NA} (surface cities {city_num(c_cases[0])} and "
            f"{city_num(again)})")
        row(rows, f"2c {label} 6 twenty seeds", None, f"{NA} (surface cities {cities})")
    else:
        l1 = by_surface.get("c-01", [{}])[0]
        l2 = by_surface.get("c-01-again", [{}])[0]
        same = city_num(c_cases[0]) == city_num(again) and l1.get("city") == l2.get("city") and l1.get("city")
        row(rows, f"2c {label} 6 same seed twice", bool(same),
            f"seed {G2_C_SEEDS[0]}: cities {l1.get('city')} and {l2.get('city')} logged, {city_num(c_cases[0])} and "
            f"{city_num(again)} on the surfaces")
        logged = [by_surface.get(f"c-{i + 1:02d}", [{}])[0].get("city") for i in range(len(G2_C_SEEDS))]
        distinct = sorted({int(x) for x in logged if x is not None})
        need = min(5, count)
        row(rows, f"2c {label} 6 twenty seeds", len(distinct) >= need,
            f"{len(distinct)} different cities over 20 seeds at ring {G2_C[0]} with {G2_C[1]} teams (need {need}, "
            f"fit3 lists {count}): {distinct}")
    for ring, n in G2_D[mk]:
        case = tc.get(f"tc-b-{ring}-{n}")
        earth = (case["city"].get("tn_keys") or 0) >= case["default_tn_keys"] and case["city"].get("geo") is not None
        row(rows, f"2d {label} 6 ring {ring} teams {n}: Earth map", earth,
            f"surface tn keys {case['city'].get('tn_keys')} of the defaults' {case['default_tn_keys']}, tn_geo "
            f"{case['city'].get('geo')}, distance {case['city'].get('distance')}")
        for sl in case["slots"]:
            miss = sl.get("ore_missing") or []
            ok = sl["solid"] and sl["spawners_512"] <= 60 and not miss
            row(rows, f"2d {label} 6 ring {ring} teams {n} slot {sl['slot']}", ok,
                f"spot {sl['spot']['x']},{sl['spot']['y']} solid {sl['solid']} dry64 {sl['dry_64']:.3f} tile "
                f"{sl['tile']}, spawners512 {sl['spawners_512']} (nearest {sl['nearest_spawner']}), worms512 "
                f"{sl['worms_512']}, ore256 {fmt_ore(sl['ore_256'])}, missing {miss}")


def fmt_ore(o):
    return ", ".join(f"{k} {v / 1e6:.2f}M" for k, v in sorted(o.items())) or "none"


# ------------------------------------------------------------------------------------------------ PvP rounds

G3_WORLDS = [("atlantic", "1"), ("atlantic", "6"), ("atlantic", "24"), ("olde_world", "6"), ("olde_world", "12"),
             ("europe", "1"), ("europe", "6")]
G3_SEEDS = [1000, 1002, 1004, 1006, 1008]


def g3_rounds(counts, seeds):
    rounds = []
    for n in counts:
        for sd in seeds:
            rounds.append({"teams": n, "seed": sd, "kind": "first" if not rounds else "reroll"})
        rounds.append({"teams": n, "seed": seeds[0], "kind": "restart"})
    return rounds


def gate3(z, out, args):
    rows, meas = [], {"zip": z["sha"], "worlds": {}, "b3": []}
    worlds = G3_WORLDS
    if args.worlds:
        worlds = [tuple(w.split(":")) for w in args.worlds.split(",")]
    counts = [int(c) for c in args.counts.split(",")] if args.counts else [2, 4, 8]
    seeds = [int(c) for c in args.seeds.split(",")] if args.seeds else G3_SEEDS
    for mk, scale in worlds:
        tag = f"{mk}-{scale}"
        say(f"gate3 {tag}")
        s = default_settings(scale=scale)
        rounds = g3_rounds(counts, seeds)
        res = g3_world(z, out / tag, s, mk, rounds, "g3", reused(args, out, tag, z))
        meas["worlds"][tag] = res
        g3_rows(rows, meas, f"{MAP_LABEL[mk]} {scale}", res, rounds)
    if not args.no_fixed:
        say("gate3 fixed city: Atlantic 6 London, 8 teams")
        s = default_settings(city={"atlantic": "london"})
        rounds = [{"teams": 8, "seed": 1000, "kind": "first"}, {"teams": 8, "seed": 1000, "kind": "restart"}]
        res = g3_world(z, out / "atlantic-6-london", s, "atlantic", rounds, "g3", reused(args, out, "atlantic-6-london", z))
        meas["worlds"]["atlantic-6-london"] = res
        g3_rows(rows, meas, "Atlantic 6 London (fixed)", res, rounds, fixed=True)
    meas["b3_missing"] = [t for t in meas["b3"] if t["missing"]]
    meas["ore_lines"] = {w: m.get("ore_lines") for w, m in meas["worlds"].items()}
    meas["wet_lines"] = {w: m.get("wet_lines") for w, m in meas["worlds"].items()}
    nwet = sum(len(v or []) for v in meas["wet_lines"].values())
    row(rows, "3 wet lines", None if nwet else True,
        f"{nwet} `Terra Nauvis teams wet:` lines in the matrix: {[(w, v) for w, v in meas['wet_lines'].items() if v]}")
    return finish("gate3", out, rows, meas, f"b3_teams={len(meas['b3'])} b3_missing={len(meas['b3_missing'])} ")


def g3_world(z, run, s, mk, rounds, gate, old_run=None):
    run.mkdir(parents=True)
    mgs, pen, _ = world_mgs(z, False, s, mk, run, "world")
    if old_run:
        run, sc = old_run, {"reused": str(old_run / "run")}
    else:
        spec = {"label": "g3", "rounds": rounds, "start_tick": 3, "measure": True, "wait_ticks": 600}
        ms = run_modset(gate, z, False, s, [z["path"], stage_probe(run, "tnp-pvp-probe", spec)])
        sc = scenario(ms, mgs, 1000, 60 * len(rounds) + 120, run / "run")
    j = script_out(run / "run", "tnp-pvp-probe")
    text = logs_of(run / "run")
    side = side_lines(text)
    return {"run": sc, "rounds": {k: v for k, v in j.items() if k != "g3-done"}, "done": j.get("g3-done"),
            "team_lines": team_lines(text), "ore_lines": side["ore"], "wet_lines": side["wet"],
            "distance_key": pen.get("distance")}


def pair_dists(pts):
    out = []
    for i in range(len(pts)):
        for k in range(i + 1, len(pts)):
            out.append(math.hypot(pts[i]["x"] - pts[k]["x"], pts[i]["y"] - pts[k]["y"]))
    return sorted(out)


def g3_rows(rows, meas, label, res, rounds, fixed=False):
    def per_round(lines):
        out = {}
        for l in lines or []:
            m = re.match(r"round (\d+)", l.get("_mark") or "")
            if m:
                out.setdefault(int(m.group(1)), []).append(l)
        return out

    by_round = per_round(res["team_lines"])
    ore_by_round = per_round(res.get("ore_lines"))
    wet_by_round = per_round(res.get("wet_lines"))
    any_line = bool(res["team_lines"])
    seen = {}
    for k, r in enumerate(rounds, 1):
        rr = res["rounds"].get(f"g3-r{k}")
        name = f"3 {label} teams {r['teams']} seed {r['seed']}{' again' if r['kind'] == 'restart' else ''}"
        if not rr or rr.get("timeout"):
            row(rows, name, False, f"no round result ({'timeout' if rr else 'missing'})")
            continue
        teams = rr["teams"]
        lines = by_round.get(k, [])
        line = lines[0] if lines else None
        # the fixed-city world is judged by the service's line: with nofit its teams stand where
        # the best turn left them, so their rows are shown but not judged
        judged = not (fixed and line and line.get("result") == "nofit")
        ores = ore_by_round.get(k, [])
        team_ok = []
        for t in teams:
            miss = t.get("ore_missing") or []
            placed = [o.get("placed") for o in ores if o.get("force") == t["name"]]
            meas["b3"].append({"world": label, "teams": r["teams"], "seed": r["seed"], "kind": r["kind"],
                               "team": t["k"], "spawn": t["spawn"], "ore_256": t.get("ore_256"), "missing": miss,
                               "spawners_512": t.get("spawners_512"), "dry_64": t.get("dry_64"),
                               "placed": placed[0] if placed else None, "ore_lines": len(placed),
                               "result": line.get("result") if line else None})
            moat_ok = (not t["moat"].get("on")) or t["moat"]["have"] == t["moat"]["want"]
            ok = t["solid"] and t["dry_64"] >= 0.9 and moat_ok and t["spawners_512"] <= 60 and not miss
            team_ok.append(ok)
            row(rows, f"{name} team {t['k']}", ok if judged else None,
                ("" if judged else "not judged, the fixed city logged nofit: ") + f"spawn {t['spawn']['x']:.0f},{t['spawn']['y']:.0f} solid {t['solid']} dry64 {t['dry_64']:.3f} tile "
                f"{t['tile']}, moat {t['moat'].get('have')}/{t['moat'].get('want')}, spawners512 {t['spawners_512']} "
                f"(nearest {t['nearest_spawner']}), ore256 {fmt_ore(t['ore_256'])}, missing {miss}, placed by the "
                f"start ore pass {placed[0] if placed else 'no line'}")
        if line:
            # one ore line per team after PvP's round start, every round the service handled
            names = sorted(o.get("force") for o in ores)
            want = sorted(t["name"] for t in teams)
            row(rows, f"{name} team ore lines", names == want,
                f"{len(ores)} lines for {len(teams)} teams: {[(o.get('force'), o.get('placed')) for o in ores]}")
        wets = wet_by_round.get(k, [])
        if wets:
            fit = bool(line) and line.get("result") == "fit"
            row(rows, f"{name} wet line", (not fit) or all(team_ok),
                f"{wets}: in a {'fitting' if fit else 'nofit'} round, team rows {'all pass' if all(team_ok) else 'fail'}")
        sp = [t["spawn"] for t in teams]
        cx = sum(p["x"] for p in sp) / len(sp)
        cy = sum(p["y"] for p in sp) / len(sp)
        row(rows, f"{name} centre", math.hypot(cx, cy) <= 32,
            f"mean of the team spawns {cx:.0f},{cy:.0f} ({math.hypot(cx, cy):.0f} tiles from the origin), PvP's own "
            f"offset {rr.get('spawn_offset')}")
        planned = rr.get("planned") or []
        da, dp = pair_dists(sp), pair_dists(planned)
        turn = int(line.get("turn", 0)) if line else 0
        tol = 0.5 if turn == 0 else 46
        worst = max((abs(a - b) for a, b in zip(da, dp)), default=0)
        row(rows, f"{name} pairwise distances", len(da) == len(dp) and worst <= tol,
            f"largest difference from PvP's own {worst:.1f} tiles (turn {turn}, tolerance {tol})")
        if not any_line:
            row(rows, f"{name} service line", None, NA)
        else:
            ok = len(lines) == 1 and line.get("source") == "pvp"
            row(rows, f"{name} service line", ok, f"{len(lines)} lines in the round: "
                f"{[{k2: v for k2, v in l.items() if k2 in ('city', 'name', 'result', 'turn', 'shift', 'fitting')} for l in lines]}")
            if fixed:
                fitok = line.get("result") == "fit" or (line.get("result") == "nofit" and "nofit_text" in line)
                row(rows, f"{name} fixed city fits by a turn or prints its line", fitok,
                    f"result {line.get('result')} turn {line.get('turn')} city {line.get('name')}"
                    f"{' printed: ' + line['nofit_text'] if 'nofit_text' in line else ''}")
        key = (r["teams"], r["seed"])
        city = city_number(rr["city"])
        if key in seen:
            k0, city0, sp0, turn0 = seen[key]
            same = city == city0 and sp == sp0 and turn == turn0
            row(rows, f"{name} same seed twice", same,
                f"round {k0} and {k}: city {city0} and {city}, turn {turn0} and {turn}, spawns equal {sp == sp0}")
        else:
            seen[key] = (k, city, sp, turn)


# ------------------------------------------------------------------------------------------------ city state

def gate4(z, out, args):
    rows, meas = [], {"zip": z["sha"]}
    s = default_settings(markers=True)
    bfz = None
    # the PvP round after a city change
    run = out / "pvp"
    run.mkdir(parents=True)
    bf = stage_bf_copy(run, z)
    mgs, pen, dump = world_mgs(z, False, s, "atlantic", run, "atlantic-6")
    spec = {"label": "g4", "rounds": [{"teams": 2, "seed": 1000, "kind": "first"}], "start_tick": 3,
            "measure": False, "until_city_change": 6, "origin": {"r": 6}, "origin_first": True, "wait_ticks": 600}
    ms = run_modset("g4p", z, False, s, [bf, stage_probe(run, "tnp-pvp-probe", spec)])
    sc = scenario(ms, mgs, 1000, 600, run / "run")
    j = script_out(run / "run", "tnp-pvp-probe")
    rounds = [v for k, v in sorted(j.items()) if re.fullmatch(r"g4-r\d+", k)]
    first = next((r for r in rounds if r.get("k") == 1 and r.get("origin")), None)
    changed = next((r for r in rounds if r.get("k", 1) > 1 and r.get("origin")), None)
    lines = team_lines(logs_of(run / "run"))
    meas["pvp"] = {"run": sc, "rounds": [{k: v for k, v in r.items() if k != "origin"} for r in rounds],
                   "team_lines": lines}
    # the Team Competition surface
    run_t = out / "tc"
    run_t.mkdir(parents=True)
    bf_t = stage_bf_copy(run_t, z)
    spec_t = {"label": "g4", "tick": 3, "cases": [{"name": "game_surface", "ring": 2400, "teams": 2, "seed": 1006,
                                                    "generate": True, "origin": 6}]}
    ms_t = run_modset("g4t", z, False, s, [bf_t, stage_probe(run_t, "tnp-tc-start-probe", spec_t)])
    sc_t = scenario(ms_t, mgs, 1000, 12, run_t / "run")
    jt = script_out(run_t / "run", "tnp-tc-start-probe").get("g4-game_surface")
    meas["tc"] = {"run": sc_t, "case": {k: v for k, v in (jt or {}).items() if k != "origin"},
                  "team_lines": team_lines(logs_of(run_t / "run"))}
    allowed = dump["allowed"]["atlantic"]
    cases = []

    def team_spawns(r):
        return [t["spawn"] for t in sorted(r.get("teams") or [], key=lambda t: t["k"])]

    if first:
        cases.append(("control: PvP first round, no city change", first["origin"], first["seed"], first["city"],
                      first.get("starting_points"), team_spawns(first)))
    if changed:
        cases.append(("PvP round after a city change", changed["origin"], changed["seed"], changed["city"],
                      changed.get("starting_points"), team_spawns(changed)))
    else:
        row(rows, "4 PvP round after a city change", False,
            f"no round changed the city in {len(rounds)} rounds: {[r.get('city') for r in rounds]}")
    if jt and jt.get("origin"):
        if (jt["city"].get("tn_keys") or 0) == 0 or jt["city"].get("map") is None:
            row(rows, "4 TC surface", None, f"n/a: the TC surface holds no Earth keys ({jt['city']})")
        else:
            cases.append(("TC surface", jt["origin"], jt["seed"], jt["city"], jt.get("starting_points"), None))
    for name, rep, seed, city, starts, spawns in cases:
        num = city_number(city)
        cname = allowed[int(num)] if num is not None and 0 < int(num) < len(allowed) else None
        pend = rep.get("pending")
        ok_p = isinstance(pend, dict) and pend.get("pending") == 0 and pend.get("chunks", 0) > 0
        row(rows, f"4 {name}: band-fix pending", ok_p, f"{pend}")
        if not cname:
            row(rows, f"4 {name}: equal to a single-player world", False, f"city {city} not resolved")
            continue
        # the reference: a single-player world with that city, that seed and the surface's own starting points
        # (all of them: with tn_distance_v2 the start terms follow every start, so a world with one start cannot match)
        ref = g4_ref(z, out, seed, cname, starts, "origin", None)
        cmp_ = rows_equal(ref["tiles"], rep["tiles"])
        row(rows, f"4 {name}: water against land against a single-player world", cmp_.get("water_land_differ") == 0,
            f"city {cname} seed {seed}, starting points {starts}: {cmp_.get('water_land_differ')} tiles water against "
            f"land")
        row(rows, f"4 {name}: equal to a single-player world", cmp_.get("differ") == 0,
            f"city {cname} seed {seed}: {cmp_.get('differ')} of {cmp_.get('compared')} tiles differ "
            f"({cmp_.get('on_chunk_border')} on chunk borders), first {cmp_.get('samples', [])[:6]}, the reference "
            f"world's own pending {ref.get('pending')}")
        entry = {"city": cname, "seed": seed, "starts": starts, "compare": cmp_, "ref_pending": ref.get("pending"),
                 "pending": pend}
        if spawns:
            # the generation-order control: the same reference with its chunks generated in
            # PvP's order (each team start first, the way PvP requests them, then the origin square)
            ref_p = g4_ref(z, out, seed, cname, starts, "pvp", spawns)
            self_cmp = rows_equal(ref["tiles"], ref_p["tiles"])
            round_cmp = rows_equal(ref_p["tiles"], rep["tiles"])
            row(rows, f"4 {name}: control, the reference in two chunk orders", None,
                f"origin first against team starts first: {self_cmp.get('differ')} tiles differ "
                f"({self_cmp.get('water_land_differ')} water against land, {self_cmp.get('on_chunk_border')} on chunk "
                f"borders), first {self_cmp.get('samples', [])[:6]}")
            row(rows, f"4 {name}: control, the round against the reference made in PvP's order",
                round_cmp.get("differ") == 0,
                f"{round_cmp.get('differ')} tiles differ ({round_cmp.get('water_land_differ')} water against land), "
                f"first {round_cmp.get('samples', [])[:6]}")
            entry.update({"ref_pvp_order_pending": ref_p.get("pending"), "ref_orders": self_cmp,
                          "round_vs_pvp_order": round_cmp})
        mk = [m for m in rep["markers"] if m.get("x") is not None and math.hypot(m["x"], m["y"]) <= 64]
        want_name = cname.replace("-", " ").lower()
        own = [m for m in mk if str(m["text"]).lower() == want_name]
        row(rows, f"4 {name}: markers for its own city", bool(own),
            f"{len(rep['markers'])} markers on the surface, within 64 tiles of the origin {mk[:3]}, want {cname}")
        entry["markers_near_origin"] = mk
        meas.setdefault("compare", {})[name] = entry
    meas["pvp_lines"] = lines
    return finish("gate4", out, rows, meas)


def g4control(z, out, args):
    """Controls for the tiles the city state check still finds changed: the round after the city change made again
    with one PvP setting off (the moat, the map centre reveal and its charting), each compared with the reference
    made in PvP's order by an earlier gate4 run (--ref-from)."""
    rows, meas = [], {"zip": z["sha"], "controls": {}}
    src = Path(args.ref_from).resolve()
    old = json.loads((src / "gate4.json").read_text(encoding="utf-8"))
    entry = old["measurements"]["compare"]["PvP round after a city change"]
    refdir = next(d for d in src.iterdir() if d.name.startswith(f"ref-{entry['city']}-{entry['seed']}-pvp-"))
    ref = script_out(refdir / "run", "tnp-tc-start-probe")["ref-ref"]
    s = default_settings(markers=True)
    only = set(args.only.split(",")) if getattr(args, "only", None) else None

    def want(label):
        return only is None or label in only

    spawns = [t["spawn"] for t in sorted(
        (script_out(src / "pvp" / "run", "tnp-pvp-probe").get("g4-r2") or {}).get("teams") or [], key=lambda t: t["k"])]
    round_tiles = (script_out(src / "pvp" / "run", "tnp-pvp-probe").get("g4-r2") or {}).get("origin", {}).get("tiles")
    for label, cfg in (("moat-off", {"team_moat": False}), ("reveal-off", {"reveal_map_center": False}),
                       ("both-off", {"team_moat": False, "reveal_map_center": False})):
        if not want(label):
            continue
        run = out / label
        run.mkdir(parents=True)
        mgs, _, _ = world_mgs(z, False, s, "atlantic", run, "atlantic-6")
        spec = {"label": "g4c", "rounds": [{"teams": 2, "seed": 1000, "kind": "first"},
                                            {"teams": 2, "seed": entry["seed"], "kind": "reroll"}],
                "start_tick": 3, "measure": False, "origin": {"r": 6}, "game_config": cfg, "wait_ticks": 600}
        ms = run_modset("g4c", z, False, s, [stage_bf_copy(run, z), stage_probe(run, "tnp-pvp-probe", spec)])
        sc = scenario(ms, mgs, 1000, 300, run / "run")
        r2 = script_out(run / "run", "tnp-pvp-probe").get("g4c-r2") or {}
        cmp_ = rows_equal(ref["tiles"], r2["origin"]["tiles"]) if r2.get("origin") else {"error": "no origin"}
        city = city_number(r2.get("city"))
        meas["controls"][label] = {"run": sc, "config": cfg, "city": city, "starts": r2.get("starting_points"),
                                   "compare": cmp_}
        row(rows, f"4 control {label}: the round after the city change against the reference in PvP's order",
            cmp_.get("differ") == 0, f"config {cfg}, city {city}, starts {r2.get('starting_points')}: "
            f"{cmp_.get('differ')} tiles differ ({cmp_.get('water_land_differ')} water against land), first "
            f"{cmp_.get('samples', [])[:6]}")
    # the same reference under the PvP world's own startup settings (spawn city Random), with Chengdu's preset keys in
    # its map gen settings: tells a startup-setting difference from one in the way the round wrote its keys
    if want("random-setting"):
        rnd = g4_ref(z, out, entry["seed"], entry["city"], entry["starts"], "pvp", spawns,
                     run_settings=default_settings(markers=True), tag_extra="-random-setting")
        c1 = rows_equal(rnd["tiles"], round_tiles)
        c2 = rows_equal(rnd["tiles"], ref["tiles"])
        meas["controls"]["random-setting"] = {"round": c1, "fixed_setting_ref": c2}
        row(rows, "4 control random-setting: the round against a reference run under the Random city setting",
            c1.get("differ") == 0, f"{c1.get('differ')} tiles differ from the round, {c2.get('differ')} from the "
            f"reference run under the fixed Chengdu setting, first {c1.get('samples', [])[:4]} / "
            f"{c2.get('samples', [])[:4]}")
    # the round's own path without PvP: the PvP world (Random city, seed 1000) rewritten at tick 2 with the round's
    # seed, starting points and the city's preset keys, cleared, then generated in PvP's order. Without the city
    # service nothing refreshes the band fix's city offset, so its coast writes follow the world's first city.
    if want("rewrite"):
        cdump = preset_dump(z, False, default_settings(city={"atlantic": entry["city"]}))
        cpen = cdump["presets"][PRESET["atlantic"]]["basic_settings"]["property_expression_names"]
        run = out / "rewrite"
        run.mkdir(parents=True)
        mgs, _, _ = world_mgs(z, False, s, "atlantic", run, "atlantic-6")
        spec = {"label": "rw", "rewrite": {"seed": entry["seed"], "starts": entry["starts"], "pen": cpen},
                "ref": {"r": 6, "tick": 4, "order": "pvp", "teams": spawns}, "cases": []}
        ms = run_modset("g4w", z, False, s, [stage_bf_copy(run, z), stage_probe(run, "tnp-tc-start-probe", spec)])
        scenario(ms, mgs, 1000, 8, run / "run")
        rw = script_out(run / "run", "tnp-tc-start-probe").get("rw-ref") or {}
        c3 = rows_equal(rw["tiles"], round_tiles) if rw.get("tiles") else {"error": "no output"}
        c4 = rows_equal(rw["tiles"], ref["tiles"]) if rw.get("tiles") else {"error": "no output"}
        meas["controls"]["rewrite"] = {"round": c3, "reference": c4, "city": rw.get("city"),
                                       "pending": rw.get("pending")}
        row(rows, "4 control rewrite: the PvP world rewritten and cleared as a round is, without PvP",
            c3.get("differ") == 0, f"{c3.get('differ')} tiles differ from the round "
            f"({c3.get('water_land_differ')} water against land), {c4.get('differ')} from the reference, city "
            f"{rw.get('city')}, pending {rw.get('pending')}, first {c3.get('samples', [])[:4]} / "
            f"{c4.get('samples', [])[:4]}")
    # the engine alone: the same rewrite and clear in a base-game world without Terra Nauvis, against a base-game world
    # made directly at the round's seed with the round's starting points (both generated in PvP's order)
    if want("vanilla"):
        van = {}
        fresh = {"label": "vf", "ref": {"r": 6, "order": "pvp", "teams": spawns}, "cases": []}
        again = {"label": "vw", "rewrite": {"seed": entry["seed"], "starts": entry["starts"], "pen": {}},
                 "ref": {"r": 6, "tick": 4, "order": "pvp", "teams": spawns}, "cases": []}
        for label, spec in (("vanilla-fresh", fresh), ("vanilla-rewrite", again)):
            run = out / label
            run.mkdir(parents=True)
            ms = f"{PREFIX}-g4v{MS_TAG}"
            modset(ms, [stage_probe(run, "tnp-tc-start-probe", spec)], False)
            if label == "vanilla-fresh":
                f = run / "mgs.json"
                f.write_text(json.dumps({"starting_points": entry["starts"]}), encoding="utf-8")
                scenario(ms, f, entry["seed"], 4, run / "run")
            else:
                scenario(ms, None, 1000, 8, run / "run")
            van[label] = script_out(run / "run", "tnp-tc-start-probe").get(spec["label"] + "-ref") or {}
        c5 = rows_equal(van["vanilla-fresh"]["tiles"], van["vanilla-rewrite"]["tiles"])
        meas["controls"]["vanilla"] = {"compare": c5}
        row(rows, "4 control vanilla: a base-game world rewritten and cleared against one made directly",
            c5.get("differ") == 0, f"{c5.get('differ')} tiles differ ({c5.get('water_land_differ')} water against "
            f"land, {c5.get('on_chunk_border')} on chunk borders), first {c5.get('samples', [])[:8]}")
    return finish("g4control", out, rows, meas)


def g4_ref(z, out, seed, cname, starts=None, order="origin", spawns=None, run_settings=None, tag_extra=""):
    """A single-player world of Atlantic 6 with spawn city cname at this seed (and these starting points): the
    origin square's tiles, generated origin first, or with order "pvp" each team start first as PvP requests them.
    The map gen settings are the preset baked with that city. run_settings, when given, are the startup settings the
    world runs under instead of the same city setting (a control: the preset's keys under a Random city setting)."""
    s = default_settings(city={"atlantic": cname}, markers=True)
    tag = hashlib.sha256(json.dumps([starts, order]).encode()).hexdigest()[:6]
    run = out / f"ref-{cname}-{seed}-{order}-{tag}{tag_extra}"
    run.mkdir(parents=True)
    bf = stage_bf_copy(run, z)
    extra = {"starting_points": starts} if starts else None
    mgs, _, _ = world_mgs(z, False, s, "atlantic", run, f"atlantic-6-{cname}", extra)
    spec = {"label": "ref", "ref": {"r": 6, "order": order, "teams": spawns or []}, "cases": []}
    ms = run_modset("g4r", z, False, run_settings or s, [bf, stage_probe(run, "tnp-tc-start-probe", spec)])
    scenario(ms, mgs, seed, 4, run / "run")
    j = script_out(run / "run", "tnp-tc-start-probe").get("ref-ref")
    if not j:
        raise GateError(f"gate4 ref {cname} {seed}: no probe output")
    return j


# ------------------------------------------------------------------------------------------------ save and load

def gate6(z, out, args):
    rows, meas = [], {"zip": z["sha"]}
    s = default_settings()
    wd = WS / "test-instance" / "instances" / INSTANCE / "write-data" / "saves"
    # one PvP round twice from the same save
    run = out / "pvp"
    run.mkdir(parents=True)
    mgs, _, _ = world_mgs(z, False, s, "atlantic", run, "atlantic-6")
    spec = {"label": "g6", "rounds": [{"teams": 4, "seed": 1000, "kind": "first"}], "start_tick": 3, "measure": False,
            "saves": [{"round": 1, "after": 3, "name": f"{PREFIX}-g6-a"}, {"round": 1, "after": 40, "name": f"{PREFIX}-g6-b"}]}
    ms = run_modset("g6p", z, False, s, [z["path"], stage_probe(run, "tnp-pvp-probe", spec)])
    a = scenario(ms, mgs, 1000, 120, run / "a")
    save = run / "a" / "scenario.zip"
    b = scenario(ms, None, None, 120, run / "b", save=save)
    ca, cb = bench_checksums(run / "a"), bench_checksums(run / "b")
    ra = script_out(run / "a", "tnp-pvp-probe").get("g6-r1") or {}
    row(rows, "6 PvP round twice from the same save", bool(ca) and ca == cb and not ra.get("timeout"),
        f"checksums {ca} and {cb}, round set up {ra.get('setup_finished')}")
    meas["twice"] = {"a": a, "b": b, "checksums": [ca, cb]}
    # a save and load in the middle of the round
    since = time.time()
    line, _ = server(ms, save, run / "srv", 34541, 75)
    sa_ = take_server_save(wd, f"{PREFIX}-g6-a", run / "mid-a.zip", since)
    sb_ = take_server_save(wd, f"{PREFIX}-g6-b", run / "mid-b.zip", since)
    ta, tb = save_ticks(logs_of(run / "srv" / "server"))
    (ra_, rb_), end = bench_to_one_end(ms, [sa_, sb_], run, "bench")
    xa, xb = ra_[2], rb_[2]
    rows += round_save_loads(z, sb_, run, "round save (saved at round start plus 40)")
    row(rows, "6 save and load mid-round", bool(xa) and xa == xb,
        f"saves asked at ticks {ta} and {tb} (round start {ra.get('started')}), loaded at {ra_[0]} and {rb_[0]}, both "
        f"run to tick {end}: checksums {xa} ({ra_[1]} ticks) and {xb} ({rb_[1]} ticks)")
    meas["mid_round"] = {"server": line, "asked": [ta, tb], "runs": [ra_, rb_], "end": end, "checksums": [xa, xb]}
    # the emulated Team Competition surface made twice on a loopback server
    run_t = out / "tc"
    run_t.mkdir(parents=True)
    spec_t = {"label": "g6", "tick": 3, "cases": [{"name": "game_surface", "ring": 2400, "teams": 2, "seed": "tc",
                                                    "generate": True}],
              "saves": [{"tick": 8, "name": f"{PREFIX}-g6-tc"}]}
    ms_t = run_modset("g6t", z, False, s, [z["path"], stage_probe(run_t, "tnp-tc-start-probe", spec_t)])
    created = run_t / "created.zip"
    fh_ok(["run", "--instance", INSTANCE, "--modset", ms_t, "--out", run_t / "create", "--", "--create", created,
           "--map-gen-seed", 1000, "--map-gen-settings", mgs])
    made, cases, svs = [], [], []
    for i in (1, 2):
        since = time.time()
        server(ms_t, created, run_t / f"srv{i}", 34550 + i, 75)
        svs.append(take_server_save(wd, f"{PREFIX}-g6-tc", run_t / f"tc-{i}.zip", since))
        made.append(team_lines(logs_of(run_t / f"srv{i}" / "server")))
        c = script_out(run_t / f"srv{i}" / "server", "tnp-tc-start-probe").get("g6-game_surface") or {}
        cases.append({"seed": c.get("seed"), "city": c.get("city")})
    res, end = bench_to_one_end(ms_t, svs, run_t, "bench")
    sums = [r[2] for r in res]
    row(rows, "6 TC surface twice on a loopback server", bool(sums[0]) and sums[0] == sums[1],
        f"surface seeds {[c['seed'] for c in cases]}, cities {[city_number(c['city']) for c in cases]}, saves loaded at "
        f"ticks {[r[0] for r in res]}, both run to tick {end}: checksums {sums[0]} and {sums[1]}, service lines "
        f"{[[(l.get('city'), l.get('name')) for l in m] for m in made]}")
    meas["tc_twice"] = {"checksums": sums, "runs": res, "end": end, "cases": cases, "team_lines": made}
    return finish("gate6", out, rows, meas)


def first_tick(run):
    m = re.search(r"tnp-gate session first tick (\d+)", logs_of(run))
    if not m:
        raise GateError(f"{run}: no session first tick line")
    return int(m.group(1))


def bench_to_one_end(ms, saves, out, label):
    """Benchmarks of several saves run to one end tick. A server saves some ticks after game.server_save asks (two
    servers from one save saved at ticks 11 and 9), so a probe line gives each save's first tick in a 1-tick pass,
    then each runs to the latest of them. Returns ([(first tick, ticks run, checksums)], the end tick)."""
    firsts = []
    for i, sv in enumerate(saves):
        scenario(ms, None, None, 1, out / f"{label}-probe-{i + 1}", save=sv)
        firsts.append(first_tick(out / f"{label}-probe-{i + 1}"))
    end = max(firsts)
    res = []
    for i, sv in enumerate(saves):
        n = end - firsts[i] + 1
        scenario(ms, None, None, n, out / f"{label}-{i + 1}", save=sv)
        res.append((firsts[i], n, bench_checksums(out / f"{label}-{i + 1}")))
    return res, end


def round_save_loads(z, save, out, label):
    """A PvP round save loaded by the zip without tnp-pvp-probe (the mod whose custom events the service stored) must
    load and run, and loaded with it a new round must still reach the service's on_round_start (its ore lines)."""
    rows = []
    s = default_settings()
    without = out / f"{label}-without-probe"
    without.mkdir(parents=True)
    ms = run_modset("g6n", z, False, s, [z["path"]])
    line, _ = fh(["scenario", "--instance", INSTANCE, "--modset", ms, "--ticks", 30, "--out", without / "run",
                  "--save", save, "--timeout", 900], timeout=2000)
    text = logs_of(without / "run")
    errs = [l.strip()[-200:] for l in text.splitlines() if "Error" in l or "not a valid event" in l][:5]
    ok = line.startswith("RESULT ok") and "isolated=yes" in line and "errors=0" in line and not errs
    row(rows, f"6 {label}: loads without tnp-pvp-probe", ok, f"{line[:160]}, error lines {errs}")
    with_ = out / f"{label}-with-probe"
    with_.mkdir(parents=True)
    spec = {"label": "after", "rounds": [{"teams": 4, "seed": 1000, "kind": "first"}], "start_tick": 3,
            "measure": False, "after_load": {"teams": 4, "seed": 1002, "kind": "reroll"}, "wait_ticks": 600}
    ms2 = run_modset("g6w", z, False, s, [z["path"], stage_probe(with_, "tnp-pvp-probe", spec)])
    line2, _ = fh(["scenario", "--instance", INSTANCE, "--modset", ms2, "--ticks", 120, "--out", with_ / "run",
                   "--save", save, "--timeout", 900], timeout=2000)
    text2 = logs_of(with_ / "run")
    k = text2.find("tnp-gate round 2 begin")
    after = text2[k:] if k >= 0 else ""
    picks = team_lines(after)
    ores = side_lines(after)["ore"]
    ok2 = line2.startswith("RESULT ok") and "isolated=yes" in line2 and k >= 0 and len(picks) == 1 and len(ores) == 4
    row(rows, f"6 {label}: loads with tnp-pvp-probe, the round event fires after the load", ok2,
        f"{line2[:160]}, after the load a reroll to seed 1002: pick lines {[(l.get('city'), l.get('name'), l.get('result')) for l in picks]}, "
        f"ore lines {len(ores)} (written at PvP's on_round_start): {[(o.get('force'), o.get('placed')) for o in ores]}")
    return rows


def save_ticks(text):
    ticks = [int(m.group(1)) for m in re.finditer(r"tnp-gate server_save \S+ at tick (\d+)", text)]
    if len(ticks) < 2:
        raise GateError(f"server saved {len(ticks)} times, want 2")
    return ticks[0], ticks[1]


# ------------------------------------------------------------------------------------------------ saves

def saves(z, out, args):
    """One Atlantic 6 PvP round with 4 teams saved by a loopback server (game.server_save once PvP's round
    is set up), copied to --stage with its sha256 and a sidecar, and an Atlantic 6 save holding an emulated Team
    Competition surface (2,400 tiles, 2 teams, its chunk steps) for the shots. Both carry their probe mod: vanilla PvP's
    script runs inside tnp-pvp-probe, so a game that loads the round save needs that mod beside it to keep playing PvP."""
    rows, meas = [], {"zip": z["sha"]}
    s = default_settings()
    stage = Path(args.stage).resolve()
    stage.mkdir(parents=True, exist_ok=True)
    wd = WS / "test-instance" / "instances" / INSTANCE / "write-data" / "saves"
    # the PvP round
    run = out / "pvp"
    run.mkdir(parents=True)
    mgs, pen, _ = world_mgs(z, False, s, "atlantic", run, "atlantic-6")
    name = f"{PREFIX}-pvp-round"
    spec = {"label": "round", "rounds": [{"teams": 4, "seed": 1000, "kind": "first"}], "start_tick": 3,
            "measure": False, "saves": [{"round": 1, "after": 60, "name": name}]}
    probe = stage_probe(run, "tnp-pvp-probe", spec)
    ms = run_modset("svp", z, False, s, [z["path"], probe])
    created = run / "created.zip"
    fh_ok(["run", "--instance", INSTANCE, "--modset", ms, "--out", run / "create", "--", "--create", created,
           "--map-gen-seed", 1000, "--map-gen-settings", mgs])
    since = time.time()
    line, _ = server(ms, created, run / "srv", 34561, 75)
    dest = stage / f"terra-nauvis-{z['version']}-pvp-atlantic-6-4teams.zip"
    if dest.exists():
        raise GateError(f"{dest} exists: use a new --stage")
    take_server_save(wd, name, dest, since)
    srv = run / "srv" / "server"
    rr = script_out(srv, "tnp-pvp-probe").get("round-r1") or {}
    lines = team_lines(logs_of(srv))
    sha = sha256(dest)
    (stage / (dest.name + ".sha256")).write_text(f"{sha}  {dest.name}\n", encoding="utf-8")
    shutil.copytree(probe, stage / "tnp-pvp-probe")
    side = {"save": dest.name, "sha256": sha, "zip": z["sha"], "zip_version": z["version"], "map": "atlantic",
            "scale": 6, "seed": 1000, "settings": settings_args(s), "teams": 4, "round_seed": 1000,
            "made": "tools/pvp_gates.py saves: --create with the zip's own Atlantic preset, then a loopback server "
                    "(fh.py run --start-server) that starts one vanilla PvP round through tnp-pvp-probe and calls "
                    "game.server_save 60 ticks after the round start",
            "needs": "the mod folder tnp-pvp-probe beside it (vanilla PvP's script runs inside it), base game, "
                     "terra-nauvis " + z["version"],
            "server": line, "service_lines": lines,
            "teams_at": [t.get("spawn") for t in rr.get("teams") or []], "city": rr.get("city"),
            "spawn_offset": rr.get("spawn_offset")}
    (stage / (dest.name + ".json")).write_text(json.dumps(side, indent=1), encoding="utf-8")
    meas["pvp"] = side
    rows += round_save_loads(z, dest, run, "staged round save")
    row(rows, "PvP round save", bool(rr.get("setup_finished")) and len(lines) == 1,
        f"{dest.name} sha256 {sha}, round set up {rr.get('setup_finished')}, teams at {side['teams_at']}, city "
        f"{rr.get('city')}, service lines {[(l.get('city'), l.get('name'), l.get('result')) for l in lines]}")
    # the Team Competition surface, for the shots
    run_t = out / "tc"
    run_t.mkdir(parents=True)
    name_t = f"{PREFIX}-tc-surface"
    spec_t = {"label": "tc", "tick": 3, "cases": [{"name": "game_surface", "ring": 2400, "teams": 2,
                                                   "seed": "nauvis", "generate": True}],
              "saves": [{"tick": 8, "name": name_t}]}
    ms_t = run_modset("svt", z, False, s, [z["path"], stage_probe(run_t, "tnp-tc-start-probe", spec_t)])
    created_t = run_t / "created.zip"
    fh_ok(["run", "--instance", INSTANCE, "--modset", ms_t, "--out", run_t / "create", "--", "--create", created_t,
           "--map-gen-seed", 1000, "--map-gen-settings", mgs])
    since = time.time()
    line_t, _ = server(ms_t, created_t, run_t / "srv", 34562, 75)
    dest_t = out / "tc-atlantic-6-2400.zip"
    take_server_save(wd, name_t, dest_t, since)
    case = script_out(run_t / "srv" / "server", "tnp-tc-start-probe").get("tc-game_surface") or {}
    lines_t = team_lines(logs_of(run_t / "srv" / "server"))
    meas["tc"] = {"save": str(dest_t), "sha256": sha256(dest_t), "case": case, "service_lines": lines_t,
                  "server": line_t}
    row(rows, "TC surface save", bool(case.get("slots")) and len(lines_t) == 1,
        f"{dest_t} slots {[(sl['spot'], sl['solid']) for sl in case.get('slots', [])]}, city {case.get('city')}, "
        f"service lines {[(l.get('city'), l.get('name'), l.get('result')) for l in lines_t]}")
    return finish("saves", out, rows, meas)


# ------------------------------------------------------------------------------------------------ main

def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    for g in ("gate1", "gate2", "gate3", "gate4", "gate6", "saves", "g4control"):
        p = sub.add_parser(g)
        p.add_argument("--zip", required=True)
        p.add_argument("--out", required=True)
        p.add_argument("--reuse", help="an earlier --out of the same zip: analyse its finished runs again instead of "
                                       "running the game (gates 2 and 3)")
        if g == "g4control":
            p.add_argument("--ref-from", required=True, help="an earlier gate 4 --out of the same zip")
            p.add_argument("--only", help="comma list of controls: moat-off, reveal-off, both-off, random-setting, "
                                          "rewrite, vanilla")
        if g == "saves":
            p.add_argument("--stage", required=True, help="a new folder for the PvP round save, its sha256 and sidecar")
        if g == "gate2":
            p.add_argument("--maps", help="comma list of europe, atlantic, olde_world")
            p.add_argument("--writeback", action="store_true",
                           help="write the settings back after creation, as fix A keeps them (a 1.2.0 aid)")
        if g == "gate3":
            p.add_argument("--worlds", help="comma list of map:scale")
            p.add_argument("--counts", help="comma list of team counts")
            p.add_argument("--seeds", help="comma list of round seeds")
            p.add_argument("--no-fixed", action="store_true", help="skip the fixed-city world")
    a = ap.parse_args()
    out = new_out(a.out)
    z = take_zip(a.zip)
    say(f"{a.cmd} zip {z['path']} sha256 {z['sha']} version {z['version']} ws {WS} instance {INSTANCE}")
    try:
        return {"gate1": gate1, "gate2": gate2, "gate3": gate3, "gate4": gate4, "gate6": gate6,
                "saves": saves, "g4control": g4control}[a.cmd](z, out, a)
    except GateError as e:
        print(f"RESULT {a.cmd} fail error: {str(e)[:2000]}")
        return 2


if __name__ == "__main__":
    sys.exit(main())
