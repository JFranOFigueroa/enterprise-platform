# App repository contract

The platform repository owns cluster infrastructure and the onboarding
boundary. Business applications live in independent repositories and own their
Helm chart, environment values, secrets, namespaces, quotas and GitOps
manifests.

## Repository naming

```text
enterprise-platform-<app>
```

Approved repositories:

- `enterprise-platform-iumbit`
- `enterprise-platform-atom`
- `enterprise-platform-tenant-provisioning`

## Required layout

```text
chart/
  Chart.yaml
  values.yaml
  templates/
environments/
  <env>/values.yaml
gitops/
  applicationset.yaml
```

For IUMBIT the environment ApplicationSet is branch-scoped: `main` deploys prod,
`qa` deploys qa and `dev` deploys dev. Both the chart source and the `ref: values`
source use the environment branch as `targetRevision`.

The per-environment ApplicationSet must use a two-source template: one source
with `ref: values` points at the repository root, and the chart source uses
`helm.valueFiles: [$values/environments/<env>/values.yaml]`. Values files live
outside `chart/`, so a bare relative path would resolve under the chart
directory and fail.

## Per-environment isolation

Every environment Application in an app repository shares the cluster with the
other environments. The chart must therefore avoid fixed names for
cluster-scoped resources and for resources that live outside the environment
namespace:

- Cluster-scoped resources such as `ClusterRole` and `ClusterRoleBinding` must
  include the environment in their names, for example
  `tenant-provisioning-dev-namespaces`.
- Resources written to the `gitops` namespace (roles, bindings, repository
  credentials) must also be environment-scoped or rendered by only one
  environment.
- A shared object that must exist once, such as `tenants-repo-credentials`,
  should be rendered by a single environment through an explicit values flag.

Otherwise ArgoCD reports `SharedResourceWarning`, marks the Applications
`OutOfSync` and tears the resource ownership between environments. Setting a
per-environment `fullnameOverride` in each `environments/<env>/values.yaml` is
the simplest way to enforce this for chart-generated names.

Production values that use `secrets.sealed: true` must contain real
`SealedSecret` ciphertext for the target cluster. Placeholder strings are not
valid base64 and keep the production Application `Degraded` by design until an
operator seals the credentials.

## Branch model

| Branch | Environment | Values file | Sync |
|--------|-------------|-------------|------|
| `main` | prod | `environments/prod/values.yaml` | manual |
| `qa` | qa | `environments/qa/values.yaml` | manual |
| `dev` | dev | `environments/dev/values.yaml` | automated |

Promote chart and values changes `dev -> qa -> main` through reviewed pull
requests. Jenkins may update image tags directly on `dev`; `qa` and `prod` are
updated by pull request.

## Ownership rules

| Resource | Owner |
|----------|-------|
| Application chart and values | app repository |
| Namespace `apps-<app>-<env>` | app chart |
| ResourceQuota and LimitRange | app chart |
| Environment `ApplicationSet` and `<app>-<env>` Applications | app repository |
| Legacy tenant ApplicationSet | IUMBIT app repository `legacy/multi-tenant/`, not deployed |
| App secrets | app repository (`SealedSecret` in production) |
| App repository credential | platform onboarding, when the repo is private |
| App registry entry | platform repository |
| `app-onboarding` ApplicationSet and `enterprise-apps` AppProject | platform repository |

The platform must not carry app charts, `app_vars`, plaintext app secrets or
per-app `Application` templates.

## Registry entry

The platform registers one file per app:

```yaml
name: "iumbit"
repoURL: "https://github.com/JFranOFigueroa/enterprise-platform-iumbit.git"
targetRevision: "main"
gitopsPath: "gitops"
environments:
  - "dev"
  - "qa"
  - "prod"
```

`app-onboarding` reads `applications/registry/apps/*.yaml` and creates
`Application app-<name>` in namespace `gitops`, project `enterprise-apps`. That
Application recursively applies the app repository's `gitopsPath`, where the app
owns its environment `ApplicationSet`.

## Lifecycle

Run from the platform repository:

```bash
bash automation/app/run-app.sh preflight
bash automation/app/run-app.sh sync --app iumbit
bash automation/app/run-app.sh onboard --app iumbit --apply
bash automation/app/run-app.sh deploy --app iumbit
bash automation/app/run-app.sh verify --app iumbit
bash automation/app/run-app.sh status --app iumbit
bash automation/app/run-app.sh repair --app iumbit
bash automation/app/run-app.sh rollback --app iumbit --env dev --to <sha>
bash automation/app/run-app.sh offboard --app iumbit
```

`offboard --apply --confirm <app>` deletes the app registration from the
cluster and may prune app-owned workloads. It is deliberately explicit.

## Credentials

Public app repositories need no ArgoCD repository Secret. Private repositories
can be registered during onboarding with `--repo-username`/`--repo-password`
(prefer `EP_REPO_PASSWORD`) or `--repo-ssh-key-file`. The script reconciles the
ArgoCD repository Secret but never prints its contents.

## Validation

Each app repository validates its own chart:

```bash
helm lint chart
helm template <app> chart -n apps-<app>-<env> -f environments/<env>/values.yaml
```

The platform validates registry schema, onboarding wiring and platform-only
expected state. The platform verify gate ignores Applications labelled
`app.kubernetes.io/part-of=enterprise-apps`.
