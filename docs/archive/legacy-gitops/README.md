# Legacy GitOps bootstrap

`app-of-apps.yaml` watched `bootstrap/gitops/applications/`, which only contained
a `.gitkeep`. It was removed from the active flow by ADR-0007.

`app-of-platform.yaml` is now the only umbrella applied by Ansible. It manages
the ApplicationSets under `platform/components/applicationsets/`.

This file is kept only for historical traceability. Do not reapply it.
