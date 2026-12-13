# Troubleshooting

> Guía de diagnóstico y resolución de problemas comunes.

## Diagnóstico General

### Paso 1: Verificar Estado del Cluster
```bash
# Nodos
kubectl get nodes
kubectl describe node <nombre-nodo>

# Pods problemáticos
kubectl get pods -A --field-selector=status.phase!=Running

# Eventos recientes
kubectl get events -A --sort-by='.lastTimestamp' | tail -30
```

### Paso 2: Verificar Recursos
```bash
# CPU/Memoria
kubectl top nodes
kubectl top pods -A

# Espacio en disco
df -h
```

---

## Problemas Comunes

### 1. Pod en estado `CrashLoopBackOff`

**Causas posibles:**
- Error en la aplicación
- Configuración incorrecta
- Secret/ConfigMap no encontrado
- Puerto ya en uso

**Diagnóstico:**
```bash
# Ver logs del pod
kubectl logs <pod-name> -n <namespace>

# Ver logs anteriores
kubectl logs <pod-name> -n <namespace> --previous

# Ver eventos
kubectl describe pod <pod-name> -n <namespace>
```

**Solución:**
```bash
# Si es error de configuración, editar el configmap/secret
kubectl edit configmap <nombre> -n <namespace>

# Si es imagen rota, rollback
kubectl rollout undo deployment/<nombre> -n <namespace>
```

---

### 2. Pod en estado `Pending`

**Causas posibles:**
- No hay recursos suficientes
- NodeAffinity no satisfecho
- PersistentVolume no disponible

**Diagnóstico:**
```bash
kubectl describe pod <pod-name> -n <namespace>
kubectl get events -n <namespace> | grep <pod-name>
```

**Solución:**
```bash
# Verificar recursos disponibles
kubectl top nodes
kubectl describe node <nodo> | grep -A 5 "Allocated resources"

# Si es PV, verificar
kubectl get pv
kubectl get pvc -n <namespace>
```

Nota: el gate final ahora falla rápido, tras 120s de gracia para rollouts, si hay
pods `Pending` con condición `PodScheduled=False`/`Unschedulable`, en vez de
esperar silenciosamente hasta el timeout. En el nodo único de 8 GiB, IUMBIT
backend usa `requests.memory: 256Mi`/`limits.memory: 1Gi` y la cuota de
`apps-iumbit-prod` permite `limits.memory: 20Gi` para admitir el rollout.

---

### 3. Pod en estado `ImagePullBackOff`

**Causas posibles:**
- Imagen no existe
- Tag incorrecto
- Credenciales de registry

**Diagnóstico:**
```bash
kubectl describe pod <pod-name> -n <namespace>
```

**Solución:**
```bash
# Verificar imagen existe
docker pull <imagen>:<tag>

# Si es credenciales, crear secret
kubectl create secret docker-registry regcred \
  --docker-server=<server> \
  --docker-username=<user> \
  --docker-password=<pass> \
  -n <namespace>
```

---

### 4. Service No Accesible

**Causas posibles:**
- Selector incorrecto
- Puerto mal configurado
- Endpoints vacíos

**Diagnóstico:**
```bash
# Ver service
kubectl get svc <nombre> -n <namespace> -o yaml

# Ver endpoints
kubectl get endpoints <nombre> -n <namespace>

# Verificar pods con el selector
kubectl get pods -n <namespace> -l <selector>
```

**Solución:**
```bash
# Verificar labels de los pods
kubectl get pods -n <namespace> --show-labels

# Actualizar selector si es necesario
kubectl edit svc <nombre> -n <namespace>
```

---

### 5. Ingress No Funciona

**Causas posibles:**
- Host incorrecto
- TLS no configurado
- Backend no disponible
- Ingress controller no corriendo

