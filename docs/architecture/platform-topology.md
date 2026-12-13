# Enterprise Platform - Topology

> Source of truth for platform namespace layout and ownership. Business
> application namespaces are owned by their independent app repositories, not by
> this repository. See `docs/architecture/app-repository-contract.md`.
>
> Note: there is **one** RKE2 cluster per environment deployment. The
> `apps-*` namespaces are environment partitions *inside* that cluster, not
> separate clusters. Multi-cluster is planned (ADR pending), not current.

## Ownership Boundary

| Layer | Owner | Mechanism |
|-------|-------|-----------|
| RKE2 install, OS, network, container runtime | Ansible | `rke2`, `common`, `ubuntu`, `containerd` roles |
| ArgoCD install | Ansible (once) | `gitops` role |
| AppProjects, app-of-platform, cluster registration | Ansible (once) | `gitops` role |
| `local-path-provisioner`, PriorityClasses, ClusterIssuers | **ArgoCD** | `ApplicationSet`, automated + selfHeal |
| Helm releases (platform components) | **ArgoCD** | `ApplicationSet`, automated + selfHeal |
| Business app charts, values, secrets, namespaces, quotas | **App repositories** | app-owned `ApplicationSet` |
| App registration and `app-onboarding` | **Platform** | registry + `ApplicationSet` |

Ansible bootstraps; it does not reconcile. Anything Ansible applies must not
also be managed by an ArgoCD `Application`, or the two will fight over the
resource and ArgoCD's `selfHeal` will revert Ansible's changes.

Business applications are not deployed by Ansible. The platform stores only
registry metadata under `applications/registry/apps/`. The `app-onboarding`
ApplicationSet creates `Application app-<name>` for each registered repo, and
that Application applies the app repository's `gitops/` directory. The app
repository owns its environment `ApplicationSet`, namespaces, quotas and secrets.

## Namespace Layout

### Application namespaces

Application namespaces are created by the app charts, not by platform policy:

| Namespace | Owner |
|-----------|-------|
| `apps-iumbit-<env>` | `enterprise-platform-iumbit` |
| `apps-atom-<env>` | `enterprise-platform-atom` |
| `apps-tenant-provisioning-<env>` | `enterprise-platform-tenant-provisioning` |

Each app chart owns `Namespace`, `ResourceQuota` and `LimitRange` for its
environment namespaces. The platform no longer applies namespace-level quotas
for business applications. The `tenant-<slug>` namespaces belong to the archived
multi-tenant flow and are not created by the current IUMBIT chart.

IUMBIT 2.x has one namespace per environment and deploys PostgreSQL, Kafka,
Liquibase, three backends, the API gateway, three frontends and the edge proxy
inside that namespace.

### Platform namespaces

| Namespace | Contents | Owner |
|-----------|----------|-------|
| `gitops` | ArgoCD, app-of-platform, app-onboarding, platform `Application`/`ApplicationSet` CRs | Ansible installs, ArgoCD self-manages |
| `cert-manager` | cert-manager controller + webhook | ArgoCD |
| `platform-monitoring` | kube-prometheus-stack (Prometheus, Grafana, Alertmanager, kube-state-metrics, node-exporter), PrometheusRules | ArgoCD |
| `platform-logging` | Loki, Promtail | ArgoCD |
| `platform-sealed-secrets` | SealedSecrets controller | ArgoCD |
| `kube-system` | metrics-server (RKE2-bundled CNI and core addons also live here) | ArgoCD / RKE2 |
| `local-path-storage` | local-path-provisioner | ArgoCD |

### Ingress

There is **no** `ingress-system` namespace. Ingress is provided by the RKE2
bundled `rke2-ingress-nginx` in `kube-system` with `hostPort` 80/443. The
obsolete `platform/ingress/nginx-values.yaml` was removed: deploying a second
NGINX Ingress controller would have fought the bundled one for the same ports
and produced duplicate, conflicting `IngressClass` objects.

IUMBIT 2.x adds an application-level `edge` proxy behind the platform Ingress.
The Ingress sends all paths to `iumbit-edge`; the edge proxy splits `/`,
`/core/`, `/checkit/`, `/api/`, `/docs/` and `/actuator/` to the correct service.

## Cluster-scoped Resources

| Resource | Name | Owner |
|----------|------|-------|
| StorageClass | `local-path` (default) | ArgoCD (`platform-core.yaml`) |
| PriorityClass | `platform-critical`, `platform-high`, `app-low` | ArgoCD (`policies-app.yaml`) |
| ClusterIssuer | `selfsigned-issuer`, `letsencrypt-staging`, `letsencrypt-production` | ArgoCD (`platform-core.yaml`) |
| AppProject | `enterprise-platform` | Ansible (bootstrap) |
| AppProject | `enterprise-apps` | Ansible (bootstrap) |
| LocalCluster | `cluster-<target_environment>` | Ansible (registration) |

## Bootstrap Order

`run-ansible.sh install --profile <profile>` → `site.yml` → `03-cluster.yml` (RKE2 ready) → `04-gitops.yml`:

1. Install ArgoCD in `gitops`, wait `Synced` + `Healthy`.
2. Apply `enterprise-platform` and `enterprise-apps` AppProjects, cluster registration, app-of-platform.
3. Wait `app-of-platform` `Synced` + `Healthy`; `app-onboarding` then registers app repositories.
4. Wait for ArgoCD-owned `local-path` StorageClass **and** the provisioner pod
   `Ready` (PVCs cannot bind until the provisioner is running).
5. Wait for ArgoCD-owned PriorityClass `platform-high`.
6. Install cert-manager, wait for the `cert-manager` CRD to be `Established`,
   then wait for all three ClusterIssuers to exist.
7. `app-onboarding` registers app repositories; final gate validates the platform only.

Steps 4-6 are waits, not applies. They replace the `kubectl apply` calls that
previously made Ansible the second writer for those objects.

## Removed From Active Flow: app-of-apps

The old `app-of-apps` Application watched an empty
`bootstrap/gitops/applications/` directory. It was archived under
`docs/archive/legacy-gitops/` by ADR-0007 and is no longer applied by Ansible.

`app-of-platform` is the only umbrella. It watches
`platform/components/applicationsets/`, so `platform/components/project.yaml`
has a single owner: Ansible. This removes the previous double-writer condition
for the `AppProject`.

If an existing cluster still has the legacy `app-of-apps` Application, remove it
through the normal reviewed change process before applying this repository
revision.

## Separation Principle

Platform services NEVER mix with business applications. The `platform-*`
namespace prefix and the `apps-*` prefix exist to make violations visible in a
namespace listing; the platform ApplicationSet is scoped to `platform-*` plus
`cert-manager`, `kube-system` and `gitops`, and application charts are scoped to
`apps-*`. The `tenant-*` prefix is legacy and is not used by the current IUMBIT
chart.