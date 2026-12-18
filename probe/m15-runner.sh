#!/bin/bash
# m15-runner.sh: runs as root on a GitHub Ubuntu 24.04 machine set up like the class VM (host pmity-lab, user student,
# kit in ~student/pmity-starter-00-meetup, bundle in /opt/pmity-k8s, helm in /usr/local/bin, open-iscsi). Tests the kit's
# k8s/longhornlab.sh offline (no registry) and the commands the module's examples plan to show. Throwaway probe.
set -u
KIT=/home/student/pmity-starter-00-meetup
st() {   # st COMMAND: as student, in the kit, printed first as the page would show it
  echo "student\$ $*"
  sudo -u student -H env PATH=/usr/local/bin:/usr/bin:/bin bash -c "cd $KIT && $*" 2>&1
  echo "[exit $?]"
}
mem() { echo "-- memory ($1)"; free -m; echo "MemAvailable MiB: $(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo)"; }
dsk() { echo "-- disk ($1)"; df -BM --output=used,avail / | tail -1; du -sh /var/lib/rancher /var/lib/longhorn /opt/pmity-k8s 2>/dev/null; }
T0=$(date +%s); el() { echo "[t+$(( $(date +%s) - T0 ))s]"; }

mem before; dsk before
echo "== 1. k3s only"; el
time sudo -u student bash -c "cd $KIT && sudo k8s/longhornlab.sh k3s"; el
st "kubectl get nodes -o wide"
st "kubectl get pods -A"
st "kubectl get storageclass"
st "k3s --version | head -1"
st "sudo k3s crictl images"
mem "k3s only"; dsk "k3s only"

echo "== 2. helm install as the student would"; el
st "helm version --short"
st "helm show chart /opt/pmity-k8s/longhorn-1.13.1.tgz | grep -E '^(name|version|appVersion|kubeVersion):'"
st "time helm install longhorn /opt/pmity-k8s/longhorn-1.13.1.tgz -n longhorn-system --create-namespace -f k8s/longhorn-values.yaml"
st "kubectl -n longhorn-system get pods"
el; time sudo k8s/longhornlab.sh start 2>&1 | tail -3; el
st "kubectl -n longhorn-system get pods -o wide"
st "kubectl -n longhorn-system get daemonsets,deployments"
st "kubectl get storageclass"
st "kubectl get csidrivers"
st "kubectl -n longhorn-system get nodes.longhorn.io"
st "kubectl -n longhorn-system get settings.longhorn.io default-replica-count storage-minimal-available-percentage"
st "kubectl get storageclass longhorn -o yaml | grep -A8 '^parameters'"
st "kubectl -n longhorn-system get engineimages"
st "kubectl get crd | grep -c longhorn.io"
echo "-- any image pull trouble?"; kubectl get events -A 2>/dev/null | grep -i -E 'pull|ErrImage' | head -20
mem "Longhorn running"; dsk "Longhorn running"
echo "-- top memory processes"; ps -eo rss=,comm= --sort=-rss | head -25 | awk '{printf "%6d MiB %s\n", $1/1024, $2}'