**Diagnóstico:**
```bash
# Ver ingress
kubectl get ingress -n <namespace>
kubectl describe ingress <nombre> -n <namespace>

# Ver Ingress Controller
kubectl get pods -n kube-system | grep ingress

# Verificar endpoints del backend
kubectl get endpoints <svc-backend> -n <namespace>
```

**Solución:**
```bash
# Verificar que el Ingress Controller está corriendo
kubectl get pods -n kube-system

# Verificar host en DNS/hosts
nslookup <host>

# Probar conectividad directa
kubectl run curl-test --image=curlimages/curl --rm -it --restart=Never -- curl -s http://<svc>.<namespace>.svc.cluster.local
```

---

### 6. No se Puede Conectar a la Base de Datos

**Causas posibles:**
- PostgreSQL no está corriendo
- Credenciales incorrectas
- Red no disponible
- DB no existe

**Diagnóstico:**
```bash
# Ver PostgreSQL
kubectl get pods -n apps-dev | grep postgres
kubectl logs statefulset/postgresql -n apps-dev

# Probar conexión
kubectl run psql-test --image=postgres:18 --rm -it --restart=Never -- psql -h postgresql.apps-dev.svc.cluster.local -U postgres -d mi-app
```

**Solución:**
```bash
# Verificar secret
kubectl get secret mi-app-secrets -n apps-dev -o jsonpath="{.data.DB_PASSWORD}" | base64 -d

# Reiniciar PostgreSQL
kubectl delete pod postgresql-0 -n apps-dev
```

---

### 6.1. PostgreSQL 18: startup probe falla sin logs (gosu/AppArmor)

**Síntoma:** el pod queda `0/1 Running`, `kubectl logs` está vacío y el evento
dice `Startup probe failed: 127.0.0.1:5432 - no response`. Dentro del pod,
`ps aux` muestra PID 1 en `gosu postgres /usr/local/bin/docker-entrypoint.sh
postgres` consumiendo ~100% de CPU, sin proceso `postgres` hijo y sin
`PG_VERSION` en `PGDATA`.

**Causa raíz verificada (2026-11-30):** en kernels Ubuntu 7.0.0-43 con
`kernel.apparmor_restrict_unprivileged_unconfined=1`, containerd etiqueta los
procesos como `cri-containerd.apparmor.d//&unconfined`. El perfil AppArmor
predeterminado no permite señales entre hilos del mismo proceso; `gosu` 1.19
(Go 1.24.6) se bloquea en `AllThreadsSyscall` antes de ejecutar `initdb`.

**Diagnóstico (solo lectura):**
```bash
kubectl -n apps-atom-prod exec atom-postgresql-0 -c postgresql -- sh -c 'ps aux; cat /proc/1/attr/current'
uname -a
cat /proc/sys/kernel/apparmor_restrict_unprivileged_unconfined
```

**Fix aplicado en el repo:** los StatefulSets de ATOM e IUMBIT fijan
`securityContext.runAsNonRoot=true`, `runAsUser=999`, `runAsGroup=999`,
`fsGroup=999` y `fsGroupChangePolicy=OnRootMismatch`. El entrypoint arranca
directamente como `postgres` y no llama a `gosu`, por lo que esa primera causa
ya no se presenta. Para la señalización interna de PostgreSQL ver §6.2.

---

### 6.2. PostgreSQL 18: recovery completado pero `Ready` nunca llega (AppArmor signals)

**Síntoma:** tras el fix non-root, el pod arranca `postgres`, escucha en
`0.0.0.0:5432`, el log muestra `invalid record length ... expected at least 24,
got 0` y `redo done`, pero `pg_isready` sigue sin responder y el readiness
probe falla. `pg_controldata` reporta `Database cluster state: in crash
recovery`. El proceso `postgres: startup` sigue vivo con CPU ~0.

