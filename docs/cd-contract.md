# CD Contract — IUMBIT

> Contrato entre CI (Jenkins) y CD (ArgoCD/Enterprise Platform).
> Última actualización: 2026-07-27

---

## 1. Visión General

La plataforma CI/CD se compone de dos partes independientes:

| Parte | Responsabilidad | Propiedad |
|-------|----------------|-----------|
| **CI (Jenkins)** | Build, test, push imágenes a DockerHub | Repo Jenkins pipelines |
| **CD (ArgoCD + GitOps)** | Despliegue declarativo vía Git | App repo de IUMBIT |

El punto de unión entre ambas es **Git**: CI actualiza image tags en los values files del app repo `enterprise-platform-iumbit`, y CD (ArgoCD) sincroniza automáticamente.

---

## 2. Imágenes Docker

| Servicio | Repositorio DockerHub | Patrón de Tag |
|----------|----------------------|---------------|
| Backend | `nitesoftmx/iumbit-wildfly-app` | `v<major>.<minor>.<patch>-<env>.<build>` |
| Frontend | `nitesoftmx/iumbit-nginx-web` | `v<major>.<minor>.<patch>-<env>.<build>` |
| Liquibase | `nitesoftmx/iumbit-liquibase` | `v<major>.<minor>.<patch>-<env>.<build>` |

Ejemplo: `v1.0.0-dev.18`, `v1.0.1-qa.3`

---

## 3. Estructura de Values Files

Cada ambiente tiene un values file que CI debe actualizar:

| Ambiente | Values File | ArgoCD Application |
|----------|-------------|-------------------|
| dev | `environments/dev/values.yaml` | `iumbit-dev` |
| qa | `environments/qa/values.yaml` | `iumbit-qa` |
| prod | `environments/prod/values.yaml` | `iumbit-prod` |

---

## 4. Campos que CI debe Actualizar

### Backend
```yaml
backend:
  image:
    tag: "v1.0.0-dev.18"    # ← CI actualiza este campo
```

### Frontend
```yaml
frontend:
  image:
    tag: "v1.0.0-dev.5"     # ← CI actualiza este campo
```

### Liquibase
```yaml
liquibase:
  image:
    tag: "v0.0.1-dev.2"     # ← CI actualiza este campo
```

### Campos que CI NO debe tocar
- `postgresql.image.tag` — Se gestiona manualmente (upgrade de PostgreSQL)
- Resources, replicas, HPA — Se gestiona manualmente
- Ingress hosts/annotations — Se gestiona manualmente
- Secrets — Viven en el app repo (SealedSecrets en producción; `values-<env>-secrets.yaml` ignorado en dev/qa)

---

## 5. Flujo de Despliegue por Ambiente

### DEV (Automático)
```
CI push tags → git commit a main → git push → ArgoCD auto-sync (3min)
```
- Branch target: `main`
- ArgoCD sync: **automático** (polling cada 3 min)
- Aprobación: **ninguna**

### QA / PROD
```
CI push tags → git commit a branch → git push → Crear PR → Approve → Merge
```
- Branch target: `cd/iumbit-<env>-<timestamp>` → PR a `main`
- ArgoCD sync: **automático** (el ApplicationSet actual aplica `automated` a
  todos los ambientes). Si se requiere aprobación en prod, se controla en el PR
  o cambiando `syncPolicy`/`targetRevision` en el app repo, no en la plataforma.

---

## 6. Requisitos para CI (Jenkins)

### Acceso al Repo
- Service Account con permisos de **push** a `JFranOFigueroa/enterprise-platform-iumbit`
- Branch principal: `main`

### Permisos Mínimos
- `git push` a branches `cd/*`
- Crear Pull Requests vía GitHub API (opcional, puede ser manual)

---

## 7. Verificación Post-Deploy

### Verificar que ArgoCD detectó el cambio
```bash
kubectl get application iumbit-<env> -n gitops -o jsonpath='{.status.sync.status}'
# Debería mostrar: Synced
```

### Verificar pods con nueva imagen
```bash
kubectl get pods -n apps-<app>-<env> -l app.kubernetes.io/component=backend -o jsonpath='{.items[0].spec.containers[0].image}'
# Debería mostrar: nitesoftmx/iumbit-wildfly-app:v<X.X.X>
```

### Sync manual (para dev/qa/prod)
```bash
kubectl patch application iumbit-<env> -n gitops \
  --type merge -p '{"spec":{"syncPolicy":{"automated":{}}}}'
```

---

## 8. Ejemplo de Actualización desde CI

### Opción A: Usando sed (recomendado para pipelines)
```bash
# Actualizar backend tag en environments/dev/values.yaml
sed -i 's/tag: "v1.0.0-dev.16"/tag: "v1.0.0-dev.18"/' environments/dev/values.yaml

# Commit y push
git add environments/dev/values.yaml
git commit -m "cd(iumbit): update backend to v1.0.0-dev.18"
git push origin main   # app repo enterprise-platform-iumbit
```

### Opción B: Usando yq (más robusto)
```bash
# Actualizar backend tag en environments/dev/values.yaml
yq -i '.backend.image.tag = "v1.0.0-dev.18"' environments/dev/values.yaml

# Actualizar frontend tag en environments/dev/values.yaml
yq -i '.frontend.image.tag = "v1.0.0-dev.5"' environments/dev/values.yaml

# Actualizar liquibase tag en environments/dev/values.yaml
yq -i '.liquibase.image.tag = "v0.0.1-dev.2"' environments/dev/values.yaml
```

---

## 9. Troubleshooting

| Problema | Causa | Solución |
|----------|-------|---------|
| ArgoCD no detecta cambio | Polling interval (3min) | Esperar o configurar webhook |
| Sync falla | Image tag no existe en DockerHub | Verificar tag en DockerHub |
| Pods en CrashLoop | DB no lista | Verificar health checks de PostgreSQL |
| Liquibase falla | Migración incompatible | Revisar changelog en imagen Docker |
| Sync automático en prod | Falta sync window | Verificar AppProject syncWindows |

---

## 10. Notas de Implementación

### Eliminación de Acoplamiento de Versión
Los paths de Ingress y `vueAppApiUrl` ya no contienen la versión del backend:
- **Antes:** `/check-it-1.0.0-dev.16/api/v1/`
- **Ahora:** `/api/v1/`

Esto significa que el backend debe soportar requests en `/api/v1/` sin prefijo de versión.

### Retry Policy
Los ApplicationSets de los app repos deben incluir retry con backoff exponencial:
```yaml
retry:
  limit: 10
  backoff:
    duration: 5s
    factor: 2
    maxDuration: 10m
```

### targetRevision Configurable
El `gitops/applicationset.yaml` del app repo debe declarar su `targetRevision`
(por defecto `main`). Para promover una rama de CD se cambia en el app repo, no
en la plataforma. El registro de plataforma solo apunta al repo y al path
`gitops/`, no inyecta valores de Helm.

### Tenant Provisioning Service (fuera de CI)
La imagen del TPS (`nitesoftmx/tenant-provisioning`) **no** se construye en CI.
Es un build manual versionado en la máquina de build:

```bash
cd /home/pacs/TPS-BUILDS/tenant-provisioning-source
./build.sh <tag>   # docker build + push nitesoftmx/tenant-provisioning:<tag>
```

Luego se actualiza a mano `image.tag` en el app repo de TPS (`chart/values.yaml` y `environments/prod/values.yaml`).
Ver runbook `docs/runbooks/tenant-provisioning.md`.
