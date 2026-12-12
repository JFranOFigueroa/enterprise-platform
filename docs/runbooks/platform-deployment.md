# Runbook: despliegue completo de la plataforma

> Propósito: desplegar Enterprise Platform en `local-lab` u on-prem y demostrar
> con evidencia reproducible que el despliegue terminó en éxito.
>
> Última actualización: 2026-12-08

## 1. Definición de éxito

Un despliegue se considera exitoso solo si se cumplen **todos** estos puntos:

| Comprobación | Resultado esperado |
|--------------|--------------------|
| `preflight` | `exit 0` y línea `[run-ansible.sh] PREFLIGHT OK ...` |
| `install` | `exit 0`, `PLAY RECAP` con `failed=0` y línea `[verify-deployment] OK ...` |
| `verify` independiente | `exit 0` y línea `[verify-deployment] OK: expected state is present, synchronized and healthy` |
| RKE2 | `systemctl is-active rke2-server` devuelve `active` |
| Applications de plataforma | Las del contrato `tests/expected-applications/<profile>.apps` están `Synced` y `Healthy` |
| ApplicationSets de plataforma | Los del contrato `tests/expected-applications/<profile>.sets` existen |
| Objetos atascados | Ninguna Application de plataforma en `Terminating` |
| Aplicaciones de negocio (opcional) | `run-app.sh verify --app <app>` devuelve `exit 0` con todas sus Applications `Synced/Healthy` |

No es éxito si `install` termina con `failed>0`, si `verify` devuelve distinto de
cero, si falta una Application/ApplicationSet del contrato o si una Application
de negocio queda `Degraded` por secretos sin sellar.

## 2. Prerrequisitos

### Todos los perfiles

- Repositorio clonado en la rama correcta (`main`).
- `git` y `ansible-core >= 2.13` en el nodo de control.
- Acceso de red a GitHub, registros de imágenes y charts Helm.
- `sudo` disponible para Ansible (`become: true`).

Para `install` **no** hace falta tener Helm ni `kubectl` instalados en el nodo de
control: el rol GitOps instala Helm y el gate usa el `kubectl` de RKE2 cuando
existe. Helm/kubectl solo son necesarios para operaciones manuales.

### local-lab

- Vagrant y VirtualBox/otro provider soportado.
- Suficiente RAM/disco para un nodo RKE2 con ArgoCD, monitoring y Loki.

### on-prem en modo localhost (`onprem-local`)

- Repositorio clonado en el propio servidor.
- `selfsigned`/certificados y DNS según el entorno.
- Si el repo está clonado como `root`, ejecuta los comandos con `sudo`; si es de
  tu usuario y el usuario tiene `sudo` sin contraseña, puedes ejecutarlos sin
  `sudo`.

### on-prem por SSH (`onprem-ssh`)

- Inventario con hosts, IPs y llave privada.
- `automation/ansible/playbooks/group_vars/secrets.yml` creado desde el ejemplo.

## 3. Procedimiento: onprem-local

Ejecuta desde la raíz del repositorio:

```bash
sudo ./automation/ansible/run-ansible.sh preflight --profile onprem-local
sudo ./automation/ansible/run-ansible.sh install   --profile onprem-local
sudo ./automation/ansible/run-ansible.sh verify    --profile onprem-local
```

Salida esperada, en orden:

```text
[run-ansible.sh] PREFLIGHT OK profile=onprem-local environment=production inventory=inventory/onprem/hosts-local.yml
...
PLAY RECAP *********************************************************************
master-01                  : ok=... changed=... unreachable=0    failed=0    skipped=... rescued=0    ignored=0
...
[verify-deployment] OK: expected state is present, synchronized and healthy
```

La primera instalación puede tardar varios minutos (en el lab single-node de
referencia: ~17 minutos). No interrumpas por falta de salida: redirige el log y
consúltalo periódicamente:

```bash
sudo ./automation/ansible/run-ansible.sh install --profile onprem-local \
  > /tmp/ep-install.log 2>&1; echo "RC=$?"
sudo tail -f /tmp/ep-install.log
```

