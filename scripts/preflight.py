#!/usr/bin/env python3
"""Read-only customer preflight after stage 01 and before enabling spare workers.

Uses existing OCI profile and explicit Kubernetes context. Does not patch DNS,
create nodes, reserve capacity, or print kubeconfig/credential contents.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import configparser
import json
import math
import os
from pathlib import Path
import subprocess


def read(command):
    result = subprocess.run(command, capture_output=True, text=True, timeout=90)
    if result.returncode:
        raise RuntimeError(result.stderr.strip()[:1500])
    return json.loads(result.stdout or "null")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--platform-json", required=True)
    p.add_argument("--kubeconfig", required=True)
    p.add_argument("--context", required=True)
    p.add_argument("--profile", default="DEFAULT")
    p.add_argument("--controller-namespace", default="karpenter-system")
    p.add_argument("--controller-release", default="karpenter")
    p.add_argument("--max-additional-nodes", type=int, required=True,
        help="Planning bound covering active jobs plus spare replenishment; not just the slot count")
    p.add_argument("--max-ocpus-per-node", type=int, default=32)
    args = p.parse_args()
    assert args.max_additional_nodes >= 1 and args.max_ocpus_per_node >= 1
    platform = json.loads(Path(args.platform_json).read_text())["platform"]
    config = configparser.ConfigParser()
    config.read(os.environ.get("OCI_CLI_CONFIG_FILE", os.path.expanduser("~/.oci/config")))
    region = os.environ.get("OCI_CLI_REGION") or config.get(args.profile, "region", fallback=None)
    assert region == platform["region"], "Existing OCI profile/environment region does not match the cluster"
    oci = ["oci", "--profile", args.profile, "--connection-timeout", "10", "--read-timeout", "30", "--max-retries", "0"]
    kubectl = ["kubectl", "--kubeconfig", os.path.expanduser(args.kubeconfig), "--context", args.context, "--request-timeout=20s"]
    # OCI-generated kubeconfig ties its token request to the intended cluster.
    context = read(kubectl + ["config", "view", "--minify", "-o", "json"])
    execution = context["users"][0]["user"].get("exec", {})
    token_args = execution.get("args", [])
    assert Path(execution.get("command", "")).name == "oci" and "--cluster-id" in token_args, "Use an OCI CLI generated kubeconfig for this preflight"
    assert token_args[token_args.index("--cluster-id") + 1] == platform["cluster_ocid"], "Kubeconfig token targets another cluster"
    queries = {
        "cluster": oci + ["ce", "cluster", "get", "--cluster-id", platform["cluster_ocid"]],
        "nodes": kubectl + ["get", "nodes", "-o", "json"],
        "pods": kubectl + ["get", "pods", "-A", "-o", "json"],
        "daemonsets": kubectl + ["get", "daemonsets", "-A", "-o", "json"],
        "deployments": kubectl + ["get", "deployments", "-A", "-o", "json"],
        "dns": kubectl + ["get", "configmap", "kube-dns-autoscaler", "-n", "kube-system", "-o", "json"],
        "buffer_crd": kubectl + ["get", "crd", "capacitybuffers.autoscaling.x-k8s.io", "-o", "json"],
    }
    def fetch(pair):
        name, command = pair
        return name, read(command)
    with ThreadPoolExecutor(max_workers=6) as pool:
        values = dict(pool.map(fetch, queries.items()))
    cluster = values["cluster"]["data"]
    assert cluster["id"] == platform["cluster_ocid"] and cluster["compartment-id"] == platform["compartment_ocid"]
    assert cluster["type"] == "ENHANCED_CLUSTER" and cluster["lifecycle-state"] == "ACTIVE"
    def ready(obj):
        return any(c["type"] == "Ready" and c["status"] == "True" for c in obj.get("status", {}).get("conditions", []))
    nodes = values["nodes"]["items"]
    stable = [n for n in nodes if "karpenter.sh/nodepool" not in n["metadata"].get("labels", {})]
    assert len(stable) >= 2 and all(ready(n) for n in nodes), "Need at least two Ready stable workers and no unhealthy workers"
    assert all(d["status"].get("numberReady", 0) == d["status"].get("desiredNumberScheduled", 0) and not d["status"].get("numberUnavailable", 0) for d in values["daemonsets"]["items"]), "DaemonSets are not healthy"
    controllers = [d for d in values["deployments"]["items"] if d["metadata"]["namespace"] == args.controller_namespace and d["metadata"]["name"] == args.controller_release]
    assert len(controllers) == 1 and controllers[0]["status"].get("readyReplicas", 0) == 2, "Expected two Ready KPO controller replicas"
    assert platform["capacity_buffer_feature_enabled"], "Enable CapacityBuffer in stage 01 and re-export inputs"
    args_env = controllers[0]["spec"]["template"]["spec"]["containers"][0].get("env", [])
    assert any(e["name"] == "FEATURE_GATES" and "CapacityBuffer=true" in e.get("value", "") for e in args_env), "Running controller does not enable CapacityBuffer"
    assert any(v["name"] == "v1beta1" and v["served"] for v in values["buffer_crd"]["spec"]["versions"])
    pods = [p for p in values["pods"]["items"] if p["status"].get("phase") not in ["Succeeded", "Failed"]]
    stable_names = {n["metadata"]["name"] for n in stable}
    free = sum(int(n["status"]["allocatable"]["pods"]) for n in stable) - sum(p["spec"].get("nodeName") in stable_names for p in pods)
    linear = json.loads(values["dns"]["data"]["linear"])
    total_nodes = len(nodes) + args.max_additional_nodes
    total_cpus = sum(float(n["status"]["capacity"]["cpu"].removesuffix("m")) / (1000 if str(n["status"]["capacity"]["cpu"]).endswith("m") else 1) for n in nodes) + args.max_additional_nodes * args.max_ocpus_per_node * 2
    targets = [linear.get("min", 1)]
    if linear.get("nodesPerReplica", 0) > 0:
        targets.append(math.ceil(total_nodes / linear["nodesPerReplica"]))
    if linear.get("coresPerReplica", 0) > 0:
        targets.append(math.ceil(total_cpus / linear["coresPerReplica"]))
    if linear.get("preventSinglePointFailure") and total_nodes > 1:
        targets.append(2)
    target = min(max(targets), linear["max"]) if linear.get("max", 0) > 0 else max(targets)
    dns_live = sum(p["metadata"]["namespace"] == "kube-system" and p["metadata"].get("labels", {}).get("k8s-app") == "kube-dns" for p in pods)
    needed = max(0, target - dns_live)
    # Conservative because the isolated batch taint normally excludes DNS.
    assert free >= needed, f"DNS headroom: expected {needed} extra DNS slots, only {free} free on stable workers; review system capacity/placement. No changes performed."
    print(json.dumps({"passed": True, "cluster_ocid": platform["cluster_ocid"], "region": region,
        "stable_workers": len(stable), "stable_free_pod_slots": free, "projected_dns_replicas": target,
        "max_additional_nodes_reviewed": args.max_additional_nodes,
        "manual_gates_remaining": ["OCI OCPU/memory/boot-volume quota and daily-creation limits",
            "Actual free subnet addresses and VNIC/IP limits", "Image compatibility with every allowed shape and Kubernetes version",
            "CNI add-on >=3.0.0; recommend >=3.2.0", "Private API, DNS, registry/OCIR and required OCI endpoint connectivity",
            "CPU/memory headroom and tolerations/affinity for all required system pods", "Customer IAM and alpha-feature acceptance"]}, indent=2))


if __name__ == "__main__":
    main()
