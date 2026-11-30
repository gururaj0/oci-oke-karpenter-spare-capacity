#!/usr/bin/env python3
"""Check review manifests against vendored KPO OpenAPI schemas, without an API server.

This checks JSON Schema constraints and explicit integration invariants. It does
not execute Kubernetes CEL/admission or prove OCI capacity/permissions/boot success.
"""
import copy
import hashlib
import json
from pathlib import Path
import tarfile
import jsonschema
import yaml

ROOT = Path(__file__).resolve().parents[1]


def compatible_schema(value):
    if isinstance(value, list):
        return [compatible_schema(v) for v in value]
    if not isinstance(value, dict):
        return value
    result = {k: compatible_schema(v) for k, v in value.items()}
    if result.pop("nullable", False) and isinstance(result.get("type"), str):
        result["type"] = [result["type"], "null"]
    return result


def main():
    archive = ROOT / "vendor/karpenter-1.5.0.tgz"
    assert hashlib.sha256(archive.read_bytes()).hexdigest() == "8650596b4137ac16ac0c798cc1624b63c675f6e333c5ccc5bddd3884211cceb8"
    schemas = {}
    with tarfile.open(archive) as chart:
        for member in chart.getmembers():
            if "/crds/" not in member.name or not member.isfile():
                continue
            crd = yaml.safe_load(chart.extractfile(member))
            for version in crd["spec"]["versions"]:
                schemas[(crd["spec"]["group"] + "/" + version["name"], crd["spec"]["names"]["kind"])] = compatible_schema(version["schema"]["openAPIV3Schema"])
    values = json.loads((ROOT / "examples/manifests.json").read_text())
    objects = [values["nodeclass"], *values["nodepools"].values(), values["buffer"]]
    for obj in objects:
        schema = schemas[(obj["apiVersion"], obj["kind"])]
        jsonschema.Draft7Validator(schema).validate(obj)
    spot, fallback = values["nodepools"]["spot"], values["nodepools"]["on-demand"]
    template, buffer, job = values["slot_template"], values["buffer"], values["example_job"]
    assert template["template"]["spec"]["nodeSelector"]["karpenter.sh/capacity-type"] == "spot"
    assert "karpenter.sh/capacity-type" not in job["spec"]["template"]["spec"]["nodeSelector"]
    assert buffer["spec"]["replicas"] == 30
    assert buffer["spec"]["podTemplateRef"]["name"] == template["metadata"]["name"]
    assert "scalableRef" not in buffer["spec"]
    assert spot["spec"]["weight"] > fallback["spec"]["weight"]
    assert {s["ocpus"] for s in values["nodeclass"]["spec"]["shapeConfigs"]} == {8, 16, 32}
    assert not values["nodeclass"]["spec"]["networkConfig"]["primaryVnicConfig"]["assignPublicIp"]
    for pool in [spot, fallback]:
        assert pool["spec"]["template"]["spec"]["nodeClassRef"]["name"] == values["nodeclass"]["metadata"]["name"]
    # Ensure the schema checker actually rejects a malformed buffer.
    broken = copy.deepcopy(buffer)
    broken["spec"]["replicas"] = -1
    try:
        jsonschema.Draft7Validator(schemas[(broken["apiVersion"], broken["kind"])]).validate(broken)
    except jsonschema.ValidationError:
        pass
    else:
        raise AssertionError("Schema validator did not reject negative replicas")
    print(f"PASS: {len(objects)} CRD resources pass official schemas; selectors, sizes, references, limits and invalid-input rejection checked.")


if __name__ == "__main__":
    main()
