# Deuda de seguridad conocida

> Estado: documentada, no resuelta en esta intervención.
> Última actualización: 2026-12-12

Este registro existe para hacer visible la deuda sin alterar credenciales. Por
decisión explícita del owner, **no se rotan PATs, tokens ni contraseñas** como
parte de la limpieza del repositorio. Los valores existentes se conservan tal
cual.

## Deuda pendiente

| ID | Ámbito | Descripción | Acción recomendada futura |
|----|--------|-------------|---------------------------|
| SEC-001 | Repo tenants | El PAT con push a `enterprise-platform-tenants` quedó expuesto fuera del repositorio y sigue en uso. | Rotar y revocar el token anterior fuera de esta intervención. |
| SEC-002 | TPS | El token de cuenta de servicio de ArgoCD pertenece al app repo de TPS y ya no lo genera la plataforma. | Rotar periódicamente y mantenerlo en SealedSecret. |
| SEC-003 | App repos | Los secretos de aplicación viven en cada app repo (SealedSecret en producción; archivos ignorados en dev/qa). La plataforma dejó de usar `app_vars` e inyección Helm. | Revisar el contrato [app-repository-contract](architecture/app-repository-contract.md) y auditar cada app repo. |
| SEC-004 | Histórico Git | Existen archivos `.env` históricos y defaults débiles en commits anteriores. | No se reescribe historia en esta intervención; rotar cualquier credencial que aún esté vigente. |
| SEC-005 | Artefactos temporales | Las applications generadas contienen secretos en manifests temporales. | La implementación actual usa permisos restrictivos y limpieza al finalizar; verificar en cada ejecución. |
| SEC-006 | Grafana | El secret `grafana-admin` puede crearse con password por defecto si no se configura `grafana_admin_password`. | Definir el valor real en `secrets.yml` antes de despliegues productivos. |
| SEC-007 | ATOM | Defaults débiles de PostgreSQL estuvieron trackeados en el repo de plataforma. El árbol ya no los contiene; siguen en el historial Git. No se rotaron por decisión del owner. | Confirmar si siguen vigentes; si lo están, rotar y purgar el historial del repo de plataforma. |
| SEC-008 | TPS | El ingress de producción de TPS puede quedar expuesto sin autenticación (ahora en el app repo de TPS). | Decidir entre uso interno únicamente o habilitar ingress con TLS, auth/IP allowlist y token dedicado. |
| SEC-009 | IUMBIT legacy | El compose archivado y su `.env` local contienen credenciales del stack monolítico. No se versionan ni se reutilizan en el chart 2.x. | Eliminar el `.env` del workspace y no publicarlo. |
| SEC-010 | IUMBIT QA | `environments/qa/values.yaml` contiene placeholders `CHANGE_ME_QA_*`; el sync de QA está deshabilitado. | Reemplazar por credenciales reales o SealedSecret antes de habilitar QA. |

## Controles aplicados en esta intervención

- Las tareas que manipulan secretos usan `no_log`.
- Los manifests temporales se crean con permisos `0600` y se eliminan al finalizar.
- `preflight` avisa cuando faltan secretos esperados sin modificarlos.
- `verify` de plataforma ya no inspecciona secretos de apps; cada app repo valida los suyos.
- El chart IUMBIT 2.x no reutiliza secretos ni `.env` del compose legacy.
- El sync de QA queda manual hasta reemplazar sus placeholders.

## Fuera de alcance

- Rotación de PAT de GitHub.
- Rotación del token de ArgoCD.
- Cambio de contraseñas existentes.
- Reescritura del historial de Git.
