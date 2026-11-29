# Cloud Infrastructure (archivo histórico)

Este contenido se conserva únicamente como referencia histórica. No forma parte
del flujo soportado descrito en [ADR-0008](../../ADR/ADR-0008-supported-scope.md).

Los proveedores listados aquí nunca fueron integrados de forma completa con los
inventarios: las salidas de Terraform no alimentan Ansible, el modo
`argocd_mode: managed` no está implementado y `register_cluster` no existe en
código.

No usar estos archivos para desplegar. El alcance vigente es local-lab y on-prem.
