# CD Contract — IUMBIT

> Contrato entre CI (Jenkins) y CD (ArgoCD/Enterprise Platform).
> Última actualización: 2026-12-12

---

## 1. Visión General

| Parte | Responsabilidad | Propiedad |
|-------|----------------|-----------|
| **CI (Jenkins)** | Build, test, push imágenes a DockerHub | Repo Jenkins pipelines |
| **CD (ArgoCD + GitOps)** | Despliegue declarativo vía Git | App repo de IUMBIT |

El punto de unión es **Git**: CI actualiza image tags en los values files del app
repo `enterprise-platform-iumbit` y ArgoCD sincroniza el ambiente correspondiente.

---

## 2. Imágenes Docker

| Servicio | Repositorio DockerHub | Campo de tag |
|----------|----------------------|--------------|
| IAM Auth | `nitesoftmx/iumbit-iam-auth` | `iamAuth.image.tag` |
| Backend Core | `nitesoftmx/iumbit-backend-core` | `backendCore.image.tag` |
| Backend Checkit | `nitesoftmx/iumbit-backend-checkit` | `backendCheckit.image.tag` |
| API Gateway | `nitesoftmx/iumbit-api-gateway` | `apiGateway.image.tag` |
| Shell Web | `nitesoftmx/iumbit-shell-web` | `shellWeb.image.tag` |
| MF Core Web | `nitesoftmx/iumbit-mf-core-web` | `mfCoreWeb.image.tag` |
| MF Checkit Web | `nitesoftmx/iumbit-mf-checkit-web` | `mfCheckitWeb.image.tag` |
| Liquibase Auth | `nitesoftmx/iumbit-liquibase-auth` | `liquibase.auth.image.tag` |
| Liquibase Core | `nitesoftmx/iumbit-liquibase-core` | `liquibase.core.image.tag` |
| Liquibase Checkit | `nitesoftmx/iumbit-liquibase-checkit` | `liquibase.checkit.image.tag` |

PostgreSQL, Kafka y el edge proxy se gestionan manualmente:

| Componente | Imagen |
|------------|--------|
| PostgreSQL | `postgres:18` |
| Kafka | `apache/kafka:3.8.0` |
| Edge Proxy | `nginx:1.29-alpine` |

---

## 3. Ramas y ambientes

| Ambiente | Branch | Values File | ArgoCD Application | Sync |
|----------|--------|-------------|-------------------|------|
| dev | `dev` | `environments/dev/values.yaml` | `iumbit-dev` | automático |
| qa | `qa` | `environments/qa/values.yaml` | `iumbit-qa` | manual |
| prod | `main` | `environments/prod/values.yaml` | `iumbit-prod` | manual |

El chart y los values se leen de la misma rama. La promoción es
`dev -> qa -> main` mediante pull request.

---

## 4. Campos que CI debe Actualizar

CI sólo cambia tags de imagen. No modifica resources, replicas, ingress,
secretos, PostgreSQL, Kafka ni el edge proxy.

```yaml
iamAuth:
  image:
    tag: "v0.0.4"

backendCore:
  image:
    tag: "v0.0.4"

backendCheckit:
  image:
    tag: "v0.0.3"

apiGateway:
  image:
    tag: "v0.0.2"

shellWeb:
  image:
    tag: "v1.0.0-dev.2"

mfCoreWeb:
  image:
    tag: "v1.0.0-dev.2"

mfCheckitWeb:
  image:
    tag: "v1.0.0-dev.2"

liquibase:
  auth:
    image:
      tag: "v1.0.0-dev.2"
  core:
    image:
      tag: "v1.0.0-dev.2"
  checkit:
    image:
      tag: "v1.0.0-dev.2"
```

### Campos que CI NO debe tocar

- `postgresql.*`, `kafka.*`, `edgeProxy.*`
- Resources, replicas, cuotas e ingress
- Secrets y `secrets.sealed`

---

## 5. Flujo de Despliegue

### DEV (automático)

