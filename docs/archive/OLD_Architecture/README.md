# OLD_Architecture - IUMBIT monolítico (legacy)

Este directorio conserva el compose del stack IUMBIT monolítico anterior al
refactor 2.x. **No usar para desplegar.**

- El stack vigente es el chart `applications/iumbit/chart` (`version: 2.0.0`).
- El tag `legacy-monolith-2026-12-12` marca el último commit del stack viejo.
- El `.env` local con secretos legacy fue eliminado del workspace; no se
  versiona ni se reutiliza.
- El flujo multi-tenant (TPS + ApplicationSet de tenants) está archivado y no
  se despliega.
