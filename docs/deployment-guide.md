# Enterprise Platform - Guía de despliegue

> Flujo soportado: local-lab y on-prem.
> Última actualización: 2026-11-18

Todas las operaciones se ejecutan desde la raíz del repositorio con un único
entrypoint:

```text
automation/ansible/run-ansible.sh
```

Los perfiles soportados son:

| Perfil | Ambiente | Inventario |
|--------|----------|------------|
| `local-lab` | `dev-local` | `inventory/local-lab/hosts.yml` |
| `onprem-ssh` | `production` | `inventory/onprem/hosts.yml` |
| `onprem-local` | `production` | `inventory/onprem/hosts-local.yml` |

`--workers` selecciona `hosts-multi.yml` en `local-lab` y `hosts-workers.yml`
en `onprem-ssh`. No aplica a `onprem-local`.

Ver [ADR-0007](../ADR/ADR-0007-canonical-flow.md) y
[ADR-0008](../ADR/ADR-0008-supported-scope.md).

## 1. Prerrequisitos

### Comunes

- Git, Helm y `kubectl`.
- `ansible-core >= 2.13` en el nodo de control.
- Repositorio clonado.
- Acceso de red a los nodos y al repo Git desde el cluster.
- Para aplicaciones: acceso a sus repositorios Git y las credenciales de
  ArgoCD si son privados.

Las aplicaciones de negocio viven en repositorios independientes. La plataforma
no contiene charts, `app_vars` ni secretos de aplicación. Ver
[app-repository-contract.md](architecture/app-repository-contract.md).

La deuda de seguridad conocida, incluidos tokens y PAT que no se rotaron en esta
intervención, está documentada en [security-debt.md](security-debt.md).

### local-lab

```bash
cd infrastructure/local-lab/vagrant
vagrant up
# o, para tres nodos:
EP_WORKERS=true vagrant up
cd -
```

### on-prem en modo SSH

```bash
cp automation/ansible/playbooks/group_vars/secrets.yml.example \
   automation/ansible/playbooks/group_vars/secrets.yml
# Editar onprem_user, onprem_master_host, onprem_master_node_ip y onprem_private_key
```

### on-prem en modo localhost

```bash
sudo ./infrastructure/onprem/scripts/prepare-local.sh
cp automation/ansible/playbooks/group_vars/secrets.yml.example \
   automation/ansible/playbooks/group_vars/secrets.yml
# Editar onprem_master_node_ip
```

## 2. Preflight

`preflight` no muta nada. Valida inventario, contratos de estado esperado de
plataforma, registro de aplicaciones y herramientas disponibles.

```bash
./automation/ansible/run-ansible.sh preflight --profile local-lab
./automation/ansible/run-ansible.sh preflight --profile onprem-local
```

## 3. Instalación completa

`install` ejecuta las cuatro fases: bootstrap del host, red, RKE2 y GitOps.

```bash
./automation/ansible/run-ansible.sh install --profile local-lab
./automation/ansible/run-ansible.sh install --profile local-lab --workers
./automation/ansible/run-ansible.sh install --profile onprem-ssh \
  --workers
./automation/ansible/run-ansible.sh install --profile onprem-local
```

La instalación termina con la única compuerta de convergencia. No es necesario
ejecutar `verify` a continuación.

## 4. Reparación de un cluster ya desplegado

Use `repair` cuando una aplicación haya sido eliminada, desactivada o
modificada manualmente. Este modo no reinstala el sistema operativo ni RKE2.

```bash
# Reparar el estado GitOps de plataforma
./automation/ansible/run-ansible.sh repair --profile onprem-local

# Reparar una aplicación concreta (entrypoint de apps)
./automation/app/run-app.sh repair --app iumbit

# Forzar hard refresh de ArgoCD antes de evaluar
./automation/ansible/run-ansible.sh repair --profile onprem-local \
  --hard-refresh
```

`repair` realiza:

1. Reaplicación de los AppProjects, registro de cluster y `app-of-platform`.
2. Verificación de los ApplicationSet esperados de plataforma.
3. Recuperación de operaciones de sync atascadas sólo en Applications de
   plataforma; no toca Applications de negocio.
4. Hard refresh opcional para errores `(cached)` o `ComparisonError`.
5. Ejecución de la compuerta única de plataforma.

La reparación de una aplicación de negocio se hace con
`automation/app/run-app.sh repair --app <name>`.

Si una `Application` está en `Terminating` con finalizer, la compuerta falla con
el nombre del objeto. Retire el finalizer siguiendo
[runbooks/troubleshooting.md](runbooks/troubleshooting.md) y vuelva a ejecutar
`repair`.

## 5. Verificación y estado

```bash
./automation/ansible/run-ansible.sh verify --profile local-lab
./automation/ansible/run-ansible.sh status --profile onprem-local
```

`verify` comprueba que:

- existen todas las `Application` de plataforma listadas en `tests/expected-applications/<profile>.apps`;
- existen todos los ApplicationSet de plataforma listados en `tests/expected-applications/<profile>.sets`;
- cada `Application` de plataforma está `Synced` y `Healthy`;
- no hay `ComparisonError`, `SyncError` ni objetos en `Terminating`;
- los secretos funcionales mínimos de plataforma están presentes.

El gate ignora Applications con label
`app.kubernetes.io/part-of=enterprise-apps`. La salud de una aplicación de
negocio se valida con `automation/app/run-app.sh verify --app <name>`.

Un `exit 0` significa estado esperado de plataforma completo, no sólo “las apps
que existen están verdes”.

## 6. Agregar una aplicación

1. Crear el repositorio `enterprise-platform-<app>` con `chart/`,
   `environments/<env>/values.yaml` y `gitops/applicationset.yaml`.
2. Validar el chart en el repo de la app: `helm lint chart` y render por
   ambiente.
3. Registrar la app desde la plataforma:

   ```bash
   bash automation/app/run-app.sh onboard --app <app> \
     --repo https://github.com/JFranOFigueroa/enterprise-platform-<app>.git \
     --apply
   bash automation/app/run-app.sh deploy --app <app>
   bash automation/app/run-app.sh verify --app <app>
   ```

4. Commit/push del registro en
   `applications/registry/apps/<app>.yaml`.

No se agregan apps a `group_vars/all.yml` ni a los contratos de plataforma. El
desarrollador no ejecuta `kubectl` para desplegar; usa `run-app.sh`.

## 7. Acceso a la plataforma

| Servicio | dev-local | producción |
|----------|-----------|------------|
| ArgoCD | `http://localhost:30080` | NodePort `30080`/`30443` según DNS/inventory |
| Grafana | `http://grafana.localhost:8080` | `https://gfa.iumbit.com.mx` |
| Prometheus | `http://prometheus.localhost:8080` | según overlay de monitoring |
| IUMBIT frontend | `http://iumbit-dev.local:8080` | `bta.iumbit.com.mx` |

Password inicial de ArgoCD:

```bash
kubectl -n gitops get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d
```

## 8. Troubleshooting

- [Operación diaria](runbooks/day2-operations.md)
- [Diagnóstico](runbooks/troubleshooting.md)
- [Backup y restore](runbooks/backup-restore.md)
- [Monitoreo](runbooks/monitoring.md)
- [Multi-tenant](runbooks/tenant-provisioning.md)

El contenido cloud histórico se conserva como referencia, pero no es parte del
flujo soportado.
