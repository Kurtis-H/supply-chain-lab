# Unit tests for the deploy rules: `conftest verify --policy deploy/policy`.
# One safe Deployment passes; each test breaks one thing and expects exactly the
# matching refusal, so a rule can't pass by refusing everything.
package main

import rego.v1

digest := "ghcr.io/kurtis-h/supply-chain-lab@sha256:0000000000000000000000000000000000000000000000000000000000000000"

container := {
	"name": "app",
	"image": digest,
	"securityContext": {
		"allowPrivilegeEscalation": false,
		"readOnlyRootFilesystem": true,
		"capabilities": {"drop": ["ALL"]},
	},
	"resources": {"limits": {"cpu": "250m", "memory": "128Mi"}},
	"readinessProbe": {"httpGet": {"path": "/health", "port": 8080}},
	"livenessProbe": {"httpGet": {"path": "/version", "port": 8080}},
}

deployment(spec) := {"kind": "Deployment", "spec": {"template": {"spec": spec}}}

safe_spec := {
	"automountServiceAccountToken": false,
	"securityContext": {"runAsNonRoot": true},
	"containers": [container],
}

with_container(changes) := object.union(safe_spec, {"containers": [object.union(container, changes)]})

only(msgs, fragment) if {
	count(msgs) == 1
	some m in msgs
	contains(m, fragment)
}

test_the_safe_deployment_passes if {
	count(deny) == 0 with input as deployment(safe_spec)
}

test_a_tag_is_refused if {
	only(deny, "pinned by digest") with input as deployment(with_container({"image": "ghcr.io/kurtis-h/supply-chain-lab:latest"}))
}

test_another_registry_is_refused if {
	only(deny, "must come from ghcr.io/kurtis-h/") with input as deployment(with_container({"image": "docker.io/library/nginx@sha256:0000000000000000000000000000000000000000000000000000000000000000"}))
}

test_root_is_refused if {
	only(deny, "runAsNonRoot") with input as deployment(object.union(safe_spec, {"securityContext": {"runAsNonRoot": false}}))
}

test_privileged_is_refused if {
	only(deny, "privileged containers") with input as deployment(with_container({"securityContext": {"privileged": true}}))
}

test_privilege_escalation_is_refused if {
	only(deny, "allowPrivilegeEscalation") with input as deployment(with_container({"securityContext": {"allowPrivilegeEscalation": true}}))
}

test_a_writable_root_filesystem_is_refused if {
	only(deny, "readOnlyRootFilesystem") with input as deployment(with_container({"securityContext": {"readOnlyRootFilesystem": false}}))
}

test_kept_capabilities_are_refused if {
	only(deny, "drop ALL") with input as deployment(with_container({"securityContext": {"capabilities": {"drop": ["NET_RAW"]}}}))
}

test_a_missing_memory_limit_is_refused if {
	unlimited := json.remove(container, ["resources/limits/memory"])
	only(deny, "memory limit") with input as deployment(object.union(safe_spec, {"containers": [unlimited]}))
}

test_a_missing_probe_is_refused if {
	unprobed := json.remove(container, ["livenessProbe"])
	only(deny, "livenessProbe") with input as deployment(object.union(safe_spec, {"containers": [unprobed]}))
}

test_host_network_is_refused if {
	only(deny, "hostNetwork") with input as deployment(object.union(safe_spec, {"hostNetwork": true}))
}

test_a_host_path_is_refused if {
	only(deny, "hostPath") with input as deployment(object.union(safe_spec, {"volumes": [{"name": "docker", "hostPath": {"path": "/var/run/docker.sock"}}]}))
}

test_a_mounted_api_token_is_refused if {
	only(deny, "automountServiceAccountToken") with input as deployment(json.remove(safe_spec, ["automountServiceAccountToken"]))
}

test_init_containers_are_checked_too if {
	spec := object.union(safe_spec, {"initContainers": [object.union(container, {"name": "init", "image": "busybox"})]})
	only(deny, "init: image") with input as deployment(spec)
}

test_other_kinds_are_left_alone if {
	count(deny) == 0 with input as {"kind": "Service", "spec": {"ports": [{"port": 80}]}}
}
