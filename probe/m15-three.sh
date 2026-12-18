#!/bin/bash
# m15-three.sh W BUNDLE: a real three-node cluster on one GitHub machine, for the recorded run of Advanced Starter
# Module 15: three Ubuntu 24.04 VMs (QEMU/KVM, 3 GiB and 2 CPUs each) named host1, host2, host3 on one lab network
# 10.20.0.0/24 (.11, .12, .13, as the course's twohosts.sh), k3s from the same bundle as the class VM (server on host1,
# agents on host2 and host3), Longhorn 1.13.1 with its default 3 replicas. Then: replica placement, data written, a drain
# (the cohort source's way), and a hard power-off of host3 (a real failure), the volume degraded but in use, host3 back and
# the replica rebuilt. Throwaway probe; every command and its output is printed as host1's Terminal would show it.
set -uo pipefail
W=$1; BUNDLE=$2
mkdir -p "$W"; cd "$W"
T0=$(date +%s); el() { echo "[t+$(( $(date +%s) - T0 ))s $(date -u +%H:%M:%S)]"; }
SSHO="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5"
port() { echo $((10020 + $1)); }
on() { local n=$1; shift; sshpass -p pmity ssh -p "$(port "$n")" $SSHO student@127.0.0.1 "$@"; }
cpto() { sshpass -p pmity scp -P "$(port "$1")" $SSHO "$2" student@127.0.0.1:"$3"; }
h1() { echo "student@host1:~\$ $*"; on 1 "$@" 2>&1; echo "[exit $?]"; }

echo "== the lab network and three VMs"; el
curl -fsSL --retry 3 -o base.img https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img
qemu-img info base.img | grep -E 'virtual size|file format'
sudo ip link add br-lab type bridge && sudo ip link set br-lab up
for n in 1 2 3; do
  sudo ip tuntap add dev tap$n mode tap user "$(id -un)" && sudo ip link set tap$n master br-lab && sudo ip link set tap$n up
  qemu-img create -q -f qcow2 -b base.img -F qcow2 host$n.qcow2 20G
  cat > ud$n.yaml <<EOF
#cloud-config
hostname: host$n
manage_etc_hosts: false
users:
  - name: student
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    lock_passwd: false
    plain_text_passwd: pmity
ssh_pwauth: true
write_files:
  - path: /etc/hosts
    content: |
      127.0.0.1 localhost
      10.20.0.11 host1
      10.20.0.12 host2
      10.20.0.13 host3
runcmd:
  - [systemctl, disable, --now, multipathd.socket, multipathd.service]
  - [systemctl, enable, --now, iscsid]
EOF
  cat > nc$n.yaml <<EOF
version: 2
ethernets:
  nat0: {match: {macaddress: "52:54:00:12:34:0$n"}, set-name: nat0, dhcp4: true}
  lab0: {match: {macaddress: "52:54:00:20:00:1$n"}, set-name: lab0, addresses: [10.20.0.1$n/24]}
EOF
  cloud-localds --network-config=nc$n.yaml seed$n.img ud$n.yaml
done
boot() {
  local n=$1
  qemu-system-x86_64 -machine q35 -accel kvm -cpu host -m 3072 -smp 2 -display none -serial file:serial$n.log \
    -drive file=host$n.qcow2,if=virtio -drive file=seed$n.img,if=virtio,format=raw \
    -netdev user,id=u,hostfwd=tcp:127.0.0.1:$(port "$n")-:22 -device virtio-net-pci,netdev=u,mac=52:54:00:12:34:0$n \
    -netdev tap,id=l,ifname=tap$n,script=no,downscript=no -device virtio-net-pci,netdev=l,mac=52:54:00:20:00:1$n \
    -pidfile host$n.pid -daemonize
}
for n in 1 2 3; do boot $n; done
for n in 1 2 3; do
  for i in $(seq 1 60); do on $n true 2>/dev/null && break; sleep 5; done
  on $n "cloud-init status --wait > /dev/null; hostname; ip -4 -br addr show lab0; systemctl is-active iscsid; systemctl is-active multipathd || true"
done
el

echo "== k3s from the bundle: server on host1, agents on host2 and host3"
for n in 1 2 3; do
  cpto $n "$BUNDLE" /tmp/b.tar
  on $n "sudo tar -xf /tmp/b.tar -C /opt && rm /tmp/b.tar && sudo mkdir -p /var/lib/rancher/k3s/agent/images && sudo ln /opt/pmity-k8s/images.tar.zst /var/lib/rancher/k3s/agent/images/ && sudo install -m 755 /opt/pmity-k8s/k3s /usr/local/bin/k3s && sudo install -m 755 /opt/pmity-k8s/helm /usr/local/bin/helm"
