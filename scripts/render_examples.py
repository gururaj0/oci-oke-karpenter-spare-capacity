#!/usr/bin/env python3
"""Render review-only manifests directly from Terraform locals, without a cluster."""
import argparse
import json
from pathlib import Path
import subprocess
import yaml

ROOT = Path(__file__).resolve().parents[1]


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--terraform", default="terraform")
    p.add_argument("--inputs", default="tests/render.tfvars.json", help="Path relative to 02-capacity, or absolute")
    p.add_argument("--output", type=Path, default=ROOT / "examples")
    args = p.parse_args()
    expression = 'jsonencode({nodeclass=local.nodeclass,nodepools=local.nodepools,slot_template=local.slot_template,buffer=local.buffer,example_job=local.example_job})\n'
    result = subprocess.run([args.terraform, "console", "-no-color", "-var-file=" + args.inputs],
        input=expression, text=True, capture_output=True, cwd=ROOT / "02-capacity", check=True)
    manifests = json.loads(json.loads(result.stdout))
    args.output.mkdir(parents=True, exist_ok=True)
    files = {"nodeclass.yaml": manifests["nodeclass"],
        "nodepool-spot.yaml": manifests["nodepools"]["spot"],
        "podtemplate-spare.yaml": manifests["slot_template"],
        "capacitybuffer.yaml": manifests["buffer"],
        "job-example.yaml": manifests["example_job"]}
    if "on-demand" in manifests["nodepools"]:
        files["nodepool-on-demand.yaml"] = manifests["nodepools"]["on-demand"]
    for filename, value in files.items():
        (args.output / filename).write_text("# REVIEW EXAMPLE ONLY. Replace customer placeholders; do not apply this directory wholesale.\n" + yaml.safe_dump(value, sort_keys=False))
    (args.output / "manifests.json").write_text(json.dumps(manifests, indent=2) + "\n")
    print(f"Rendered {len(files)} review manifests to {args.output}")


if __name__ == "__main__":
    main()
