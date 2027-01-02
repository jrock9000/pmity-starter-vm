#!/bin/bash
# desktop/session-test.sh NAME: start the class VM headless in VirtualBox, log in at the login screen by typing (as a
# student), then record what the desktop has: screenshots, session type, guest tools, and a real host-to-guest drag and
# drop of a file (desktop/dnd.py). Used by .github/workflows/vm-desktop.yml. Output goes to $OUTD/NAME/.
#
# Variants (environment), for finding what the VM needs; leave them unset to test the VM exactly as built:
#   SESSION=xorg            choose "Ubuntu on Xorg" for student first (AccountsService, as GDM's gear menu does)
#   XDRIVER=modesetting     make Xorg use its modesetting driver (/etc/X11/xorg.conf.d) instead of the vmware one
#   VRAM=128                the VM's video memory in MB
#   NO_WELCOME=1            mark GNOME Initial Setup done for student (no "Welcome to Ubuntu" window)
#   GDM_XORG=1              WaylandEnable=false in /etc/gdm3/custom.conf: the login screen and every session use Xorg
#   ACCEL3D=1               the VM's 3D acceleration on
#   DND=bidirectional       the VM's drag-and-drop mode (default: as the VM has it)
#   NO_UPGRADE=1            Prompt=never in /etc/update-manager/release-upgrades (no "Upgrade Available" window)
#   CANDIDATE=1             install desktop/candidate/ as the new build does: Xorg modesetting driver, display refresh at login
#   GA_UPSTREAM=1           replace Ubuntu's VirtualBox guest tools (7.0.16) with VirtualBox's own Guest Additions of
#                           this computer's VirtualBox version (VBoxLinuxAdditions.run from its ISO), then reboot
#   FRONTEND=gui            start the VM in VirtualBox's window (on $DISPLAY) as a student does; headless VirtualBox
#                           runs its shared clipboard in "headless mode", without this computer's clipboard
#   NUDGE=1                 after login, try ways to make the display redraw (xrandr in the student session)
# The script prints RESULT lines; with STRICT=1 it exits 1 unless the desktop is drawn and the drop arrives.
set -u
P=${1:?name}
VM=${VM:-pmity-lab}
O=$OUTD/$P
mkdir -p "$O"
HERE=$(cd "$(dirname "$0")" && pwd)
SSH="sshpass -p pmity ssh -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 -o LogLevel=ERROR student@127.0.0.1"
say() { echo "[$P $(date -u +%H:%M:%S)] $*"; }
colours() { python3 -c "from PIL import Image; im=Image.open('$1'); print(im.size, 'colours:', len(set(im.convert('L').getdata())))" 2>&1 | tail -1; }
shot() { VBoxManage controlvm "$VM" screenshotpng "$O/$1.png" >/dev/null 2>&1 && say "screenshot $1.png $(colours "$O/$1.png")" || say "screenshot $1 failed"; }
enter() { VBoxManage controlvm "$VM" keyboardputscancode 1c 9c; }
# every command in the VM has a time limit: a hung command must fail the step, not the whole run
vmrun() { timeout 180 $SSH "$@"; }
sudo_vm() { timeout 300 $SSH "echo pmity | sudo -S -p '' $*"; }
FAIL=0
result() { echo "RESULT $P: $*" | tee -a "$O/result.txt" "$OUTD/results.txt"; }

# every variant starts from the VM as imported: a snapshot taken before the first one, restored before each
if VBoxManage snapshot "$VM" list --machinereadable 2>/dev/null | grep -q '"as-imported"'; then
    VBoxManage snapshot "$VM" restore as-imported >/dev/null
else
    VBoxManage snapshot "$VM" take as-imported >/dev/null
fi
[ -n "${VRAM:-}" ] && VBoxManage modifyvm "$VM" --vram "$VRAM"
[ -n "${DND:-}" ] && VBoxManage modifyvm "$VM" --drag-and-drop "$DND"
VBoxManage modifyvm "$VM" --accelerate-3d "$([ -n "${ACCEL3D:-}" ] && echo on || echo off)"
VBoxManage showvminfo "$VM" --machinereadable | grep -iE '^(vram|graphicscontroller|accelerate3d|audio|audio_out|clipboard|draganddrop)=' | tee "$O/settings.txt"