**Causa raíz verificada (2026-12-01):** el mismo kernel Ubuntu 7.0.0-43 con
`kernel.apparmor_restrict_unprivileged_unconfined=1` etiqueta todos los procesos
del pod como `cri-containerd.apparmor.d//&unconfined`. El perfil containerd
niega señales (`SIGUSR1`, `SIGURG`) entre procesos del mismo contenedor.
PostgreSQL necesita esas señales para despertar al checkpointer al final de
recovery; el checkpoint `end-of-recovery immediate wait` se queda esperando el
timeout de 5 minutos y el server nunca abre conexiones.

**Fix aplicado en el repo:** los StatefulSets de ATOM e IUMBIT incluyen
`securityContext.appArmorProfile.type: Unconfined` sólo en los pods de
PostgreSQL. Es un aislamiento por pod, no un cambio global del host ni un
parche manual en el VPS. Las señales internas vuelven a funcionar y el
checkpoint de fin de recovery completa de inmediato. Requiere Kubernetes 1.30+.

Además, los tres probes (`startup`, `readiness` y `liveness`) usan `tcpSocket`
en vez de `exec pg_isready`. Con AppArmor bloqueando señales, cada `pg_isready`
dejaba un backend en `authentication` esperando indefinidamente; en ~25 minutos se
agotaban los 100 slots de `max_connections` y el servidor ya no podía aceptar
ni siquiera la conexión del probe. Con `tcpSocket`, el probe sólo comprueba que
el puerto 5432 esté abierto y no crea sesiones PostgreSQL.

---

### 6.3. PostgreSQL listo pero la base de la app no existe

**Síntoma:** `pg_isready` acepta conexiones, pero los logs muestran
`FATAL: database "atom" does not exist` o `database "iumbit" does not exist`,
y `iumbit-liquibase` queda `Failed` con `PSQLException`.

**Causa:** el primer `initdb` se interrumpió antes de crear la base. En arranques
posteriores el entrypoint ve `PG_VERSION` y omite
`/docker-entrypoint-initdb.d`, así que la base y el SQL inicial nunca se crean.

**Fix aplicado en el repo:** cada chart incluye un Job `*-ensure-database` en
wave 0/1 que espera a PostgreSQL, crea la base si falta y, para ATOM, ejecuta
`01-init.sql` sólo si falta el schema `administration`. Es idempotente y corre
antes de los componentes de la app.

Nota: durante `repair`, ArgoCD `automated.selfHeal` se deshabilita
temporalmente para que no recreate operaciones mientras se cancela la anterior;
se restaura automáticamente después de disparar el sync nuevo. El repair también
incluye apps con operación `Failed`, `OutOfSync`, `Degraded` o `Missing`, y antes
del sync borra los Jobs fallidos de esas apps (`argocd.argoproj.io/instance`) para
que Liquibase u otros Jobs se vuelvan a ejecutar aunque el objeto ya exista.

---

### 7. ArgoCD No Sincroniza

**Causas posibles:**
- Application error
- Repo no accesible
- Values incorrectos
- CRD no aplicado

**Diagnóstico:**
```bash
# Ver estado de la app
kubectl get app -n gitops
kubectl describe app <nombre> -n gitops

# Ver logs de ArgoCD
kubectl logs -f deployment/argocd-server -n gitops
```

**Solución:**
```bash
# Forzar sync
argocd app sync <nombre>

# Forzar refresh
argocd app get <nombre> --refresh
```

---

### 8. Loki No Recibe Logs

**Causas posibles:**
- Promtail no está corriendo
- Configuración incorrecta
- Loki sin almacenamiento
- Servicio Loki no alcanzable (verificar nombre del servicio)

**Diagnóstico:**
```bash
# Ver Promtail
kubectl get pods -n platform-logging | grep promtail
kubectl logs -f daemonset/promtail -n platform-logging

# Ver Loki
kubectl get pods -n platform-logging | grep loki
kubectl logs -f statefulset/loki -n platform-logging

# Verificar servicio Loki (debe llamarse "loki", no "platform-production-loki")
kubectl get svc -n platform-logging

# Verificar conexión desde Promtail
kubectl logs -n platform-logging -l app.kubernetes.io/name=promtail | grep -i "error\|dial tcp"
```

