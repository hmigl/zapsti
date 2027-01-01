#!/usr/bin/env python3
"""Uses the app on an emulator like a person would, and checks what is on the screen and in its files.

Only for the test branch. All data of the app on the emulator is deleted. emulator/app/main.dart has to be installed.
"""
import hashlib, json, os, re, shutil, struct, subprocess, sys, time, traceback, urllib.parse, urllib.request

PACKAGE = "io.github.hmigl.zapsti"
DATA = f"/data/data/{PACKAGE}/app_flutter"
# What the app itself calls it.
OWN = f"/data/user/0/{PACKAGE}/app_flutter"
OUT = "build/emulator"
TMP = "/data/local/tmp/seed"
HERE = os.path.dirname(os.path.abspath(__file__))
BIG = 30_000_000


def adb(*args, fail=True, binary=False, timeout=120):
    result = subprocess.run(["adb", *args], capture_output=True, timeout=timeout)
    if fail and result.returncode:
        raise RuntimeError(f"adb {args}: {result.stdout[-400:]} {result.stderr[-400:]}")
    return result.stdout if binary else result.stdout.decode(errors="replace").replace("\r\n", "\n")


def shell(command, **kw):
    return adb("shell", command, **kw)


def own(command):
    """As the app, so that it owns the files."""
    return shell(f"run-as {PACKAGE} sh -c '{command}'")


def ask(path, **query):
    url = f"http://127.0.0.1:8765/{path}?{urllib.parse.urlencode(query)}"
    with urllib.request.urlopen(url, timeout=20) as response:
        return json.load(response)


class Failed(Exception):
    pass


def check(condition, message):
    if not condition:
        raise Failed(message)
    print(f"    ok: {message}", flush=True)


def until(function, message, seconds=15):
    end = time.time() + seconds
    while True:
        try:
            value = function()
        except (OSError, ValueError):
            value = None
        if value:
            return value
        if time.time() > end:
            raise Failed(f"waited {seconds} s for: {message}")
        time.sleep(0.1)


def where(by, value, index=0, seconds=15):
    def look():
        found = [f for f in ask("find", by=by, value=value) if f["top"]]
        return found[index] if len(found) > index else None

    return until(look, f"{by} '{value}'", seconds)


def shown(by, value):
    return any(f["top"] for f in ask("find", by=by, value=value))


def exists(by, value):
    return bool(ask("find", by=by, value=value))


def settle():
    """Transitions of pages and dialogs move what is going to be touched."""
    time.sleep(0.5)


def touch(command):
    """Touches the screen, again only if the emulator lost it: what reached the app once has to work."""
    before = ask("touches")
    for attempt in range(4):
        shell(command)
        if "HOME" in command:
            return
        end = time.time() + 2
        while time.time() < end:
            downs, ups = ask("touches")
            if downs > before[0] and ups > before[1]:
                return
            time.sleep(0.1)
        print(f"    the emulator lost a touch ({downs - before[0]} down, {ups - before[1]} up): {command[:60]}")
        if downs > before[0]:
            return
    raise Failed("the emulator takes no touches")


def tap(by, value, index=0):
    where(by, value, index)
    settle()
    at = where(by, value, index)
    touch(f"input tap {at['x']:.0f} {at['y']:.0f}")


def hold(by, value, index=0):
    where(by, value, index)
    settle()
    at = where(by, value, index)
    touch(f"input swipe {at['x']:.0f} {at['y']:.0f} {at['x']:.0f} {at['y']:.0f} 800")


def back():
    shell("input keyevent BACK")


def shot(name):
    with open(f"{OUT}/{name}.png", "wb") as file:
        file.write(adb("exec-out", "screencap", "-p", binary=True))


def start(wait=True):
    shell(f"am start -n {PACKAGE}/de.loicezt.stickers.MainActivity")
    if wait:
        until(lambda: ask("lifecycle") == "AppLifecycleState.resumed", "the app to start", 90)
        where("text", "Create Pack", seconds=60)
        # Touches right after starting often do nothing on this emulator, on main too: Android still animates the window,
        # which moves them, and the debug build is slow at first. See reliability.
        time.sleep(6)


def restart():
    shell(f"am force-stop {PACKAGE}")
    start()


def packs():
    return json.loads(shell(f"cat {DATA}/packs/packs.json"))


def pack(id):
    return next((p for p in packs() if p["id"] == id), None)


