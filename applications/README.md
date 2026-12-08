# Applications

This directory is the platform's **application registry**, not the home of the
business application charts.

Application code, Helm charts, values and GitOps manifests live in independent
repositories:

- `enterprise-platform-iumbit`
- `enterprise-platform-atom`
- `enterprise-platform-tenant-provisioning`

The platform only stores onboarding metadata under `applications/registry/`.
`run-app.sh` clones registered repositories into `applications/<app>/` for local
validation; those clones are gitignored and are not the source of truth.

See `docs/architecture/app-repository-contract.md`.
