# ADR-0008 — Alcance soportado: local-lab y on-prem

* Estado: Accepted
* Fecha: 2026-11-18
* Relacionado: ADR-0004, ADR-0007

## Contexto

ADR-0004 define la plataforma como cloud agnostic desde el punto de vista de
arquitectura. En la práctica, el repositorio contiene provisionadores Terraform
para proveedores cloud que nunca fueron integrados de forma completa con los
inventarios: las variables de salida no alimentan los inventarios, el modo
`argocd_mode: managed` está documentado pero no implementado y la opción
`register_cluster` no existe en código.

Mantener esos archivos dentro del flujo activo genera la impresión de que cloud
está soportado cuando no lo está.

## Decisión

1. El diseño sigue siendo cloud agnostic: las aplicaciones no dependen de un
   proveedor y la plataforma puede evolucionar hacia otros entornos.
2. El alcance operativo soportado en esta versión se reduce a:
   * `local-lab` con Vagrant, single-node o multi-node;
   * `on-prem` por SSH o en modo localhost.
3. El contenido cloud existente se conserva como referencia histórica, pero no
   forma parte del flujo canónico y no recibe garantías de funcionamiento.
4. Las opciones no implementadas (`managed`, `register_cluster`) se eliminan de
   la documentación activa o se marcan explícitamente como no soportadas.

## Consecuencias

* El README y la guía de despliegue dejan de publicar comandos cloud.
* El workload de CI deja de validar Terraform cloud como parte del gate de la
  plataforma soportada.
* Una futura incorporación de cloud debe hacerse mediante un ADR nuevo que
  defina inventario, registro de cluster, credenciales y compuertas.

## Deuda conocida

Los tokens y PAT existentes se conservan durante esta intervención. La deuda
asociada se documenta en [security-debt.md](../docs/security-debt.md) y su
rotación queda fuera del alcance de este cambio.