def count(id):
    found = pack(id)
    return len(found["stickers"]) if found else None


def files():
    return set(shell(f"cd {DATA}/packs && find . -type f").split())


def missing(id):
    """Files the pack refers to that don't exist."""
    present = files()
    needed = [s[key] for s in pack(id)["stickers"] for key in ("source", "editorData", "sound") if s[key]]
    return [n for n in needed if f"./{n}" not in present]


def sums(id):
    found = [s["source"] for s in pack(id)["stickers"]]
    lines = shell(f"cd {DATA}/packs && md5sum {' '.join(found)}").split("\n")
    by_name = {line.split()[1]: line.split()[0] for line in lines if line}
    return [by_name[s] for s in found]


def provider(path="metadata"):
    """What WhatsApp would be told."""
    return shell(f"content query --uri content://{PACKAGE}.stickercontentprovider/{path}", fail=False)


def in_whatsapp(id):
    return f"sticker_pack_identifier={id}," in provider()


PACKS = {
    # id: title, stickers, animated
    "alpha": ("Alpha", 6, False),
    "nearly": ("Nearly", 28, False),
    "beta": ("Beta", 2, False),
    "motion": ("Motion", 24, True),
    "loop": ("Loop", 1, True),
}
IDENTITY = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]


def seed(big=False, whatsapp=()):
    """Starts over, with packs of generated stickers."""
    shell(f"am force-stop {PACKAGE}")
    shell(f"pm clear {PACKAGE}")
    script, saved, config = [], [], []
    for id, (title, amount, animated) in PACKS.items():
        script.append(f"mkdir -p app_flutter/packs/{id}")
        stickers = []
        for i in range(amount):
            base = f"{id}/{i}_seed"
            script.append(f"cp {TMP}/{'a' if animated else 's'}{i:02}.webp app_flutter/packs/{base}.webp")
            sticker = {"source": f"{base}.webp", "emojis": ["😀", "🎉"], "editorData": None, "sound": None}
            if i == 1:
                script.append(f"cp {TMP}/chime.opus app_flutter/packs/{base}.opus")
                sticker["sound"] = f"{base}.opus"
            if (id, i) == ("alpha", 0) or animated and big:
                extension = "mp4" if animated else "webp"
                script.append(f"mkdir app_flutter/packs/{base}")
                script.append(f"cp {TMP}/{'big.mp4' if animated else 's29.webp'} app_flutter/packs/{base}/background.{extension}")
                script.append(f"cp {TMP}/{id}_{i}.json app_flutter/packs/{base}.json")
                sticker["editorData"] = f"{base}.json"
            stickers.append(sticker)
        saved.append({"id": id, "title": title, "author": "Test", "imageDataVersion": "1", "animated": animated,
                      "stickers": stickers, "trayIcon": None, "publisherWebsite": None, "privacyPolicyWebsite": None,
                      "licenseAgreementWebsite": None})
        if id in whatsapp:
            name = lambda path: f"{OWN}/packs/{path}".replace("/", "mzn_fd_")
            config.append({"identifier": id, "name": title, "publisher": "Test", "tray_image_file": name(stickers[0]["source"]),
                           "image_data_version": "1", "avoid_cache": False, "animated_sticker_pack": animated,
                           "publisher_email": "", "publisher_website": "", "privacy_policy_website": "",
                           "license_agreement_website": "",
                           "stickers": [{"image_file": name(s["source"]), "emojis": s["emojis"]} for s in stickers]})
    write("packs.json", json.dumps(saved))
    write("sticker_packs.json", json.dumps({"android_play_store_link": "", "ios_app_store_link": "", "sticker_packs": config}))
    script += [f"cp {TMP}/packs.json app_flutter/packs/packs.json", f"cp {TMP}/sticker_packs.json app_flutter/sticker_packs.json"]
    write("seed.sh", "set -e\ncd /data/data/" + PACKAGE + "\n" + "\n".join(script) + "\n")
    shell(f"chmod -R a+rX {TMP}")
    own(f"sh {TMP}/seed.sh")
    start()


def write(name, text):
    path = f"{OUT}/seed_{name}"
    with open(path, "w") as file:
        file.write(text)
    adb("push", path, f"{TMP}/{name}")


