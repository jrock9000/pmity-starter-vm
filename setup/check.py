"""check.py: runs both setup launchers against a small fake VM, served from a local web server, case by case.

    python3 setup/check.py COURSE_DIR      # COURSE_DIR: a checkout of jrock9000/pmity-starter-courses (its course/ folder)

pmity-vm.sh runs with bash; pmity-vm-windows.bat's PowerShell part runs with pwsh (looked for on the PATH and in
~/.local/share/pwsh), the way its batch part hands it over. The assemble scripts are the course's own templates
(course/assemble/make.py), filled for the fake image. VBoxManage is a stand-in that records imports.

Cases, for each launcher:
  novbox     no VirtualBox: exit 0, pmity-lab.ova built in the folder, pieces deleted, says VirtualBox is not installed
  import     VirtualBox present: exit 0, one import of that pmity-lab.ova, "Done" with the login
  again      run again: exit 0, no download of pieces, no second import
  offline    assemble script unreachable but already in the folder: uses it, exit 0
  noscript   assemble script unreachable and not in the folder: exit 1, says to check the internet
  broken     a piece missing on the server: exit 1, no import, says to run again
  applemac   (.sh) uname says Darwin arm64: exit 0, nothing downloaded, no folder made, points to Path 2
  five-small PMITY_NODES=5 on a 16 GB computer: exit 1, no import, says 32 GB and the cloud nodes
  five       PMITY_NODES=5 on a 32 GB computer: exit 0, five imports named mercury..jupiter with their memory, each on
             the internal network pmity-intranet and stamped pmity-node:<name>; mars keeps the class VM's ports,
             the others get their own SSH port
  five-again run again: exit 0, no second import
  five-bad   PMITY_NODES=3: exit 1, nothing imported
The .bat is also checked for its cmd part: CRLF line ends, the PowerShell hand-off, pause, exit /b.
"""
import functools
import glob
import hashlib
import http.server
import os
import shutil
import subprocess
import sys
import tempfile
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
errors = []


def check(cond, msg):
    print(("ok   " if cond else "FAIL ") + msg)
    if not cond:
        errors.append(msg)


def pwsh():
    found = shutil.which("pwsh")
    if found:
        return found
    for p in glob.glob(os.path.expanduser("~/.local/share/pwsh*/pwsh")) + glob.glob(os.path.expanduser("~/.local/share/pwsh/*/pwsh")):
        if os.access(p, os.X_OK):
            return p
    return None


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a):
        pass


def serve(root):
    handler = functools.partial(Quiet, directory=root)
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, f"http://127.0.0.1:{srv.server_address[1]}"


FAKE_VBM = r"""#!/usr/bin/env bash
# stand-in VBoxManage: "list vms" prints the VMs recorded in $FAKE_VBOX_STATE; "import FILE [--vmname N ...]" records
# pmity-lab or N; "list hostinfo" reports $FAKE_MEM MB; modifyvm, setextradata and unregistervm are logged
log="$FAKE_VBOX_STATE.log"
case "$1" in
  list) case "$2" in
          hostinfo) echo "Host Information:"; echo "Memory size: ${FAKE_MEM:-16000}MByte"; exit 0 ;;
          *) [ -f "$FAKE_VBOX_STATE" ] && cat "$FAKE_VBOX_STATE"; exit 0 ;;
        esac ;;
  import) echo "$*" >> "$log"; [ -f "$2" ] || exit 1
          name=pmity-lab; prev=""; for a in "$@"; do [ "$prev" = --vmname ] && name=$a; prev=$a; done
          echo "\"$name\" {0b6c7a1e-0000-4000-8000-000000000001}" >> "$FAKE_VBOX_STATE"; exit 0 ;;
  modifyvm|setextradata|unregistervm) echo "$*" >> "$log"
          [ "$1 $3 $4" = "modifyvm --natpf1 delete" ] && echo "no such rule" >&2; exit 0 ;;
esac
exit 2
"""

FAKE_UNAME = """#!/bin/sh
case "$1" in -s) echo Darwin ;; -m) echo arm64 ;; *) echo Darwin ;; esac
"""