**Solución:**
```bash
# Reiniciar Promtail
kubectl rollout restart daemonset/promtail -n platform-logging

# Verificar conexión Loki
kubectl port-forward svc/loki 3100:3100 -n platform-logging
curl http://localhost:3100/ready
```

---

### 8b. Promtail Readiness Probe Fallando

**Causa:** El readiness probe de Promtail tiene timeout muy corto (1s) y Promtail está sobrecargado reintentando conexiones fallidas a Loki.

**Síntomas:**
- Pod Promtail en estado `Running` pero `0/1 Ready`
- Eventos: `Readiness probe failed: Get "http://...:3101/ready": context deadline exceeded`
- Alto número de fallos (>1000 en pocas horas)

**Diagnóstico:**
```bash
# Ver eventos del pod
kubectl describe pod -n platform-logging -l app.kubernetes.io/name=promtail

# Verificar si Loki es alcanzable
kubectl exec -n platform-logging <promtail-pod> -- wget -qO- http://loki.platform-logging.svc.cluster.local:3100/ready

# Verificar logs de error de conexión
kubectl logs -n platform-logging -l app.kubernetes.io/name=promtail | grep -i "error\|dial tcp\|no such host"
```

**Solución:**
```bash
# Verificar que el servicio Loki existe y se llama "loki"
kubectl get svc -n platform-logging

# Si el servicio se llama diferente (e.g. platform-production-loki),
# significa que falta releaseName en el ApplicationSet
# Solución: Agregar releaseName: loki en platform/components/applicationsets/platform-apps.yaml

# Verificar que el readiness probe tiene timeout adecuado (>=3s)
kubectl get daemonset -n platform-logging promtail -o yaml | grep -A 10 readinessProbe
```

**Prevención:** El `platform/logging/promtail-values.yaml` debe tener:
```yaml
readinessProbe:
  httpGet:
    path: /ready
    port: http-metrics
  timeoutSeconds: 3
```

---

### 9. cert-manager No Emite Certificados

**Causas posibles:**
- ClusterIssuer no está Ready
- Let's Encrypt rate limit
- DNS no resuelve
- Puerto 80/443 bloqueado

**Diagnóstico:**
```bash
# Ver ClusterIssuers
kubectl get clusterissuers
kubectl describe clusterissuer <nombre>

# Ver certificados
kubectl get certificates -A
kubectl describe certificate <nombre> -n <namespace>
```

**Solución:**
```bash
# Verificar DNS
nslookup <host>

# Verificar puertos
kubectl run nettest --image=nicolaka/netshoot --rm -it --restart=Never -- curl -v http://<host>/.well-known/acme-challenge/
```

---

### 10. Puerto 80/443 No Accesible desde Exterior

**Causas posibles:**
- UFW bloqueando
- Ingress Controller no usa hostPort
- VM no expone puertos

**Diagnóstico:**
```bash
# Verificar UFW
sudo ufw status

# Verificar Ingress Controller
kubectl get pods -n kube-system | grep ingress
kubectl get ds rke2-ingress-nginx -n kube-system -o yaml | grep hostPort

# Verificar desde dentro del cluster
kubectl run curl-test --image=curlimages/curl --rm -it --restart=Never -- curl -s http://<host>
```

**Solución:**
```bash
# Abrir puertos en UFW
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp

# Verificar Vagrantfile port forwarding
# guest: 80 → host: 8080
# guest: 443 → host: 8443
```

---

### 11. Pods Evicted por ResourceQuota

**Causas posibles:**
- ResourceQuota agotado (CPU/memory/pods)
- HPA intentó escalar pero no hay cuota disponible

**Síntomas:**
- Pods en status `Evicted`
- Eventos: `exceeded quota`
- HPA no escala (evento "FailedCreate")