def prepare():
    shell(f"rm -rf {TMP}; mkdir -p {TMP}")
    adb("push", f"{HERE}/fixtures/.", TMP)
    with open("fuzz/media/silent_long.mp4", "rb") as file:
        video = file.read()
    # Padded like a longer video, in a box that players skip.
    padding = os.urandom(BIG - len(video) - 8)
    with open(f"{OUT}/seed_big.mp4", "wb") as file:
        file.write(video + struct.pack(">I", len(padding) + 8) + b"free" + padding)
    adb("push", f"{OUT}/seed_big.mp4", f"{TMP}/big.mp4")
    text = {"type": "text", "text": "ZAP", "transform": IDENTITY, "fontSize": 60, "textColor": 0xFFFFFFFF, "fontName": "",
            "outlineColor": 0xFF000000, "outlineWidth": 4, "background": 0}
    write("alpha_0.json", json.dumps({"background": "alpha/0_seed/background.webp", "layers": [text]}))
    for id, (_, amount, animated) in PACKS.items():
        for i in range(amount if animated else 0):
            write(f"{id}_{i}.json", json.dumps({"background": f"{id}/{i}_seed/background.mp4", "layers": []}))


# What is tested


def move_stickers():
    seed(whatsapp=["alpha"])
    shot("01_home")
    before = sums("alpha")
    tap("text", "Alpha")
    hold("sticker", "alpha/0_seed")
    tap("sticker", "alpha/1_seed")
    tap("sticker", "alpha/3_seed")
    where("text", "3 selected")
    shot("02_selected")
    tap("tooltip", "Move to another pack")
    where("text", "Beta")
    shot("03_choose_pack")
    check(not shown("text", "Motion"), "animated packs aren't offered for still stickers")
    tap("text", "Nearly")
    time.sleep(1)
    check(shown("text", "Beta") and count("nearly") == 28, "a pack with 28 can't be chosen for 3 more")
    tap("text", "Beta")
    where("text", "3 stickers moved to Beta")
    shot("04_moved")
    check((count("alpha"), count("beta")) == (3, 5), "3 stickers left Alpha and arrived in Beta")
    check(not missing("alpha") and not missing("beta"), "both packs have all their files")
    after = sums("beta")
    check(after[2:] == [before[0], before[1], before[3]], "they are the same stickers, in the same order")
    moved = pack("beta")["stickers"][2:]
    check(moved[0]["editorData"] and moved[1]["sound"] and moved[0]["emojis"] == ["😀", "🎉"],
          "what the editor needs, the sound and the emojis moved along")
    old = [f for f in files() if re.match(r"\./alpha/[013]_seed", f)]
    check(not old, "nothing of them is left in Alpha")
    back()
    tap("text", "Beta")
    tap("sticker", moved[1]["source"])
    where("tooltip", "Delete sticker")
    check(exists("icon", "e6c5") or any(f for f in ask("find", by="type", value="CircleAvatar")), "the moved one still offers its sound")
    shot("05_moved_sticker_with_sound")
    back()
    tap("sticker", moved[0]["source"])
    tap("text", "Edit")
    where("text", "Save", seconds=30)
    until(lambda: exists("text", "ZAP"), "the text of the moved sticker in the editor", 20)
    time.sleep(1)
    shot("06_edit_moved")
    others = sums("beta")
    # Without a change, saving keeps the file.
    text = where("text", "ZAP")
    touch(f"input swipe {text['x']:.0f} {text['y']:.0f} {text['x'] + 120:.0f} {text['y'] + 200:.0f} 800")
    settle()
    shot("06b_edit_moved_changed")
    tap("text", "Save")
    until(lambda: pack("beta")["stickers"][2]["source"] != moved[0]["source"], "the edited sticker to be saved", 60)
    now = sums("beta")
    check(count("beta") == 5 and [n for i, n in enumerate(now) if i != 2] == [o for i, o in enumerate(others) if i != 2],
          "editing the moved sticker replaced only that one")
    check(not missing("beta"), "Beta still has all its files")
    restart()
    check((count("alpha"), count("beta")) == (3, 5), "the packs are the same after starting again")
    tap("text", "Beta")
    where("text", "5 of 30 stickers")
    time.sleep(1)
    shot("07_beta_after_restart")


