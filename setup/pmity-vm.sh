#!/usr/bin/env bash
# pmity-vm.sh: gets the PMITY class VM ready on a Linux computer or an Intel Mac, from one line pasted into Terminal.
# The course page's Mac and Linux buttons copy that line; it is:
#
#     bash -c "$(curl -fsSL https://github.com/jrock9000/pmity-starter-vm/releases/download/vm-setup/pmity-vm.sh)"
#
# What it does:
#   1. on a Mac with an Apple processor (M1 or later) it stops before downloading anything: the ready-made VM is built
#      for Intel and AMD processors; the course page's Path 2 is for those Macs
#   2. makes the folder pmity-vm in your home folder
#   3. downloads the class VM's assemble script into it and runs it: that script downloads the VM in pieces (about
#      3.7 GB), checks every piece, joins them into pmity-lab.ova, checks it, then deletes the pieces
#   4. if VirtualBox is installed, puts the VM into VirtualBox (once: a VM named pmity-lab already there is left alone)
# Running it again is safe: it downloads only what is still missing and never imports twice.
# For a class mirror or a test: PMITY_VM_DIR (the folder), PMITY_ASSEMBLE_URL (the assemble script's address).

set -u
DIR="${PMITY_VM_DIR:-$HOME/pmity-vm}"
SRC="${PMITY_ASSEMBLE_URL:-https://github.com/jrock9000/pmity-starter-vm/releases/latest/download/pmity-assemble-vm.sh}"
VM="pmity-lab"
OVA="$DIR/pmity-lab.ova"

say() { printf '%s\n' "$*"; }
fail() { say ""; say "ERROR: $*"; exit 1; }

say "PMITY class VM setup"
say ""

if [ "$(uname -s)" = "Darwin" ] && [ "$(uname -m)" = "arm64" ]; then
    say "This Mac has an Apple processor (M1 or later). The ready-made class VM is built for Intel and AMD"
    say "processors, so it cannot run on this Mac. Nothing was downloaded."
    say ""
    say "Use Path 2 on the course page instead: install Ubuntu 24.04 LTS (ARM64) in UTM yourself."
    exit 0
fi

mkdir -p "$DIR" || fail "could not make the folder $DIR"
cd "$DIR" || fail "could not open the folder $DIR"
say "  Folder: $DIR"

# the assemble script carries the checksums of the current VM, so it is fetched fresh each time
get() {
    if command -v curl >/dev/null 2>&1; then curl -fsSL --retry 3 --connect-timeout 20 -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then wget -q --tries=3 --timeout=20 -O "$2" "$1"
    else return 127; fi
}
if get "$SRC" pmity-assemble-vm.sh.new && [ -s pmity-assemble-vm.sh.new ]; then
    mv -f pmity-assemble-vm.sh.new pmity-assemble-vm.sh
else
    rm -f pmity-assemble-vm.sh.new
    [ -f pmity-assemble-vm.sh ] || fail "could not download the VM's assemble script. Check the internet connection, then paste the same line again."
    say "  (could not reach the internet; using the assemble script already in this folder)"
fi
say ""

bash pmity-assemble-vm.sh --delete-pieces ||
    fail "the VM is not ready yet (the reason is above). Paste the same line again: it continues where it stopped."
[ -f "$OVA" ] || fail "pmity-lab.ova is not in $DIR"

say ""
VBM=""
if command -v VBoxManage >/dev/null 2>&1; then
    VBM="$(command -v VBoxManage)"
else
    for p in /Applications/VirtualBox.app/Contents/MacOS/VBoxManage /usr/local/bin/VBoxManage /usr/bin/VBoxManage; do
        [ -x "$p" ] && VBM="$p" && break
    done
fi
if [ -z "$VBM" ]; then
    say "VirtualBox is not installed yet, so the VM is ready but not in VirtualBox."
    say "Install VirtualBox 7 from virtualbox.org, then paste the same line again: it does not download the VM again,"
    say "it only puts it into VirtualBox. (Another hypervisor: import $OVA in it.)"
    exit 0
fi
if "$VBM" list vms 2>/dev/null | grep -q "^\"$VM\" "; then
    say "  OK   VirtualBox already has a VM named $VM; it is left as it is."
else
    say "       Putting the VM into VirtualBox (a few minutes) ..."
    "$VBM" import "$OVA" >/dev/null ||
        fail "VirtualBox could not import the VM. Open VirtualBox, choose File > Import Appliance and pick $OVA"
    "$VBM" list vms 2>/dev/null | grep -q "^\"$VM\" " || fail "VirtualBox does not list $VM after the import."
    say "  OK   the VM $VM is in VirtualBox"
fi
say ""
say "Done. Open VirtualBox, click $VM, then click Start. Log in as student, password pmity."
exit 0
