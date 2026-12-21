"""RogueHUD -> Nightblade (1.2.0): finish the switch on a machine that had RogueHUD.

Run it with the game closed:
    python tools/finish_rename.py ["<path to the _forever_ folder>"]

What it does:
  * copies each saved-settings file RogueHUD.lua to Nightblade.lua next to it,
    with the names inside renamed (only when RogueHUD.lua is the more recent
    of the two, so settings already saved by Nightblade are never replaced);
  * removes Interface/AddOns/RogueHUD, once Interface/AddOns/Nightblade is there.
The RogueHUD.lua settings files are left where they are, as a backup.
"""
import os
import shutil
import subprocess
import sys

GAME = sys.argv[1] if len(sys.argv) > 1 else r"C:\Program Files (x86)\World of Warcraft\_forever_"
OLD, NEW = b"RogueHUD", b"Nightblade"


def game_running():
    try:
        raw = subprocess.run(["tasklist"], capture_output=True, timeout=20).stdout or b""
    except Exception:
        return False
    out = raw.decode("ascii", errors="replace")     # the console's code page varies; process names are ASCII
    return any(line.lower().startswith("wow.exe") for line in out.splitlines())


def main():
    addons = os.path.join(GAME, "Interface", "AddOns")
    wtf = os.path.join(GAME, "WTF")
    if not os.path.isdir(addons):
        print("Game folder not found:", GAME)
        return 1
    if game_running():
        print("The game is running: quit it first (it writes the settings when it closes), then run this again.")
        return 1
    if not os.path.isdir(os.path.join(addons, "Nightblade")):
        print("Interface/AddOns/Nightblade is missing: install it first. Nothing changed.")
        return 1
    copied = kept = 0
    for folder, _, files in os.walk(wtf):
        if "RogueHUD.lua" not in files:
            continue
        src, dst = os.path.join(folder, "RogueHUD.lua"), os.path.join(folder, "Nightblade.lua")
        if os.path.exists(dst) and os.path.getmtime(dst) >= os.path.getmtime(src):
            kept += 1
            continue
        with open(src, "rb") as f:
            data = f.read()
        with open(dst, "wb") as f:
            f.write(data.replace(OLD, NEW))
        copied += 1
    print("Settings files copied to Nightblade.lua: %d (already up to date: %d)." % (copied, kept))
    old = os.path.join(addons, "RogueHUD")
    if os.path.isdir(old):
        shutil.rmtree(old)
        print("Removed Interface/AddOns/RogueHUD.")
    else:
        print("Interface/AddOns/RogueHUD was already gone.")
    print("Done. Start the game: the commands are now /nb and /nightblade.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
