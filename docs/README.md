# Enterprise Platform - Documentation

> All project knowledge lives here. If the team disappears, the platform must be maintainable by reading this documentation.

## Structure

```
docs/
├── context.md                          # Historical decision context
├── security-debt.md                    # Known security debt (not rotated)
├── deployment-guide.md                 # Complete deployment instructions
├── code-reference.md                   # Technical reference for all code
├── cd-contract.md                      # CI/CD contract for application images
├── environments-architecture.md        # Environment management rules
├── architecture/                       # Design documents (Phase 1)
│   ├── platform-architecture.md        # Vision and 7 principles
│   ├── app-repository-contract.md      # App repo boundary and registry contract
│   ├── capability-model.md             # 5 layers, 13 capabilities
│   ├── platform-topology.md            # Cluster and namespace design
│   ├── platform-constitution.md        # 15 governing principles
│   ├── repo-structure.md               # Repository organization rationale
│   ├── sprint1-foundation.md           # Sprint 1 scope and deliverables
│   ├── ep-002-k8s-distribution.md      # RKE2 selection criteria
│   ├── debian-vs-ubuntu.md             # OS comparison
│   ├── feedback.md                     # Project feedback
│   ├── final-blueprint.md              # 10 architectural views
│   └── bonus.md                        # Additional insights
├── runbooks/                           # Operational guides
│   ├── platform-deployment.md          # End-to-end deploy and success criteria
│   ├── day2-operations.md              # Common operations
│   ├── troubleshooting.md              # Problem diagnosis
│   ├── backup-restore.md               # Backup procedures
│   ├── scaling.md                      # Horizontal/vertical scaling
│   ├── monitoring.md                   # Monitoring and alerts
│   ├── urgent-fixes-checklist.md       # Urgent fix procedures
│   └── tenant-provisioning.md          # TPS / multi-tenant operations (ADR-0005)
├── tests/                              # Expected-state contracts
└── archive/                            # Historical documents, not supported
    ├── OLD_Architecture/               # Legacy Docker Compose setup
    ├── cloud/                          # Cloud Terraform and inventories
    └── legacy-gitops/                  # Removed app-of-apps bootstrap
```

## Key Documents

### For New Team Members
1. Start with the root [README](../README.md) for the supported flow
2. Read the [Deployment Guide](deployment-guide.md) to operate local-lab or on-prem
3. Review [Platform Topology](architecture/platform-topology.md) for ownership boundaries

### For Platform Engineers
1. [Deployment Guide](deployment-guide.md) - Complete deployment instructions
2. [Platform deployment runbook](runbooks/platform-deployment.md) - Step-by-step deploy and verifiable success criteria
3. [Code Reference](code-reference.md) - Technical reference
4. [Runbooks](runbooks/) - Operational procedures
5. [Architecture](architecture/) - Design decisions

### For Application Developers
1. [Deployment Guide - Add an application](deployment-guide.md#6-agregar-una-aplicación) - How to structure apps
2. [Environments Architecture](environments-architecture.md) - How environments work

## Architecture Decision Records

See [ADR/](../ADR/) for all architectural decisions:

| ADR | Decisión | Estado |
|-----|----------|--------|
| ADR-0001 | The Platform is the Product | Accepted |
| ADR-0002 | Cloud Native Platform | Accepted |
| ADR-0003 | Bootstrap First | Accepted |
| ADR-0004 | Cloud Agnostic | Accepted |
| ADR-0005 | Multi-tenant provisioning via GitOps (TPS + tenants repo) | Accepted |
| ADR-0006 | Evolution to Platform & Products architecture | Proposed |
| ADR-0007 | Canonical platform flow: install, repair, verify | Accepted |
| ADR-0008 | Supported scope: local-lab and on-prem | Accepted |
| ADR-0009 | Platform / app repository boundary | Accepted |

> Multi-tenant flow (ADR-0005): IUMI → Tenant Provisioning Service (TPS) → commit to `enterprise-platform-tenants` → Argo CD deploys per-tenant IUMBIT stacks. Source code of the TPS lives OUTSIDE this repo at `/home/pacs/TPS-BUILDS/tenant-provisioning-source/`; the chart here references the versioned image `nitesoftmx/tenant-provisioning`.

## Conventions

- Documentation is versioned with the code
- All decisions must be documented before implementation
- Runbooks follow the format: Purpose → Prerequisites → Steps → Verification → Rollback