**Diagnóstico:**
```bash
# Ver ResourceQuota
kubectl get resourcequota -n apps-iumbit-prod
kubectl describe resourcequota apps-resource-quota -n apps-iumbit-prod

# Ver pods evicted
kubectl get pods -n apps-iumbit-prod --field-selector=status.phase=Failed

# Ver eventos
kubectl get events -n apps-iumbit-prod | grep -i "exceeded\|quota\|evict"
```

**Solución:**
```bash
# Opción 1: Reducir resources de pods existentes
kubectl edit deployment <nombre> -n apps-iumbit-prod
# Reducir resources.requests y resources.limits

# Opción 2: Aumentar ResourceQuota
# Editar enterprise-platform-iumbit/environments/prod/values.yaml
# Cambiar valores en quota.hard
# Push a Git → ArgoCD sincroniza

# Opción 3: Eliminar pods innecesarios
kubectl delete pod <pod-name> -n apps-iumbit-prod
```

### ResourceQuota actual (IUMBIT prod, app repo)
| Recurso | Límite |
|---------|--------|
| requests.cpu | 6 |
| requests.memory | 12Gi |
| limits.cpu | 10 |
| limits.memory | 20Gi |
| pods | 40 |
| persistentvolumeclaims | 8 |

---

### 12. Loki No Aparece en Prometheus (ServiceMonitor Namespace Fix)

**Causa:** El ServiceMonitor de Loki apunta al namespace `logging` en vez de `platform-logging`.

**Síntomas:**
- Métricas de Loki no visibles en Prometheus
- Loki aparece en "Targets" de Prometheus como "down"

**Diagnóstico:**
```bash
# Ver ServiceMonitor de Loki
kubectl get servicemonitor -n platform-logging
kubectl get servicemonitor loki -n platform-logging -o yaml | grep -A 5 namespaceSelector

# Verificar namespace de Loki
kubectl get pods -n platform-logging | grep loki
```

**Solución:**
```bash
# Verificar que kube-prometheus-stack-values.yaml tiene:
# namespaceSelector:
#   matchLabels:
#     kubernetes.io/metadata.name: platform-logging

# Push a Git → ArgoCD sincroniza
# Verificar: kubectl get servicemonitor -n platform-logging
```

---

### 13. URLs de Grafana Muestran localhost

**Causa:** Falta `grafana.ini.server.root_url` en los values de Grafana.

**Síntomas:**
- Dashboards públicos muestran `http://grafana.localhost:3000`
- Share → Public Dashboard usa URL incorrecta

**Diagnóstico:**
```bash
# Ver ConfigMap de Grafana
kubectl get configmap -n platform-monitoring | grep grafana
kubectl get configmap -n platform-monitoring -o yaml | grep -A 5 "server\|root_url"
```

**Solución:**
```bash
# Verificar que kube-prometheus-stack-values.yaml tiene:
# grafana.ini:
#   server:
#     root_url: "https://gfa.iumbit.com.mx"

# Push a Git → ArgoCD sincroniza
# Verificar: kubectl get configmap -n platform-monitoring | grep grafana
```

### Dominio de Grafana (Producción)
- **URL:** `https://gfa.iumbit.com.mx`
- **DNS:** Configurar CNAME o A record apuntando al IP del VPS
- **root_url:** Configurado en `grafana.ini.server.root_url`

---

### 14. Pods Pending por PriorityClass Conflicts

**Causa:** Conflicto con PriorityClass built-in de Kubernetes (value: 2000000000).

**Síntomas:**
- Pods en estado `Pending`
- Eventos: `insufficient priority`

**Diagnóstico:**
```bash
# Ver PriorityClasses
kubectl get priorityclasses

# Verificar que no hay conflicto con el built-in "system-node-critical" (value: 2000000000)
kubectl describe priorityclass system-node-critical
```

