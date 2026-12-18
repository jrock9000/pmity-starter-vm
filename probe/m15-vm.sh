#!/bin/bash
# m15-vm.sh W BUNDLE COURSE: boots the published class VM (starter-vm-d8e124b6fcdb) in QEMU/KVM with the class VM's
# 4096 MB and 2 CPUs, logs the desktop in with Firefox showing a course page, brings it to the Module 13 state, adds
# Module 15's files and runs the kit's k8s/longhornlab.sh, measuring memory, disk and time. Throwaway probe.
set -uo pipefail
W=$1; BUNDLE=$2; C=$3
V=$W/vm; mkdir -p "$V" "$W/shots"
T0=$(date +%s); el() { echo "[t+$(( $(date +%s) - T0 ))s]"; }

echo "== the class VM release"; el
(cd "$V" && gh release download starter-vm-d8e124b6fcdb -R jrock9000/pmity-starter-vm -p 'pmity-lab.ova.part*' -p 'pmity-lab.ova.sha256')
(cd "$V" && cat pmity-lab.ova.part* > pmity-lab.ova && rm pmity-lab.ova.part* && sha256sum -c pmity-lab.ova.sha256) || exit 1
tar -xf "$V/pmity-lab.ova" -C "$V" --wildcards '*.vmdk' && rm "$V/pmity-lab.ova"
qemu-img convert -O qcow2 "$V"/*.vmdk "$V/vm.qcow2" && rm -f "$V"/*.vmdk
qemu-img info "$V/vm.qcow2" | grep -E 'virtual size|disk size'
acc=tcg; [ -w /dev/kvm ] && acc=kvm; echo "accelerator: $acc"
qemu-system-x86_64 -machine pc -global PIIX4_PM.acpi-root-pci-hotplug=off -m 4096 -smp 2 -accel $acc -display none \
  -serial file:$V/serial.log -monitor unix:$V/mon.sock,server,nowait \
  -drive file=$V/vm.qcow2,if=none,id=d0 -device ahci,id=ahci,addr=0d -device ide-hd,drive=d0,bus=ahci.0 \
  -netdev user,id=n0,hostfwd=tcp:127.0.0.1:12222-:22 -device e1000,netdev=n0,addr=03 -vga std -pidfile $V/qemu.pid -daemonize
SSHO="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5"
vm() { sshpass -p pmity ssh -p 12222 $SSHO student@127.0.0.1 "$@"; }
vcp() { sshpass -p pmity scp -P 12222 $SSHO "$@"; }
shot() { echo "screendump $V/$1.ppm" | socat - UNIX-CONNECT:$V/mon.sock > /dev/null; sleep 2
         python3 -c "from PIL import Image; Image.open('$V/$1.ppm').save('$W/shots/$1.png')" && echo "screenshot shots/$1.png"; }
run() { echo "student\$ $*"; vm "$@" 2>&1; echo "[exit $?]"; }
for i in $(seq 1 90); do vm true 2>/dev/null && break; sleep 10; done
vm true || { echo "VM did not answer on ssh"; tail -50 "$V/serial.log"; exit 1; }
el
vm "echo pmity | sudo -S -p '' sh -c 'echo \"student ALL=(ALL) NOPASSWD:ALL\" > /etc/sudoers.d/zz-probe'"
mem() { echo "-- memory ($1)"; vm "free -m; awk '/MemAvailable/ {print \"MemAvailable MiB:\", int(\$2/1024)}' /proc/meminfo; cat /proc/pressure/memory"; }
dsk() { echo "-- disk ($1)"; vm "df -BM --output=used,avail,size / | tail -1; sudo du -sh /var/lib/rancher /var/lib/longhorn /opt/pmity-k8s 2>/dev/null"; }
top() { echo "-- top memory processes ($1)"; vm "ps -eo rss=,comm= --sort=-rss | head -${2:-20} | awk '{printf \"%6d MiB %s\\n\", \$1/1024, \$2}'"; }

echo "== the VM as published"; el
run "cat /etc/os-release | head -2; uname -r; nproc; swapon --show"
run "dpkg -s open-iscsi 2>&1 | head -2; command -v kubectl helm k3s iscsiadm; systemctl is-active docker containerd"
run "dpkg -l | grep -E 'multipath|open-iscsi' ; lsmod | grep -E 'iscsi|dm_' "
mem "booted, login screen"; dsk "as published"; shot 01-login-screen

echo "== the desktop: student logged in (GDM automatic login), Firefox with a course page"; el
vm "sudo sh -c 'printf \"[daemon]\nAutomaticLoginEnable=True\nAutomaticLogin=student\n\" > /etc/gdm3/custom.conf' && sudo systemctl restart gdm3"
sleep 60
run "loginctl list-sessions; pgrep -u student -a gnome-shell | head -2; echo XDG: \$(ls /run/user/1000)"
PAGE=$(vm "ls ~/Desktop/advanced-starter/*.html ~/Desktop/*.html 2>/dev/null | head -1")
echo "page: $PAGE"
WD=$(vm "ls /run/user/1000 | grep -E '^wayland-[0-9]+\$' | head -1")
if [ -n "$WD" ]; then ENVS="WAYLAND_DISPLAY=$WD"; else ENVS="DISPLAY=:0"; fi
vm "export XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus $ENVS; nohup firefox --new-window '$PAGE' < /dev/null > /tmp/ff.log 2>&1 & nohup gnome-terminal < /dev/null > /dev/null 2>&1 &"
sleep 90
run "pgrep -c -u student firefox; pgrep -a -u student gnome-terminal | head -1; tail -3 /tmp/ff.log"
mem "desktop + Firefox + Terminal"; top "desktop + Firefox" 15; shot 02-desktop-firefox

echo "== to the Module 13 state: every ova/packages list and Keycloak (as pmity-update.sh does)"; el
vcp "$C/ova/packages/"adv*.txt student@127.0.0.1:/tmp/
KCVER=$(awk -F= '/^KCVER=/ {print $2}' "$C/ova/build-ova.sh"); KCSHA=$(awk -F= '/^KCSHA=/ {print $2}' "$C/ova/build-ova.sh")
vm "sudo apt-get -qq update && sudo DEBIAN_FRONTEND=noninteractive apt-get -y -qq install \$(sed 's/#.*//' /tmp/adv0*.txt /tmp/adv1[0-3].txt | awk 'NF {print \$1}' | sort -u) > /tmp/apt13.log 2>&1; echo apt exit \$?; tail -2 /tmp/apt13.log"
vm "sudo systemctl disable --now krb5-kdc krb5-admin-server > /dev/null 2>&1; curl -fsSL -o /tmp/kc.zip https://github.com/keycloak/keycloak/releases/download/$KCVER/keycloak-$KCVER.zip && echo '$KCSHA  /tmp/kc.zip' | sha256sum -c --quiet && sudo unzip -q -o /tmp/kc.zip -d /opt && sudo ln -sfn keycloak-$KCVER /opt/keycloak && rm /tmp/kc.zip && (id keycloak >/dev/null 2>&1 || sudo useradd -r -M -d /opt/keycloak -s /usr/sbin/nologin keycloak) && sudo chown -R keycloak:keycloak /opt/keycloak-$KCVER && echo keycloak ok"
vm "sudo apt-get clean"
dsk "Module 13 state (apt cache cleaned)"

