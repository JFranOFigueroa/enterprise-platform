# Environments Architecture

> Gestión de ambientes en Enterprise Platform.
> Última actualización: 2026-12-12

## Propósito

La plataforma soporta los perfiles `local-lab`, `onprem-ssh` y `onprem-local`. Los app repos usan los ambientes `dev`, `qa` y `prod`.
Cada aplicación de negocio define sus ambientes en **su propio repositorio**:
`environments/<env>/values.yaml`, `values-<env>-secrets.yaml` (ignorado) y los
recursos de namespace/quotas que le pertenecen. La plataforma no contiene
charts, `app_vars` ni secretos de aplicación.

## Modelo de ambientes

| Ambiente | Propósito | Branch | Values del app repo | Namespace | Perfil de plataforma |
|----------|-----------|--------|---------------------|-----------|----------------------|
| `dev-local` | Desarrollo local | `dev` | `environments/dev/values.yaml` | `apps-<app>-dev` | `local-lab` |
| `dev` | Desarrollo integrado | `dev` | `environments/dev/values.yaml` | `apps-<app>-dev` | `onprem-*` |
| `qa` | QA / pruebas | `qa` | `environments/qa/values.yaml` | `apps-<app>-qa` | `onprem-*` |
| `prod` | Producción | `main` | `environments/prod/values.yaml` | `apps-<app>-prod` | `onprem-*` |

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

Cada elemento de la matriz declara `revision` y `namespace`. Ambas sources usan
`targetRevision: "{{ .revision }}"`, de modo que el chart y los values salen de
la misma rama del ambiente:

| Elemento | `revision` | `namespace` | Sync |
|----------|------------|-------------|------|
| `dev` | `dev` | `apps-<app>-dev` | automated |
| `qa` | `qa` | `apps-<app>-qa` | manual |
| `prod` | `main` | `apps-<app>-prod` | manual |

La promoción es `dev -> qa -> main` mediante PR. Jenkins actualiza tags de imagen
directamente en `dev`; los cambios de `qa`/`prod` pasan por pull request.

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
- `dev-local` y `dev` usan Secret plano con valores locales. `qa` usa
  placeholders que deben reemplazarse o sellarse antes de habilitar su sync.
- Los tokens de repositorios privados pertenecen al app repo, no a la plataforma.
- No se reutilizan credenciales de los compose legacy de IUMBIT.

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

## Multi-tenant (ADR-0005) - legacy

El flujo multi-tenant no forma parte del refactor actual de IUMBIT.

- El ApplicationSet de tenants fue archivado en
  `enterprise-platform-iumbit/legacy/multi-tenant/tenants-applicationset.yaml`
  y no se despliega.
- El chart IUMBIT 2.x no soporta el contrato de values por tenant.
- El TPS sigue registrado en la plataforma, pero es incompatible con el chart
  nuevo hasta que se rediseñe. No habilitar tenants nuevos.
- La plataforma ya no mantiene `tenant-apps.yaml` ni `quotas-app.yaml`.

## Referencias

- [Platform Topology](architecture/platform-topology.md)
- [App repository contract](architecture/app-repository-contract.md)
- [Deployment Guide](deployment-guide.md)
- [Tenant Provisioning Runbook (legacy)](runbooks/tenant-provisioning.md)
- [ADR-0009](ADR/ADR-0009-app-repository-boundary.md)
