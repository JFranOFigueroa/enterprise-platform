# Enterprise Platform - Code Reference

> Referencia técnica completa de todo el código, configuraciones e infraestructura del proyecto.
> Última actualización: 2026-08-01

---

## Tabla de Contenidos

1. [Estructura del Repositorio](#1-estructura-del-repositorio)
2. [Ansible - Estructura y Roles](#2-ansible)
3. [Ansible - Playbooks](#3-ansible-playbooks)
4. [Ansible - Inventarios Multi-Ambiente](#4-ansible-inventarios)
5. [Application Deployment Model](#5-application-deployment)
6. [GitOps - ArgoCD](#6-gitops-argocd)
7. [Vagrant - Local Lab](#7-vagrant-local-lab)
8. [Terraform - DigitalOcean](#8-terraform-digitalocean)
9. [Terraform - AWS](#9-terraform-aws)
10. [Plataforma - Ingress](#10-plataforma-ingress)
11. [Plataforma - Monitoring](#11-plataforma-monitoring)
12. [Plataforma - Logging](#12-plataforma-logging)
13. [Plataforma - Certificates](#13-plataforma-certificates)
14. [Multi-Tenant (ADR-0005)](#multi-tenant-adr-0005)
15. [Comandos de Referencia Rápida](#14-comandos-rapidos)

---

## 1. Estructura del Repositorio

```text
enterprise-platform/
├── ADR/                                    # Architecture Decision Records
├── applications/
│   ├── registry/
│   │   ├── README.md
│   │   └── apps/
│   │       ├── iumbit.yaml
│   │       ├── atom.yaml
│   │       └── tenant-provisioning.yaml
│   └── <app>/                      # Clones locales, GITIGNORED
│       ├── chart/
│       ├── environments/
│       └── gitops/
├── automation/                             # Automatización (Ansible)
│   └── ansible/
│       ├── run-ansible.sh                  # Wrapper portable
│       ├── ansible.cfg
│       ├── inventory/
│       │   ├── local-lab/
│       │   │   ├── hosts.yml              # Single-node (default)
│       │   │   └── hosts-multi.yml        # Multi-node (--workers)
│       │   ├── onprem/hosts.yml
│       │   ├── cloud-digitalocean/
│       │   └── cloud-aws/
│       ├── playbooks/
│       │   ├── site.yml                    # Orquestador maestro (4 fases)
│       │   ├── 01-bootstrap-host.yml
│       │   ├── 02-network.yml
│       │   ├── 03-cluster.yml
│       │   ├── 04-gitops.yml
│       │   └── group_vars/
│       │       └── all.yml
│       ├── roles/
│       │   ├── common/
│       │   ├── ubuntu/
│       │   ├── debian/
│       │   ├── containerd/
│       │   ├── rke2/
│       │   └── gitops/
│       │       ├── tasks/main.yml
│       │       └── defaults/main.yml
│       └── host_vars/
├── bootstrap/                              # Bootstrap de la plataforma
│   └── gitops/
│       └── argocd/
│           ├── app-of-platform.yaml
│           └── enterprise-apps-project.yaml
├── platform/                               # Servicios compartidos
│   ├── certificates/
│   ├── components/
│   │   ├── project.yaml
│   │   └── applicationsets/
│   │       ├── platform-apps.yaml
│   │       ├── platform-core.yaml
│   │       ├── policies-app.yaml
│   │       └── app-onboarding.yaml   # Application app-<app> desde registry
│   ├── security/
│   │   └── sealed-secrets-values.yaml # SealedSecrets controller (ADR-0005)
│   ├── policies/
│   │   └── priority-classes/
│   │       └── priority-classes.yaml # PriorityClasses compartidas
│   ├── registration/
│   │   ├── cluster-local.yaml              # Cluster registration (dev-local)
│   │   └── cluster-template.yaml.j2        # Cluster registration (template, non-dev-local)
│   ├── gitops/
│   ├── ingress/
│   ├── logging/
│   ├── monitoring/
│   └── storage/
├── infrastructure/                         # Cloud-agnostic infrastructure
│   ├── cloud/
│   ├── local-lab/
│   └── onprem/
│       └── scripts/
│           └── prepare-local.sh            # Server preparation for Ansible localhost mode
├── docs/
├── tests/
└── tools/
```

---

## 2. Ansible

### 2.1 Estructura de Roles

```text
automation/ansible/
├── ansible.cfg
├── run-ansible.sh
├── playbooks/
│   ├── site.yml
│   ├── 01-bootstrap-host.yml
│   ├── 02-network.yml
│   ├── 03-cluster.yml
│   ├── 04-gitops.yml
│   └── group_vars/
│       └── all.yml
├── inventory/
├── roles/
│   ├── common/
│   ├── ubuntu/
│   ├── debian/
│   ├── containerd/
│   ├── rke2/
│   └── gitops/
│       ├── tasks/main.yml
│       └── defaults/main.yml
├── group_vars/
│   └── all.yml
└── host_vars/
```

### 2.2 role: gitops (tasks/main.yml)

El rol gitops ejecuta siete fases:
1. **Instala Helm + ArgoCD** con los values versionados
2. **Clona el repo** a `/opt/enterprise-platform`
3. **Registra el cluster** en ArgoCD
4. **Aplica el AppProject y `app-of-platform`**
5. **Aplica el registro de apps** (`app-onboarding`); no inyecta valores de negocio
6. **Verifica ApplicationSets de plataforma** y aplica hard refresh opcional (excluye apps)
7. **Ejecuta la compuerta única** de convergencia

### 2.3 app-onboarding (ApplicationSet)

La plataforma ya no renderiza Applications de negocio con un template Jinja ni
inyecta secretos. `platform/components/applicationsets/app-onboarding.yaml` usa
un git file generator sobre `applications/registry/apps/*.yaml` y crea:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: app-<name>
  namespace: gitops
  labels:
    app.kubernetes.io/part-of: enterprise-apps
spec:
  project: enterprise-apps
  source:
    repoURL: <repoURL del registro>
    targetRevision: <targetRevision>
    path: <gitopsPath>
    directory:
      recurse: true
  destination:
    server: https://kubernetes.default.svc
    namespace: gitops
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
```

El app repo define sus Applications por ambiente y sus recursos de namespace.
`automation/app/run-app.sh` puede crear la misma Application directamente con
`onboard --apply`, usando el label `platform.enterprise/managed-by: run-app`.

## 5. Application Deployment Model

Las aplicaciones de negocio ya no se despliegan desde el repo de plataforma.

### Flujo actual

```text
applications/registry/apps/<app>.yaml   (solo metadata)
    ↓
app-onboarding ApplicationSet
    ↓
Application app-<app>  →  gitops/ del app repo
    ↓
ApplicationSet del app repo  →  <app>-<env>
    ↓
Namespace + ResourceQuota + LimitRange + Helm chart del app repo
```

### Contrato del app repo

```text
<app-repo>/
├── chart/                         # Helm chart y templates
├── environments/
│   ├── dev/values.yaml
│   ├── qa/values.yaml
│   └── prod/values.yaml
├── gitops/
│   ├── applicationset.yaml        # genera <app>-<env>
│   ├── namespace.yaml             # apps-<app>-<env>
│   ├── resourcequota.yaml
│   └── limitrange.yaml
└── README.md
```

El ApplicationSet del app repo usa el generador `clusters` con
`argocd.argoproj.io/secret-type: cluster`; no hay servidores hardcodeados.

### Registro de plataforma

```yaml
name: tenant-provisioning
repoURL: https://github.com/JFranOFigueroa/enterprise-platform-tenant-provisioning.git
targetRevision: main
gitopsPath: gitops
environments: [dev, qa, prod]
```

`./automation/app/run-app.sh` es el entrypoint:

| Comando | Acción |
|---------|--------|
| `preflight` | valida registros, repos y kubectl |
| `sync` | clona/actualiza app repos en `applications/<app>/` (ignorado) |
| `onboard --apply` | crea/actualiza `Application app-<app>` |
| `deploy` | espera `app-<app>`, reconcilia credenciales y fuerza refresh |
| `verify` | exige `<app>-<env>` Synced/Healthy |
| `repair` | recrea `app-<app>` y Applications faltantes |
| `rollback --env` | revierte a una revisión anterior |
| `offboard` | elimina la app y su registro |

### Variables de plataforma

| Variable | Descripción | Default | Fuente |
|----------|-------------|---------|--------|
| `project_root` | Path absoluto al repo | Auto-detectado | `run-ansible.sh` |
| `repo_clone_dest` | Destino del clone en el server | `/opt/enterprise-platform` | `defaults/main.yml` |
| `EP_REGISTRY_DIR` | Registro de apps | `applications/registry/apps` | entorno |
| `EP_APPS_DIR` | Clones de app repos | `applications` | entorno |

### Secretos y credenciales

- Producción: SealedSecrets en el app repo.
- `dev-local`/`dev`/`qa`: `values-<env>-secrets.yaml` ignorado o SealedSecrets.
- Repos privados: ArgoCD repository Secret creado por el flujo de la app, nunca
  desde la plataforma.
- La plataforma no inyecta `app_vars` ni `helm.parameters` de negocio.

### 5.1 Cluster Registration

El ApplicationSet `platform-apps.yaml` usa un **matrix generator** (clusters × components) que requiere un Secret de cluster registrado en ArgoCD.

#### Dev-Local Mode

**Archivo:** `platform/registration/cluster-local.yaml`

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: cluster-dev-local
  namespace: gitops
  labels:
    argocd.argoproj.io/secret-type: cluster
type: Opaque
stringData:
  name: dev-local
  server: https://kubernetes.default.svc
```

| Campo | Valor | Descripción |
|-------|-------|-------------|
| `name` | `cluster-dev-local` | Nombre del Secret en Kubernetes |
| `namespace` | `gitops` | Namespace de ArgoCD |
| `label` | `argocd.argoproj.io/secret-type: cluster` | Label requerido por el clusters generator |
| `stringData.name` | `dev-local` | Nombre del cluster en ArgoCD (coincide con `target_environment`) |
| `stringData.server` | `https://kubernetes.default.svc` | API server del cluster local |

**Tarea Ansible:** `automation/ansible/roles/gitops/tasks/main.yml`

```yaml
- name: Register local cluster in ArgoCD (dev-local mode)
  ansible.builtin.command:
    cmd: "{{ rke2_bin }}/kubectl --kubeconfig {{ rke2_kubeconfig }} apply -f {{ repo_clone_dest }}/platform/registration/cluster-local.yaml"
  when: argocd_mode == "local"
```

#### Cloud Mode (Pendiente - Iteración Futura)

Los clusters remotos se auto-registran en el management cluster.

**Variables requeridas:**
- `cluster_api_server`: URL del API server del cluster remoto (en inventory)
- `target_environment`: Nombre del perfil de plataforma (dev-local o production)

**Template:** `platform/components/cluster-remote.yaml.j2` (pendiente)

**Flujo:**
1. Cada cluster ejecuta Ansible con `argocd_mode=managed`
2. Crea su Secret (cluster-dev, cluster-qa, etc.)
3. Secret se aplica al management cluster
4. Management cluster detecta todos los clusters
5. Matrix: N clusters × 6 componentes = N×6 Applications

#### Convención de Nombres del ApplicationSet

**Archivo:** `platform/components/applicationsets/platform-apps.yaml`

El template genera Applications con el patrón:
```
platform-<cluster-name>-<component>
```

Cada componente tiene un `releaseName` explícito que controla el nombre del Helm release y los recursos de Kubernetes creados:

| Cluster | Componente | Application Name | Helm Release Name |
|---------|-----------|------------------|-------------------|
| dev-local | cert-manager | platform-dev-local-cert-manager | cert-manager |
| dev-local | kube-prometheus-stack | platform-dev-local-kube-prometheus-stack | kube-prometheus-stack |
| dev-local | loki | platform-dev-local-loki | loki |
| dev-local | promtail | platform-dev-local-promtail | promtail |
| dev-local | metrics-server | platform-dev-local-metrics-server | metrics-server |
| dev-local | sealed-secrets | platform-dev-local-sealed-secrets | sealed-secrets |

**Convención única (todas las capas):**

| Capa | Patrón | Ejemplo |
|------|--------|---------|
| ArgoCD Application (plataforma) | `platform-<env>-<component>` | `platform-production-loki` |
| ArgoCD Application (negocio) | `<app>-<env>` | `iumbit-prod` |
| Helm release (plataforma) | `<component>` | `loki`, `kube-prometheus-stack`, `cert-manager` |
| Helm release (negocio) | `<app>` | `iumbit` |
| Helm release (tenant) | `<slug>-iumbit` | `smoke1-iumbit` |
| Servicios (chart) | `<release>-<subcomponent>` | `loki-query-frontend`, `kube-prometheus-stack-grafana`, `<slug>-iumbit-postgresql` |
| Namespace (tenant) | `tenant-<slug>` | `tenant-smoke1` |
| Secret (cluster ArgoCD) | `cluster-<env>` | `cluster-dev-local` |

Reglas de oro:
1. **Nunca** cambiar un `releaseName` sin actualizar todas las referencias internas (p. ej. Promtail → `http://loki.platform-logging.svc.cluster.local:3100`).
2. El `name` del cluster ArgoCD (campo `stringData.name`) debe coincidir con `target_environment` para que el ApplicationSet y los waits de Ansible coincidan.
3. Un mismo cluster físico solo puede registrarse **una vez** (ver tarea de validación de duplicados en el rol gitops).

**Por qué `releaseName` explícito:** Sin `releaseName`, el nombre del Helm release es el nombre de la Application (e.g. `platform-dev-local-loki`). Esto crea servicios con nombres como `platform-dev-local-loki` en lugar de `loki`, lo que rompe referencias internas (e.g. Promtail apunta a `http://loki.platform-logging.svc.cluster.local:3100`). El `releaseName` explícito asegura nombres de servicios predecibles y consistentes.

**Por qué `component` en lugar de `name`:** El matrix generator fusiona variables de ambos generators. Si ambos usan `name`, el clusters generator sobreescribe el list generator (resuelve a `dev-local` en lugar de `cert-manager`). Renombrar la clave del list generator a `component` evita la colisión.

**Retry policy:** El ApplicationSet incluye `syncPolicy.retry` con backoff (5s → 10s → 20s, max 10m, 10 reintentos) y el sync option `TimeoutSeconds=300`. Esto maneja race conditions donde un componente (e.g. cert-manager) intenta crear recursos que dependen de CRDs de otro componente (e.g. ServiceMonitor de kube-prometheus-stack) que aún no se ha desplegado, sin que una operación atascada bloquee el health-gate indefinidamente.

### 5.2 Platform Services Ingress

Los servicios de plataforma (Grafana, Prometheus, Alertmanager, Loki) se exponen via NGINX Ingress Controller, desplegado como parte del RKE2 cluster.

#### ConfigMaps de la Aplicación (IUMBIT 2.x)

**Archivo:** `enterprise-platform-iumbit/chart/templates/configmaps.yaml`

El chart IUMBIT 2.x genera ocho ConfigMaps: base de datos, Kafka, IAM Auth,
Backend Core, Backend Checkit, API Gateway, frontends y edge proxy. Los valores
por ambiente viven en `environments/<env>/values.yaml`.

El edge proxy usa un ConfigMap con `default.conf`; el Ingress sólo enruta al
Service `iumbit-edge`. Al cambiar un ConfigMap, ArgoCD actualiza el recurso y los
pods que lo consumen reinician según el checksum annotation.

#### Flujo de Tráfico

```
Host: grafana.localhost:8080
  → Vagrant forwarded_port (8080 → 80)
  → NGINX Ingress Controller (NodePort 80)
  → Ingress rule: grafana.localhost → Grafana service (ClusterIP)
  → Grafana pod
```

#### URLs de Acceso (Dev-Local)

| Servicio | URL | Credenciales |
|----------|-----|--------------|
| Grafana | http://grafana.localhost:8080 | admin / admin |
| Prometheus | http://prometheus.localhost:8080 | - |
| Alertmanager | http://alertmanager.localhost:8080 | - |
| Loki | http://loki.localhost:8080 | - |
| ArgoCD | https://localhost:30443 | Ver comando abajo |

#### Configuración de Ingress

Cada servicio tiene su Ingress configurado en sus respectivos values files:

**`platform/monitoring/kube-prometheus-stack-values.yaml`:**
```yaml
grafana:
  ingress:
    enabled: true
    ingressClassName: nginx
    hosts:
      - grafana.localhost
    path: /
    pathType: Prefix

prometheus:
  ingress:
    enabled: true
    ingressClassName: nginx
    hosts:
      - prometheus.localhost
    path: /
    pathType: Prefix

alertmanager:
  ingress:
    enabled: true
    ingressClassName: nginx
    hosts:
      - alertmanager.localhost
    path: /
    pathType: Prefix
```

**`platform/logging/loki-values.yaml`:**
```yaml
singleBinary:
  ingress:
    enabled: true
    ingressClassName: nginx
    hosts:
      - loki.localhost
    paths:
      - /
```

#### Puerto Host

| Puerto Host | Servicio | Forwarding |
|-------------|----------|------------|
| 8080 | NGINX Ingress HTTP | Vagrant: guest 80 → host 8080 |
| 8443 | NGINX Ingress HTTPS | Vagrant: guest 443 → host 8443 |
| 30080 | ArgoCD HTTP | Vagrant: guest 30080 → host 30080 |
| 30443 | ArgoCD HTTPS | Vagrant: guest 30443 → host 30443 |

#### Agregar un Nuevo Servicio

Para exponer un nuevo servicio via Ingress:

1. Agregar bloque `ingress` en el values file del servicio
2. Definir host (e.g. `mi-servicio.localhost`)
3. Asegurar que el servicio tiene `ingressClassName: nginx`
4. Push a Git → ArgoCD sincroniza → Ingress creado automáticamente

---

## Alerting Rules

Ubicación: `platform/monitoring/kube-prometheus-stack-values.yaml`

Las PrometheusRules se despliegan como parte de kube-prometheus-stack via el ApplicationSet `policies-app.yaml` o directamente en los values del chart.

| Alerta | Severidad | Condición | Duración | Remediación |
|--------|-----------|-----------|----------|-------------|
| NodeHighCPU | warning | `100 - (avg(irate(node_cpu_seconds_total{mode="idle"}[5m])) * 100) > 90` | 5m | Escalar o reducir carga |
| NodeHighMemory | warning | `100 - (MemAvailable/MemTotal * 100) > 90` | 5m | Verificar pods, evictionar si necesario |
| PodOOMKilled | critical | `kube_pod_container_status_last_terminated_reason{reason="OOMKilled"} > 0` | 1m | Aumentar memory limit |
| HPAAtMaxReplicas | warning | `current_replicas == max_replicas` | 5m | Aumentar maxReplicas o resources |
| PodCrashLooping | warning | `rate(restarts_total[15m]) * 60 * 15 > 0` | 15m | Verificar logs, JAVA_OPTS |
| PVCNearFull | warning | `used_bytes / capacity_bytes > 0.85` | 5m | Expandir PVC o limpiar datos |

### Configuración de Alerting Rules

```yaml
# En kube-prometheus-stack-values.yaml
additionalPrometheusRulesMap:
  onprem-resource-alerts:
    groups:
      - name: onprem-resource-alerts
        rules:
          - alert: NodeHighCPU
            expr: 100 - (avg(irate(node_cpu_seconds_total{mode="idle"}[5m])) * 100) > 90
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Node high CPU usage"
          # ... (ver archivo completo en platform/monitoring/kube-prometheus-stack-values.yaml)
```

---

## Resource Protection (Policies)

La plataforma mantiene solo recursos compartidos:

- `platform/policies/priority-classes/priority-classes.yaml` — PriorityClasses
  (`platform-critical`, `platform-high`, `app-low`) para todos los clusters.
- PrometheusRules compartidas en los values de kube-prometheus-stack.

Cada app repo define su `Namespace` (`apps-<app>-<env>`), `ResourceQuota` y
`LimitRange` en el path `gitops/` que sincroniza `app-<app>`. La plataforma ya
no incluye `quotas-app`, `resource-quotas.yaml` ni el namespace `apps-production`
compartido.

## Multi-Tenant (ADR-0005) - legacy

> El flujo multi-tenant no forma parte del refactor IUMBIT 2.x. El
> ApplicationSet fue archivado en `legacy/multi-tenant/` y no se despliega. El
> chart nuevo no implementa el contrato de values por tenant. Las secciones
> siguientes se conservan como referencia histórica.

Aprovisionamiento automático de tenants de IUMBIT vía GitOps: IUMI → TPS → Git → Argo CD → Kubernetes.

### 15.1 ApplicationSet de tenants (`enterprise-platform-iumbit/legacy/multi-tenant/tenants-applicationset.yaml`)

Genera una `Application` por cada directorio `tenants/*` del repositorio `enterprise-platform-tenants`:

- **Git generator** con `directories` (path `tenants/*`).
- **Doble source**: chart IUMBIT desde `enterprise-platform-iumbit` con `valueFiles: [$values/tenants/<slug>/values.yaml]`; ref `values` apuntando al repo de tenants.
- **releaseName**: `<slug>-iumbit` → recursos `<slug>-iumbit-postgresql`, `-backend`, `-frontend`.
- **Namespace destino**: `tenant-<slug>` (CreateNamespace + ServerSideApply).
- **Proyecto**: `enterprise-apps` (sourceRepos incluye repos `enterprise-platform-*`).

```yaml
# Resumen de la estructura
apiVersion: argoproj.io/v1alpha1
kind: ApplicationSet
metadata:
  name: iumbit-tenants
  namespace: gitops
spec:
  goTemplate: true
  generators:
    - git:
        repoURL: https://github.com/JFranOFigueroa/enterprise-platform-tenants.git
        revision: main
        directories:
          - path: tenants/*
  template:
    metadata:
      name: 'tenant-{{ .path.basename }}'
      labels:
        app.kubernetes.io/part-of: enterprise-apps
    spec:
      project: enterprise-apps
      sources:
        - repoURL: https://github.com/JFranOFigueroa/enterprise-platform-iumbit.git
          path: chart
          targetRevision: main
          helm:
            releaseName: '{{ .path.basename }}-iumbit'
            valueFiles:
              - '$values/tenants/{{ .path.basename }}/values.yaml'
        - repoURL: <repo-tenants>.git
          targetRevision: main
          ref: values
      destination:
        server: https://kubernetes.default.svc
        namespace: 'tenant-{{ .path.basename }}'
      syncPolicy:
        automated:
          prune: true
          selfHeal: true
        syncOptions: [CreateNamespace=true, ServerSideApply=true]
```

### 15.2 SealedSecrets (`platform/security/sealed-secrets-values.yaml`)

- Chart `bitnami-labs/sealed-secrets` v2.17.3, controller 0.38.4.
- Namespace: `platform-sealed-secrets`; `fullnameOverride: sealed-secrets-controller`.
- Se instala vía `platform-apps.yaml` (list generator, cluster `self`).
- Cert público: `http://sealed-secrets-controller.platform-sealed-secrets.svc:8080/v1/cert.pem`.

### 15.3 Chart IUMBIT multi-tenant (`enterprise-platform-iumbit/chart/templates/secrets.yaml`)

SealedSecret condicional:

```yaml
{{- if .Values.secrets.sealed }}
# SealedSecret: encryptedData sellado con kubeseal (scope strict)
{{- else }}
# Secret plano: solo uso local/dev-local
{{- end }}
```

### 15.4 Tenant Provisioning Service (chart en `enterprise-platform-tenant-provisioning`)

> El chart vive en el app repo de TPS. El **código fuente y el build de la
> imagen** están en `/home/pacs/TPS-BUILDS/tenant-provisioning-source/` (repo
> local) y se versionan como imagen `nitesoftmx/tenant-provisioning:<tag>`.

| Archivo (en TPS-BUILDS/tenant-provisioning-source/) | Responsabilidad |
|---------|-----------------|
| `src/main.py` | API FastAPI: `GET /healthz`, `POST/GET /api/v1/tenants`, `GET/DELETE /api/v1/tenants/{id}` |
| `src/config.py` | Settings desde env vars (`TENANTS_REPO_*`, `ARGOCD_*`, `SEALED_SECRETS_*`, tags por defecto) |
| `src/schemas.py` | Pydantic `TenantCreate` (validación `[a-z0-9]([-a-z0-9]*[a-z0-9])?`, slugs reservados) y `TenantStatus` |
| `src/gitops.py` | Clone/fetch del repo tenants, commit/push (auth con token), trigger sync ArgoCD API |
| `src/secrets_engine.py` | Genera DB password / JWT secret; kubeseal `--raw` con cert del controller |
| `src/status.py` | Estado de la Application (CustomObjects API) y gestión de namespaces |
| `Dockerfile` | `python:3.12-slim` + git + kubeseal; expone 8080 |
| `build.sh` | Build + push `nitesoftmx/tenant-provisioning:<tag>` (manual, no toca el chart) |

Flujo `POST /api/v1/tenants`:
1. Valida `tenant_id`; idempotente (si existe, devuelve estado).
2. Genera `values.yaml` del tenant (estructura de `tools/templates/tenant-values.yaml.example`).
3. Genera secretos aleatorios y los sella con kubeseal (scope strict, ns `tenant-<slug>`).
4. Escribe `tenants/<slug>/values.yaml` + `metadata.yaml` y hace commit/push.
5. Dispara `argocd app sync tenant-<slug>`.
6. Responde `202` con el estado de la Application.

`DELETE /api/v1/tenants/{id}`: remueve `tenants/<slug>/` del repo (Argo CD deprovisiona) y limpia el namespace `tenant-<slug>` en segundo plano.

### 15.5 RBAC del TPS

- ServiceAccount `tenant-provisioning` en su namespace.
- Role (ns `gitops`): `applications` get/list/watch.
- ClusterRole: `namespaces` get/list/watch/create/delete.

### 15.6 ConfigMap de configuración

Variables principales: `TENANTS_REPO_URL`, `TENANTS_REPO_BRANCH` (main), `DOMAIN_BASE` (iumbit.com.mx), `NAMESPACE_PREFIX` (tenant-), `RELEASE_SUFFIX` (-iumbit), `ARGOCD_SERVER` (https://argocd-server.gitops.svc), `SEALED_SECRETS_*`, `DEFAULT_*_TAG`.

---

## 14. Comandos de Referencia Rápida

```bash
# === DEV LOCAL ===
# Preflight
./automation/ansible/run-ansible.sh preflight --profile local-lab

# Bootstrap completo
cd infrastructure/local-lab/vagrant && vagrant up && cd -
./automation/ansible/run-ansible.sh install --profile local-lab

# Multi-nodo
EP_WORKERS=true vagrant up
./automation/ansible/run-ansible.sh install --profile local-lab --workers

# === ON-PREM ===
./automation/ansible/run-ansible.sh preflight --profile onprem-local
./automation/ansible/run-ansible.sh install --profile onprem-local

# Reparación
./automation/ansible/run-ansible.sh repair --profile onprem-local --hard-refresh

# === VERIFICACIÓN ===
kubectl get nodes
kubectl get pods -A
kubectl get applications -n gitops
kubectl get pods -n apps-dev
kubectl top pods -n apps-dev

# === ACCESO ===
# ArgoCD UI
# https://localhost:30443 (usuario: admin)
kubectl -n gitops get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d

# Grafana UI (admin/admin)
# http://grafana.localhost:8080

# Prometheus UI
# http://prometheus.localhost:8080

# Alertmanager UI
# http://alertmanager.localhost:8080

# Loki API
# http://loki.localhost:8080
```
