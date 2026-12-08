# ADR-0009 — Frontera plataforma / repositorios de aplicación

* Estado: Accepted
* Fecha: 2026-12-07
* Relacionado: ADR-0002, ADR-0005, ADR-0007, [App repository contract](../docs/architecture/app-repository-contract.md)

## Contexto

El repositorio de plataforma acumuló charts, values, secretos y `Application`
CRs de negocio. Eso mezcló dos ciclos de vida distintos: la plataforma instala
RKE2, ArgoCD y componentes compartidos; las aplicaciones cambian con mucha más
frecuencia y tienen dueños, secretos y ambientes propios. Además, Ansible
inyectaba secretos de aplicaciones mediante `app_vars`, lo que creaba una
excepción de seguridad y un segundo writer frente a ArgoCD.

## Decisión

1. La plataforma es dueña de infraestructura, componentes compartidos,
   `ApplicationSet` de plataforma, `app-onboarding` y los AppProjects.
2. Cada aplicación vive en `enterprise-platform-<app>` y es dueña de:
   chart Helm, values por ambiente, secretos, `Namespace`, `ResourceQuota`,
   `LimitRange`, `ApplicationSet` por ambiente y Applications hijas.
3. La plataforma solo guarda metadata en
   `applications/registry/apps/<app>.yaml`.
4. `app-onboarding` lee el registro y crea `Application app-<name>` en el
   proyecto `enterprise-apps`.
5. `automation/app/run-app.sh` es el entrypoint de ciclo de vida de apps:
   `preflight`, `sync`, `onboard`, `deploy`, `verify`, `status`, `repair`,
   `rollback`, `offboard`.
6. La barrera de seguridad es el AppProject `enterprise-apps`, con
   `sourceRepos` limitado a `https://github.com/JFranOFigueroa/enterprise-platform-*`
   y whitelist cluster-scoped limitada a `Namespace`, `ClusterRole` y
   `ClusterRoleBinding`.
7. Los secretos de aplicación no vuelven al repo de plataforma. Producción usa
   `SealedSecret`; credenciales de repositorio privado se reconcilian mediante
   `run-app.sh` sin imprimir sus valores.
8. El gate de plataforma ignora Applications con label
   `app.kubernetes.io/part-of=enterprise-apps`; la salud de negocio se valida con
   `run-app.sh verify`.

## Consecuencias

* El repo de plataforma deja de trackear charts y `app_vars` de negocio.
* Un cambio de aplicación no requiere re-ejecutar Ansible.
* Un fallo de aplicación no bloquea el gate de plataforma.
* El onboarding requiere un paso explícito de registro y, para repos privados,
  una credencial de ArgoCD.
* `offboard --apply` puede podar workloads; exige `--confirm <app>`.
* Queda pendiente definir el flujo definitivo de provisión de la credencial
  `tenants-repo-credentials` y del `ARGOCD_TOKEN` de TPS en modo sealed.