def move_limit():
    seed()
    tap("text", "Alpha")
    hold("sticker", "alpha/2_seed")
    tap("sticker", "alpha/3_seed")
    tap("tooltip", "Move to another pack")
    tap("text", "Nearly")
    where("text", "2 stickers moved to Nearly")
    check((count("alpha"), count("nearly")) == (4, 30), "a pack can be filled up to 30")
    hold("sticker", "alpha/4_seed")
    tap("tooltip", "Move to another pack")
    where("text", "30 of 30 stickers")
    shot("08_full_pack")
    tap("text", "Nearly")
    time.sleep(1)
    check(count("nearly") == 30 and shown("text", "30 of 30 stickers"), "a full pack takes no more")


def move_animated():
    seed(big=True)
    sizes = shell(f"du -s {DATA}/packs/motion").split()[0]
    tap("text", "Motion")
    time.sleep(2)
    shot("09_motion")
    hold("sticker", "motion/0_seed")
    tap("text", "Select all")
    where("text", "24 selected")
    # The first one stays.
    tap("sticker", "motion/0_seed")
    where("text", "23 selected")
    first = where("sticker", "motion/0_seed")
    second = where("sticker", "motion/1_seed")
    tap("tooltip", "Move to another pack")
    target = where("text", "Loop")
    settle()
    target = where("text", "Loop")
    started = time.time()
    # Chooses the pack, then at once opens a sticker and holds another.
    at = lambda p, wait, held: f"{p['x']},{p['y']},{wait},{held}"
    texts = ask("taps", taps=";".join([at(target, 0, 40), at(first, 250, 40), at(second, 100, 700)]))
    print(f"    shown after {time.time() - started:.1f} s: {[t for t in texts if t and ('ov' in t or 'select' in t)]}")
    opened = exists("tooltip", "Delete sticker")
    progress = exists("text", "Moving stickers")
    shot("10_moving")
    back()
    time.sleep(0.3)
    still = exists("text", "Motion")
    done = not exists("text", "Moving stickers")
    check(not opened, "a sticker can't be opened while the others move")
    print(f"    the progress was shown: {progress}, already over: {done}")
    until(lambda: count("loop") == 24, "the animated stickers to move", 120)
    print(f"    moving {int(sizes) // 1024} MB took at most {time.time() - started:.1f} s")
    check(still, "going back didn't leave the pack meanwhile")
    where("text", "23 stickers moved to Loop")
    check(count("motion") == 1 and not missing("motion") and not missing("loop"), "1 stays, 23 arrived with all files")
    check(progress, "the progress was shown")
    check(pack("loop")["stickers"][1]["sound"], "the sound moved along")
    backgrounds = shell(f"cd {DATA}/packs/loop && stat -c %s */background.mp4").split()
    check(backgrounds == [str(BIG)] * 23 or sorted(set(backgrounds)) == [str(BIG)] and len(backgrounds) >= 23,
          f"all videos were copied whole ({len(backgrounds)})")
    left = [f for f in files() if f.startswith("./motion/") and "/0_seed" not in f]
    check(not left, "nothing of them is left in Motion")
    tap("sticker", "motion/0_seed")
    where("tooltip", "Delete sticker")
    check(True, "the page can be used again")
    back()
    time.sleep(1)
    back()
    tap("text", "Loop")
    until(lambda: ask("previews")["loop"] >= 20, "the previews to be created", 120)
    shot("11_loop")


def delete_pack(*titles, number=None):
    hold("text", titles[0])
    for title in titles[1:]:
        tap("text", title)
    where("text", f"{len(titles)} selected")
    tap("text", "Delete")
    # In the dialog, which covers the other button.
    where("contains", "Delete Alpha?" if titles == ("Alpha",) else "Delete ")
    tap("text", "Delete")
    where("text", "1 pack deleted" if len(titles) == 1 else f"{len(titles)} packs deleted")


def order():
    return [p["id"] for p in packs()]


ALL = ["alpha", "nearly", "beta", "motion", "loop"]


def undo_pack():
    seed(whatsapp=["alpha", "beta"])
    check(in_whatsapp("alpha"), "WhatsApp would see Alpha")
    before = sums("alpha")
    delete_pack("Alpha")
    shot("12_pack_deleted")
    check(in_whatsapp("alpha"), "WhatsApp keeps it while it can be undone")
    at = where("text", "Undo", seconds=3)
    touch(f"input tap {at['x']:.0f} {at['y']:.0f}")
    until(lambda: order() == ALL, "the pack to come back to the same place")
    check(sums("alpha") == before and not missing("alpha"), "it came back with the same stickers")
    time.sleep(8)
    check(in_whatsapp("alpha") and order() == ALL, "it's still there, also in WhatsApp, once the time is over")
    delete_pack("Alpha", "Beta")
    at = where("text", "Undo", seconds=3)
    touch(f"input tap {at['x']:.0f} {at['y']:.0f}")
    until(lambda: order() == ALL, "both packs to come back to the same places")
    restart()
    check(order() == ALL and not missing("alpha") and not missing("beta"), "everything is there after starting again")