echo "== 3. a PVC, a pod writing to it"; el
cat > "$KIT/k8s/m15-pvc.yaml" <<'EOF'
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
chown student: "$KIT/k8s/m15-pvc.yaml"
st "kubectl create namespace lab-storage"
st "kubectl apply -f k8s/m15-pvc.yaml"
st "kubectl -n lab-storage get pvc"
st "time kubectl -n lab-storage wait pod/writer --for=condition=Ready --timeout=300s"
st "kubectl -n lab-storage get pvc"
st "kubectl get pv"
st "kubectl -n longhorn-system get volumes.longhorn.io"
st "kubectl -n longhorn-system get replicas.longhorn.io -o wide"
st "kubectl -n longhorn-system get engines.longhorn.io -o wide"
st "kubectl -n longhorn-system get instancemanagers.longhorn.io"
st "kubectl -n lab-storage exec writer -- df -h /data"
st "kubectl -n lab-storage exec writer -- cat /data/log.txt"
st "kubectl -n lab-storage exec writer -- mount | grep /data"
st "ls -l /dev/longhorn/"
st "lsblk -o NAME,SIZE,TYPE,TRAN,MOUNTPOINTS | grep -v loop"
st "sudo iscsiadm -m session"
st "sudo ls -la /var/lib/longhorn /var/lib/longhorn/replicas"
st "sudo ls -la /var/lib/longhorn/replicas/*"
st "sudo du -sh --apparent-size /var/lib/longhorn/replicas/*; sudo du -sh /var/lib/longhorn/replicas/*"
st "sudo cat /var/lib/longhorn/replicas/*/volume.meta; echo"
st "kubectl -n lab-storage exec writer -- dd if=/dev/zero of=/data/big bs=1M count=200 conv=fsync"
st "sudo du -sh /var/lib/longhorn/replicas/*"
mem "one volume"; dsk "one volume"

echo "== 4. delete the pod: the data stays"; el
st "kubectl -n lab-storage exec writer -- sh -c 'echo order-1001 paid > /data/orders.txt; wc -l /data/log.txt'"
st "kubectl -n lab-storage delete pod writer"
st "kubectl -n longhorn-system get volumes.longhorn.io"
st "kubectl apply -f k8s/m15-pvc.yaml"
st "kubectl -n lab-storage wait pod/writer --for=condition=Ready --timeout=300s"
st "kubectl -n lab-storage exec writer -- cat /data/orders.txt"
st "kubectl -n lab-storage exec writer -- head -2 /data/log.txt"

echo "== 5. snapshot and restore (CSI VolumeSnapshot, Longhorn type snap)"; el
cat > "$KIT/k8s/m15-snap.yaml" <<'EOF'
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshotClass
metadata: {name: longhorn-snap}
driver: driver.longhorn.io
deletionPolicy: Delete
parameters: {type: snap}
---
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshot
metadata: {name: before-change, namespace: lab-storage}
spec:
  volumeSnapshotClassName: longhorn-snap
  source: {persistentVolumeClaimName: lab-data}
EOF
cat > "$KIT/k8s/m15-restore.yaml" <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: lab-restored, namespace: lab-storage}
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: longhorn
  resources: {requests: {storage: 1Gi}}
  dataSource: {name: before-change, kind: VolumeSnapshot, apiGroup: snapshot.storage.k8s.io}
---
apiVersion: v1
kind: Pod
metadata: {name: reader, namespace: lab-storage}
spec:
  containers:
  - name: reader
    image: rancher/mirrored-library-busybox:1.38.0
    command: ['sh', '-c', 'sleep 36000']
    volumeMounts: [{name: data, mountPath: /data}]
  volumes:
  - name: data
    persistentVolumeClaim: {claimName: lab-restored}
EOF
chown student: "$KIT"/k8s/m15-*.yaml
st "kubectl apply -f k8s/m15-snap.yaml"
st "sleep 15; kubectl -n lab-storage get volumesnapshot"
st "kubectl -n longhorn-system get snapshots.longhorn.io"
st "kubectl -n lab-storage exec writer -- sh -c 'echo order-1001 refunded > /data/orders.txt; cat /data/orders.txt'"
st "kubectl apply -f k8s/m15-restore.yaml"
st "kubectl -n lab-storage wait pod/reader --for=condition=Ready --timeout=300s"
st "kubectl -n lab-storage get pvc"
st "kubectl -n lab-storage exec reader -- cat /data/orders.txt"
st "kubectl -n lab-storage exec writer -- cat /data/orders.txt"
st "kubectl -n longhorn-system get volumes.longhorn.io"
mem "two volumes"

