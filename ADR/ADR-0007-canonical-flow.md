# ADR-0007 — Flujo único de plataforma: install, repair y verify

* Estado: Accepted
* Fecha: 2026-11-18
* Relacionado: ADR-0003, ADR-0005, [Platform Constitution](../docs/architecture/platform-constitution.md)

## Contexto

La plataforma acumuló múltiples entradas operativas (`run-ansible.sh`, playbooks,
scripts Vagrant, comandos `kubectl` en runbooks) y varias compuertas de
convergencia con responsabilidades solapadas. El síntoma más importante aparecía
al re-ejecutar Ansible sobre un cluster ya desplegado para recuperar aplicaciones
eliminadas o desactivadas manualmente: el gate final sólo validaba las
applications existentes, por lo que una application ausente podía hacer que el
flujo terminara en éxito.

Además, la frontera Ansible/ArgoCD quedó definida en la fase de endurecimiento:
Ansible bootstrapea y ArgoCD reconcilia. Esa decisión debe conservarse incluso
cuando se ejecuta un modo de reparación.

## Decisión

1. `automation/ansible/run-ansible.sh` es el único entrypoint soportado.
2. El contrato público del wrapper tiene cinco comandos:
   `preflight`, `install`, `repair`, `verify` y `status`.
3. Los perfiles soportados son `local-lab`, `onprem-ssh` y `onprem-local`.
4. `install` ejecuta el bootstrap completo; `repair` sólo re-ejecuta la capa
   GitOps y reconcilia el estado esperado; `verify` no muta el cluster.
5. Existe un único gate de convergencia, implementado en
   `tests/smoke/verify-deployment.sh`, con dos condiciones obligatorias:
   * todas las applications esperadas existen;
   * todas están `Synced` y `Healthy`, sin errores duros ni objetos en
     `Terminating`.
6. El conjunto esperado de applications y application sets se describe en
   contratos versionados bajo `tests/expected-applications/`.
7. Las aplicaciones de negocio no forman parte del flujo de plataforma. Viven
   en repositorios independientes y se registran en
   `applications/registry/apps/*.yaml`; `app-onboarding` crea `Application
   app-<name>` y cada repo de app es dueño de su chart, values, secretos,
   namespaces, quotas y `ApplicationSet` por ambiente. `run-app.sh` es el único
   entrypoint de ciclo de vida de aplicaciones.

## Consecuencias

* Un `exit 0` significa “estado esperado presente, sincronizado, sano y
  verificado”, no simplemente “las applications que existen están verdes”.
* La reparación de una aplicación borrada no depende de que el operador recuerde
  qué nombre tenía: depende de un contrato versionado.
* Los errores irreversibles se reportan rápido; no se agotan los presupuestos de
  espera antes de mostrar la causa.
* Se eliminan los comandos alternativos de la documentación activa.

## Seguimiento

La ejecución en producción requiere aprobación explícita y verificación previa
en laboratorio local y en un entorno on-prem no productivo.
