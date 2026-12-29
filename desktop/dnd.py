#!/usr/bin/env python3
"""desktop/dnd.py VM FILE: drop FILE from this computer onto the middle of the running VM's screen, through VirtualBox's
own API (IGuestDnDTarget: enter, move, drop, sendData), which is what the VirtualBox window does when a student drags a
file from their laptop onto the VM. Prints each step's result; exit 0 only when VirtualBox reports the data sent."""
import sys
import traceback

vm_name, path = sys.argv[1], sys.argv[2]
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
    x, y = int(w) // 2, int(h) // 2
    print(f"screen {w}x{h}; dropping at {x},{y}")
    fmts = ["text/uri-list"]
    copy = C.DnDAction_Copy
    act = tgt.enter(0, x, y, copy, [copy], fmts)
    print("enter ->", act)
    act = tgt.move(0, x, y, copy, [copy], fmts)
    print("move ->", act)
    res = tgt.drop(0, x, y, copy, [copy], fmts)
    print("drop ->", res)
    fmt = res[0] if isinstance(res, (list, tuple)) else "text/uri-list"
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
