# Validation Log — Akeyless K8s ESO Runbook

**Environment:** Azure MicroK8s (Ubuntu 24.04, MicroK8s v1.33.9)
**Date:** 2026-04-13
**Tester:** Fahmy Kadiri

---

## Troubleshooting Issues

| # | Phase | Issue | Root Cause | Resolution |
|---|---|---|---|---|
| 1 | Phase 1 | Gateway connectivity test fails with `curl -sk https://...gateway:8000/status` (SSL error exit 35) | Gateway serves HTTP on port 8000, not HTTPS | Use `http://` not `https://` for internal gateway port 8000. HTTPS is on the ingress. |
| 2 | Phase 2 | `create-auth-method-k8s` doesn't accept `--token`, `--k8s-host`, `--k8s-ca-cert`, `--gateway-url` flags | Runbook combined two separate CLI commands into one. These flags belong to `gateway-create-k8s-auth-config`. | Split into two steps: (A) `create-auth-method-k8s` for bindings + keys, (B) `gateway-create-k8s-auth-config` for cluster connectivity config. |
| 3 | Phase 2 | Auto-generated private key from `create-auth-method-k8s` can't be parsed by gateway for signing | Key format incompatibility between auto-gen key and gateway config endpoint | Generate RSA 2048 key pair with OpenSSL, pass public key to auth method (`--gen-key=false --public-key-file-path`), pass private key (base64 PEM) to gateway config (`--signing-key`). |
| 4 | Phase 2 | JWT issuer validation failure on gateway K8s auth config | MicroK8s JWT issuer (`kubernetes/serviceaccount`) doesn't match gateway default | Add `--disable-issuer-validation true` to `gateway-create-k8s-auth-config`. Document this as a common issue for non-standard K8s distributions. |
| 5 | Phase 2 | Gateway URL confusion — in-cluster URL vs externally-accessible URL | `--gateway-url` in CLI commands is the URL the CLI tool (running locally) uses to reach the gateway management API, not the in-cluster service URL | Use the ingress/external URL (e.g., `https://gateway.example.com`) for CLI commands. Document the distinction. |
| 6 | Phase 3 | ESO API version `v1beta1` rejected — resource not found | ESO v0.10+ removed `v1beta1`; current cluster runs v0.20.3 which uses `v1` only | Use `external-secrets.io/v1` for all ESO manifests. |
| 7 | Phase 3 | ClusterSecretStore with gateway port 8081 returns 404 | Gateway does not expose port 8081. Port 8000 serves V2 API but NOT `/kubernetes/auth`. Port 8080 (internal service) serves both. | Use the gateway **internal** service on port 8080: `http://<release>-akeyless-gateway-internal.<ns>.svc:8080` |
| 8 | Phase 3 | ExternalSecret auth fails 401 despite ClusterSecretStore showing Valid | ClusterSecretStore validation checks basic connectivity only, not full K8s auth. Auth method was missing `--bound-namespaces` and `--bound-sa-names`. | Always set `--bound-namespaces` and `--bound-sa-names` when creating the auth method. A Valid store does NOT guarantee working auth. |
| 9 | Phase 5 | `akeyless_k8s_auth_config` Terraform resource fails: "command not available on public gateway" | The `gateway-create-k8s-auth-config` endpoint is gateway-only — it doesn't work through `api.akeyless.io` | Made the resource conditional (`configure_k8s_auth` variable). K8s auth config must be done via CLI or by pointing the provider at the gateway directly. |
| 10 | Phase 5 | Terraform example passes nonexistent `gateway_url` variable to module | Module variable name mismatch | Removed the invalid variable from the example. |
| 11 | Phase 6 | `validate-connectivity.sh` uses `v1beta1` API version — fails on ESO v1.x | Same as issue #6 — hardcoded old API version | Fixed to use `external-secrets.io/v1`. |
| 12 | Phase 6 | Scripts assume `kubectl` in PATH — fails on MicroK8s | MicroK8s uses `microk8s kubectl` not `kubectl` | Document workaround: symlink or alias. Not a script bug — expected environment variation. |
| 13 | Rancher | K3s kubeconfig returns `https://127.0.0.1:6443` as API server | K3s binds to loopback by default | Use node IP, Rancher proxy URL, or load balancer URL instead. Added warning to runbook. |
| 14 | Rancher | Rancher API key `ttl: 0` defaults to 90 days, not permanent | Rancher applies a default max TTL of 7,776,000,000ms | Document rotation requirement. No truly permanent tokens in Rancher. |
| 15 | Rancher | Rancher-native approach needs Rancher TLS cert, not K8s cluster CA | When using Rancher proxy URL, TLS terminates at Rancher, not K8s API | Extract Rancher cert via `openssl s_client`. Documented in Appendix A. |