`install` ya ejecuta el gate de convergencia. Ejecutar `verify` después es una
comprobación independiente recomendada para conservar evidencia.

## 4. Procedimiento: local-lab

```bash
cd infrastructure/local-lab/vagrant
vagrant up
cd -

./automation/ansible/run-ansible.sh preflight --profile local-lab
./automation/ansible/run-ansible.sh install   --profile local-lab
./automation/ansible/run-ansible.sh verify    --profile local-lab
```

Para tres nodos:

```bash
cd infrastructure/local-lab/vagrant
EP_WORKERS=true vagrant up
cd -
./automation/ansible/run-ansible.sh install --profile local-lab --workers
```

### 4.1 Recrear el laboratorio Vagrant desde cero

Si la VM se apagó o se va a reinstalar:

```bash
cd infrastructure/local-lab/vagrant
vagrant destroy -f       # destructivo: borra la VM y su disco
vagrant up
cd -
```

Después repite `preflight`, `install` y `verify` con el perfil `local-lab`.

### 4.2 VM manual: usar el perfil `onprem-local`

Si vas a crear la VM manualmente (por ejemplo, Ubuntu 24.04 con IP fija), **no
uses el perfil `local-lab`**: ese inventario apunta a las IPs de Vagrant. Usa
`onprem-local`, que ejecuta Ansible en el propio servidor.

Requisitos mínimos de referencia para un nodo con plataforma + monitoring:
4 vCPU, 8 GiB RAM y 40 GB de disco; ajusta según la carga real.

```bash
# 1. En la VM recién creada, instala git y clona el repositorio
sudo apt-get update
sudo apt-get install -y git
sudo git clone https://github.com/JFranOFigueroa/enterprise-platform.git \
  /opt/nitesoftmx/enterprise-platform
cd /opt/nitesoftmx/enterprise-platform

# 2. Prepara el sistema operativo y las dependencias (swap, kernel, ansible, etc.)
sudo ./infrastructure/onprem/scripts/prepare-local.sh

# 3. Configura el inventario local
sudo cp automation/ansible/playbooks/group_vars/secrets.yml.example \
  automation/ansible/playbooks/group_vars/secrets.yml
sudo sed -i "s/onprem_master_node_ip:.*/onprem_master_node_ip: \"$(hostname -I | awk '{print $1}')\"/" \
  automation/ansible/playbooks/group_vars/secrets.yml

# 4. Despliega y demuestra el estado de éxito
sudo ./automation/ansible/run-ansible.sh preflight --profile onprem-local
sudo ./automation/ansible/run-ansible.sh install   --profile onprem-local
sudo ./automation/ansible/run-ansible.sh verify    --profile onprem-local
```

Si el repositorio pertenece a tu usuario en vez de `root`, puedes omitir
`sudo` siempre que tu usuario tenga `sudo` sin contraseña.

## 5. Procedimiento: on-prem por SSH

```bash
cp automation/ansible/playbooks/group_vars/secrets.yml.example \
   automation/ansible/playbooks/group_vars/secrets.yml
# Editar onprem_user, onprem_master_host, onprem_master_node_ip y onprem_private_key

./automation/ansible/run-ansible.sh preflight --profile onprem-ssh
./automation/ansible/run-ansible.sh install   --profile onprem-ssh
./automation/ansible/run-ansible.sh verify    --profile onprem-ssh
```

Agrega `--workers` si usas `hosts-workers.yml`.

## 6. Evidencia de éxito

Guarda la salida del despliegue y verifica el estado directamente. En
`local-lab`, ejecuta las comprobaciones dentro de la VM (`vagrant ssh`); en
on-prem, en el nodo RKE2 o con un kubeconfig válido:

