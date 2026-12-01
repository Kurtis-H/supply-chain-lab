# Deploy rules, checked by Conftest before anything reaches a cluster.
# Each rule says what's wrong and why it matters, so a refusal explains itself.
package main

import rego.v1

workloads := {"Deployment", "StatefulSet", "DaemonSet", "Job"}

pod := input.spec.template.spec if input.kind in workloads

containers contains c if {
	some c in pod.containers
}

containers contains c if {
	some c in pod.initContainers
}

deny contains msg if {
	some c in containers
	not regex.match(`^ghcr\.io/kurtis-h/[a-z0-9._/-]+@sha256:[0-9a-f]{64}$`, c.image)
	msg := sprintf("%s: image %q must come from ghcr.io/kurtis-h/ and be pinned by digest (@sha256:...), so a re-pushed tag can't change what runs", [c.name, c.image])
}

deny contains msg if {
	pod
	not pod.securityContext.runAsNonRoot == true
	msg := "pod: securityContext.runAsNonRoot must be true, so a container can't run as root"
}

deny contains msg if {
	some c in containers
	c.securityContext.privileged == true
	msg := sprintf("%s: privileged containers can take over the node", [c.name])
}

deny contains msg if {
	some c in containers
	not c.securityContext.allowPrivilegeEscalation == false
	msg := sprintf("%s: allowPrivilegeEscalation must be false, so setuid programs can't gain root", [c.name])
}

deny contains msg if {
	some c in containers
	not c.securityContext.readOnlyRootFilesystem == true
	msg := sprintf("%s: readOnlyRootFilesystem must be true, so an attacker can't change the app's files", [c.name])
}

deny contains msg if {
	some c in containers
	not "ALL" in object.get(c, ["securityContext", "capabilities", "drop"], [])
	msg := sprintf("%s: capabilities must drop ALL", [c.name])
}

deny contains msg if {
	some c in containers
	some r in ["cpu", "memory"]
	not c.resources.limits[r]
	msg := sprintf("%s: set a %s limit, so one pod can't starve the node", [c.name, r])
}

deny contains msg if {
	input.kind == "Deployment"
	some c in pod.containers
	some probe in ["readinessProbe", "livenessProbe"]
	not c[probe]
	msg := sprintf("%s: add a %s, so Kubernetes knows when it's ready and when it's stuck", [c.name, probe])
}

deny contains msg if {
	some field in ["hostNetwork", "hostPID", "hostIPC"]
	pod[field] == true
	msg := sprintf("pod: %s shares the node's namespaces with the pod", [field])
}

deny contains msg if {
	some v in pod.volumes
	v.hostPath
	msg := sprintf("pod: volume %q mounts a path from the node (hostPath)", [v.name])
}

deny contains msg if {
	pod
	not pod.automountServiceAccountToken == false
	msg := "pod: automountServiceAccountToken must be false; the app doesn't call the Kubernetes API"
}
