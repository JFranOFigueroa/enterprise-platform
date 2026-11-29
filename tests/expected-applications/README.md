# Expected-state contracts

These files define the ArgoCD state that `verify-deployment.sh` treats as
successful. They are intentionally versioned independently from cluster state so
that a deleted or disabled Application cannot silently disappear from the gate.

* `<profile>.apps`: exact `Application` names expected in namespace `gitops`.
* `<profile>.sets`: exact `ApplicationSet` names expected in namespace `gitops`.

When a platform component or business application is added or removed, update
these files in the same change that updates
`platform/components/applicationsets/` or `automation/ansible/playbooks/group_vars/all.yml`.
CI validates this consistency.

Tenant Applications themselves are dynamic and are validated through the
`tenant-apps` ApplicationSet instead of being listed here.