echo "== 6. expand the volume while the pod runs"; el
st "kubectl -n lab-storage patch pvc lab-data -p '{\"spec\":{\"resources\":{\"requests\":{\"storage\":\"2Gi\"}}}}'"
st "sleep 30; kubectl -n lab-storage get pvc lab-data"
st "kubectl -n lab-storage exec writer -- df -h /data"
st "kubectl -n lab-storage describe pvc lab-data | tail -12"

echo "== 7. replica count on one node"; el
V=$(kubectl -n lab-storage get pvc lab-data -o jsonpath='{.spec.volumeName}')
st "kubectl -n longhorn-system patch volumes.longhorn.io $V --type merge -p '{\"spec\":{\"numberOfReplicas\":2}}'"
st "sleep 20; kubectl -n longhorn-system get volumes.longhorn.io $V"
st "kubectl -n longhorn-system get replicas.longhorn.io -o wide"
st "kubectl -n longhorn-system get volumes.longhorn.io $V -o jsonpath='{.status.conditions[?(@.type==\"Scheduled\")]}'; echo"
st "kubectl -n longhorn-system patch volumes.longhorn.io $V --type merge -p '{\"spec\":{\"numberOfReplicas\":1}}'"
st "sleep 20; kubectl -n longhorn-system get volumes.longhorn.io $V; kubectl -n longhorn-system get replicas.longhorn.io"

echo "== 8. a Pending PVC (a typing mistake in the StorageClass name)"; el
cat > "$KIT/k8s/m15-typo.yaml" <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: typo-data, namespace: lab-storage}
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: longhorm
  resources: {requests: {storage: 1Gi}}
EOF
chown student: "$KIT/k8s/m15-typo.yaml"
st "kubectl apply -f k8s/m15-typo.yaml"
st "sleep 5; kubectl -n lab-storage get pvc typo-data"
st "kubectl -n lab-storage describe pvc typo-data | tail -6"
st "kubectl -n lab-storage get events --field-selector involvedObject.name=typo-data"
st "kubectl -n lab-storage delete pvc typo-data"

echo "== 9. what one replica means: the replica's data is gone"; el
V2=$(kubectl -n lab-storage get pvc lab-restored -o jsonpath='{.spec.volumeName}')
R2=$(kubectl -n longhorn-system get replicas.longhorn.io -l longhornvolume="$V2" -o jsonpath='{.items[0].metadata.name}')
st "kubectl -n longhorn-system delete replicas.longhorn.io $R2"
st "sleep 30; kubectl -n longhorn-system get volumes.longhorn.io $V2"
st "kubectl -n lab-storage exec reader -- cat /data/orders.txt"
st "kubectl -n lab-storage exec reader -- ls /data"
st "kubectl -n lab-storage get events --sort-by=.lastTimestamp | tail -8"

echo "== 10. default StorageClass: local-path and longhorn"; el
st "kubectl get storageclass"
st "kubectl patch storageclass local-path -p '{\"metadata\":{\"annotations\":{\"storageclass.kubernetes.io/is-default-class\":\"false\"}}}'"
st "kubectl get storageclass"

echo "== 11. lab status, then stop"; el
st "sudo k8s/longhornlab.sh status"
mem "before stop"; dsk "before stop"
el; time sudo -u student bash -c "cd $KIT && sudo k8s/longhornlab.sh stop"; el
st "sudo k8s/longhornlab.sh status"
st "command -v kubectl k3s; ls ~/.kube 2>&1; sudo iscsiadm -m session 2>&1; systemctl is-enabled k3s 2>&1"
mem "after stop"; dsk "after stop"
echo "== 12. start again after stop (second run)"; el
time sudo -u student bash -c "cd $KIT && sudo k8s/longhornlab.sh start"; el
st "kubectl -n longhorn-system get pods"
time sudo -u student bash -c "cd $KIT && sudo k8s/longhornlab.sh stop"; el
dsk "after second stop"
echo "== log"; tail -40 /var/log/pmity-longhornlab.log
echo "probe done"
