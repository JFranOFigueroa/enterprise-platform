# Application registry

One YAML file per application:

```text
applications/registry/apps/<app>.yaml
```

Schema:

```yaml
name: iumbit
repoURL: https://github.com/JFranOFigueroa/enterprise-platform-iumbit.git
targetRevision: main
gitopsPath: gitops
environments:
  - dev
  - qa
  - prod
```

The platform `app-onboarding` ApplicationSet reads this directory and creates one
ArgoCD Application named `app-<name>`. That Application points at the app
repository's `gitops/` directory, where the app owns its environment
ApplicationSet.

Add entries with:

```bash
bash automation/app/run-app.sh onboard --app iumbit \
  --repo https://github.com/JFranOFigueroa/enterprise-platform-iumbit.git \
  --apply
```

Without `--apply`, the registry file is written and validated but the cluster is
not touched until the file is committed, pushed and reconciled by ArgoCD.