```text
CI push imágenes -> commit en branch dev -> push -> ArgoCD auto-sync
```

- Branch target: `dev`
- Aprobación: ninguna

### QA / PROD (manual)

```text
CI push imágenes -> branch de promoción -> PR a qa/main -> aprobación -> merge
```

- Branch target: `cd/iumbit-<env>-<timestamp>`
- PR: hacia `qa` o `main`
- ArgoCD sync: manual hasta que el ambiente se valide y se habilite `automated`

---

## 6. Requisitos para CI (Jenkins)

- Service Account con permiso de push a `JFranOFigueroa/enterprise-platform-iumbit`
- Push permitido a `dev`, `qa`, `main` y branches `cd/*`
- Crear Pull Requests vía GitHub API (opcional, puede ser manual)

No se requiere acceso al repositorio de plataforma.

---

## 7. Verificación Post-Deploy

```bash
kubectl get application iumbit-<env> -n gitops \
  -o jsonpath='{.status.sync.status}'

kubectl get pods -n apps-iumbit-<env>
kubectl get pods -n apps-iumbit-<env> -l app.kubernetes.io/component=backend-core \
  -o jsonpath='{.items[0].spec.containers[0].image}'
kubectl get pods -n apps-iumbit-<env> -l app.kubernetes.io/component=backend-checkit \
  -o jsonpath='{.items[0].spec.containers[0].image}'
```

Endpoints esperados detrás del edge:

| Path | Servicio |
|------|----------|
| `/` | `iumbit-shell-web` |
| `/core/` | `iumbit-mf-core-web` |
| `/checkit/` | `iumbit-mf-checkit-web` |
| `/api/`, `/docs/`, `/actuator/` | `iumbit-api-gateway` |

---

## 8. Ejemplo de Actualización desde CI

```bash
# DEV: actualización directa
yq -i '.backendCore.image.tag = "v0.0.4"' environments/dev/values.yaml
yq -i '.backendCheckit.image.tag = "v0.0.3"' environments/dev/values.yaml
yq -i '.iamAuth.image.tag = "v0.0.4"' environments/dev/values.yaml
yq -i '.apiGateway.image.tag = "v0.0.2"' environments/dev/values.yaml

git add environments/dev/values.yaml
git commit -m "cd(iumbit): update dev images"
git push origin dev
```

Para `qa` y `prod`, aplicar el mismo cambio en la rama correspondiente y abrir
PR; no hacer push directo.

---

## 9. Troubleshooting

| Problema | Causa | Solución |
|----------|-------|---------|
| ArgoCD no detecta cambio | Polling interval | Esperar o configurar webhook |
| Sync falla | Image tag no existe en DockerHub | Verificar tag en DockerHub |
| Pods en CrashLoop | DB no lista o migración fallida | Revisar Liquibase y logs del pod |
| Liquibase falla | Changelog incompatible | Revisar imagen y changelog |
| Edge devuelve 502 | Servicio destino no Ready | Revisar pod y Service del componente |
| QA/PROD no sincroniza | Sync manual | Ejecutar sync de la Application |

---

## 10. Notas de Implementación

### targetRevision por ambiente

`gitops/applicationset.yaml` declara `revision` y `namespace` por elemento. El
chart y el `ref: values` usan `targetRevision: "{{ .revision }}"`. El registro de
plataforma sigue apuntando a `main/gitops`, que es donde vive el ApplicationSet.

### Routing sin versión

El edge publica `/api/v1/`, `/core/` y `/checkit/` sin prefijo de versión. Los
frontends y el gateway deben soportar esas rutas.

### Retry policy

Las Applications mantienen retry con backoff exponencial (5s, 10s, 20s, máximo
10m, 10 reintentos) y `TimeoutSeconds=900`.

### Tenant Provisioning Service (legacy)

El TPS queda fuera del flujo actual. El chart IUMBIT 2.x no implementa el
contrato multi-tenant y el ApplicationSet de tenants está archivado en
`enterprise-platform-iumbit/legacy/multi-tenant/`.