say "starting the VM headless"
VBoxManage startvm "$VM" --type "${FRONTEND:-headless}"
for i in $(seq 1 90); do vmrun true 2>/dev/null && break; sleep 5; done
vmrun true || { say "no SSH after 450 s"; shot no-ssh; result "no SSH"; exit 1; }
say "SSH answers"

changed=0
if [ "${SESSION:-}" = xorg ]; then
    # Ubuntu 24.04 names its Xorg session ubuntu-xorg (xsessions/ubuntu.desktop has the same name as Wayland's)
    printf '%s\n' "f=/var/lib/AccountsService/users/student" "touch \$f" \
        "grep -q '^\[User\]' \$f || echo '[User]' >> \$f" \
        "sed -i '/^Session=/d;/^XSession=/d' \$f" \
        "sed -i 's/^\[User\]\$/[User]\nSession=ubuntu-xorg\nXSession=ubuntu-xorg/' \$f" "cat \$f" | vmrun 'cat > /tmp/xs.sh'
    sudo_vm bash /tmp/xs.sh > "$O/accountsservice.txt"; changed=1
fi
if [ "${XDRIVER:-}" = modesetting ]; then
    printf 'Section "Device"\n    Identifier "VirtualBox VMSVGA"\n    Driver "modesetting"\nEndSection\n' | vmrun 'cat > /tmp/20-pmity-display.conf'
    sudo_vm "sh -c 'mkdir -p /etc/X11/xorg.conf.d && cp /tmp/20-pmity-display.conf /etc/X11/xorg.conf.d/'"; changed=1
fi
if [ -n "${GDM_XORG:-}" ]; then
    sudo_vm "sed -i 's/^#\?WaylandEnable=.*/WaylandEnable=false/' /etc/gdm3/custom.conf"
    sudo_vm "grep -q '^WaylandEnable=false' /etc/gdm3/custom.conf || sed -i 's/^\[daemon\]\$/[daemon]\nWaylandEnable=false/' /etc/gdm3/custom.conf"
    changed=1
fi
if [ -n "${CANDIDATE:-}" ]; then
    for f in 20-pmity-display.conf pmity-display-refresh pmity-display-refresh.desktop pmity-drop pmity-drop.desktop; do vmrun "cat > /tmp/$f" < "$HERE/candidate/$f"; done
    sudo_vm "sh -c 'install -D -m 644 /tmp/20-pmity-display.conf /etc/X11/xorg.conf.d/20-pmity-display.conf && install -m 755 /tmp/pmity-display-refresh /tmp/pmity-drop /usr/local/bin/ && install -m 644 /tmp/pmity-display-refresh.desktop /etc/xdg/autostart/ && install -m 644 /tmp/pmity-drop.desktop /usr/share/applications/'"
    changed=1
fi
if [ -n "${NO_UPGRADE:-}" ]; then
    sudo_vm "sed -i 's/^Prompt=.*/Prompt=never/' /etc/update-manager/release-upgrades"; changed=1
fi
if [ -n "${NO_WELCOME:-}" ]; then
    vmrun 'mkdir -p ~/.config && echo yes > ~/.config/gnome-initial-setup-done'
fi
if [ -n "${GA_UPSTREAM:-}" ]; then
    v=$(VBoxManage --version | sed 's/r.*//; s/_.*//')
    iso=/usr/share/virtualbox/VBoxGuestAdditions.iso
    [ -f "$iso" ] || { iso=/tmp/VBoxGuestAdditions_$v.iso; curl -fsSL --retry 5 -o "$iso" "https://download.virtualbox.org/virtualbox/$v/VBoxGuestAdditions_$v.iso"; }
    say "Guest Additions $v from $iso"
    vmrun 'cat > /tmp/ga.iso' < "$iso"
    {
    sudo_vm "DEBIAN_FRONTEND=noninteractive apt-get purge -y -q virtualbox-guest-utils virtualbox-guest-x11" | tail -3
    sudo_vm "sh -c 'mkdir -p /mnt/ga && mount -o loop,ro /tmp/ga.iso /mnt/ga && sh /mnt/ga/VBoxLinuxAdditions.run --nox11; echo rc=\$?; umount /mnt/ga'"
    vmrun 'ls /usr/src | grep -i headers; ls /opt | grep -i VBox; command -v VBoxClient VBoxDRMClient; VBoxControl --nologo --version'
    } > "$O/ga-install.txt" 2>&1
    tail -25 "$O/ga-install.txt"
    say "reboot after the Guest Additions"
    sudo_vm systemctl reboot >/dev/null 2>&1; sleep 20
    for i in $(seq 1 90); do vmrun true 2>/dev/null && break; sleep 5; done
    changed=0