def main(course):
    sys.path.insert(0, os.path.join(course, "assemble"))
    import make  # noqa: E402  the course's own assemble-script writer

    ps = pwsh()
    work = tempfile.mkdtemp(prefix="pmity-setup-check-")
    srvdir = os.path.join(work, "server")
    os.makedirs(srvdir)
    image = os.urandom(3 * 1024 * 1024 + 12345)
    ova = os.path.join(work, "image.ova")
    open(ova, "wb").write(image)
    step = 1024 * 1024
    for i in range(0, len(image), step):
        open(os.path.join(srvdir, f"pmity-lab.ova.part{i // step:02d}"), "wb").write(image[i:i + step])
    srv, url = serve(srvdir)
    os.environ["PMITY_VM_BASE_URL"] = url
    make.main(srvdir, ova)
    want = hashlib.sha256(image).hexdigest()

    tools = os.path.join(work, "tools")
    os.makedirs(tools)
    open(os.path.join(tools, "VBoxManage"), "w").write(FAKE_VBM)
    os.chmod(os.path.join(tools, "VBoxManage"), 0o755)
    arm = os.path.join(work, "arm")
    os.makedirs(arm)
    open(os.path.join(arm, "uname"), "w").write(FAKE_UNAME)
    os.chmod(os.path.join(arm, "uname"), 0o755)

    bat = os.path.join(HERE, "pmity-vm-windows.bat")
    raw = open(bat, "rb").read()
    check(b"\r\n" in raw and b"\n" not in raw.replace(b"\r\n", b""), ".bat: CRLF line ends throughout")
    head = raw.decode("ascii").split("#>")[0]
    check("Invoke-Expression $s" in head and "pause" in head and "exit /b %RC%" in head, ".bat: cmd part hands over to PowerShell, pauses, exits with its code")

    launchers = [("sh", ["bash", os.path.join(HERE, "pmity-vm.sh")], "pmity-assemble-vm.sh")]
    if ps:
        launchers.append(("bat", [ps, "-NoProfile", "-Command", "$s = [IO.File]::ReadAllText($env:PMITY_SELF); Invoke-Expression $s"], "pmity-assemble-vm.bat"))
    else:
        print("note pwsh not found: the .bat's PowerShell part is not run here (the vm-setup workflow runs it on Windows)")

    for kind, cmd, asm in launchers:
        home = os.path.join(work, f"home-{kind}")
        os.makedirs(home)
        folder = os.path.join(home, "pmity-vm")
        state = os.path.join(work, f"vbox-{kind}")

        def run(path_extra=None, src=f"{url}/{asm}", vbox=True, nodes=None, mem=None):
            env = {k: v for k, v in os.environ.items() if k not in ("PMITY_VM_BASE_URL", "PMITY_NODES", "FAKE_MEM")}
            env.update(HOME=home, PMITY_ASSEMBLE_URL=src, PMITY_SELF=bat, FAKE_VBOX_STATE=state)
            if nodes:
                env["PMITY_NODES"] = nodes
            if mem:
                env["FAKE_MEM"] = str(mem)
            # a PATH without any real VBoxManage; the stand-in only when vbox
            base = "/usr/bin:/bin"
            env["PATH"] = ":".join(p for p in [path_extra, tools if vbox else None, base] if p)
            env.pop("ProgramFiles", None)
            env.pop("VBOX_MSI_INSTALL_PATH", None)
            p = subprocess.run(cmd, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=300)
            return p.returncode, p.stdout + p.stderr

        def imports():
            return open(state + ".log").read().count("import ") if os.path.exists(state + ".log") else 0

        rc, out = run(vbox=False)
        ovap = os.path.join(folder, "pmity-lab.ova")
        built = os.path.exists(ovap) and hashlib.sha256(open(ovap, "rb").read()).hexdigest() == want
        check(rc == 0 and built and not glob.glob(os.path.join(folder, "pmity-lab.ova.part*")) and "VirtualBox is not installed" in out,
              f"{kind} novbox: exit {rc}, pmity-lab.ova built={built}, pieces deleted, says VirtualBox is not installed")

        rc, out = run()
        check(rc == 0 and imports() == 1 and "Done. Open VirtualBox, click pmity-lab" in out and "password pmity" in out,
              f"{kind} import: exit {rc}, imports={imports()}, says Done with the login")

        rc, out = run()
        check(rc == 0 and imports() == 1 and "already has a VM named pmity-lab" in out and "Downloading" not in out,
              f"{kind} again: exit {rc}, imports={imports()}, no second import, nothing downloaded")

        rc, out = run(src=f"{url}/no-such-script")
        check(rc == 0 and "using the assemble script already in this folder" in out, f"{kind} offline: exit {rc}, used the copy in the folder")

        os.remove(os.path.join(folder, asm))
        rc, out = run(src=f"{url}/no-such-script")
        check(rc == 1 and "Check the internet connection" in out, f"{kind} noscript: exit {rc}, says to check the internet")

        shutil.rmtree(folder)
        os.remove(state)
        os.remove(state + ".log")
        moved = os.path.join(work, "part01.away")
        shutil.move(os.path.join(srvdir, "pmity-lab.ova.part01"), moved)
        rc, out = run()
        check(rc == 1 and imports() == 0 and "not ready yet" in out and "MISSING" in out,
              f"{kind} broken: exit {rc}, imports={imports()}, names the missing piece, says to run again")
        shutil.move(moved, os.path.join(srvdir, "pmity-lab.ova.part01"))
        shutil.rmtree(folder)

        if kind == "sh":
            rc, out = run(path_extra=arm)
            check(rc == 0 and not os.path.exists(folder) and "Apple processor" in out and "Path 2" in out,
                  f"sh applemac: exit {rc}, no folder made, points to Path 2")

        # the five-node lab: the same image imported five times
        for f in (state, state + ".log"):
            if os.path.exists(f):
                os.remove(f)
        rc, out = run(nodes="5", mem=16000)
        check(rc == 1 and imports() == 0 and "32 GB" in out and "cloud nodes" in out,
              f"{kind} five-small: exit {rc}, imports={imports()}, says 32 GB and the cloud nodes")
        rc, out = run(nodes="5", mem=32012)
        log = open(state + ".log").read() if os.path.exists(state + ".log") else ""
        nodes = [("mercury", 4096, 2211), ("venus", 4096, 2212), ("earth", 4096, 2213), ("mars", 6144, None), ("jupiter", 5120, 2215)]
        good = rc == 0 and imports() == 5 and "Five VMs are in VirtualBox" in out
        for n, m, port in nodes:
            good &= f"--vmname {n} --memory {m} --cpus 2" in log
            good &= f"modifyvm {n} --nic2 intnet --intnet2 pmity-intranet --nictype2 82540EM" in log
            good &= f"setextradata {n} VBoxInternal/Devices/pcbios/0/Config/DmiSystemSerial pmity-node:{n}" in log
            if port:
                good &= f"modifyvm {n} --natpf1 ssh,tcp,127.0.0.1,{port},,22" in log and f"modifyvm {n} --natpf1 delete ssh" in log
            else:
                good &= f"modifyvm {n} --natpf1" not in log
        good &= "unregistervm" not in log
        check(good, f"{kind} five: exit {rc}, imports={imports()}, five named nodes with memory, network, stamp and ports")
        if not good:
            print(out); print(log)
        rc, out = run(nodes="5", mem=32012)
        check(rc == 0 and imports() == 5 and out.count("left as it is") == 5,
              f"{kind} five-again: exit {rc}, imports={imports()}, no second import")
        rc, out = run(nodes="3", mem=32012)
        check(rc == 1 and imports() == 5 and "PMITY_NODES is 3" in out, f"{kind} five-bad: exit {rc}, nothing imported")

    srv.shutdown()
    shutil.rmtree(work)
    if errors:
        print(f"\n{len(errors)} failed")
        sys.exit(1)
    print("\nsetup launchers ok" + ("" if ps else " (sh only)"))


if __name__ == "__main__":
    main(os.path.abspath(sys.argv[1]))
