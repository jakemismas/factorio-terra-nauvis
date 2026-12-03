"""tools/pvp_shots.py: run the workspace's tools/shots.py unchanged, with two settings it has no
option for.

SHOTS_SURFACE  the shot list's surface: shots.py fixes "nauvis" (build_shots), while its probe fh-shots already reads
               cfg.surface, and a Team Competition slot stands on the surface "game_surface".
SHOTS_EXTRA    mod folders (joined by "|") added to the shots modset after shots.py builds it: a gate save carries its
               probe mod (vanilla PvP's script runs inside tnp-pvp-probe), and loading it without that mod is not the
               world as it was made (Terra Nauvis 1.3.0's on_load then meets a PvP event id that no longer exists).
Then it runs shots.py's own main() with the same arguments. Nothing in the workspace's tools/ is edited. Give every
call its own --name when the extra mods differ: a modset keeps the mods an earlier call added.

    SHOTS_EXTRA=<save dir>/tnp-pvp-probe python tools/pvp_shots.py shoot --name p130h-shots --save <round save> \
        --zip <zip> --pack vanilla --set <every Terra Nauvis setting> --at team1=0,-448 --wide --out <new dir>
"""
import os
import sys
from pathlib import Path


def find_tools():
    env = os.environ.get("FACTORIO_WS")
    if env and (Path(env) / "tools" / "shots.py").exists():
        return Path(env) / "tools"
    for p in Path(__file__).resolve().parents:
        if (p / "tools" / "shots.py").exists() and (p / "test-instance").exists():
            return p / "tools"
    sys.exit("RESULT fail cannot find the workspace's tools/shots.py, set FACTORIO_WS")


TOOLS = str(find_tools())
sys.path.insert(0, TOOLS)
import shots  # noqa: E402

_build = shots.build_shots
_prepare = shots.prepare_modset


def build_shots(a, m, lists):
    d = _build(a, m, lists)
    d["surface"] = os.environ.get("SHOTS_SURFACE", "nauvis")
    return d


def prepare_modset(name, pack, zip_path, sets, shot_list):
    _prepare(name, pack, zip_path, sets, shot_list)
    extra = [p for p in os.environ.get("SHOTS_EXTRA", "").split("|") if p]
    if extra:
        code, res, _ = shots.fh_call("modset", name, "--add", *extra)
        if code:
            shots.die(f"modset extra: {res}")
        print("extra mods:", res, flush=True)


shots.build_shots = build_shots
shots.prepare_modset = prepare_modset
sys.argv = [os.path.join(TOOLS, "shots.py")] + sys.argv[1:]
sys.exit(shots.main())