```bash
# Resultado de Ansible
grep -E 'PLAY RECAP|failed=|\[verify-deployment\] OK' /tmp/ep-install.log

# RKE2
systemctl is-active rke2-server

# Applications y ApplicationSets del contrato
sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml \
  get applications -n gitops
sudo /var/lib/rancher/rke2/bin/kubectl --kubeconfig /etc/rancher/rke2/rke2.yaml \
  get applicationsets -n gitops
```

Si no existe el `kubectl` de RKE2, el gate también busca `/usr/local/bin/kubectl`
y `/usr/bin/kubectl`. Para usar uno explícito:

```bash
EP_KUBECTL=/ruta/a/kubectl ./tests/smoke/verify-deployment.sh \
  --profile onprem-local --kubeconfig /etc/rancher/rke2/rke2.yaml
```

## 7. Problemas conocidos y recuperación

| Síntoma | Causa probable | Acción |
|---------|----------------|--------|
| `ERROR! the playbook: playbooks/site.yml could not be found` | `run-ansible.sh` antiguo ejecutaba desde el directorio equivocado | Actualiza a `6a09c4e` o posterior y reintenta |
| `cannot open '.git/FETCH_HEAD': Permission denied` | Repo clonado por `root`, actualizado por otro usuario | `sudo git -C /opt/nitesoftmx/enterprise-platform pull --ff-only origin main` |
| El comando parece congelado | RKE2, ArgoCD y ApplicationSets tardan en converger | Redirige a log y consulta con `tail`; revisa `systemctl status rke2-server` |
| Espera larga en `Wait for ClusterIssuers` | cert-manager y ApplicationSets aún sincronizando | Espera hasta 5 minutos; verifica `kubectl get clusterissuers` |
| `install` OK pero una app queda `Degraded` | Secretos placeholder o sealed con otra llave | Sella los secretos con el certificado del cluster actual |
| `SharedResourceWarning` / apps de una app en `OutOfSync` | Recursos cluster-scoped o en `gitops` con nombres fijos compartidos por ambiente | Nombra los recursos por ambiente (`fullnameOverride` o nombre explícito) |
| `cannot reference a different revision of the same repository` | Operación de sync vieja pinneada a un commit anterior | Elimina la Application y deja que su ApplicationSet la regenere; si queda `Terminating`, retira el finalizer |
| `illegal base64 data` en un `SealedSecret` | Valores `REPLACE_WITH_KUBESEAL_*` | Sella los valores reales para el namespace/nombre exactos |
| `x509: certificate signed by unknown authority` al aplicar un Ingress | El `ValidatingWebhookConfiguration` de RKE2 quedó sin `caBundle` | Actualiza el repositorio y re-ejecuta `install`/`repair`; Ansible repara la CA de forma idempotente |

Para detalles de diagnóstico general, ver
[troubleshooting.md](troubleshooting.md).

## 8. Después del despliegue: aplicaciones

La plataforma no contiene charts ni secretos de aplicación. Para incorporar una
app:

```bash
sudo ./automation/app/run-app.sh preflight
sudo ./automation/app/run-app.sh sync  --app <app>
sudo ./automation/app/run-app.sh onboard --app <app> --apply
sudo ./automation/app/run-app.sh deploy  --app <app>
sudo ./automation/app/run-app.sh verify  --app <app>
```

Éxito de app: `verify` devuelve `exit 0`, la Application `app-<app>` está
`Synced/Healthy` y cada `<app>-<env>` también. El contrato de repositorio de
aplicaciones está en
[app-repository-contract.md](../architecture/app-repository-contract.md).

## 9. Re-ejecución y rollback

- `install` es idempotente; puede re-ejecutarse para reparar infraestructura.
- Si el cluster ya existe y solo hay deriva GitOps, usa `repair`:
  `./automation/ansible/run-ansible.sh repair --profile onprem-local`.
- Para apps usa `automation/app/run-app.sh repair --app <app>` o
  `rollback --app <app> --env <env> --to <sha>`.
- No hay un `uninstall` automático soportado. En `local-lab` puedes recrear con
  `vagrant destroy -f && vagrant up`; en on-prem, destruir el cluster es una
  operación manual y destructiva.
