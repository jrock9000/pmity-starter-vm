#!/bin/bash
# desktop/install-virtualbox.sh MACHINE_FOLDER: VirtualBox 7.2 from virtualbox.org with its kernel driver on a GitHub
# Linux machine, its Python API, and an X display for its shared clipboard (Xvfb on $DISPLAY, which must be set in the
# job's environment before VirtualBox's service first starts). Used by vm-desktop.yml and vm-release.yml.
set -euxo pipefail
MF=${1:?machine folder}
: "${DISPLAY:?set DISPLAY (for example :99) in the job environment}"
# Ubuntu's own VirtualBox goes first: vm-release.yml installs it earlier in the same job to write the .ova, its kernel
# module does not build on the runner's kernel, and its half-configured packages make every later apt-get install fail
# (run 52483849445). It cannot stay beside Oracle's VirtualBox anyway.
pkill -x VBoxSVC 2>/dev/null || true
ubuntu_vbox=$(dpkg-query -W -f '${Package} ${Status}\n' 'virtualbox*' 2>/dev/null | awk '$1 !~ /^virtualbox-[0-9]/ && $NF != "not-installed" {print $1}' || true)
if [ -n "$ubuntu_vbox" ]; then
    sudo DEBIAN_FRONTEND=noninteractive apt-get purge -y -q $ubuntu_vbox || sudo dpkg --purge --force-all $ubuntu_vbox
fi
if dpkg-query -W -f '${Package} ${Status}\n' 'virtualbox*' 2>/dev/null | awk '$1 !~ /^virtualbox-[0-9]/ && $NF != "not-installed"' | grep .; then
    echo "::error::Ubuntu's VirtualBox packages are still installed"; exit 1
fi
sudo apt-get update -q
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q xvfb xclip sshpass python3-pil python3-setuptools "linux-headers-$(uname -r)"
pgrep -x Xvfb >/dev/null || (Xvfb "$DISPLAY" -screen 0 1280x800x24 >/tmp/xvfb.log 2>&1 &)
sleep 2
# Oracle's signing key; two addresses, with retries (a cut-off download gives gpg nothing to read)
for u in https://www.virtualbox.org/download/oracle_vbox_2016.asc https://download.virtualbox.org/virtualbox/debian/oracle_vbox_2016.asc; do
    curl -fsSL --retry 5 --retry-all-errors --connect-timeout 20 -o /tmp/oracle_vbox_2016.asc "$u" &&
        grep -q 'BEGIN PGP PUBLIC KEY' /tmp/oracle_vbox_2016.asc && break
done
sudo gpg --dearmor --yes -o /usr/share/keyrings/oracle-virtualbox-2016.gpg /tmp/oracle_vbox_2016.asc
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/oracle-virtualbox-2016.gpg] https://download.virtualbox.org/virtualbox/debian noble contrib" |
    sudo tee /etc/apt/sources.list.d/virtualbox.list
sudo apt-get update -q
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q virtualbox-7.2
# VirtualBox and KVM cannot both own the CPU's virtualization (QEMU runs before this, never after)
sudo modprobe -r kvm_intel kvm_amd kvm || true
sudo /sbin/vboxconfig || true
lsmod | grep -E '^vbox' || { echo "::error::VirtualBox kernel driver did not load"; exit 1; }
sudo usermod -aG vboxusers "$USER"
sudo chmod 666 /dev/vboxdrv /dev/vboxdrvu || true
VBoxManage --version
sudo mkdir -p "$MF" && sudo chown "$USER" "$MF"
VBoxManage setproperty machinefolder "$MF"
# Python API for desktop/dnd.py
if ! python3 -c 'import vboxapi' 2>/dev/null; then
    (cd /usr/lib/virtualbox/sdk/installer/python && sudo VBOX_INSTALL_PATH=/usr/lib/virtualbox python3 vboxapisetup.py install --break-system-packages 2>&1 | tail -3) || true
fi
python3 -c 'import vboxapi; print("vboxapi", vboxapi.__file__)'
