# Deuda de seguridad conocida

> Estado: documentada, no resuelta en esta intervención.
> Última actualización: 2026-11-30

Este registro existe para hacer visible la deuda sin alterar credenciales. Por
decisión explícita del owner, **no se rotan PATs, tokens ni contraseñas** como
parte de la limpieza del repositorio. Los valores existentes se conservan tal
cual.

## Deuda pendiente

| ID | Ámbito | Descripción | Acción recomendada futura |
|----|--------|-------------|---------------------------|
| SEC-001 | Repo tenants | El PAT con push a `enterprise-platform-tenants` quedó expuesto fuera del repositorio y sigue en uso. | Rotar y revocar el token anterior fuera de esta intervención. |
| SEC-002 | TPS | El token de cuenta de servicio de ArgoCD se genera/reutiliza de forma automática y se inyecta como parámetro Helm. | Rotar periódicamente y migrar a un mecanismo con menor exposición. |
| SEC-003 | app_vars | Los secretos de aplicación viven en archivos gitignored y se inyectan en `spec.source.helm.parameters`. | Conservado como excepción ADR-0007; revisar periódicamente. |
| SEC-004 | Histórico Git | Existen archivos `.env` históricos y defaults débiles en commits anteriores. | No se reescribe historia en esta intervención; rotar cualquier credencial que aún esté vigente. |
| SEC-005 | Artefactos temporales | Las applications generadas contienen secretos en manifests temporales. | La implementación actual usa permisos restrictivos y limpieza al finalizar; verificar en cada ejecución. |
| SEC-006 | Grafana | El secret `grafana-admin` puede crearse con password por defecto si no se configura `grafana_admin_password`. | Definir el valor real en `secrets.yml` antes de despliegues productivos. |
| SEC-007 | ATOM | Defaults débiles de PostgreSQL trackeados en `applications/atom/app_vars/atom-production.yml` y `applications/atom/ATOM_OLD_INFRA/.env`. No se rotaron por decisión del owner. | Confirmar si siguen vigentes; si lo están, rotar fuera de esta intervención y migrar a `app_vars/` gitignored. |
| SEC-008 | TPS | El ingress de producción de TPS puede quedar expuesto sin autenticación (`applications/tenant-provisioning/values-production.yaml`). | Decidir entre uso interno únicamente o habilitar ingress con TLS, auth/IP allowlist y token dedicado. |

## Controles aplicados en esta intervención

- Las tareas que manipulan secretos usan `no_log`.
- Los manifests temporales se crean con permisos `0600` y se eliminan al finalizar.
- `preflight` avisa cuando faltan secretos esperados sin modificarlos.
- `verify` comprueba la presencia del token TPS y falla si queda en placeholder.

## Fuera de alcance

- Rotación de PAT de GitHub.
- Rotación del token de ArgoCD.
- Cambio de contraseñas existentes.
- Reescritura del historial de Git.
