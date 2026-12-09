# Enterprise Platform

> Plataforma de ingeniería para aplicaciones empresariales críticas, operada con GitOps.

**La plataforma es el producto. Las aplicaciones son consumidoras.**

## Alcance soportado

Los perfiles soportados son:

- `local-lab`: Vagrant single-node o multi-node.
- `onprem-ssh`: cluster on-prem existente accesible por SSH.
- `onprem-local`: Ansible y ArgoCD ejecutándose en el propio servidor.

El contenido cloud se conserva como referencia histórica. No forma parte del
flujo soportado; ver [ADR-0008](ADR/ADR-0008-supported-scope.md).

## Prerrequisitos

- Git, Helm y `kubectl` disponibles según el perfil.
- `ansible-core >= 2.13` en el nodo de control; el formato YAML usa el callback
  integrado `ansible.builtin.default`.
- Repositorio clonado.
- Cada aplicación de negocio vive en su propio repositorio y expone
  `gitops/applicationset.yaml`; la plataforma solo registra metadata en
  `applications/registry/apps/<app>.yaml`. Ver
  [app-repository-contract](docs/architecture/app-repository-contract.md) y
  [ADR-0009](ADR/ADR-0009-app-repository-boundary.md).
- Para producción, revisar la deuda de seguridad pendiente en
  [docs/security-debt.md](docs/security-debt.md). No se rotan tokens en esta
  intervención.

## Flujo único

Todos los comandos se ejecutan desde la raíz del repositorio:

```bash
./automation/ansible/run-ansible.sh preflight  --profile local-lab
./automation/ansible/run-ansible.sh install    --profile local-lab
./automation/ansible/run-ansible.sh verify     --profile local-lab
```

Para recuperar aplicaciones eliminadas o desactivadas manualmente:

```bash
./automation/ansible/run-ansible.sh repair --profile onprem-local
```

Perfiles disponibles:

```text
local-lab      → dev-local, hosts.yml / hosts-multi.yml con --workers
onprem-ssh     → production, hosts.yml / hosts-workers.yml con --workers
onprem-local   → production, hosts-local.yml
```

Ejemplo local multi-node:

```bash
cd infrastructure/local-lab/vagrant
EP_WORKERS=true vagrant up
cd -
./automation/ansible/run-ansible.sh install --profile local-lab --workers
```

Ejemplo on-prem en el propio servidor:

```bash
sudo ./infrastructure/onprem/scripts/prepare-local.sh
./automation/ansible/run-ansible.sh install --profile onprem-local
```

`verify` es la única compuerta de éxito. Comprueba que existen todas las
applications de plataforma esperadas, que están `Synced` y `Healthy`, y que no
hay errores duros ni objetos en `Terminating`. Las Applications de negocio se
verifican con el entrypoint de apps.

## Aplicaciones de negocio

```bash
./automation/app/run-app.sh preflight
./automation/app/run-app.sh sync
./automation/app/run-app.sh onboard --app tenant-provisioning --apply
./automation/app/run-app.sh deploy  --app tenant-provisioning
./automation/app/run-app.sh verify  --app tenant-provisioning
```

`sync` clona cada app repo en `applications/<app>/` (ignorado por Git).
`onboard` registra la app en ArgoCD vía `app-onboarding`. `--env` solo aplica a
`rollback`.

## Estructura

```text
enterprise-platform/
├── ADR/                    # Decisiones arquitectónicas
├── applications/           # Registro de apps + clones locales ignorados
├── automation/             # run-ansible.sh (plataforma) + app/run-app.sh (apps)
├── bootstrap/              # ArgoCD app-of-platform
├── docs/                   # Documentación activa, runbooks y deuda
├── infrastructure/         # local-lab y on-prem
├── platform/               # Componentes compartidos y ApplicationSets
├── tests/                  # Gate de convergencia y contratos esperados
└── tools/                  # Plantillas y utilidades de apoyo
```

## Documentación

- [Contexto histórico](docs/context.md)
- [Guía de despliegue](docs/deployment-guide.md)
- [Runbook de despliegue y éxito](docs/runbooks/platform-deployment.md)
- [Constitución](docs/architecture/platform-constitution.md)
- [Topología y propiedad](docs/architecture/platform-topology.md)
- [Contrato de app repos](docs/architecture/app-repository-contract.md)
- [Runbooks](docs/runbooks/)
- [Deuda de seguridad](docs/security-debt.md)

## Decisiones arquitectónicas

| ADR | Decisión | Estado |
|-----|----------|--------|
| ADR-0001 | La plataforma es el producto | Accepted |
| ADR-0002 | Cloud Native Platform | Accepted |
| ADR-0003 | Bootstrap First | Accepted |
| ADR-0004 | Cloud Agnostic | Accepted |
| ADR-0005 | Aprovisionamiento multi-tenant mediante GitOps | Accepted |
| ADR-0006 | Evolución a arquitectura de plataforma y productos | Proposed |
| ADR-0007 | Flujo único: install, repair, verify | Accepted |
| ADR-0008 | Alcance soportado: local-lab y on-prem | Accepted |
| ADR-0009 | Frontera repo de plataforma / app repos | Accepted |

## Licencia

Uso interno.
