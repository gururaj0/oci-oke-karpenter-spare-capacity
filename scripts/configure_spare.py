#!/usr/bin/env python3
"""Choose a spare-capacity target for an existing OKE deployment; never apply it."""
import argparse
from decimal import Decimal, InvalidOperation
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--unit", choices=["cores", "ocpus", "workload_slots"])
    parser.add_argument("--amount", help="Positive capacity amount; whole numbers for workload_slots")
    parser.add_argument("--output", type=Path, default=ROOT / "02-capacity/spare.auto.tfvars.json")
    args = parser.parse_args()
    unit = args.unit
    if unit is None:
        print("Choose spare capacity for your existing OKE cluster:")
        print("  1. Kubernetes CPU cores / vCPUs (cores)")
        print("  2. OCI OCPUs: 1 OCPU = 2 vCPUs on this amd64 profile (ocpus)")
        print("  3. Representative workload pods (workload_slots)")
        choice = input("Unit [1/2/3, or unit name]: ").strip()
        unit = {"1": "cores", "2": "ocpus", "3": "workload_slots"}.get(choice, choice)
        if unit not in ["cores", "ocpus", "workload_slots"]:
            parser.error("Choose cores, ocpus, or workload_slots.")
    raw = args.amount if args.amount is not None else input(f"How many {unit}? ").strip()
    try:
        amount = Decimal(raw)
    except InvalidOperation:
        parser.error("Enter a positive number.")
    if not amount.is_finite() or amount <= 0 or (unit == "workload_slots" and amount != amount.to_integral_value()):
        parser.error("Enter a positive finite number; workload_slots must be whole.")
    if not args.output.name.endswith(".tfvars.json"):
        parser.error("Output must end with .tfvars.json (default: spare.auto.tfvars.json).")
    values = json.loads(args.output.read_text()) if args.output.exists() else {}
    values["spare_capacity"] = {"amount": int(amount) if amount == amount.to_integral_value() else float(amount), "unit": unit}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(values, indent=2) + "\n")
    print(f"Saved {values['spare_capacity']} to {args.output}")
    print("No infrastructure changed. Review terraform -chdir=02-capacity plan; activation remains a separate setting.")


if __name__ == "__main__":
    main()
