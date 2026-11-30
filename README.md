# OCI OKE Karpenter Spare Capacity

This package installs Oracle Karpenter Provider for OCI (KPO) **v1.5.0** and
configures flexible preemptible workers, **user-selected spare capacity**, and a
separate on-demand fallback. It uses an existing Enhanced OKE cluster, VCN,
private subnets, OKE image, stable controller workers, and OCI authentication.
It does not create a cluster, VCN, subnet, bastion, public endpoint, or private key.

**Deploy this into an existing OKE environment.** Supply the existing Enhanced
cluster OCID, verified compartment, private subnets, image and kubeconfig context.
The two stages add KPO and its capacity configuration to that cluster; there is
no cluster-creation mode. If KPO is already installed, follow the adoption guidance
in stage 1 rather than installing another controller.

**The spare buffer is disabled by default.** Installing the controller and idle
NodePools creates no workers by itself. Eligible real workloads can trigger
dynamic provisioning once the NodePools exist. Enabling the buffer creates
billable running workers even when no real work is running.

## Start here

```bash
git clone https://github.com/gururaj0/oci-oke-karpenter-spare-capacity.git
cd oci-oke-karpenter-spare-capacity
```

Run all commands below from this repository directory. The deployment order is:

1. Check the [prerequisites](#prerequisites-and-customer-inputs) for your existing
   OKE environment and prepare its connection and resource IDs.
2. Apply [stage 01](#1-prepare-the-controller-stage) to install or explicitly
   adopt KPO and export the verified platform inputs.
3. Prepare [stage 02](#2-review-system-capacity-then-create-the-idle-nodepools),
   choose your spare OCPU target, and create the idle NodePools.
4. Review the plan, then [enable the spare buffer](#3-activate-your-selected-spare-buffer)
   when you are ready to provision running workers.

Stage 02 cannot be planned against a new KPO installation until stage 01 has
installed its CRDs. Changing the capacity selection alone does not enable or
apply the buffer. See [validation status](VALIDATION.md) for the checks completed
locally and the customer runtime checks still required.

## What changes in the existing OKE environment

| Resource | Behavior |
|---|---|
| Existing OKE cluster, networking and managed node pools | Reused; existing managed pool sizes and settings stay unchanged |
| KPO controller | Installed on existing stable workers, or explicitly adopted if already installed |
| New Spot Karpenter NodePool | Allows flexible 8/16/32-OCPU workers for spare capacity and real jobs |
| New on-demand Karpenter NodePool | Optional fallback for real jobs, with separate customer-configured limits |
| Compute workers | KPO launches and removes self-managed workers as needed |
| CapacityBuffer | Keeps the selected spare OCPUs available on Spot workers when enabled |

These are Kubernetes `NodePool` resources managed by Karpenter, not new OCI
managed node pools. Terraform creates the definitions; Karpenter provisions the
workers. An on-demand pool limit does not keep that amount running. Its default
allowance is 64 OCPUs / 64 GiB; set `enable_on_demand_fallback=false` to omit it.

## Choose spare capacity in OCPUs

All customer-facing CPU inputs and the capacity summary use **OCI OCPUs**.
Choose an aggregate spare target in `02-capacity/terraform.tfvars`:

```hcl
spare_ocpus = 100
slot_ocpus = 4
slot_memory_gib = 4
# Keep provisioning disabled until you have reviewed the plan and prerequisites.
enable_spare_buffer = false
```

`spare_ocpus` is the total spare workload capacity. `slot_ocpus` and
`slot_memory_gib` describe one representative workload pod. The node size is
chosen separately from the eligible `shape_configs`: 8, 16, and 32 OCPUs by
default. Karpenter can mix those sizes; neither the target nor slot count fixes
the node count or splits a single pod across workers.

The target rounds **up** to complete workload pods. With the default
4-OCPU / 4-GiB slot:

| Spare target | Effective spare OCPUs | Workload slots | Memory requests |
|---|---:|---:|---:|
| 50 OCPUs | **52 OCPUs** | 13 | 52 GiB |
| 100 OCPUs | **100 OCPUs** | 25 | 100 GiB |
| 120 OCPUs (default) | **120 OCPUs** | 30 | 120 GiB |
| 1,000 OCPUs | **1,000 OCPUs** | 250 | 1,000 GiB |

For a 1,000-OCPU target, increase both Spot limits: the defaults permit only
320 OCPUs and 320 GiB. Plan additional headroom for node/system overhead and
active jobs, not just the target alone. Actual provisioned hardware can exceed
the requested spare capacity because of node sizes, pod fit and overhead.
Changing `slot_ocpus` changes rounding; a 2-OCPU pod represents a 50-OCPU target
exactly. Use the real application's OCPU and memory requirements.

Choose interactively:

```bash
python3 scripts/configure_spare.py
```

Or set the OCPU target directly:

```bash
python3 scripts/configure_spare.py --ocpus 100
```

The chooser writes `02-capacity/spare.auto.tfvars.json` containing `spare_ocpus`.
It does not apply Terraform or change `enable_spare_buffer`. The generated target
overrides `terraform.tfvars`; use the chooser again to change it, or remove the
generated file if you prefer editing `terraform.tfvars` directly. Follow the
staged prerequisites below before planning/applying against the existing cluster.
The `spare_target` Terraform output shows the target, effective OCPUs, rounding,
slot count and memory:

| Output field | Meaning |
|---|---|
| `target_ocpus` | Your requested aggregate spare OCPUs |
| `effective_spare_ocpus_before_system_overhead` | Spare requests after rounding to complete workload pods |
| `rounding_extra_ocpus` | Additional OCPUs requested because of rounding |
| `requested_memory_gib` | Memory requested by those representative pods |

The default is 120 spare OCPUs, represented by 30 pods requesting 4 OCPUs each.
The pool allowances are separate from this target: configure `spot_max_ocpus`
and `spot_max_memory_gib` for both active work and spare replenishment. Configure
`on_demand_max_ocpus` and `on_demand_max_memory_gib` independently for fallback.

Kubernetes API fields named `cpu` still require Kubernetes-native units. The
adapter translates internally for this amd64 profile (two Kubernetes CPU units
per OCPU). Do not edit generated `cpu` fields as if they were OCPUs; configure
`spare_ocpus`, `slot_ocpus` and the pool `*_max_ocpus` inputs instead.

<details>
<summary>Upgrading from an earlier version: migrate retired inputs</summary>

Retired inputs are rejected with migration messages so old settings cannot
silently fall back to a different target. Remove them after converting:

| Retired input | OCPU-only replacement |
|---|---|
| `spare_capacity = { amount = N, unit = "ocpus" }` | `spare_ocpus = N` |
| `spare_capacity = { amount = N, unit = "cores" }` | `spare_ocpus = N / 2` on this amd64 profile |
| `spare_workload_slots = N` or an old workload-slot target | `spare_ocpus = N * slot_ocpus` |
| `slot_cpu_vcpus = N` | `slot_ocpus = N / 2` on this amd64 profile |

The chooser replaces retired target keys in its own generated file when you
explicitly select a new OCPU target. It does not migrate other variable files or
change an existing per-pod request. The old `--unit` / `--amount` chooser flags
are retired; use `--ocpus`.

</details>

## Configuration and behavior

| Setting | Example |
|---|---|
| Shapes | VM.Standard.E5.Flex; optionally validated E3/E4/E6 families |
| Flexible sizes | 8 OCPUs / 8 GB; 16 / 16; 32 / 32 |
| Spare target | Customer chooses aggregate OCPUs; default 120 OCPUs |
| Default aggregate spare requests | 120 OCPUs and 120 GiB, before system overhead |
| Spare placement | Spot only; no on-demand idle buffer |
| Real job placement | Spot preferred (weight 100); on-demand fallback (weight 10) |
| Spot pool limits | 320 OCPUs / 320 GiB, shared by active work and spare replenishment |
| On-demand pool limits | 64 OCPUs / 64 GiB, separate from the Spot allowance |
| Controller | Two replicas on stable non-Karpenter workers; no elevated priority |
| Pod networking | IPv4 OCI VCN-native; private primary and secondary VNICs, maxPods/ipCount 16 |
| Images / disks | Customer-supplied compatible amd64 Oracle Linux OKE image, 50-GB boot volume |

30 slots does **not** mean 30 nodes. Karpenter bin-packs pods onto the eligible
sizes, accounting for system/DaemonSet overhead and pod limits. A single pod
cannot span nodes. Listing sizes does not enforce a 32 → 16 → 8 fallback order.
Real applications must use the same requests, tolerations, and scheduling rules
as the buffer model for its capacity to be useful. Change the slot model to match
the customer application before enabling it.

CapacityBuffer is **alpha**, disabled upstream by default. This package requires
the feature in stage 01 and explicit buffer activation in stage 02. Its virtual
placeholder pods are not real Kubernetes Pods. After real work consumes the
spares, the controller tries to restore the spare target. Thus 30 active slots
plus 30 spare slots can require capacity for 60 slots, subject to pool limits.
Review limits for active work **and** replenishment; configured limits do not
guarantee the buffer can stay full. With smaller workers, per-node overhead grows.

Preemptible capacity can disappear at any time. Replacement takes boot/join time.
Neither Spot preference nor on-demand fallback guarantees launch success or a
particular fallback duration. Broader eligible shapes/zones can improve choices,
but must match image, network, storage, and workload constraints. NodePool limits
are eventually consistent and can be exceeded temporarily during parallel
provisioning; use OCI quotas and budget monitoring as additional controls.

## Package layout

```text
01-controller/   Existing-platform checks, scoped IAM, Helm installation
02-capacity/     OCINodeClass, Spot/on-demand NodePools, PodTemplate, optional buffer
examples/        Generated review manifests with customer placeholders; not auto-applied
scripts/         Read-only preflight, offline rendering/schema checks, archive builder
vendor/          Official KPO chart, checksum, upstream license/source information
VALIDATION.md    What was validated and what still requires customer deployment
```

The two stages have separate Terraform states. `kubernetes_manifest` needs the
CRDs to exist **at plan time**; a `depends_on` on a Helm release in the same initial
plan does not solve schema discovery. Apply stage 01 before planning stage 02.

## Prerequisites and customer inputs

Fill in the two `terraform.tfvars.example` files using your existing environment:

| Input | Where to configure it |
|---|---|
| Existing OCI profile and tenancy | Stage 01: `oci_profile`, `tenancy_ocid` |
| Compartment name and independently verified OCID | Stage 01: `compartment_name`, `expected_compartment_ocid` |
| Existing Enhanced OKE cluster | Stage 01: `cluster_ocid` |
| Existing private node/pod subnets | Stage 01: `node_subnet_ocid`, `pod_subnet_ocid` |
| Compatible OKE worker image and zone labels | Stage 01: `oke_image_ocid`, `availability_zones` |
| Existing kubeconfig and exact context name | Both stages: `kubeconfig_path`, `kubeconfig_context` |
| Spare OCPU target | Stage 02: `spare_ocpus`, or the interactive chooser |
| Representative pod size and total pool allowances | Stage 02: `slot_*`, `spot_max_*`, `on_demand_max_*` |
| Start provisioning spare workers | Stage 02: `enable_spare_buffer = true`, after review |

Stage 01 generates `02-capacity/platform.auto.tfvars.json`; do not invent or copy
another customer's platform values. For team deployments, configure your state
backend and locking before the first apply.

- Terraform >=1.9,<2; OCI CLI; kubectl; existing OCI configuration/profile and
  an explicit OCI CLI generated kubeconfig context for this cluster. Local
  validation used Terraform 1.14.0. Provider selections/checksums are locked.
- An ACTIVE Enhanced OKE cluster in commercial OCI with a KPO-compatible version.
  Our earlier runtime tests used OKE v1.34.2; consult the upstream compatibility
  matrix for other versions. This profile targets IPv4 OCI VCN-native networking.
- At least two stable Ready workers with spare CPU, memory and pod slots for the
  two controller replicas. The chart excludes Karpenter-managed nodes. If those
  workers are tainted, adapt the chart values to the customer's placement policy.
- A compatible **OKE pre-baked amd64 Oracle Linux image**, validated for every
  enabled shape family. The package pins its OCID; updates require explicit
  image lifecycle management. CNI >=3.0.0 is required; >=3.2.0 is recommended.
- Existing private node/pod subnets in the cluster VCN, with API access, DNS,
  registry/OCIR egress and required OCI endpoint connectivity. Check actual free
  IPs, routing, security rules, VNIC limits and per-node pod limits. A worker
  needs a primary VNIC address and the configured secondary-VNIC pod addresses.
  When both VNICs use one subnet, plan for approximately 17 addresses per worker
  at this profile's ipCount=16, plus other subnet usage and OCI reservations.
- Enough OCI E5 OCPU/memory, boot-volume/storage and daily-creation quota for
  active workers and replenishment. A successful quota check is not a capacity
  reservation. Preemptible availability is not guaranteed.
- System capacity for DNS autoscaling and other system workloads as total node
  count grows. The isolated batch taint can exclude DNS from batch workers.
  **This package never patches the customer's DNS autoscaler or existing pools.**

Run Terraform and kubectl from a workstation, approved bastion, or CI runner
that can reach the existing OKE API. An OCI Bastion session can provide that path
for a private endpoint. Keep TLS verification enabled. The worker
bootstrap API address must be the real private cluster endpoint, never a laptop's
localhost tunnel. SSH is optional; supply only public key text if needed.

## 1. Prepare the controller stage

Check Helm releases and existing KPO resources in the intended cluster first:

```bash
helm --kubeconfig YOUR_KUBECONFIG --kube-context YOUR_CONTEXT list -A
kubectl --kubeconfig YOUR_KUBECONFIG --context YOUR_CONTEXT get deployments -A
```

**Do not install a second independent KPO controller into a cluster.**
If KPO is already installed, choose whether to retain its current management or
explicitly adopt the matching release into this state. Adoption requires mapping
its actual values and reviewing the plan; this package is not an in-place upgrade
script. A Helm import, when explicitly chosen, has the form:
`terraform -chdir=01-controller import helm_release.kpo NAMESPACE/RELEASE`.

```bash
cp 01-controller/terraform.tfvars.example 01-controller/terraform.tfvars
# Edit all customer IDs, compartment name, profile, image, zone and kubeconfig context.
terraform -chdir=01-controller init
terraform -chdir=01-controller plan -out=controller.tfplan
terraform -chdir=01-controller apply controller.tfplan
terraform -chdir=01-controller output -json capacity_inputs > 02-capacity/platform.auto.tfvars.json
```

The regional OCI provider reuses the configured profile's region. IAM policy
creation uses a separate provider for the tenancy's discovered home region.
Both reuse existing authentication; no credentials are copied into the package.
Terraform resolves the compartment name and requires exactly one active match
with the independently confirmed OCID. It also checks Enhanced/ACTIVE state,
cluster compartment, private subnet/VCN relationships, image availability, and
the cluster ID embedded in the selected kubeconfig's OCI token command.

IAM is a new policy scoped to the exact cluster/namespace/service account and
worker/network compartments. The policy is attached at tenancy level to cover
potentially separate compartments; it does not grant tenancy-wide Compute/network
management. Review `iam_statements` for customer security requirements. If IAM is
managed separately, set `create_iam_policy=false` and `existing_iam_confirmed=true`
only after the administrator installs the emitted statements. IAM propagation
can take time; verify controller logs before proceeding.

Verify the deployment and all four required CRDs before the next plan:

```bash
kubectl --kubeconfig YOUR_KUBECONFIG --context YOUR_CONTEXT -n karpenter-system rollout status deployment/karpenter --timeout=180s
kubectl --kubeconfig YOUR_KUBECONFIG --context YOUR_CONTEXT get crd nodepools.karpenter.sh nodeclaims.karpenter.sh ocinodeclasses.oci.oraclecloud.com capacitybuffers.autoscaling.x-k8s.io
```

Use the actual namespace/release if you changed their defaults. Do not use the
mock kubeconfig files under `tests/`; they have no usable connection or credentials.

## 2. Review system capacity, then create the idle NodePools

Run the read-only preflight after stage 01. Choose a node-count bound covering
real jobs plus spare replenishment; `48` below is illustrative for the default
384-OCPU combined allowance and minimum 8-OCPU size, excluding transient overshoot.
Recalculate it if limits or sizes change.

```bash
python3 scripts/preflight.py \
  --platform-json 02-capacity/platform.auto.tfvars.json \
  --kubeconfig YOUR_KUBECONFIG --context YOUR_CONTEXT --profile DEFAULT \
  --max-additional-nodes 48
cp 02-capacity/terraform.tfvars.example 02-capacity/terraform.tfvars
# Edit slot requests, limits, image-compatible families and placement for the customer.
python3 scripts/configure_spare.py
terraform -chdir=02-capacity init
terraform -chdir=02-capacity plan -out=capacity.tfplan
terraform -chdir=02-capacity apply capacity.tfplan
```

The preflight verifies cluster identity/state, two Ready stable workers, KPO/CRD
readiness, system DaemonSets, and conservative DNS pod-slot headroom. It targets
the standard `kube-dns-autoscaler` linear configuration; a different DNS setup
needs an equivalent placement/capacity review. A passing result still lists the
quota, networking, image, system CPU/memory and IAM gates requiring customer
review. It makes no changes. Keep the buffer disabled until these pass.

## 3. Activate your selected spare buffer

Set `enable_spare_buffer=true` in stage 02, then review/apply its plan:

```bash
terraform -chdir=02-capacity plan -out=buffer.tfplan
terraform -chdir=02-capacity apply buffer.tfplan
terraform -chdir=02-capacity output spare_target
kubectl --kubeconfig YOUR_KUBECONFIG --context YOUR_CONTEXT -n customer-batch get capacitybuffers -w
kubectl --kubeconfig YOUR_KUBECONFIG --context YOUR_CONTEXT get nodepools,nodeclaims
kubectl --kubeconfig YOUR_KUBECONFIG --context YOUR_CONTEXT get nodes -L karpenter.sh/capacity-type,capacity-profile
```

The alpha feature must already be enabled in stage 01. Pool limits include spare
and real capacity; do not increase them blindly to force a buffer to become Ready.
Inspect buffer conditions, pod fit, quota/capacity errors and controller logs.

## 4. Run a real workload against the spare capacity

Use the customer's actual batch image and task partitioning. Terraform emits an
example Job but **never creates it**. To obtain a Job with your real inputs:

```bash
terraform -chdir=02-capacity output -json review_manifests > customer-manifests.json
python3 -c 'import json; print(json.dumps(json.load(open("customer-manifests.json"))["example_job"]))' > customer-job.json
# Review/replace the example command and image, then explicitly submit it:
kubectl --kubeconfig YOUR_KUBECONFIG --context YOUR_CONTEXT apply -f customer-job.json
```

The example creates 30 pods, each matching the representative slot requests.
Its parallelism/completions remain 30 regardless of the selected spare target;
adjust them to the intended test demand. For example, the default slot model
represents 100 OCPUs as 25 spare slots, so a 30-pod test also exercises demand
beyond that initial spare target.

It selects this capacity profile and tolerates both the isolation and preemptible
taints. It deliberately does not require `capacity-type=spot`, so on-demand
fallback remains eligible. The buffer's PodTemplate **does** require Spot, so
idle spare capacity cannot silently consume the on-demand allowance. Avoid
adding one-pod-per-node anti-affinity unless the real application requires it.

Measure workload submission to Ready separately from initial buffer provisioning.
Record how many workers were already Ready, how many new claims were created,
and the final application's endpoint. A warm buffer is intended to remove VM
boot/join from the critical path; container pulls/startup still take time.

## Disable, drain and remove

1. Stop new customer jobs and delete/finish this profile's real workloads.
2. Set `enable_spare_buffer=false`, plan/apply stage 02, and verify the buffer is
   gone. Empty workers can consolidate after five minutes, subject to disruption
   budgets. Do not remove the controller/IAM while any NodeClaims remain.
3. To remove the profile, review and run `terraform -chdir=02-capacity destroy`.
   This deletes only resources managed by that state. Verify NodeClaims and
   tagged OCI instances/boot volumes are gone, including pre-registration CNI
   records if a launch failed. Do not force-remove finalizers to hide a leak.
4. Only after cleanup, remove stage 01 if the customer wants KPO uninstalled.
   Leave shared CRDs used by other objects intact. Helm does not automatically
   remove/upgrade CRDs in its `crds/` directory; handle future CRD upgrades as
   a separate, version-specific migration.

Terraform manages the NodePool/NodeClass/buffer definitions. KPO, not Terraform,
owns the lifecycle of the dynamically launched Compute instances. Keep both
states secure, configure the customer's approved remote state/locking before
team use, and never send state files, plans, kubeconfigs, private keys or populated
customer variable files in the distributable archive.

## Local validation and regeneration

```bash
python3 -m venv /tmp/kpo-validation
/tmp/kpo-validation/bin/pip install -r requirements-validation.txt
terraform -chdir=01-controller init -backend=false
terraform -chdir=02-capacity init -backend=false
terraform -chdir=01-controller validate
terraform -chdir=02-capacity validate
terraform -chdir=01-controller test
terraform -chdir=02-capacity test
python3 -m unittest discover -s tests -v
/tmp/kpo-validation/bin/python scripts/render_examples.py
/tmp/kpo-validation/bin/python scripts/validate_manifests.py
```

Terraform tests mock all OCI, Helm and Kubernetes providers. No cloud apply is
performed. Examples contain placeholders and are for review; deploying examples
outside Terraform creates a second owner and is not the recommended workflow.

## Official references

- [KPO v1.5.0 usage, static capacity and CapacityBuffer](https://github.com/oracle/karpenter-provider-oci/blob/v1.5.0/docs/guide/usage.md)
- [KPO preemptible requirements](https://github.com/oracle/karpenter-provider-oci/blob/v1.5.0/docs/guide/advanced-use-cases.md#spot-capacity-oci-preemptible)
- [KPO IAM](https://github.com/oracle/karpenter-provider-oci/blob/v1.5.0/docs/guide/configure-iam-policies.md)
- [KPO compatibility matrix](https://github.com/oracle/karpenter-provider-oci/tree/v1.5.0#compatibility)
- [OCI preemptible behavior, restrictions and billing](https://docs.oracle.com/en-us/iaas/Content/Compute/Concepts/preemptible.htm)
- [Karpenter weighted NodePools](https://karpenter.sh/v1.15/concepts/nodepools/#specweight)