echo "== Module 15's files: open-iscsi from apt, the bundle in /opt/pmity-k8s, helm in /usr/local/bin"; el
vm "sudo DEBIAN_FRONTEND=noninteractive apt-get -y -qq install open-iscsi > /tmp/apt15.log 2>&1; echo apt exit \$?; dpkg-query -W -f '\${Installed-Size} KiB \${Package}\n' open-iscsi; sudo apt-get clean"
vcp "$BUNDLE" student@127.0.0.1:/tmp/pmity-k8s-bundle.tar
vm "sudo tar -xf /tmp/pmity-k8s-bundle.tar -C /opt && rm /tmp/pmity-k8s-bundle.tar && cd /opt/pmity-k8s && sha256sum -c --quiet SHA256SUMS && sudo install -m 755 helm /usr/local/bin/helm && sudo rm helm && ls -la /opt/pmity-k8s && du -sh /opt/pmity-k8s"
vcp -r "$C/kit/pmity-starter-00-meetup/k8s" "$C/kit/pmity-starter-00-meetup/oidc" student@127.0.0.1:/home/student/pmity-starter-00-meetup/
dsk "Module 15 files installed, lab not running"
mem "before the lab"

echo "== the lab: sudo k8s/longhornlab.sh start"; el
run "cd ~/pmity-starter-00-meetup && time sudo k8s/longhornlab.sh start"
el
run "kubectl get nodes -o wide; kubectl get pods -A -o wide"
mem "lab up (k3s + Longhorn), desktop + Firefox"; dsk "lab up"; top "lab up" 25
run "sudo cat /sys/fs/cgroup/system.slice/k3s.service/memory.current /sys/fs/cgroup/kubepods.slice/memory.current 2>/dev/null | awk '{printf \"%d MiB\\n\", \$1/1048576}'"
run "swapon --show; grep -E 'Swap(Total|Free)' /proc/meminfo"