done
on 1 "sudo INSTALL_K3S_SKIP_DOWNLOAD=true INSTALL_K3S_EXEC='server --node-ip 10.20.0.11 --flannel-iface lab0 --disable traefik,servicelb,metrics-server --write-kubeconfig-mode 644 --disable-default-registry-endpoint' sh /opt/pmity-k8s/install-k3s.sh > /tmp/k3s.log 2>&1; tail -2 /tmp/k3s.log"
for i in $(seq 1 60); do on 1 "kubectl get node host1 2>/dev/null | grep -q ' Ready'" && break; sleep 5; done
TOKEN=$(on 1 "sudo cat /var/lib/rancher/k3s/server/node-token")
for n in 2 3; do
  on $n "sudo INSTALL_K3S_SKIP_DOWNLOAD=true K3S_URL=https://10.20.0.11:6443 K3S_TOKEN='$TOKEN' INSTALL_K3S_EXEC='agent --node-ip 10.20.0.1$n --flannel-iface lab0 --disable-default-registry-endpoint' sh /opt/pmity-k8s/install-k3s.sh > /tmp/k3s.log 2>&1; tail -2 /tmp/k3s.log"
done
on 1 "mkdir -p ~/.kube && cp /etc/rancher/k3s/k3s.yaml ~/.kube/config"
for i in $(seq 1 60); do [ "$(on 1 "kubectl get nodes --no-headers 2>/dev/null | grep -c ' Ready'")" = 3 ] && break; sleep 5; done
el
h1 "kubectl get nodes -o wide"
on 1 "sudo kubectl apply -f /opt/pmity-k8s/snapshot-crds.yaml -f /opt/pmity-k8s/snapshot-controller.yaml > /dev/null"
cat > values3.yaml <<'EOF'
defaultSettings:
  upgradeChecker: false
longhornUI:
  replicas: 0
EOF
cpto 1 values3.yaml /home/student/longhorn-values.yaml

echo "== Longhorn with its defaults (3 replicas)"; el
h1 "helm install longhorn /opt/pmity-k8s/longhorn-1.13.1.tgz -n longhorn-system --create-namespace -f longhorn-values.yaml | head -6"
for i in $(seq 1 120); do
  r=$(on 1 "kubectl -n longhorn-system get pods --no-headers 2>/dev/null | awk '\$3!=\"Running\"' | wc -l; kubectl get csidriver driver.longhorn.io >/dev/null 2>&1 && echo csi")
  case "$r" in "0"*csi) break ;; esac; sleep 5
done
sleep 20; el
h1 "kubectl -n longhorn-system get pods -o wide | grep -E 'NAME|longhorn-manager|instance-manager|engine-image|csi-plugin'"
h1 "kubectl -n longhorn-system get nodes.longhorn.io"
h1 "kubectl get storageclass longhorn -o jsonpath='{.parameters.numberOfReplicas}{\"\\n\"}'"

echo "== a volume with 3 replicas, its pod on host1"; el
cat > data3.yaml <<'EOF'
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
  nodeSelector: {kubernetes.io/hostname: host1}
  containers:
  - name: writer
    image: rancher/mirrored-library-busybox:1.38.0
    command: ['sh', '-c', 'while true; do date >> /data/log.txt; sleep 5; done']
    volumeMounts: [{name: data, mountPath: /data}]
  volumes:
  - name: data
    persistentVolumeClaim: {claimName: lab-data}
EOF
cpto 1 data3.yaml /home/student/data3.yaml
h1 "kubectl create namespace lab-storage"
h1 "kubectl apply -f data3.yaml"
h1 "kubectl -n lab-storage wait pod/writer --for=condition=Ready --timeout=300s"
h1 "kubectl -n lab-storage get pod writer -o wide"
h1 "kubectl -n longhorn-system get volumes.longhorn.io"
h1 "kubectl -n longhorn-system get replicas.longhorn.io -o custom-columns=NAME:.metadata.name,NODE:.spec.nodeID,STATE:.status.currentState"
h1 "kubectl -n longhorn-system get engines.longhorn.io -o custom-columns=NAME:.metadata.name,NODE:.spec.nodeID,STATE:.status.currentState"
h1 "kubectl -n lab-storage exec writer -- sh -c 'echo order-1001 paid > /data/orders.txt; dd if=/dev/urandom of=/data/big bs=1M count=200 conv=fsync 2>/dev/null; md5sum /data/big'"
for n in 1 2 3; do echo "student@host$n:~\$ sudo du -sh /var/lib/longhorn/replicas/*"; on $n "sudo du -sh /var/lib/longhorn/replicas/*"; done

