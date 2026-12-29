#!/bin/bash
# desktop/session-test.sh PHASE: start the class VM headless in VirtualBox, log in at the login screen by typing (as a
# student), then record what the desktop has: screenshots, session type, guest tools, and a real host-to-guest drag and
# drop (desktop/dnd.py). PHASE A = the VM as imported; PHASE B = the "Ubuntu on Xorg" session chosen for student first.
# Used by .github/workflows/vm-desktop.yml. Output goes to $OUTD/<phase>-*.
set -u
P=${1:?phase}
VM=${VM:-pmity-lab}
O=$OUTD/$P
mkdir -p "$O"
HERE=$(cd "$(dirname "$0")" && pwd)
SSH="sshpass -p pmity ssh -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 -o LogLevel=ERROR student@127.0.0.1"
say() { echo "[$P $(date -u +%H:%M:%S)] $*"; }
shot() { VBoxManage controlvm "$VM" screenshotpng "$O/$1.png" >/dev/null 2>&1 && say "screenshot $1.png" || say "screenshot $1 failed"; }
enter() { VBoxManage controlvm "$VM" keyboardputscancode 1c 9c; }
vmrun() { $SSH "$@"; }
sudo_vm() { $SSH "echo pmity | sudo -S -p '' $*"; }

# what the VM's settings say about the guest services (the student's VirtualBox shows the same in Devices)
VBoxManage modifyvm "$VM" --drag-and-drop bidirectional --clipboard-mode bidirectional
VBoxManage showvminfo "$VM" --machinereadable | grep -iE '^(clipboard|draganddrop)' | tee "$O/modes.txt"

say "starting the VM headless"
VBoxManage startvm "$VM" --type headless
for i in $(seq 1 90); do vmrun true 2>/dev/null && break; sleep 5; done
vmrun true || { say "no SSH after 450 s"; shot no-ssh; }
say "SSH answers"
if [ "$P" = B ]; then
    vmrun 'ls /usr/share/xsessions /usr/share/wayland-sessions' | tee "$O/sessions-available.txt"
    # Ubuntu 24.04 names its Xorg session ubuntu-xorg (xsessions/ubuntu.desktop is the same session name as Wayland's)
    XS=ubuntu-xorg; vmrun "test -f /usr/share/xsessions/$XS.desktop" || say "no /usr/share/xsessions/$XS.desktop"
    say "Xorg session file: $XS"
    # choose it for student the way GDM's gear menu does: AccountsService's Session line
    printf '%s\n' "f=/var/lib/AccountsService/users/student" "touch \$f" \
        "grep -q '^\[User\]' \$f || echo '[User]' >> \$f" \
        "sed -i '/^Session=/d;/^XSession=/d' \$f" \
        "sed -i 's/^\[User\]\$/[User]\nSession=$XS\nXSession=$XS/' \$f" "cat \$f" | vmrun 'cat > /tmp/xs.sh'
    sudo_vm bash /tmp/xs.sh | tee "$O/accountsservice.txt"
    sudo_vm systemctl restart accounts-daemon gdm3 2>&1 | tail -2
    sleep 20
fi
# GDM: wait until the login screen is drawn (the greeter's gnome-shell is up), then a little more
for i in $(seq 1 60); do vmrun 'pgrep -u gdm gnome-shell >/dev/null' && break; sleep 5; done
sleep 25
shot 1-login-screen
say "log in: Enter on the user, then the password"
enter; sleep 4; shot 2-password
VBoxManage controlvm "$VM" keyboardputstring pmity; sleep 1; enter
sleep 60
shot 3-after-login
sleep 30
shot 4-desktop

{
echo "== sessions (loginctl)"
vmrun 'for s in $(loginctl list-sessions --no-legend | awk "{print \$1}"); do loginctl show-session $s -p Name -p Type -p Class -p State -p Desktop; echo; done'
echo "== guest tools packages"
vmrun "dpkg -l | grep -iE 'virtualbox|xserver-xorg-video|xserver-xorg-core|xwayland' | awk '{print \$2, \$3}'"
echo "== guest kernel modules"
vmrun 'lsmod | grep -E "^vbox|vmwgfx"; modinfo -F version vboxguest 2>/dev/null'
echo "== VBoxControl"
vmrun 'VBoxControl --nologo --version; VBoxControl --nologo guestproperty enumerate 2>/dev/null | grep -iE "GuestAdd|OS/|LoggedIn" | head -20'
echo "== guest processes (VBoxClient, VBoxService, VBoxDRMClient, Xorg, gnome-shell)"
vmrun 'ps -eo user,pid,args | grep -E "VBox|Xorg|Xwayland|gnome-shell" | grep -v grep'
echo "== what starts VBoxClient (autostart, Xsession.d)"
vmrun 'ls /etc/xdg/autostart | grep -i vbox; ls /etc/X11/Xsession.d | grep -i vbox; cat /etc/X11/Xsession.d/*vbox* 2>/dev/null; dpkg -L virtualbox-guest-x11 virtualbox-guest-utils | grep -E "autostart|Xsession|bin/VBox"'
echo "== GDM config"
vmrun 'cat /etc/gdm3/custom.conf | grep -v "^#" | grep -v "^$"'
echo "== student AccountsService"
sudo_vm cat /var/lib/AccountsService/users/student
} > "$O/guest.txt" 2>&1
cat "$O/guest.txt"
sudo_vm journalctl -b --no-pager > "$O/journal.txt" 2>&1
vmrun 'cat ~/.local/share/xorg/Xorg.0.log 2>/dev/null || cat /var/log/Xorg.0.log 2>/dev/null' > "$O/Xorg.0.log" 2>&1
vmrun 'ls -la ~/.vboxclient* 2>/dev/null; for f in ~/.vboxclient*.log; do echo "--- $f"; tail -40 "$f"; done' > "$O/vboxclient-logs.txt" 2>&1
grep -iE 'vboxclient|vboxservice|vboxdrm|gnome-shell.*(error|fail|crash)|Xorg.*(EE)|black|segfault' "$O/journal.txt" | tail -60 > "$O/journal-guest-tools.txt"
VBoxManage showvminfo "$VM" --details > "$O/vminfo.txt" 2>&1
grep -iE 'additions|facilit|Clipboard|Drag' -A0 "$O/vminfo.txt" | head -30

say "host-to-guest drag and drop of a file (VirtualBox's IGuestDnDTarget)"
echo "pmity drag and drop test $P $(date -u)" > /tmp/pmity-dnd-test-$P.txt
python3 "$HERE/dnd.py" "$VM" /tmp/pmity-dnd-test-$P.txt 2>&1 | tee "$O/dnd.txt"
sleep 5
shot 5-after-drop
{
echo "== files named pmity-dnd-test-$P.txt in the VM"
vmrun "find / -xdev -name 'pmity-dnd-test-$P.txt' 2>/dev/null; find /tmp /home/student -maxdepth 3 -iname '*dropped*' 2>/dev/null"
} | tee -a "$O/dnd.txt"
vmrun 'for f in ~/.vboxclient*.log; do echo "--- $f"; tail -30 "$f"; done' > "$O/vboxclient-logs-after-drop.txt" 2>&1

say "power off"
sudo_vm systemctl poweroff >/dev/null 2>&1
for i in $(seq 1 30); do VBoxManage showvminfo "$VM" --machinereadable | grep -q '^VMState="poweroff"' && break; sleep 3; done
VBoxManage controlvm "$VM" poweroff >/dev/null 2>&1 || true
sleep 3
exit 0
