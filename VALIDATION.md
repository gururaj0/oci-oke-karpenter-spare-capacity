# Validation and deployment status

Prepared on 24 November 2026; OCPU-only capacity update validated on 30 November
2026. No customer infrastructure was planned against or
applied. The running demo configuration was not changed by this packaging task.

Local checks:

- Terraform 1.14.0: both roots pass formatting and `terraform validate`.
- Locked providers: oracle/oci 7.32.0, hashicorp/helm 3.3.0,
  hashicorp/kubernetes 2.38.0. Provider package checksums are in each root's lock file.
- **24 mocked Terraform plan tests**: six controller tests and eighteen capacity
  tests. They cover compartment ambiguity/mismatch, Enhanced cluster requirement,
  explicit context binding, external IAM confirmation, buffer-off default,
  alpha-feature requirement, slot budget/pod fit, flexible sizes, Spot-only spare
  placement, real-job fallback eligibility, and internal OCPU-to-Kubernetes CPU
  conversion. Tests cover 50/100/1,000-OCPU targets, rounding with different pod
  sizes, target budget checks, invalid amounts/precision and retired-input guards.
- **Four Python preflight tests**, with fake CLI responses only: healthy state,
  wrong cluster token, insufficient DNS headroom, and missing running feature gate.
- **Six capacity chooser tests**: OCPU-only interactive/noninteractive selection,
  preserving activation, replacing retired generated targets, and rejecting
  non-finite/zero amounts and old unit flags.
- Helm 3.19.0 (24 November check; chart/controller values unchanged): vendored
  chart passes lint and template rendering with Terraform's
  generated controller values; the enabled CapacityBuffer feature gate, CRD and
  RBAC are checked in the rendered chart. Controller affinity excludes
  Karpenter workers and spreads replicas across hosts.
- Four generated custom resources (NodeClass, two NodePools, CapacityBuffer)
  pass the exact chart's OpenAPI/JSON Schema constraints. Integration checks cover
  sizes, selectors, taints/tolerations, references and private workers. A malformed
  buffer with negative replicas is rejected by the schema checker.
- Generated YAML examples come from Terraform locals, using placeholder inputs.
- The upstream chart SHA256 matches the official chart index. The archive builder
  excludes state, plans, provider caches, customer variable files and credentials;
  it rejects private-key material and full live OCI identifiers in text files.

These checks do not execute Kubernetes CEL/admission, make a real Kubernetes
provider plan, prove workload-identity authorization, launch Spot workers, or
validate alpha CapacityBuffer runtime behavior in the customer's cluster.
The earlier demo established on-demand KPO v1.5.0 provisioning at 1 and 32 OCPUs;
it did **not** exercise this new mixed-size Spot/buffer configuration.

Customer acceptance should verify compatible Kubernetes/CNI/image versions,
stable worker and DNS headroom, region and IAM scope, quotas/daily limits,
private connectivity, actual free pod/node subnet IPs, budget and interruption
handling. Then enable a bounded buffer and measure readiness, replacement and
fallback using representative real pod requests. Consult `README.md` for staged
deployment and cleanup.
