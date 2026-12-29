#!/usr/bin/env python3
"""desktop/dnd.py VM FILE [copy|all] [X Y]: drop FILE from this computer onto the middle of the running VM's screen, through VirtualBox's
own API (IGuestDnDTarget: enter, move, drop, sendData), which is what the VirtualBox window does when a student drags a
file from their laptop onto the VM. Prints each step's result; exit 0 only when VirtualBox reports the data sent."""
import sys
import time
import traceback

vm_name, path = sys.argv[1], sys.argv[2]
offer = sys.argv[3] if len(sys.argv) > 3 else "all"   # all = copy, move and link, as a file manager's drag offers
at = (int(sys.argv[4]), int(sys.argv[5])) if len(sys.argv) > 5 else None   # drop point; default the screen's middle
try:
    from vboxapi import VirtualBoxManager
except Exception as e:  # noqa: BLE001
    print("DND SKIPPED: VirtualBox's Python API is not importable:", e)
    sys.exit(2)

mgr = VirtualBoxManager(None, None)
vbox = mgr.getVirtualBox()
C = mgr.constants
mach = vbox.findMachine(vm_name)
session = mgr.getSessionObject()
mach.lockMachine(session, C.LockType_Shared)
rc = 1
try:
    guest = session.console.guest
    tgt = guest.dnDTarget
    for attr in ("formats", "protocolVersion"):
        try:
            print(f"target {attr}:", getattr(tgt, attr))
        except Exception as e:  # noqa: BLE001
            print(f"target {attr}: n/a ({e})")
    disp = session.console.display
    w, h, *_ = disp.getScreenResolution(0)
    x, y = at if at else (int(w) // 2, int(h) // 2)
    print(f"screen {w}x{h}; dropping at {x},{y}")
    # a file dragged from the student's laptop arrives as a file list; VirtualBox wants the guest to settle on one format
    fmts = ["text/uri-list"]
    copy = C.DnDAction_Copy
    allowed = [C.DnDAction_Copy] if offer == "copy" else [C.DnDAction_Copy, C.DnDAction_Move, C.DnDAction_Link]
    print("offering actions:", offer)
    fmt = ""
    for attempt in range(1, 4):
        # a real drag: the pointer enters the window and moves over the target for a moment before the button is let go
        act = tgt.enter(0, x - 40, y - 40, copy, allowed, fmts)
        print(f"try {attempt}: enter ->", act)
        for i in range(8):
            time.sleep(0.4)
            act = tgt.move(0, x - 40 + 5 * i, y - 40 + 5 * i, copy, allowed, fmts)
        print(f"try {attempt}: move ->", act)
        time.sleep(1)
        res = tgt.drop(0, x, y, copy, allowed, fmts)
        print(f"try {attempt}: drop ->", res)
        # drop returns (action, format): the action the guest chose, and the format it asked for
        fmt = next((v for v in res if isinstance(v, str)), "") if isinstance(res, (list, tuple)) else ""
        if fmt:
            break
        try:
            tgt.leave(0)
        except Exception:  # noqa: BLE001
            pass
        time.sleep(3)
    if not fmt:
        print("DND FAILED: the guest accepted no format at the drop point")
    else:
        data = ("file://" + path + "\r\n").encode()
        prog = tgt.sendData(0, fmt, list(data))
        prog.waitForCompletion(60000)
        print("sendData: completed", prog.completed, "resultCode", prog.resultCode)
        if prog.resultCode == 0:
            print("DND SENT: VirtualBox reports the file sent to the guest")
            rc = 0
        else:
            try:
                print("DND FAILED:", prog.errorInfo.text)
            except Exception:  # noqa: BLE001
                print("DND FAILED (no error text)")
except Exception:  # noqa: BLE001
    print("DND FAILED with an exception:")
    traceback.print_exc()
finally:
    session.unlockMachine()
sys.exit(rc)