**Solución:**
```bash
# PriorityClasses de la plataforma usan valores menores:
# platform-critical: 1000000
# platform-high: 100000
# app-low: 1000
# system-node-critical: 2000000000 (built-in, no modificar)

# Verificar que los PriorityClasses no tienen el mismo nombre que los built-in
kubectl get priorityclasses -o custom-columns=NAME:.metadata.name,VALUE:.value
```

---

---

### 15. "Token faltante" (401 en `/core/authentication/user-data` tras login exitoso)

**Causa:** El backend envía `Set-Cookie: sicc_auth_token=...;Secure;...` en la respuesta del login. El navegador no guarda la cookie porque el flag `Secure` exige HTTPS, pero el frontend se sirve vía HTTP.

**Síntomas:**
- Login (POST `/core/authentication/login`) retorna `200 OK` con cookie
- user-data (GET `/core/authentication/user-data`) retorna `401 Token faltante`
- La cookie NO aparece en Application → Cookies del DevTools
- El `Set-Cookie` de la respuesta del login incluye `;Secure`

**Solución definitiva (OpenResty + Lua):**

El proxy reverse (OpenResty) debe interceptar el `Set-Cookie` y eliminar el flag `Secure`:

```nginx
# En templates/proxy/configmap.yaml
header_filter_by_lua_block {
    local cookies = ngx.header["Set-Cookie"]
    if cookies then
        if type(cookies) == "table" then
            for i, c in ipairs(cookies) do
                cookies[i] = c:gsub(";%s*Secure", "")
            end
        else
            ngx.header["Set-Cookie"] = cookies:gsub(";%s*Secure", "")
        end
    end
}
```

**Notas:**
- El patrón `";%s*Secure"` cubre `;Secure` (sin espacio), `; Secure` (con espacio) y cualquier variante
- Se usa `header_filter_by_lua_block` en lugar de `header_filter_by_lua` por ser la forma moderna en OpenResty
- Si hay múltiples cookies, se itera sobre la tabla

**Alternativas fallidas:**
| Enfoque | Resultado |
|---------|-----------|
| NGINX `proxy_cookie_flags` | NGINX solo permite añadir flags, no quitarlos |
| Caddy `header_down` dentro de `reverse_proxy` | No soporta find-and-replace, rompe el header |
| Caddy `header` global | No matchea por el path post-rewrite |
| Caddy `tls internal` | `ERR_SSL_PROTOCOL_ERROR` con hostname implícito |

---

### 16. SealedSecret en estado `no key could decrypt secret (...)`

> **Legacy:** aplica al flujo multi-tenant archivado y al stack IUMBIT anterior.
> El chart IUMBIT 2.x no despliega tenants.