fi
if [ $changed = 1 ]; then
    sudo_vm systemctl restart accounts-daemon gdm3 2>&1 | tail -2
    sleep 15
fi
# GDM: wait until the login screen is drawn (the greeter's gnome-shell is up), then a little more
for i in $(seq 1 60); do vmrun 'pgrep -u gdm gnome-shell >/dev/null' && break; sleep 5; done
sleep 25
shot 1-login-screen
# how long the VM took to start in this VirtualBox, and its slowest services (a student laptop took 1 min 45 s on 2027-01-02)
vmrun 'systemd-analyze; systemd-analyze blame | head -15' > "$O/startup.txt" 2>&1 || true
result "startup: $(head -1 "$O/startup.txt")"
say "log in: Enter on the user, then the password"
enter; sleep 4; shot 2-password
VBoxManage controlvm "$VM" keyboardputstring pmity; sleep 1; enter
sleep 60
shot 3-after-login
c=$(colours "$O/3-after-login.png"); n=${c##*colours: }
if [ "${n:-0}" -gt 50 ] 2>/dev/null; then result "desktop drawn after login, no resize ($c)"; else result "BLACK AFTER LOGIN until the window is resized ($c)"; FAIL=1; fi
if [ -n "${NUDGE:-}" ]; then
    X='DISPLAY=:0 XAUTHORITY=/run/user/1000/gdm/Xauthority'
    out=$(vmrun "$X xrandr | awk '/ connected/{print \$1; exit}'")
    cur=$(vmrun "$X xrandr | awk '/\\*/{print \$1; exit}'")
    say "output $out, mode $cur"
    vmrun "$X xrandr --output $out --auto"; sleep 5; shot 3a-nudge-auto
    c=$(colours "$O/3a-nudge-auto.png"); n=${c##*colours: }
    [ "${n:-0}" -gt 50 ] 2>/dev/null && result "nudge xrandr --auto: drawn ($c)" || result "nudge xrandr --auto: still black ($c)"
    other=$(vmrun "$X xrandr | awk '/^ +[0-9]+x[0-9]+/{print \$1}' | grep -vx '$cur' | tail -1")
    vmrun "$X xrandr --output $out --mode $other; sleep 1; $X xrandr --output $out --mode $cur"; sleep 5; shot 3b-nudge-mode-and-back
    c=$(colours "$O/3b-nudge-mode-and-back.png"); n=${c##*colours: }
    [ "${n:-0}" -gt 50 ] 2>/dev/null && result "nudge mode $other and back to $cur: drawn ($c)" || result "nudge mode $other and back: still black ($c)"
fi
# a laptop-sized VirtualBox window: the size hint the VirtualBox window sends when the student resizes it
VBoxManage controlvm "$VM" setvideomodehint 1440 900 32
sleep 20
shot 4-desktop-1440x900
c=$(colours "$O/4-desktop-1440x900.png")
n=${c##*colours: }
if [ "${n:-0}" -gt 50 ] 2>/dev/null; then result "desktop drawn ($c)"; else result "DESKTOP NOT DRAWN ($c)"; FAIL=1; fi

{
echo "== sessions (loginctl)"
vmrun 'for s in $(loginctl list-sessions --no-legend | awk "{print \$1}"); do loginctl show-session $s -p Name -p Type -p Class -p State; echo; done'
echo "== guest tools packages"
vmrun "dpkg -l | grep -iE 'virtualbox|xserver-xorg-video-vmware|xserver-xorg-core|xwayland' | awk '{print \$2, \$3}'"
echo "== guest kernel modules"
vmrun 'lsmod | grep -E "^vbox|vmwgfx"'
echo "== VBoxControl"
vmrun 'VBoxControl --nologo --version'
echo "== guest processes (VBoxClient, VBoxService, Xorg, gnome-shell)"
vmrun 'ps -eo user,pid,args | grep -E "VBox|Xorg|Xwayland|gnome-shell$" | grep -v grep'
echo "== screen (xrandr in the student session)"
vmrun 'DISPLAY=:0 XAUTHORITY=/run/user/1000/gdm/Xauthority xrandr 2>&1 | head -5'
echo "== xorg.conf.d, GDM config, AccountsService"
vmrun 'ls /etc/X11/xorg.conf.d 2>/dev/null; grep -v "^#" /etc/gdm3/custom.conf | grep -v "^$"'
sudo_vm cat /var/lib/AccountsService/users/student
} > "$O/guest.txt" 2>&1
cat "$O/guest.txt"
grep -q 'Type=x11' "$O/guest.txt" && result "session Xorg" || result "session not Xorg ($(grep -m1 -o 'Type=[a-z]*' "$O/guest.txt"))"
for s in clipboard draganddrop; do
    grep -q "VBoxClient --$s" "$O/guest.txt" && result "VBoxClient --$s running" || { result "VBoxClient --$s NOT running"; FAIL=1; }
done
sudo_vm journalctl -b --no-pager > "$O/journal.txt" 2>&1
vmrun 'cat ~/.local/share/xorg/Xorg.0.log 2>/dev/null' > "$O/Xorg.0.log" 2>&1

# shared clipboard, both ways: this computer's clipboard is the X display VirtualBox runs on (Xvfb, $DISPLAY); the
# VM's is the student's Xorg session. xclip is put in the VM for the test only (the next variant starts from the snapshot).
if [ -n "${DISPLAY:-}" ] && command -v xclip >/dev/null; then
    sudo_vm "DEBIAN_FRONTEND=noninteractive apt-get install -y -q xclip" >/dev/null 2>&1
    GX='DISPLAY=:0 XAUTHORITY=/run/user/1000/gdm/Xauthority'
    t1="pmity host to VM $P $RANDOM"
    # xclip -i stays in the background to own the selection: its output goes nowhere, or SSH would wait for it forever
    printf '%s' "$t1" | xclip -selection clipboard -i >/dev/null 2>&1; sleep 4
    vmrun "$GX timeout 10 xclip -selection clipboard -o -t TARGETS 2>&1" > "$O/clipboard-vm-targets.txt"
    got=$(vmrun "$GX timeout 10 xclip -selection clipboard -o -t UTF8_STRING 2>&1")
    [ "$got" = "$t1" ] && result "clipboard laptop -> VM: ok" || { result "CLIPBOARD laptop -> VM: got '$got'"; FAIL=1; }
    t2="pmity VM to host $P $RANDOM"
    vmrun "printf '%s' '$t2' | $GX xclip -selection clipboard -i >/dev/null 2>&1; sleep 1"; sleep 4
    timeout 10 xclip -selection clipboard -o -t TARGETS > "$O/clipboard-host-targets.txt" 2>&1
    got=$(timeout 10 xclip -selection clipboard -o -t UTF8_STRING 2>&1)
    [ "$got" = "$t2" ] && result "clipboard VM -> laptop: ok" || { result "CLIPBOARD VM -> laptop: got '$got'"; FAIL=1; }
else
    result "clipboard not tested (no X display or xclip on this computer)"
fi

# host-to-guest drag and drop of a file (VirtualBox's IGuestDnDTarget), onto the desktop and into a Files window, with
# copy only and with copy, move and link offered (what a file manager's drag offers)
drop() {  # drop NAME OFFER WHERE [X Y]: WHERE names the target for the report; X Y = drop point (default: the middle)
    local name=$1 offer=$2 where=$3 F=pmity-dnd-$P-$1.txt
    echo "pmity drag and drop test $P $name $(date -u)" > "/tmp/$F"
    say "drop $name: onto the $where, offering $offer"
    { echo "=== $name: $where, offering $offer"; python3 "$HERE/dnd.py" "$VM" "/tmp/$F" "$offer" ${4:-} ${5:-} 2>&1; } >> "$O/dnd.txt"
    sleep 8
    shot "5-drop-$name"
    local found; found=$(vmrun "find /home/student /tmp -xdev -name '$F' 2>/dev/null" | head -1)
    if [ -n "$found" ] && [ "$(vmrun "cat '$found'")" = "$(cat "/tmp/$F")" ]; then
        result "drag and drop $name ($where, offering $offer): the file arrived intact in $(dirname "$found")"
    else
        result "DRAG AND DROP $name ($where, offering $offer): the file did not arrive"; DNDFAIL=$((DNDFAIL+1))
    fi
}
DNDFAIL=0
GX='DISPLAY=:0 XAUTHORITY=/run/user/1000/gdm/Xauthority DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus'
sudo_vm "DEBIAN_FRONTEND=noninteractive apt-get install -y -q xdotool" >/dev/null 2>&1   # for the test only
front() {  # front NAME-PATTERN: that window fills the screen, on top
    vmrun "$GX xdotool search --onlyvisible --name '$1' windowactivate --sync windowsize 100% 100% windowmove 0 0" >/dev/null 2>&1
    sleep 3
}
drop D2 all desktop
vmrun "$GX setsid nautilus --new-window /home/student/Downloads >/dev/null 2>&1 < /dev/null &"; sleep 8; front Downloads
drop D3 all files
vmrun "$GX setsid gnome-terminal >/dev/null 2>&1 < /dev/null &"; sleep 8; front student@
shot 5-terminal
drop T2 all terminal
if ! vmrun 'test -x /usr/local/bin/pmity-drop'; then
    result "DROP WINDOW: /usr/local/bin/pmity-drop is not in the VM"; FAIL=1
else
    vmrun "pkill -f gnome-terminal-server; $GX nautilus -q" >/dev/null 2>&1; sleep 3
    vmrun "$GX setsid /usr/local/bin/pmity-drop >/tmp/pmity-drop.log 2>&1 < /dev/null &"; sleep 8
    { echo "== pmity-drop process"; vmrun 'pgrep -af pmity-drop'; echo "== its output"; vmrun 'cat /tmp/pmity-drop.log';
      echo "== windows"; vmrun "$GX xdotool search --onlyvisible --name 'Drop files here'"; } >> "$O/dnd.txt" 2>&1
    front 'Drop files here'
    shot 5-drop-window
    # the drop point: the middle of the drop window, wherever it is
    eval "$(vmrun "$GX xdotool search --onlyvisible --name 'Drop files here' getwindowgeometry --shell" | tail -6)"
    cx=$((X + WIDTH / 2)); cy=$((Y + HEIGHT / 2))
    say "drop window at ${X},${Y} ${WIDTH}x${HEIGHT}; dropping at ${cx},${cy}"
    drop T1 all drop-window "$cx" "$cy"
    drop T1b copy drop-window "$cx" "$cy"
    shot 5-drop-window-after
    vmrun 'ls -la ~/Downloads | grep pmity-dnd' | tee -a "$O/dnd.txt"
    # the student-facing promise: a file dragged from the laptop lands in Downloads through the drop window
    grep -q 'drag and drop T1 (drop-window' "$OUTD/results.txt" && vmrun "test -f ~/Downloads/pmity-dnd-$P-T1.txt" &&
        result "drop window: pmity-dnd-$P-T1.txt is in ~/Downloads" || { result "DROP WINDOW: the file is not in ~/Downloads"; FAIL=1; }
fi
sudo_vm journalctl -b --no-pager 2>/dev/null | grep -iE 'dnd|drag' | tail -40 > "$O/journal-dnd.txt"

# VirtualBox's own log of the VM (shared clipboard and drag and drop, host side) and the VM's, after the tests
CFG=$(VBoxManage showvminfo "$VM" --machinereadable | sed -n 's/^CfgFile="\(.*\)"$/\1/p')
cp "$(dirname "$CFG")/Logs/VBox.log" "$O/VBox.log" 2>/dev/null
grep -hiE 'shcl|clipboard|dnd|drag' "$O/VBox.log" > "$O/vbox-log-clipboard-dnd.txt" 2>/dev/null
sudo_vm journalctl -b --no-pager 2>/dev/null | grep -iE 'shcl|clipboard' | tail -60 > "$O/journal-clipboard.txt"
sudo_vm journalctl -b --no-pager -t pmity-display-refresh 2>/dev/null > "$O/journal-display-refresh.txt"
say "power off"
sudo_vm systemctl poweroff >/dev/null 2>&1
for i in $(seq 1 40); do VBoxManage showvminfo "$VM" --machinereadable | grep -q '^VMState="poweroff"' && break; sleep 3; done
VBoxManage controlvm "$VM" poweroff >/dev/null 2>&1 || true
sleep 3
[ "${STRICT:-}" = 1 ] && exit $FAIL
exit 0
