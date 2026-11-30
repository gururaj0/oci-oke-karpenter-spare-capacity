"""Read-only preflight behavior using fake CLI responses; no network or credentials."""
import contextlib
import copy
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("customer_preflight", ROOT / "scripts/preflight.py")
preflight = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(preflight)


class PreflightTests(unittest.TestCase):
    def setUp(self):
        self.platform = {"cluster_ocid": "fixture-cluster", "compartment_ocid": "fixture-compartment",
            "region": "us-ashburn-1", "capacity_buffer_feature_enabled": True}
        self.context_cluster = "fixture-cluster"
        self.node_pod_limit = "20"
        self.controller_gate = "CapacityBuffer=true"

    def fake_read(self, command):
        if "view" in command:
            return {"users": [{"user": {"exec": {"command": "oci", "args": ["ce", "cluster", "generate-token", "--cluster-id", self.context_cluster]}}}]}
        if "oci" == command[0]:
            return {"data": {"id": "fixture-cluster", "compartment-id": "fixture-compartment",
                "type": "ENHANCED_CLUSTER", "lifecycle-state": "ACTIVE"}}
        resource = command[command.index("get") + 1]
        if resource == "nodes":
            return {"items": [{"metadata": {"name": str(i), "labels": {}}, "status": {
                "capacity": {"cpu": "8"}, "allocatable": {"pods": self.node_pod_limit},
                "conditions": [{"type": "Ready", "status": "True"}]}} for i in range(2)]}
        if resource == "pods":
            return {"items": [{"metadata": {"namespace": "kube-system", "labels": {"k8s-app": "kube-dns"}},
                "spec": {"nodeName": str(i % 2)}, "status": {"phase": "Running"}} for i in range(4)]}
        if resource == "daemonsets":
            return {"items": [{"status": {"numberReady": 2, "desiredNumberScheduled": 2}}]}
        if resource == "deployments":
            return {"items": [{"metadata": {"namespace": "karpenter-system", "name": "karpenter"},
                "status": {"readyReplicas": 2}, "spec": {"template": {"spec": {"containers": [{
                    "env": [{"name": "FEATURE_GATES", "value": self.controller_gate}]}]}}}}]}
        if resource == "configmap":
            return {"data": {"linear": json.dumps({"nodesPerReplica": 8, "min": 2, "max": 8})}}
        if resource == "crd":
            return {"spec": {"versions": [{"name": "v1beta1", "served": True}]}}
        raise AssertionError(command)

    def run_preflight(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "platform.json"
            path.write_text(json.dumps({"platform": self.platform}))
            argv = ["preflight", "--platform-json", str(path), "--kubeconfig", "fake", "--context", "fake", "--max-additional-nodes", "48"]
            with patch("sys.argv", argv), patch.dict("os.environ", {"OCI_CLI_REGION": "us-ashburn-1"}), patch.object(preflight, "read", side_effect=self.fake_read), contextlib.redirect_stdout(io.StringIO()) as stream:
                preflight.main()
                return json.loads(stream.getvalue())

    def test_healthy_system_passes_and_reports_manual_gates(self):
        result = self.run_preflight()
        self.assertTrue(result["passed"])
        self.assertEqual(result["projected_dns_replicas"], 7)
        self.assertTrue(result["manual_gates_remaining"])

    def test_wrong_cluster_token_is_rejected(self):
        self.context_cluster = "other-cluster"
        with self.assertRaisesRegex(AssertionError, "another cluster"):
            self.run_preflight()

    def test_dns_headroom_is_required(self):
        self.node_pod_limit = "2"
        with self.assertRaisesRegex(AssertionError, "DNS headroom"):
            self.run_preflight()

    def test_running_feature_gate_is_required(self):
        self.controller_gate = "CapacityBuffer=false"
        with self.assertRaisesRegex(AssertionError, "Running controller"):
            self.run_preflight()


if __name__ == "__main__":
    unittest.main()
