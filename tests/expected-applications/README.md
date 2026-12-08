# Expected-state contracts

These files define the ArgoCD state that `verify-deployment.sh` treats as
successful. They are intentionally versioned independently from cluster state so
that a deleted or disabled Application cannot silently disappear from the gate.

* `<profile>.apps`: exact `Application` names expected in namespace `gitops`.
* `<profile>.sets`: exact `ApplicationSet` names expected in namespace `gitops`.

When a platform component is added or removed, update these files in the same
change that updates `platform/components/applicationsets/`. CI validates this
consistency.

Business applications are intentionally excluded: `verify-deployment.sh` filters
them with `app.kubernetes.io/part-of!=enterprise-apps`. Apps are validated by
`automation/app/run-app.sh verify`. Tenant Applications are dynamic and are owned
by the TPS app repository's `tenants-applicationset`.
