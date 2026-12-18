#!/bin/bash
# m15-bundle.sh OUTDIR: builds the Module 15 Kubernetes bundle (k3s, its installer, helm, Longhorn's chart, the CSI
# snapshot add-on and every image, pinned) into OUTDIR/pmity-k8s-bundle.tar. Throwaway probe, never merged.
set -euo pipefail
O=$1
D=$O/pmity-k8s; rm -rf "$D"; mkdir -p "$D"
K3S=v1.37.4+k3s1; K3SU=v1.37.4%2Bk3s1
LH=1.13.1
HELM=v3.22.2; HELMSHA=ceb5ab7ba9f8e973a79c23fe68b5932dbf4f943cb2de0679aaf54e68794a9ffd
SNAP=v8.7.1
cd "$O"

echo "== k3s $K3S (binary checked against the release's sha256sum-amd64.txt)"
curl -fsSL --retry 3 -o "$D/k3s" "https://github.com/k3s-io/k3s/releases/download/$K3SU/k3s"
curl -fsSL --retry 3 -o sums "https://github.com/k3s-io/k3s/releases/download/$K3SU/sha256sum-amd64.txt"
echo "$(awk '$2=="k3s"{print $1}' sums)  $D/k3s" | sha256sum -c
chmod 755 "$D/k3s"
curl -fsSL --retry 3 -o "$D/install-k3s.sh" "https://raw.githubusercontent.com/k3s-io/k3s/$K3SU/install.sh"
head -3 "$D/install-k3s.sh"

echo "== helm $HELM"
curl -fsSL --retry 3 -o helm.tgz "https://get.helm.sh/helm-$HELM-linux-amd64.tar.gz"
echo "$HELMSHA  helm.tgz" | sha256sum -c
tar -xzf helm.tgz linux-amd64/helm && mv linux-amd64/helm "$D/helm" && rmdir linux-amd64

echo "== Longhorn chart $LH"
"$D/helm" repo add longhorn https://charts.longhorn.io > /dev/null
"$D/helm" pull longhorn/longhorn --version "$LH" -d "$D"
ls -l "$D/longhorn-$LH.tgz"

echo "== CSI snapshot add-on $SNAP (CRDs and the snapshot controller, 1 replica)"
G="https://raw.githubusercontent.com/kubernetes-csi/external-snapshotter/$SNAP"
for c in volumesnapshotclasses volumesnapshotcontents volumesnapshots; do
  curl -fsSL "$G/client/config/crd/snapshot.storage.k8s.io_$c.yaml"; echo "---"
done > "$D/snapshot-crds.yaml"
{ curl -fsSL "$G/deploy/kubernetes/snapshot-controller/rbac-snapshot-controller.yaml"; echo "---"
  curl -fsSL "$G/deploy/kubernetes/snapshot-controller/setup-snapshot-controller.yaml" | sed 's/replicas: 2/replicas: 1/'
} > "$D/snapshot-controller.yaml"
SNAPIMG=$(awk '/image:/ {print $2; exit}' "$D/snapshot-controller.yaml")
grep -n 'replicas:\|image:' "$D/snapshot-controller.yaml"

echo "== images"
IMAGES="docker.io/rancher/mirrored-pause:3.10.2 docker.io/rancher/mirrored-coredns-coredns:1.15.0
docker.io/rancher/local-path-provisioner:v0.0.38 docker.io/rancher/mirrored-library-busybox:1.38.0
docker.io/longhornio/longhorn-manager:v$LH docker.io/longhornio/longhorn-engine:v$LH
docker.io/longhornio/longhorn-instance-manager:v$LH
docker.io/longhornio/csi-attacher:v4.13.1-20261210 docker.io/longhornio/csi-provisioner:v6.4.1-20261210
docker.io/longhornio/csi-resizer:v2.3.1-20261210 docker.io/longhornio/csi-snapshotter:v8.7.1-20261210
docker.io/longhornio/csi-node-driver-registrar:v2.18.1-20261210 docker.io/longhornio/livenessprobe:v2.20.1-20261210
$SNAPIMG"
# check that the chart names exactly these Longhorn images
tar -xzOf "$D/longhorn-$LH.tgz" longhorn/values.yaml | grep -E '^\s+tag:|repository: longhornio' | paste - - | awk '{print $2":"$4}' | sort > chart-images.txt
cat chart-images.txt
: > "$D/VERSIONS"
for i in $IMAGES; do
  docker pull -q "$i" > /dev/null
  echo "$i $(docker inspect --format '{{index .RepoDigests 0}}' "$i") $(docker image inspect --format '{{.Size}}' "$i")" | tee -a "$D/VERSIONS"
done
# shellcheck disable=SC2086
docker save $IMAGES | zstd -19 -T0 -q -o "$D/images.tar.zst"
{ echo "k3s $K3S"; echo "helm $HELM"; echo "longhorn chart $LH"; echo "external-snapshotter $SNAP"; } >> "$D/VERSIONS"
(cd "$D" && sha256sum k3s install-k3s.sh helm "longhorn-$LH.tgz" snapshot-crds.yaml snapshot-controller.yaml images.tar.zst > SHA256SUMS)
cat "$D/SHA256SUMS"
tar -cf pmity-k8s-bundle.tar pmity-k8s
sha256sum pmity-k8s-bundle.tar | tee pmity-k8s-bundle.tar.sha256
du -sh "$D"/* pmity-k8s-bundle.tar