def left(id):
    """Files of a deleted pack, and its directories."""
    return [f for f in shell(f"cd {DATA}/packs && find .").split() if re.match(rf"\./({id}|\.trash_\w+)(/|$)", f)]


def gone(id):
    return pack(id) is None and not left(id) and not in_whatsapp(id)


def time_runs_out():
    seed(whatsapp=["alpha", "beta"])
    delete_pack("Alpha")
    time.sleep(7)
    until(lambda: gone("alpha"), "its files to be deleted, also from WhatsApp", 10)
    check(not shown("text", "Undo") and in_whatsapp("beta"), "it can't be undone anymore, and the other pack stays")


def leave_app():
    seed(whatsapp=["alpha", "beta"])
    delete_pack("Alpha")
    left = time.time()
    shell("input keyevent HOME")
    until(lambda: not in_whatsapp("alpha"), "WhatsApp to lose the pack while the app is in the background", 10)
    print(f"    gone from WhatsApp {time.time() - left:.1f} s after leaving")
    until(lambda: gone("alpha"), "its files to be deleted in the background", 10)
    print(f"    the app is {ask('lifecycle')}")
    check(in_whatsapp("beta"), "the other pack stays in WhatsApp")
    start(wait=False)
    where("text", "Create Pack")
    time.sleep(1)
    shot("13_after_leaving")
    check(not exists("text", "Undo") and not exists("text", "Alpha"), "nothing offers to undo it after coming back")
    # Bringing one back before leaving has to last.
    delete_pack("Beta")
    at = where("text", "Undo", seconds=3)
    touch(f"input tap {at['x']:.0f} {at['y']:.0f}; input keyevent HOME")
    time.sleep(3)
    start(wait=False)
    until(lambda: order() == ALL[1:] and not missing("beta"), "a pack brought back just before leaving to stay")
    check(in_whatsapp("beta"), "it's still in WhatsApp")


def kill_app():
    seed(whatsapp=["alpha"])
    delete_pack("Alpha")
    shell(f"am force-stop {PACKAGE}")
    check(pack("alpha") is None, "the deletion was already saved")
    print(f"    left when it was closed: {left('alpha')}")
    start()
    try:
        until(lambda: gone("alpha"), "starting again to finish deleting", 15)
    finally:
        print(f"    left after starting again: {left('alpha')}, in WhatsApp: {in_whatsapp('alpha')}")
    check(not exists("text", "Alpha"), "the pack isn't shown")


def kill_right_after_saving():
    """Not a check: what stays if the app is closed right after packs.json was saved, before the files are moved."""
    for attempt in range(5):
        seed()
        hold("text", "Alpha")
        where("text", "1 selected")
        tap("text", "Delete")
        where("text", "Delete Alpha?")
        settle()
        at = where("text", "Delete")
        shell(f"input tap {at['x']:.0f} {at['y']:.0f} & while grep -q 'alpha/0_seed' {DATA}/packs/packs.json; do :; done; "
              f"kill -9 $(pidof {PACKAGE})", fail=False)
        closed = left("alpha")[:2]
        start()
        time.sleep(4)
        print(f"    {attempt}: when closed {closed}, after starting again {left('alpha')[:2]}, in packs.json: {pack('alpha') is not None}")


def delete_from_page():
    seed()
    tap("text", "Beta")
    tap("tooltip", "More actions")
    tap("text", "Delete pack")
    where("text", "Delete Beta?")
    tap("text", "Delete")
    where("text", "1 pack deleted")
    shot("14_deleted_from_page")
    at = where("text", "Undo", seconds=3)
    touch(f"input tap {at['x']:.0f} {at['y']:.0f}")
    until(lambda: order() == ALL and not missing("beta"), "the pack to come back")
    where("text", "Beta")
    check(True, "it's in the list again")