echo "== a volume: 1 GiB PVC, a pod writes 200 MB and reads it back"; el
vm "cat > /tmp/pvc.yaml" <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: lab-data, namespace: lab-storage}
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: longhorn
  resources: {requests: {storage: 1Gi}}
---
apiVersion: v1
kind: Pod
metadata: {name: writer, namespace: lab-storage}
spec:
  containers:
  - name: writer
    image: rancher/mirrored-library-busybox:1.38.0
    command: ['sh', '-c', 'while true; do date >> /data/log.txt; sleep 5; done']
    volumeMounts: [{name: data, mountPath: /data}]
  volumes:
  - name: data
    persistentVolumeClaim: {claimName: lab-data}
EOF
run "kubectl create namespace lab-storage && kubectl apply -f /tmp/pvc.yaml && time kubectl -n lab-storage wait pod/writer --for=condition=Ready --timeout=300s"
run "kubectl -n lab-storage exec writer -- dd if=/dev/urandom of=/data/big bs=1M count=200 conv=fsync; kubectl -n lab-storage exec writer -- md5sum /data/big"
run "kubectl -n lab-storage delete pod writer && kubectl apply -f /tmp/pvc.yaml && kubectl -n lab-storage wait pod/writer --for=condition=Ready --timeout=300s && kubectl -n lab-storage exec writer -- md5sum /data/big"
run "kubectl -n longhorn-system get volumes.longhorn.io,replicas.longhorn.io"
mem "lab up with one volume in use"; dsk "one volume, 200 MB written"; top "one volume" 12
run "pgrep -c -u student firefox; sudo dmesg | grep -i -E 'out of memory|oom|killed process' | tail -5; echo dmesg-done"
shot 03-desktop-lab-up

echo "== worst case: Module 13's Keycloak also running"; el
run "cd ~/pmity-starter-00-meetup && sudo oidc/keycloaklab.sh start"
sleep 30
mem "lab + Keycloak + desktop + Firefox"; top "with Keycloak" 12
run "kubectl -n longhorn-system get pods --no-headers | awk '{print \$3}' | sort | uniq -c; kubectl -n lab-storage exec writer -- tail -1 /data/log.txt"
run "sudo dmesg | grep -i -E 'out of memory|oom|killed process' | tail -5; echo dmesg-done"
run "cd ~/pmity-starter-00-meetup && sudo oidc/keycloaklab.sh stop"

echo "== stop"; el
run "cd ~/pmity-starter-00-meetup && time sudo k8s/longhornlab.sh stop"
run "cd ~/pmity-starter-00-meetup && sudo k8s/longhornlab.sh status; sudo iscsiadm -m session 2>&1; command -v kubectl k3s"
mem "after stop"; dsk "after stop"
shot 04-after-stop
echo "== second start (warm: page cache), then stop"; el
run "cd ~/pmity-starter-00-meetup && time sudo k8s/longhornlab.sh start && time sudo k8s/longhornlab.sh stop"
dsk "after the second stop"
run "sudo tail -30 /var/log/pmity-longhornlab.log"
kill "$(cat $V/qemu.pid)" 2>/dev/null || true
echo "vm probe done"; el
