# app_vars templates

Copy each template to the gitignored runtime location before `preflight`:

```bash
install -d applications/iumbit/app_vars
cp tools/templates/app-vars/iumbit-dev-local.yml.example \
   applications/iumbit/app_vars/iumbit-dev-local.yml
```

For on-prem production:

```bash
install -d applications/iumbit/app_vars applications/atom/app_vars applications/tenant-provisioning/app_vars
cp tools/templates/app-vars/iumbit-production.yml.example \
   applications/iumbit/app_vars/iumbit-production.yml
cp tools/templates/app-vars/atom-production.yml.example \
   applications/atom/app_vars/atom-production.yml
cp tools/templates/app-vars/tenant-provisioning-production.yml.example \
   applications/tenant-provisioning/app_vars/tenant-provisioning-production.yml
```

Replace every `REPLACE_WITH_*` value with the operator-provided value. These
files must never be committed. Existing tokens and PATs were not rotated during
this cleanup; see `docs/security-debt.md`.