def delete_open_sticker():
    seed()
    tap("text", "Alpha")
    before = [s["source"] for s in pack("alpha")["stickers"]]
    tap("sticker", "alpha/2_seed")
    where("tooltip", "Delete sticker")
    shot("15_open_sticker")
    tap("tooltip", "Delete sticker")
    where("text", "1 sticker deleted")
    shot("16_sticker_deleted")
    check(count("alpha") == 5, "it's deleted without asking")
    at = where("text", "Undo", seconds=3)
    touch(f"input tap {at['x']:.0f} {at['y']:.0f}")
    until(lambda: [s["source"] for s in pack("alpha")["stickers"]] == before, "it to come back to the same place")
    check(not missing("alpha"), "its file is still there")
    time.sleep(1)
    tap("sticker", "alpha/2_seed")
    tap("tooltip", "Delete sticker")
    where("text", "1 sticker deleted")
    time.sleep(8)
    check("./alpha/2_seed.webp" not in files() and count("alpha") == 5 and not missing("alpha"),
          "once the time is over, only its file is deleted")


def reorder():
    seed(whatsapp=["alpha"])
    tap("tooltip", "Reorder packs")
    where("text", "Done")
    settle()
    shot("17_reorder")
    first, third = where("icon", HANDLE, 0), where("icon", HANDLE, 2)
    touch(f"input swipe {first['x']:.0f} {first['y']:.0f} {third['x']:.0f} {third['y'] + third['h']:.0f} 1500")
    until(lambda: order() == ["nearly", "beta", "alpha", "motion", "loop"], "the first pack to be third")
    settle()
    name, top = where("text", "Loop"), where("text", "Nearly")
    # input draganddrop waits for the long press of Android, which is shorter than the one of Flutter.
    points = [name["y"] + (top["y"] - 40 - name["y"]) * i / 8 for i in range(9)]
    touch(f"input motionevent DOWN {name['x']:.0f} {points[0]:.0f}; sleep 1; "
          + "; ".join(f"input motionevent MOVE {name['x']:.0f} {y:.0f}" for y in points[1:])
          + f"; sleep 0.5; input motionevent UP {name['x']:.0f} {points[-1]:.0f}")
    moved = ["loop", "nearly", "beta", "alpha", "motion"]
    until(lambda: order() == moved, "holding a pack to move it too")
    check(True, "both ways of dragging are saved")
    tap("text", "Alpha")
    time.sleep(1)
    check(shown("text", "Done"), "tapping a pack doesn't open it meanwhile")
    tap("text", "Done")
    where("text", "Create Pack")
    shot("18_reordered")
    restart()
    check(order() == moved, "the order is the same after starting again")
    rows = [where("text", PACKS[id][0])["y"] for id in moved]
    check(rows == sorted(rows), "the list shows it")
    check(in_whatsapp("alpha"), "WhatsApp keeps its pack")


def all_together():
    seed(whatsapp=["beta"])
    # Another message takes the place of the one to undo.
    delete_pack("Beta")
    tap("text", "Alpha")
    hold("sticker", "alpha/3_seed")
    tap("tooltip", "Move to another pack")
    check(not shown("text", "Beta"), "a deleted pack can't be chosen")
    tap("text", "Nearly")
    where("text", "1 sticker moved to Nearly")
    until(lambda: gone("beta"), "the deleted pack to be gone")
    check((count("alpha"), count("nearly")) == (5, 29) and not missing("nearly"), "the sticker moved meanwhile")
    back()
    where("text", "Create Pack")
    time.sleep(1)
    # Reordering while a deletion can be undone.
    hold("text", "Alpha")
    tap("text", "Delete")
    where("text", "Delete Alpha?")
    settle()
    at, button = where("text", "Delete"), where
    touch(f"input tap {at['x']:.0f} {at['y']:.0f}")
    where("text", "1 pack deleted")
    at = where("tooltip", "Reorder packs")
    touch(f"input tap {at['x']:.0f} {at['y']:.0f}")
    at = where("text", "Undo", seconds=4)
    touch(f"input tap {at['x']:.0f} {at['y']:.0f}")
    until(lambda: order() == ["alpha", "nearly", "motion", "loop"], "undoing while reordering")
    settle()
    first, second = where("icon", HANDLE, 0), where("icon", HANDLE, 1)
    touch(f"input swipe {first['x']:.0f} {first['y']:.0f} {second['x']:.0f} {second['y'] + second['h']:.0f} 1200")
    until(lambda: order() == ["nearly", "alpha", "motion", "loop"], "the pack that came back to be moved")
    tap("text", "Done")
    restart()
    check(order() == ["nearly", "alpha", "motion", "loop"] and not missing("alpha"), "all of it is saved")


