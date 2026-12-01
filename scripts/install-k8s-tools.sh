#!/usr/bin/env bash
# Installs pinned versions of the Kubernetes tools CI uses, each checked against
# the checksum its project publishes, into ./bin. Nothing runs before its check.
set -euo pipefail

KIND=v0.27.0
KUBECTL=v1.32.2
CONFTEST=0.56.0
KUBE_SCORE=1.20.0

mkdir -p bin && cd bin
fetch() { curl -fsSL --retry 5 --retry-delay 3 --retry-all-errors -o "$2" "$1"; }

# kind: a binary, with "<sha256>  kind-linux-amd64" next to it.
fetch "https://github.com/kubernetes-sigs/kind/releases/download/$KIND/kind-linux-amd64" kind-linux-amd64
fetch "https://github.com/kubernetes-sigs/kind/releases/download/$KIND/kind-linux-amd64.sha256sum" kind.sha256sum
sha256sum -c kind.sha256sum
mv kind-linux-amd64 kind

# kubectl: a binary, with its bare sha256 next to it.
fetch "https://dl.k8s.io/release/$KUBECTL/bin/linux/amd64/kubectl" kubectl
fetch "https://dl.k8s.io/release/$KUBECTL/bin/linux/amd64/kubectl.sha256" kubectl.sha256
echo "$(cat kubectl.sha256)  kubectl" | sha256sum -c -

# conftest and kube-score: tarballs, listed in a checksums.txt.
fetch "https://github.com/open-policy-agent/conftest/releases/download/v$CONFTEST/conftest_${CONFTEST}_Linux_x86_64.tar.gz" conftest.tar.gz
fetch "https://github.com/open-policy-agent/conftest/releases/download/v$CONFTEST/checksums.txt" conftest-checksums.txt
echo "$(grep " conftest_${CONFTEST}_Linux_x86_64.tar.gz$" conftest-checksums.txt | cut -d' ' -f1)  conftest.tar.gz" | sha256sum -c -
tar -xzf conftest.tar.gz conftest

fetch "https://github.com/zegl/kube-score/releases/download/v$KUBE_SCORE/kube-score_${KUBE_SCORE}_linux_amd64.tar.gz" kube-score.tar.gz
fetch "https://github.com/zegl/kube-score/releases/download/v$KUBE_SCORE/checksums.txt" kube-score-checksums.txt
echo "$(grep " kube-score_${KUBE_SCORE}_linux_amd64.tar.gz$" kube-score-checksums.txt | cut -d' ' -f1)  kube-score.tar.gz" | sha256sum -c -
tar -xzf kube-score.tar.gz kube-score

chmod +x kind kubectl conftest kube-score
rm -f ./*.tar.gz ./*.sha256* ./*checksums.txt
./kind version && ./kubectl version --client && ./conftest --version && ./kube-score version
