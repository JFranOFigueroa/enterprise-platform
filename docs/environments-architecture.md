# Environments Architecture

> Gestión de ambientes en Enterprise Platform.
> Última actualización: 2026-12-07

## Propósito

La plataforma soporta los perfiles `local-lab`, `onprem-ssh` y `onprem-local`. Los app repos usan los ambientes `dev`, `qa` y `prod`.
Cada aplicación de negocio define sus ambientes en **su propio repositorio**:
`environments/<env>/values.yaml`, `values-<env>-secrets.yaml` (ignorado) y los
recursos de namespace/quotas que le pertenecen. La plataforma no contiene
charts, `app_vars` ni secretos de aplicación.

## Modelo de ambientes

| Ambiente | Propósito | Values del app repo | Namespace | Perfil de plataforma |
|----------|-----------|---------------------|-----------|----------------------|
| `dev-local` | Desarrollo local | `environments/dev/values.yaml` | `apps-<app>-dev` | `local-lab` |
| `dev` | Desarrollo integrado | `environments/dev/values.yaml` | `apps-<app>-dev` | `onprem-*` |
| `qa` | QA / pruebas | `environments/qa/values.yaml` | `apps-<app>-qa` | `onprem-*` |
| `prod` | Producción | `environments/prod/values.yaml` | `apps-<app>-prod` | `onprem-*` |

El ambiente objetivo se deriva del perfil de plataforma:

| Perfil | Ambiente |
|--------|----------|
| `local-lab` | `dev-local` |
| `onprem-ssh` | `production` |
| `onprem-local` | `production` |

## Reglas de diferenciación

### 1. Values por ambiente en el app repo

```text
<app-repo>/
├── chart/
├── environments/
│   ├── dev/values.yaml
│   ├── qa/values.yaml
│   └── prod/values.yaml
├── gitops/applicationset.yaml
└── README.md
```

La matriz de ApplicationSet debe generar una Application por ambiente:
`<app>-<env>`, con `destination.namespace: apps-<app>-<env>` y
`helm.valueFiles: [$values/environments/<env>/values.yaml]`. El app repo debe
declarar una segunda source con `ref: values` para que `$values` apunte a su
raíz; el values no vive debajo de `chart/`.

### 2. Registro en la plataforma

La plataforma solo guarda `applications/registry/apps/<app>.yaml`:

```yaml
name: tenant-provisioning
repoURL: https://github.com/JFranOFigueroa/enterprise-platform-tenant-provisioning.git
targetRevision: main
gitopsPath: gitops
environments: [dev, qa, prod]
```

`app-onboarding` convierte cada entrada en una Application `app-<app>` que
sincroniza el `gitops/` del app repo. El app repo crea después sus Applications
por ambiente y sus namespaces.

### 3. Secretos

- No existe `applications/<app>/app_vars/` en la plataforma.
- Producción usa SealedSecrets dentro del app repo. El SealedSecret se commitea
  sellado y el Secret destino nunca se versiona.
- `dev-local`, `dev` y `qa` pueden usar `values-<env>-secrets.yaml` ignorado por
  Git, o SealedSecrets si el ambiente lo requiere.
- El `ARGOCD_TOKEN` de TPS y los tokens de repositorios privados pertenecen al
  app repo, no a la plataforma.

### 4. Parámetros que nunca cambian por ambiente

- Nombre de imagen/repositorio; solo cambia el tag promovido.
- `service.type: ClusterIP`.
- `ingress.className: nginx`.

### 5. Protección de recursos

Cada app repo define su `Namespace`, `ResourceQuota` y `LimitRange` en el path
`gitops/` que sincroniza `app-<app>`. En `dev-local` pueden omitirse; en
`prod` son obligatorios. Las PriorityClasses y PrometheusRules siguen
siendo recursos compartidos de la plataforma.

## Alta de un ambiente nuevo

1. Añadir `environments/<env>/values.yaml` en el app repo.
2. Añadir el ambiente a la matriz de `gitops/applicationset.yaml`.
3. Añadir el ambiente a `environments` en
   `applications/registry/apps/<app>.yaml`.
4. Ejecutar `./automation/app/run-app.sh sync` y
   `./automation/app/run-app.sh deploy --app <app>`.
5. Verificar con `./automation/app/run-app.sh verify --app <app>`.

## Multi-cluster

Los ApplicationSets de apps usan el generador `clusters` con selector
`argocd.argoproj.io/secret-type: cluster`. No se hardcodean servidores. Registrar
un cluster en ArgoCD lo incorpora a la matriz de todos los ApplicationSets.

## Multi-tenant (ADR-0005)

- El ApplicationSet de tenants vive en el app repo de IUMBIT:
  `gitops/tenants-applicationset.yaml` (`iumbit-tenants`).
- La plataforma ya no mantiene `tenant-apps.yaml` ni `quotas-app.yaml`.
- El TPS es el único escritor de `enterprise-platform-tenants`.
- Los tenants usan `tenant-<slug>` y SealedSecrets con scope `strict`; el
  SealedSecret debe llamarse igual que el Secret destino.

## Referencias

- [Platform Topology](architecture/platform-topology.md)
- [App repository contract](architecture/app-repository-contract.md)
- [Deployment Guide](deployment-guide.md)
- [Tenant Provisioning Runbook](runbooks/tenant-provisioning.md)
- [ADR-0009](ADR/ADR-0009-app-repository-boundary.md)