def seen_by_whatsapp_after_moving():
    """Not a check: what is left for WhatsApp until the pack is sent to it again."""
    seed(whatsapp=["alpha"])
    tap("text", "Alpha")
    hold("sticker", "alpha/3_seed")
    tap("tooltip", "Move to another pack")
    tap("text", "Beta")
    where("text", "1 sticker moved to Beta")
    config = json.loads(shell(f"cat {DATA}/sticker_packs.json"))["sticker_packs"][0]
    names = [x["image_file"].replace("mzn_fd_", "/") for x in config["stickers"]]
    present = [n for n in names if shell(f"test -f {n} && echo yes", fail=False).strip() == "yes"]
    print(f"    WhatsApp is still told of {len(names)} stickers, {len(present)} of them have a file")


def scrolled_under_the_bar():
    """Not a check: whether the first pack can hide under the app bar, when it stays in place."""
    seed()
    middle = where("text", "Beta")
    def swipe():
        touch(f"input swipe {middle['x']:.0f} {middle['y'] + 200:.0f} {middle['x']:.0f} {middle['y'] - 500:.0f} 300")
        time.sleep(1.5)
    def state():
        return {t: [(round(f["y"]), f["top"]) for f in ask("find", by="text", value=t)] for t in ("Alpha", "Nearly")}
    print(f"    at first: {state()}")
    tap("tooltip", "Reorder packs")
    where("text", "Done")
    swipe()
    print(f"    reordering, scrolled up: {state()}")
    shot("19_reorder_scrolled")
    tap("text", "Done")
    time.sleep(1)
    print(f"    after Done: {state()}")
    hold("text", "Nearly")
    where("text", "1 selected")
    swipe()
    print(f"    selecting, which is the same on main, scrolled up: {state()}")


def reliability():
    """Not a check: how often a touch does nothing, or something else, on this emulator. To compare with main."""
    seed()
    results = {}

    def outcome():
        end = time.time() + 2.5
        while time.time() < end:
            if exists("text", "1 selected"):
                return "selected"
            if exists("text", "6 of 30 stickers"):
                return "opened"
            time.sleep(0.25)
        return "nothing"

    for kind, times in (("cold hold", 10), ("cold tap", 10), ("warm hold", 20), ("warm tap", 20)):
        for _ in range(times):
            if kind.startswith("cold"):
                restart()
            at = where("text", "Alpha")
            settle()
            at = where("text", "Alpha")
            ask("events")
            spot = f"{at['x']:.0f} {at['y']:.0f}"
            shell(f"input swipe {spot} {spot} 800" if "hold" in kind else f"input tap {spot}")
            result = outcome()
            results.setdefault(kind, []).append(result)
            expected = "selected" if "hold" in kind else "opened"
            if result != expected:
                print(f"    {kind} gave {result}: {ask('events')}, {ask('texts')[:3]}")
            if result != "nothing":
                back()
                where("text", "Create Pack")
                settle()
    for kind, found in results.items():
        print(f"    {kind}: { {r: found.count(r) for r in sorted(set(found))} }")


def drags():
    """Not a check: how often dragging a pack by its handle does nothing, and what the app got then."""
    seed()
    print(f"    navigation mode {shell('settings get secure navigation_mode').strip()}, {shell('wm size').strip()}, {shell('wm density').strip()}")
    results = {"just entered": [], "again": []}
    for attempt in range(40):
        if not exists("text", "Done"):
            kind = "just entered"
            tap("tooltip", "Reorder packs")
            where("text", "Done")
            settle()
            if attempt % 4 == 0:
                shot("drags")
        else:
            kind = "again"
        before, started = order(), ask("started")
        first, third = where("icon", HANDLE, 0), where("icon", HANDLE, 2)
        ask("events"), ask("moves"), ask("gestures")
        shell(f"input swipe {first['x']:.0f} {first['y']:.0f} {third['x']:.0f} {third['y'] + third['h']:.0f} 1500")
        expected = before[1:3] + before[:1] + before[3:]
        end = time.time() + 4
        while order() != expected and time.time() < end:
            time.sleep(0.2)
        after = order()
        until(lambda: ask("started"), "the app to answer", 60)
        same = ask("started") == started
        result = "ok" if after == expected else "app started again" if not same else "nothing" if after == before else "elsewhere"
        results[kind].append(result)
        gestures = [re.sub(r"\s+", " ", x) for x in ask("gestures")]
        said = [x for x in gestures if "onUpdate" not in x]
        if result != "ok" or results[kind].count("ok") == 1:
            print(f"    {attempt} {kind}, {result}: {len(gestures) - len(said)} updates")
            for line in said[:45]:
                print(f"        {line[:230]}")
        if result != "ok":
            got = ask("moves")
            print(f"    {attempt} {kind}, {result}: {before[:3]} became {after[:3]}; from {first['y']:.0f} to {third['y']:.0f}; {ask('events')}; "
                  f"{len(got)} moves: {got[:4]} ... {got[-3:]}; reordering: {exists('text', 'Done')}")
        if attempt % 2:
            if exists("text", "Done"):
                tap("text", "Done")
            where("text", "Create Pack")
            settle()
    for kind, found in results.items():
        print(f"    {kind}: { {r: found.count(r) for r in sorted(set(found))} }")