echo "== the cohort source's way: drain host3, then uncordon"; el
h1 "kubectl drain host3 --ignore-daemonsets --delete-emptydir-data --timeout=120s"
sleep 20
h1 "kubectl get nodes"
h1 "kubectl -n longhorn-system get volumes.longhorn.io"
h1 "kubectl -n longhorn-system get replicas.longhorn.io -o custom-columns=NAME:.metadata.name,NODE:.spec.nodeID,STATE:.status.currentState"
h1 "kubectl -n lab-storage exec writer -- tail -2 /data/log.txt"
h1 "kubectl uncordon host3"
for i in $(seq 1 60); do on 1 "kubectl -n longhorn-system get volumes.longhorn.io --no-headers | grep -q healthy" && break; sleep 5; done
el
h1 "kubectl -n longhorn-system get volumes.longhorn.io"
h1 "kubectl -n longhorn-system get replicas.longhorn.io -o custom-columns=NAME:.metadata.name,NODE:.spec.nodeID,STATE:.status.currentState"

echo "== a real failure: host3 loses power (its VM is killed)"; el
h1 "date -u +%T"
kill -9 "$(cat host3.pid)"; echo "(host3's VM killed at $(date -u +%T))"
for i in $(seq 1 40); do
  echo "--- $(date -u +%T)"; on 1 "kubectl get nodes --no-headers | awk '{print \$1, \$2}' | tr '\n' ' '; echo; kubectl -n longhorn-system get volumes.longhorn.io --no-headers | awk '{print \"volume\", \$2, \$3}'; kubectl -n longhorn-system get replicas.longhorn.io --no-headers -o custom-columns=N:.spec.nodeID,S:.status.currentState | tr '\n' ' '; echo"
  on 1 "kubectl -n longhorn-system get volumes.longhorn.io --no-headers | grep -q degraded" && [ "$i" -gt 6 ] && break
  sleep 10
done
el
h1 "kubectl get nodes"
h1 "kubectl -n longhorn-system get volumes.longhorn.io"
h1 "kubectl -n longhorn-system get replicas.longhorn.io -o custom-columns=NAME:.metadata.name,NODE:.spec.nodeID,STATE:.status.currentState"
h1 "kubectl -n lab-storage exec writer -- cat /data/orders.txt"
h1 "kubectl -n lab-storage exec writer -- sh -c 'echo order-1002 paid >> /data/orders.txt; md5sum /data/big; tail -1 /data/log.txt'"
h1 "kubectl -n longhorn-system get volumes.longhorn.io -o jsonpath='{.items[0].status.conditions[?(@.type==\"Scheduled\")].message}{\"\\n\"}'"
h1 "kubectl -n longhorn-system get settings.longhorn.io replica-replenishment-wait-interval node-down-pod-deletion-policy"

echo "== host3 powers on again"; el
boot 3
for i in $(seq 1 60); do on 3 true 2>/dev/null && break; sleep 5; done
for i in $(seq 1 60); do
  echo "--- $(date -u +%T)"; on 1 "kubectl get nodes --no-headers | awk '{print \$1, \$2}' | tr '\n' ' '; echo; kubectl -n longhorn-system get volumes.longhorn.io --no-headers | awk '{print \"volume\", \$2, \$3}'; kubectl -n longhorn-system get replicas.longhorn.io --no-headers -o custom-columns=N:.spec.nodeID,S:.status.currentState | tr '\n' ' '; echo; kubectl -n longhorn-system get engines.longhorn.io -o jsonpath='{.items[0].status.rebuildStatus}'; echo"
  on 1 "kubectl -n longhorn-system get volumes.longhorn.io --no-headers | grep -q healthy" && break
  sleep 5
done
el
h1 "kubectl get nodes"
h1 "kubectl -n longhorn-system get volumes.longhorn.io"
h1 "kubectl -n longhorn-system get replicas.longhorn.io -o custom-columns=NAME:.metadata.name,NODE:.spec.nodeID,STATE:.status.currentState"
h1 "kubectl -n lab-storage exec writer -- cat /data/orders.txt"
for n in 3; do echo "student@host$n:~\$ sudo du -sh /var/lib/longhorn/replicas/*"; on $n "sudo du -sh /var/lib/longhorn/replicas/*"; done
h1 "kubectl -n longhorn-system get events --sort-by=.lastTimestamp 2>/dev/null | grep -i -E 'rebuil|degrad|fail|healthy' | tail -15"
h1 "kubectl get events -n longhorn-system -o custom-columns=T:.lastTimestamp,R:.reason,M:.message --sort-by=.lastTimestamp | grep -i -E 'rebuil|replica' | tail -15"
for n in 1 2 3; do kill "$(cat host$n.pid)" 2>/dev/null; done
echo "three-node probe done"; el