---

## Phase 1: Cluster Setup — PASSED

- Namespace `eso-runbook-test` created
- ServiceAccount `gateway-token-reviewer` with `system:auth-delegator` ClusterRoleBinding created
- Long-lived token secret created and JWT extracted
- CA certificate extracted
- Gateway reachable at `http://...gateway.fahmyk.svc:8000` (HTTP, not HTTPS)

---

## Phase 2: Akeyless Auth Method + Roles — PASSED (with corrections)

- Auth method `/k8s-auth/eso-runbook-test` created (access ID: `p-646xoj86v1j0km`)
- Gateway K8s auth config `eso-runbook-test-k8s-config` created
- Role `/k8s-roles/eso-runbook-test-eso-role` created with read+list on `/eso-runbook-test/*`
- Role associated with auth method
- Test secret `/eso-runbook-test/hello-world` created

**Critical correction:** Auth method creation is a TWO-STEP process, not one command as the runbook showed.

---

## Phase 3: ClusterSecretStore + ESO — PASSED (with corrections)

- ClusterSecretStore `akeyless-runbook-test` created — Valid/Ready
- ExternalSecret `runbook-test-secret` synced successfully
- Secret value verified: `runbook-validated-2026`

**Critical corrections:** API version must be `v1` (not `v1beta1`), gateway URL must use internal service port 8080 (not 8081).

---

## Phase 4: ExternalSecret Patterns — ALL PASSED

| Test | Result | Details |
|---|---|---|
| JSON property extraction | PASSED | Extracted username, password, host from JSON secret |
| Templated secret | PASSED | Built PostgreSQL connection string from individual properties |
| Secret update propagation | PASSED | Updated secret in Akeyless, ESO picked up new value within refresh interval |

---

## Phase 5: Terraform Modules — PASSED (with fixes)

- Resource names in module are correct (`akeyless_auth_method_k8s`, `akeyless_role`, `akeyless_associate_role_auth_method`)
- `terraform init` / `plan` / `apply` / `destroy` all succeeded
- Auth method and role created and verified via CLI
- **Fix:** `akeyless_k8s_auth_config` made conditional (can't run through public API)
- **Fix:** Removed invalid variable from example

---

## Phase 6: Automation Scripts — PASSED (with fix)

| Script | Result | Fix Needed |
|---|---|---|
| `extract-cluster-params.sh` | PASSED | None (works as-is with `kubectl` in PATH) |
| `validate-connectivity.sh` | PASSED after fix | Changed `v1beta1` to `v1` in inline ExternalSecret manifest |

---

## Phase 7: Rancher Validation — PASSED

**Environment:** Azure VM `rancher-lab` (Standard_D4s_v5), K3s v1.34.6, Rancher Manager latest
**URL:** https://rancher.fk.cs.akeyless.fans

### Standard K8s Approach on Rancher
All steps (SA, ClusterRoleBinding, long-lived token, param extraction, TokenReview self-test) work identically on K3s/Rancher. No modifications needed.

### Rancher-Native Approach
Fully validated via Rancher API:
- Custom "Token Reviewer" Global Role created
- `akeyless-token-reviewer` Rancher user created
- GlobalRoleBinding applied
- API key generated (90-day default TTL)
- TokenReview via Rancher proxy URL succeeded

### Runbook Updates
- Added "Choosing Your Approach" comparison table to RKE doc
- Added K3s loopback address warning
- Added Appendix A with full Rancher-native approach (Steps A1-A5)
