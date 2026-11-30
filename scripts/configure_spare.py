#!/usr/bin/env python3
"""Choose spare OCPUs for an existing OKE deployment; never apply Terraform."""
import argparse
from decimal import Decimal, InvalidOperation
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ocpus", help="Positive aggregate spare capacity in OCI OCPUs")
    parser.add_argument("--output", type=Path, default=ROOT / "02-capacity/spare.auto.tfvars.json")
    args = parser.parse_args()
    raw = args.ocpus if args.ocpus is not None else input("How many spare OCPUs for your existing OKE cluster? ").strip()
    try:
        amount = Decimal(raw)
    except InvalidOperation:
        parser.error("Enter a positive OCPU number.")
    if not amount.is_finite() or amount <= 0:
        parser.error("Enter a positive finite OCPU number.")
    if not args.output.name.endswith(".tfvars.json"):
        parser.error("Output must end with .tfvars.json (default: spare.auto.tfvars.json).")
    values = json.loads(args.output.read_text()) if args.output.exists() else {}
    # The explicit new target replaces older target keys in this generated file.
    # Retired inputs in other tfvars files are rejected by Terraform's validators.
    values.pop("spare_capacity", None)
    values.pop("spare_workload_slots", None)
    values["spare_ocpus"] = int(amount) if amount == amount.to_integral_value() else float(amount)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(values, indent=2) + "\n")
    print(f"Saved spare_ocpus = {values['spare_ocpus']} OCPUs to {args.output}")
    print("No infrastructure changed. Review terraform -chdir=02-capacity plan; activation remains a separate setting.")


if __name__ == "__main__":
    main()
