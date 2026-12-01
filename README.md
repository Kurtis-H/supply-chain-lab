# supply-chain-lab

[![CI](https://github.com/Kurtis-H/supply-chain-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/Kurtis-H/supply-chain-lab/actions/workflows/ci.yml)
[![Release](https://github.com/Kurtis-H/supply-chain-lab/actions/workflows/release.yml/badge.svg)](https://github.com/Kurtis-H/supply-chain-lab/actions/workflows/release.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/Kurtis-H/supply-chain-lab/badge)](https://scorecard.dev/viewer/?uri=github.com/Kurtis-H/supply-chain-lab)

**Software supply-chain security, demonstrated and proven in CI.** A small service is built into a container image that comes with a full list of its contents (SBOM), a vulnerability gate, a keyless signature, and SLSA build provenance. A deploy gate accepts it, and CI proves the gate **rejects** tampered images and signatures from anyone else. A harmless "malicious" package shows what a real attack can do at install time, and which defenses stop it.

Everything here is free: GitHub Actions, GitHub Container Registry, Sigstore, Syft, Grype and OpenSSF Scorecard.

## Threats, defenses, and the proof

| Threat | Defense here | Proven by |
|---|---|---|
| A dependency runs code the moment it's installed (typosquats, hijacked packages) | Wheels only (`--only-binary`), hash-pinned lockfile, `npm --ignore-scripts` | [`tests/test_malicious_dependency.py`](tests/test_malicious_dependency.py): the attack works unprotected, and each defense blocks it |
| A package is swapped for a different file with the same name and version | `requirements.txt` pins a SHA-256 for every file; installs use `--require-hashes` | Same tests: a mismatched archive is refused before any code runs |
| An action's tag is moved to malicious code (as in the 2025 tj-actions compromise) | Every action pinned to a full commit SHA | [`scripts/check_pins.py`](scripts/check_pins.py) fails CI on any tag-only `uses:` |
| A base image tag is re-pushed with different contents | `FROM` pinned by digest | Same check |
| Shipping known vulnerabilities | SBOM (Syft) scanned by Grype; CI fails on fixable high or critical | The *Image, SBOM and vulnerability gate* job. On the first build: 238 matches across 116 packages (mostly medium, in the base OS and Python), none of them fixable at high or critical |
| An attacker pushes their own image to the registry | Keyless signing with cosign; the gate trusts only this repo's release workflow | *Deploy gate rejects tampered and foreign images*: an unsigned, tampered image is refused |
| Someone signs with their own valid identity | The gate checks **who** signed, not just that something was signed | Same job: the real signature, checked against a different expected signer, is refused |
| "What exactly is running, and where did it come from?" | SLSA build provenance and a signed SBOM attached to the image; the image reports its own commit | *Deploy gate accepts the signed image*: `gh attestation verify`, `cosign verify-attestation`, and `/version` matching the commit |

## The malicious-dependency demo

[`demo/`](demo/) holds two packages that behave like real malicious ones: a Python package whose `setup.py` runs at install time, and an npm package with a `postinstall` script. They are **harmless**: they record only the **names** of secret-looking environment variables (never values) to a local file, and make no network calls. A real attack would send the values somewhere.

What the tests show:

| Install | Install-time code runs? |
|---|---|
| `pip install` from a source archive | **Yes.** It sees `FAKE_DEMO_API_TOKEN` |
| `pip install --only-binary=:all:` resolving from an index | No: no wheel, so nothing is built |
| `pip install --only-binary=:all:` with a direct path or URL | **Yes.** pip ignores the flag for explicit archives (found while building this) |
| `pip install --require-hashes` against a lockfile that pinned a different file | No: hash mismatch, refused before building |
| `pip install --require-hashes` with a package that isn't in the lockfile | No: refused |
| `npm install` | **Yes**, via `postinstall` |
| `npm install --ignore-scripts` | No |

No single setting covers everything, which is why the image build uses **both** wheels-only and hash pinning.

## How the release works

[`release.yml`](.github/workflows/release.yml):

1. **Build and push** to `ghcr.io/kurtis-h/supply-chain-lab`, tagged by commit (and `latest` on `main`, `pr-<n>` on pull requests).
2. **Sign** the image digest with `cosign sign`. It's keyless: GitHub's OIDC token proves the signer is this repo's release workflow, Sigstore's Fulcio issues a short-lived certificate for that identity, and the signature is recorded in the Rekor transparency log. There is no private key to steal.
3. **Attest** the SBOM (`cosign attest --type spdxjson`) and the build provenance (`actions/attest-build-provenance`, SLSA v1).
4. **Deploy gate, accept:** verify the signature *and* the signer's identity, the SBOM attestation, and the provenance, then run the image and check it reports the commit that built it.
5. **Deploy gate, reject:** build a tampered copy (one extra file) and push it unsigned. The gate must refuse it, and must refuse the genuine image when expecting a different signer. Each refusal must give the **expected reason** ("no signatures found", no attestation, "expected SAN"). A network or login error would also fail a check, and on its own would prove nothing.
6. **Anyone can verify:** pull and verify the image with no login at all, the way a stranger would.

Steps 4 to 6 run on every pull request too, so the chain is proven before merge.

### Verify an image yourself

```bash
IMAGE=ghcr.io/kurtis-h/supply-chain-lab:latest
cosign verify "$IMAGE" \
  --certificate-identity "https://github.com/Kurtis-H/supply-chain-lab/.github/workflows/release.yml@refs/heads/main" \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
gh attestation verify "oci://$IMAGE" --repo Kurtis-H/supply-chain-lab
```

## Deploying to Kubernetes, safely

The signed image is only half of it: a deploy can still run it as root, with no limits, or by a tag someone can re-push. [`deploy/`](deploy/) holds a hardened deployment and the rules it has to meet, checked twice:

| Check | When | What it does |
|---|---|---|
| [Conftest policy](deploy/policy/deployment.rego) (OPA, Rego) | Before anything reaches a cluster | 11 rules: images from this registry and pinned by digest, non-root, no privilege escalation or privileged mode, read-only root filesystem, all capabilities dropped, CPU and memory limits, probes, no host namespaces or `hostPath`, no service-account token. Each refusal says why it matters. |
| [ValidatingAdmissionPolicy](deploy/cluster/admission-policy.yaml) (built into Kubernetes, CEL) | On every `kubectl apply` to the namespace | The core rules again, enforced by the cluster itself, so they hold whoever deploys and whatever CI said |
| kube-score | Before | Best practices beyond the policy |

The [deployment](deploy/k8s/app.yaml) runs two replicas as user 65534, with a read-only filesystem (scratch space in a size-limited `emptyDir`), no capabilities, a `RuntimeDefault` seccomp profile, a NetworkPolicy that only lets traffic in on 8080 and nothing out, and a PodDisruptionBudget. The namespace also enforces Pod Security's `restricted` level.

**How it's proven** ([workflow](.github/workflows/kubernetes.yml)):

- **The policy has its own unit tests** ([`deployment_test.rego`](deploy/policy/deployment_test.rego), `conftest verify`). A safe Deployment passes, and 13 tests each break one thing and expect exactly that refusal, so a rule can't pass by refusing everything.
- **Realistic bad deploys are refused for the right reason.** [`deploy/unsafe/`](deploy/unsafe/) holds the shortcuts people actually take: `:latest`, running as root, a privileged debug pod with the Docker socket mounted, no limits. Conftest must refuse each with the reason on its `# expect:` line.
- **On a real cluster.** CI creates a kind cluster and installs the admission policy. It resolves the released image to a digest, and verifies its signature against this repo's release workflow, as the deploy gate above does. Then it deploys the image, waits for the rollout and checks `/health` through the Service. Finally it applies every unsafe deploy, and the cluster must refuse each with the expected message.
- **The first cluster run caught a mistake in my own test case.** The privileged example also set `allowPrivilegeEscalation: false`, a combination Kubernetes rejects as invalid before any policy runs. The job requires the refusal to come from the policy, with its message, so a refusal for the wrong reason failed it instead of passing.
- **The tools are pinned and checked.** kind, kubectl, Conftest and kube-score are downloaded at fixed versions, each checked against the checksum its project publishes ([`install-k8s-tools.sh`](scripts/install-k8s-tools.sh)).

## Hardening details

* Workflows start from `permissions: contents: read`. Only the publishing job gets `packages: write`, `id-token: write` and `attestations: write`.
* Checkouts use `persist-credentials: false`, so later steps can't reuse the token.
* The image runs as an unprivileged user (CI checks the UID), and nothing in it is built from source.
* Dependabot keeps the pins fresh: it updates SHA-pinned actions with their version comments, regenerates the lockfile hashes, and bumps the base image digest.
* [OpenSSF Scorecard](https://scorecard.dev/viewer/?uri=github.com/Kurtis-H/supply-chain-lab) grades the repo's own practices every week.

## Run the tests

```bash
pip install --require-hashes -r requirements.txt -r requirements-dev.txt
python -m pytest -v          # includes the malicious-dependency demo (needs npm for the npm part)
python scripts/check_pins.py
```
