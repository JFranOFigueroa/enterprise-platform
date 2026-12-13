# Enterprise Platform - Diagrama de Operación

> Vista general de la plataforma desplegada: cómo opera, su estructura y los
> servicios compartidos. El flujo multi-tenant de IUMBIT (ADR-0005) queda como
> legado y no forma parte del refactor actual.
>
> Complementa a `platform-topology.md` (layout de namespaces) y
> `platform-architecture.md` (visión de arquitectura).

---

## 1. Plataforma desplegada (estructura + operación)

```mermaid
flowchart TB
  subgraph SRC["Fuentes de verdad (Git)"]
    G1["enterprise-platform<br/>plataforma + registro de apps"]
    G2["enterprise-platform-tenants<br/>legacy, no desplegado"]
    G3["app repos<br/>iumbit · atom · tenant-provisioning"]
  end

  subgraph CLUSTER["Clúster Kubernetes (RKE2)"]
    direction TB

    subgraph GITOPS["ns gitops"]
      ARGO["ArgoCD<br/>server · controller · repo-server · appset"]
      AS["ApplicationSets<br/>platform-apps · core · policies · app-onboarding"]
    end

    subgraph PLAT["Servicios compartidos (platform)"]
      direction LR
      CM["cert-manager<br/>ns cert-manager"]
      MON["Observabilidad<br/>Prometheus · Grafana · Alertmanager<br/>ns platform-monitoring"]
      LOG["Logs<br/>Loki · Promtail<br/>ns platform-logging"]
      SEC["sealed-secrets<br/>ns platform-sealed-secrets"]
      ST["local-path-provisioner<br/>StorageClass"]
      POL["Policies<br/>PriorityClasses + Quotas"]
      MS["metrics-server"]
      ING["NGINX Ingress (RKE2)"]
    end

    subgraph APPS["Aplicaciones de negocio"]
      IUM["IUMBIT 2.x<br/>ns apps-iumbit-dev / qa / prod<br/>edge · 3 frontends · gateway<br/>3 backends · PostgreSQL · Kafka · Liquibase"]
      ATOM["ATOM<br/>ns apps-atom-prod"]
      TPS["Tenant Provisioning Service<br/>ns apps-tenant-provisioning-prod"]
    end

    subgraph TEN["Tenants legacy (no desplegados)"]
      T1["tenant-acme<br/>ns tenant-acme"]
      T2["tenant-beta<br/>ns tenant-beta"]
    end
  end

  G1 -->|sync| ARGO
  G3 -->|app-onboarding + appsets| ARGO
  ARGO --> AS
  AS --> PLAT
  AS --> IUM
  AS --> ATOM
  AS --> TPS

  CM -.->|emite TLS| ING
  ING -->|expone| IUM
  ING -->|expone| ATOM
  MON -.->|métricas/alertas| APPS
  LOG -.->|recolecta logs| APPS
  SEC -.->|desencripta SealedSecret| APPS
  POL -.->|protege recursos| APPS
  ST -.->|persistencia| IUM
  G2 -.->|archivado| TEN
```

**Cómo opera:** Git es la única fuente de verdad. Ansible sólo hace el bootstrap
inicial (RKE2 + ArgoCD). ArgoCD, mediante ApplicationSets, mantiene sincronizada
la plataforma (`platform/`) y las apps (`applications/`) de forma continua
(self-heal + prune). El ingress NGINX expone el tráfico; cert-manager emite TLS;
monitoring/logging observan todo; las políticas protegen recursos.

---

## 2. Flujo IUMBIT 2.x

```mermaid
sequenceDiagram
  participant USR as Usuario
  participant ING as Ingress NGINX
  participant EDGE as iumbit-edge
  participant SHELL as shell-web
  participant CORE as mf-core-web
  participant CHECKIT as mf-checkit-web
  participant GW as api-gateway
  participant IAM as IAM Auth
  participant BC as backend-core
  participant BCH as backend-checkit
  participant PG as PostgreSQL
  participant KAFKA as Kafka

  USR->>ING: https://bta.iumbit.com.mx/
  ING->>EDGE: /
  EDGE->>SHELL: /
  EDGE->>CORE: /core/
  EDGE->>CHECKIT: /checkit/
  EDGE->>GW: /api/ · /docs/ · /actuator/
  GW->>IAM: autenticación
  GW->>BC: API core
  GW->>BCH: API check-it
  BC->>PG: iumbit_core
  BCH->>PG: iumbit_checkit
  IAM->>PG: iumbit_auth
  BC->>KAFKA: eventos
  BCH->>KAFKA: eventos
```

El edge proxy es el único backend del Ingress de la aplicación. Mantiene el
routing por path y evita exponer cada microfrontend o backend por separado.

**Multi-tenant legado:** el TPS y `enterprise-platform-tenants` siguen en el
repositorio, pero el chart IUMBIT 2.x no implementa el contrato de values por
tenant. El ApplicationSet de tenants está archivado en
`enterprise-platform-iumbit/legacy/multi-tenant/` y no se despliega.

---

## 3. Llave de lectura rápida

| Bloque | Qué es | Dónde vive |
|--------|--------|------------|
| `gitops` | Motor GitOps (ArgoCD + ApplicationSets) | ns `gitops` |
| Shared services | Certificados, monitoreo, logs, storage, seguridad, políticas | ns `platform-*`, `cert-manager`, `local-path-storage`, `kube-system` |
| Apps de negocio | IUMBIT 2.x, ATOM, TPS | ns `apps-<app>-<env>` |
| Tenants legacy | Flujo archivado, no desplegado | ns `tenant-<slug>` (histórico) |