HANDLE = None
TESTS = [move_stickers, move_limit, move_animated, undo_pack, time_runs_out, leave_app, kill_app, delete_from_page,
         delete_open_sticker, reorder, all_together, seen_by_whatsapp_after_moving, scrolled_under_the_bar,
         kill_right_after_saving, reliability, drags]


def main():
    global HANDLE
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(os.path.dirname(os.path.realpath(shutil.which("flutter"))), "../packages/flutter/lib/src/material/icons.dart")) as file:
        HANDLE = re.search(r"IconData drag_handle_rounded = IconData\(0x([0-9a-f]+)", file.read())[1]
    adb("root")
    time.sleep(3)
    adb("wait-for-device")
    shell("settings put global hide_error_dialogs 1")
    adb("forward", "tcp:8765", "tcp:8765")
    prepare()
    names = sys.argv[1:]
    failures = []
    chosen = [test for test in TESTS if not names or test.__name__ in names]
    for test in chosen * int(os.environ.get("TIMES", "1")):
        print(f"=== {test.__name__}", flush=True)
        adb("logcat", "-c", fail=False)
        begin = time.time()
        problem = None
        try:
            test()
        except Exception as error:
            problem = f"{type(error).__name__}: {error}"
            if not isinstance(error, Failed):
                traceback.print_exc(file=sys.stdout)
        errors = []
        try:
            errors = ask("errors")
            if problem:
                print(f"    on the screen: {ask('texts')}")
        except Exception as error:
            print(f"    the app doesn't answer: {error}")
        try:
            if problem:
                shot(f"failed_{test.__name__}")
                print(f"    packs: {[(p['id'], len(p['stickers'])) for p in packs()]}")
        except Exception as error:
            print(f"    {error}")
        if problem:
            # Says why Android or the app itself ended it.
            info = shell(f"dumpsys activity exit-info {PACKAGE}", fail=False)
            for line in [x.strip() for x in info.split("\n") if re.search(r"timestamp=|reason=|importance=|description=", x)][:12]:
                print(f"    closed before: {line[:300]}")
        log = adb("logcat", "-d", "-v", "time", fail=False)
        with open(f"{OUT}/{test.__name__}.log", "w") as file:
            file.write(log)
        if problem:
            for line in [x for x in log.split("\n") if re.search(rf"(Killing|died|lowmemorykiller|lmkd|Force stopping|am_kill).*", x)][-12:]:
                print(f"    {line[:260]}")
        crashes = [line for line in log.split("\n") if re.search(r"FATAL EXCEPTION|Fatal signal|ANR in " + PACKAGE, line)]
        for error in dict.fromkeys(errors):
            print(f"    error in the app: {error}")
        for crash in crashes:
            print(f"    crash: {crash}")
        for line in [line for line in log.split("\n") if "flutter" in line and re.search(r"Couldn't|Failed", line)][:8]:
            print(f"    log: {line}")
        if crashes and not problem:
            problem = crashes[0]
        print(f"{'FAIL' if problem else 'PASS'} {test.__name__} ({time.time() - begin:.0f} s){': ' + problem if problem else ''}", flush=True)
        if problem:
            failures.append(test.__name__)
            print(f"::error::{test.__name__}: {problem}")
    print(f"=== {len(failures)} failed: {failures}")
    sys.exit(bool(failures))


main()