**Causa:** Con scope `strict`, el controller SealedSecrets desencripta usando el label `namespace/name` **del propio recurso SealedSecret**; `spec.template.metadata.name` se ignora (issue bitnami-labs/sealed-secrets#1543, confirmado en el código fuente v0.30.0). Si el nombre del SealedSecret no coincide con el que se usó al sellar (`kubeseal --name {release}-secrets`), el RSA-OAEP falla aunque la llave sea correcta. **No es una rotación de llaves.**

**Síntomas:**
- `kubectl -n tenant-<slug> get sealedsecret` → STATUS `no key could decrypt secret (DB_PASSWORD, DB_USERNAME, ...)`
- El Secret plano no existe → pods en `CreateContainerConfigError: secret "...-secrets" not found`

**Verificación:**
```bash
kubectl -n tenant-<slug> get sealedsecret,secret,pods -o wide
kubectl -n platform-sealed-secrets logs deploy/sealed-secrets-controller --tail=20
```

**Solución:** el SealedSecret debe llamarse exactamente `{slug}-iumbit-secrets` en `tenant-<slug>` (el TPS sella con `--name {release}-secrets`). Ajustar el nombre del recurso (fix `cc4055d` del chart IUMBIT) — el `encryptedData` no cambia, solo el nombre.

---

### 17. Sync de Argo CD atascado en `waiting for healthy state of apps/StatefulSet/...`

**Causa:** El health-gate de Argo CD **no tiene timeout**: si un recurso de wave 0 no llega a `Healthy`, la operación queda `Running` indefinidamente y **ocupa el slot de sync del app**, bloqueando cualquier sync posterior (incluido selfHeal). El refresh de manifest no cancela la operación en curso.

**Diagnóstico:**
```bash
kubectl -n gitops get app tenant-<slug> -o jsonpath='{.status.operationState.phase} | {.status.operationState.message}{"\n"}'
kubectl -n tenant-<slug> get pods,pvc
```

**Solución (desbloqueo):**
```bash
# Termina la operación atascada; el ApplicationSet regenera el app al instante
kubectl -n gitops delete app tenant-<slug> --wait=false
```
Si tras borrar por la UI el app queda en `Terminating` (finalizer atorado):
```bash
kubectl -n gitops patch app tenant-<slug> --type merge -p '{"metadata":{"finalizers":null}}'
```
Nota: verificar antes que la causa raíz (p. ej. Secret faltante) esté resuelta, o el app se re-atora en el mismo gate.

---

### 18. `Manifest generation error (cached)` / `no such file or directory`

**Causa:** El repo-server de Argo CD cachea el resultado (incluidos los errores) de `helm template`. Tras un re-deploy fresco, o un race durante el arranque, puede servir un error viejo aunque el archivo **sí** esté commiteado (p. ej. `Error: open <path>/tenants/smoke1/values.yaml: no such file or directory`). Se observa el sufijo `(cached)` y `Retrying attempt #N`. El race típico: el ApplicationSet git generator (`requeueAfterSeconds: 30`) registra la Application del tenant antes de que el repo-server haya hecho checkout del commit nuevo → el render falla contra un árbol obsoleto y el error queda cacheado por commit (el selfHeal lo reintenta sin fin).

**Síntomas:**
- El app responde `failed` con `ComparisonError: ... Manifest generation error (cached) ...`
- El directorio del tenant sí genera el app (el generador lo ve) pero el render falla

**Mitigación automática (TPS):** Desde la versión que integra el hard-refresh preventivo, el flujo de creación de tenant ejecuta `wait_for_application → hard_refresh → sync` y luego un self-heal en background que detecta mensajes con `(cached)`/`Manifest generation error`/`ComparisonError` y re-aplica `refresh=hard` + sync (ventana acotada ~50s). Con esto, la creación de tenants **no debería** quedar atascada en este error; si aún lo ves, aplica la solución manual abajo.

**Verificación (¿el archivo está en el remoto?):**
```bash
git ls-tree -r --name-only origin/main https://github.com/JFranOFigueroa/enterprise-platform-tenants.git main
# o clonar y listar:
git clone --depth 3 -b main https://github.com/JFranOFigueroa/enterprise-platform-tenants.git /tmp/tp-check && ls -la /tmp/tp-check/tenants/smoke1/
```

**Solución (romper la caché):**
```bash
kubectl -n gitops annotate app tenant-<slug> argocd.argoproj.io/refresh=hard --overwrite
# si persiste, limpiar todos los checkouts cacheados:
kubectl -n gitops rollout restart deploy/argocd-repo-server
```

---

## Comandos de Diagnóstico Rápido

```bash
# Estado del cluster
kubectl get nodes
kubectl get pods -A --field-selector=status.phase!=Running

# Recursos
kubectl top nodes
kubectl top pods -A

# Eventos
kubectl get events -A --sort-by='.lastTimestamp' | tail -20

# Logs de sistema
journalctl -u rke2-server -f
journalctl -u rke2-agent -f

# Red
kubectl run nettest --image=nicolaka/netshoot --rm -it --restart=Never -- bash
```
