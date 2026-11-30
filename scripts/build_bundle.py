#!/usr/bin/env python3
"""Build an allowlisted customer ZIP, excluding state, credentials and local inputs."""
import argparse
import hashlib
from pathlib import Path
import re
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def include(path):
    rel = path.relative_to(ROOT)
    if any(part in [".terraform", "__pycache__", ".venv"] for part in rel.parts):
        return False
    if rel.parts[0] in ["01-controller", "02-capacity"]:
        return (path.suffix == ".tf" or path.name == ".terraform.lock.hcl"
            or path.name.endswith(".tftest.hcl") or path.name == "terraform.tfvars.example"
            or ("tests" in rel.parts and path.name in ["kubeconfig.yaml", "render.tfvars.json"]))
    if rel.parts[0] in ["scripts", "tests"]:
        return path.suffix == ".py"
    if rel.parts[0] == "examples":
        return path.suffix in [".yaml", ".json"]
    if rel.parts[0] == "vendor":
        return path.name in ["karpenter-1.5.0.tgz", "SHA256SUMS", "LICENSE-KPO.txt", "THIRD_PARTY_LICENSES-KPO.txt", "SOURCES.json"]
    return len(rel.parts) == 1 and path.name in ["README.md", "VALIDATION.md", "validation.json", "requirements-validation.txt", ".gitignore"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    files = sorted(p for p in ROOT.rglob("*") if p.is_file() and include(p))
    for path in files:
        if path.suffix == ".tgz":
            continue
        content = path.read_text()
        assert not re.search(r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----", content), f"Private key in {path}"
        assert not re.search(r"\bocid1\.[a-z0-9_-]+\.oc[0-9]+(?:\.[a-z0-9_-]*)?\.[a-z0-9]{32,}\b", content), f"Real OCI identifier in {path}; restore placeholder examples before bundling"
    required = ["README.md", "VALIDATION.md", "validation.json", "vendor/LICENSE-KPO.txt", "vendor/SOURCES.json"]
    assert all((ROOT / p).is_file() for p in required), "Missing package metadata/license"
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(args.output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for path in files:
            archive.write(path, "customer-kpo/" + path.relative_to(ROOT).as_posix())
    digest = hashlib.sha256(args.output.read_bytes()).hexdigest()
    args.output.with_suffix(args.output.suffix + ".sha256").write_text(digest + "  " + args.output.name + "\n")
    print(f"Bundled {len(files)} files: {args.output} ({args.output.stat().st_size:,} bytes)")
    print("SHA256:", digest)


if __name__ == "__main__":
    main()
