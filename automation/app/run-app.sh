#!/usr/bin/env bash
# =============================================================================
# Enterprise Platform - application lifecycle entrypoint
# =============================================================================
# The platform owns cluster infrastructure. This script owns the boundary
# between the platform registry and an independent application repository.
#
# Usage:
#   bash automation/app/run-app.sh preflight
#   bash automation/app/run-app.sh sync --app iumbit
#   bash automation/app/run-app.sh onboard --app iumbit --repo <git-url>
#   bash automation/app/run-app.sh onboard --app iumbit --apply
#   bash automation/app/run-app.sh deploy --app iumbit --apply
#   bash automation/app/run-app.sh verify --app iumbit
#   bash automation/app/run-app.sh status --app iumbit
#   bash automation/app/run-app.sh repair --app iumbit
#   bash automation/app/run-app.sh rollback --app iumbit --env dev --to <sha>
#   bash automation/app/run-app.sh offboard --app iumbit
#
# Environment overrides:
#   EP_KUBECTL, EP_KUBECONFIG, EP_GITOPS_NAMESPACE, EP_APP_PROJECT,
#   EP_REGISTRY_DIR, EP_APPS_DIR, EP_TIMEOUT, EP_INTERVAL
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd -P)"

REGISTRY_DIR="${EP_REGISTRY_DIR:-${PROJECT_ROOT}/applications/registry/apps}"
APPS_DIR="${EP_APPS_DIR:-${PROJECT_ROOT}/applications}"
GITOPS_NAMESPACE="${EP_GITOPS_NAMESPACE:-gitops}"
APP_PROJECT="${EP_APP_PROJECT:-enterprise-apps}"
DEFAULT_TIMEOUT="${EP_TIMEOUT:-600}"
DEFAULT_INTERVAL="${EP_INTERVAL:-5}"

KUBECTL="${EP_KUBECTL:-}"
KUBECONFIG_FILE="${EP_KUBECONFIG:-/etc/rancher/rke2/rke2.yaml}"
KUBE_ARGS=()

COMMAND=""
OPT_APP=""
OPT_ALL=false
OPT_APPLY=false
OPT_REPO=""
OPT_TARGET_REVISION=""
OPT_GITOPS_PATH=""
OPT_ENVS=""
OPT_ENV=""
OPT_TO=""
OPT_CONFIRM=""
OPT_REPO_USERNAME=""
OPT_REPO_PASSWORD="${EP_REPO_PASSWORD:-}"
OPT_REPO_SSH_KEY_FILE=""
OPT_TIMEOUT="$DEFAULT_TIMEOUT"
OPT_INTERVAL="$DEFAULT_INTERVAL"

die() {
    echo "[run-app.sh] ERROR: $*" >&2
    exit 2
}

warn() {
    echo "[run-app.sh] WARNING: $*" >&2
}

info() {
    echo "[run-app.sh] $*"
}

usage() {
    cat <<'EOF'
Enterprise Platform - application lifecycle entrypoint

Commands:
  preflight   Validate registry entries and local app repositories
  sync        Clone or fast-forward an app repository locally
  onboard     Write/update the platform registry entry, optionally apply it
  deploy      Sync the app repo and reconcile its ArgoCD Applications
  verify      Check app and environment Applications without mutating
  status      Report app and environment Application state
  repair      Clear stuck operations and force a fresh app sync
  rollback    Sync one environment to a previous revision
  offboard    Remove the registry entry, optionally deleting the app registration

Required selection:
  --app <name>        Application registry name
  --all               All registry entries (preflight/sync/verify/status/deploy/repair)

Onboarding options:
  --repo <url>        Git repository URL (required for a new entry)
  --target-revision   Git revision (default: preserve existing or main)
  --gitops-path       Path containing the app ApplicationSet (default: gitops)
  --envs <a,b,c>      Environments (default: preserve existing or discover locally)
  --apply             Apply the registration directly to the cluster
  --repo-username     ArgoCD repository username (private repositories)
  --repo-password     ArgoCD repository password (prefer EP_REPO_PASSWORD)
  --repo-ssh-key-file ArgoCD repository SSH private key (private repositories)

Deploy/repair options:
  --apply             Create the registration directly when it is absent

Rollback options:
  --env <name>        Environment Application to roll back
  --to <revision>     Git revision to sync once

Offboard options:
  --apply             Delete the app registration from the cluster
  --confirm <name>    Required with --apply; must equal --app

Common options:
  --timeout <sec>     Wait timeout (default: 600)
  --interval <sec>    Poll interval (default: 5)
  --kubeconfig <path> Kubeconfig used for cluster operations
  -h, --help          Show this help
EOF
}

is_valid_name() {
    [[ "$1" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]
}

registry_file_for() {
    echo "${REGISTRY_DIR}/$1.yaml"
}

registry_field() {
    local file="$1"
    local key="$2"
    sed -n "s/^${key}:[[:space:]]*//p" "$file" | head -n 1 |
        sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"
}

registry_envs() {
    local file="$1"
    sed -n '/^environments:[[:space:]]*$/,/^[^[:space:]-]/p' "$file" |
        sed -n 's/^[[:space:]]*-[[:space:]]*//p' |
        sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"
}

list_registry_files() {
    [[ -d "$REGISTRY_DIR" ]] || die "Registry directory not found: ${REGISTRY_DIR}"
    find "$REGISTRY_DIR" -maxdepth 1 -type f -name '*.yaml' -print | sort
}

validate_registry_file() {
    local file="$1"
    local name repo revision path
    local env
    local -a envs=()

    [[ -f "$file" ]] || die "Registry entry not found: ${file}"
    name="$(registry_field "$file" name)"
    repo="$(registry_field "$file" repoURL)"
    revision="$(registry_field "$file" targetRevision)"
    path="$(registry_field "$file" gitopsPath)"

    [[ -n "$name" ]] || die "Registry entry has no name: ${file}"
    is_valid_name "$name" || die "Invalid application name '${name}' in ${file}"
    [[ "$name" == "$(basename "$file" .yaml)" ]] || \
        die "Registry file name must match application name: ${file}"
    [[ "$repo" =~ ^(https://|ssh://|git@).+ ]] || die "Invalid repoURL in ${file}"
    [[ "$revision" =~ ^[A-Za-z0-9._/-]+$ ]] || die "Invalid targetRevision in ${file}"
    [[ -n "$path" && "$path" != /* && "$path" != *..* ]] || \
        die "Invalid gitopsPath in ${file}"

    mapfile -t envs < <(registry_envs "$file")
    [[ ${#envs[@]} -gt 0 ]] || die "Registry entry has no environments: ${file}"
    for env in "${envs[@]}"; do
        is_valid_name "$env" || die "Invalid environment '${env}' in ${file}"
    done
}

discover_envs() {
    local dir="$1"
    [[ -d "${dir}/environments" ]] || return 0
    find "${dir}/environments" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort
}

require_registry() {
    [[ -d "$REGISTRY_DIR" ]] || die "Registry directory not found: ${REGISTRY_DIR}"
}

select_apps() {
    local default_all="${1:-false}"
    local file name

    APPS=()
    if [[ -n "$OPT_APP" ]]; then
        is_valid_name "$OPT_APP" || die "Invalid application name: ${OPT_APP}"
        validate_registry_file "$(registry_file_for "$OPT_APP")"
        APPS=("$OPT_APP")
        return 0
    fi

    if [[ "$OPT_ALL" == "true" || "$default_all" == "true" ]]; then
        while IFS= read -r file; do
            [[ -n "$file" ]] || continue
            validate_registry_file "$file"
            name="$(registry_field "$file" name)"
            APPS+=("$name")
        done < <(list_registry_files)
        [[ ${#APPS[@]} -gt 0 ]] || die "No application registry entries found"
        return 0
    fi

    die "Specify --app <name> or --all"
}

configure_kubectl() {
    local candidate

    if [[ -z "$KUBECTL" ]]; then
        candidate="$(command -v kubectl 2>/dev/null || true)"
        if [[ -n "$candidate" ]]; then
            KUBECTL="$candidate"
        elif [[ -x /var/lib/rancher/rke2/bin/kubectl ]]; then
            KUBECTL=/var/lib/rancher/rke2/bin/kubectl
        fi
    fi

    KUBE_ARGS=()
    if [[ -n "$KUBECONFIG_FILE" && -f "$KUBECONFIG_FILE" ]]; then
        KUBE_ARGS=("--kubeconfig" "$KUBECONFIG_FILE")
    fi
}

k() {
    [[ -n "$KUBECTL" ]] || die "kubectl not found; set EP_KUBECTL or install RKE2"
    "$KUBECTL" "${KUBE_ARGS[@]}" "$@"
}

require_cluster() {
    configure_kubectl
    [[ -n "$KUBECTL" ]] || die "kubectl not found; set EP_KUBECTL or install RKE2"
    k get namespace "$GITOPS_NAMESPACE" >/dev/null 2>&1 || \
        die "Cannot reach cluster or namespace '${GITOPS_NAMESPACE}' is missing"
}

require_app_project() {
    k get appproject "$APP_PROJECT" -n "$GITOPS_NAMESPACE" >/dev/null 2>&1 || \
        die "AppProject '${APP_PROJECT}' is missing; run platform install first"
}

application_exists() {
    k get application "$1" -n "$GITOPS_NAMESPACE" >/dev/null 2>&1
}

sync_app() {
    local app="$1"
    local file repo revision dir
    local env
    local -a envs=()

    file="$(registry_file_for "$app")"
    validate_registry_file "$file"
    repo="$(registry_field "$file" repoURL)"
    revision="$(registry_field "$file" targetRevision)"
    dir="${APPS_DIR}/${app}"

    if [[ -e "$dir" && ! -d "${dir}/.git" ]]; then
        die "Path exists but is not a git repository: ${dir}"
    fi

    if [[ -d "${dir}/.git" ]]; then
        git -C "$dir" remote set-url origin "$repo"
        git -C "$dir" fetch --prune origin
        if git -C "$dir" show-ref --verify --quiet "refs/remotes/origin/${revision}"; then
            git -C "$dir" checkout "$revision"
            git -C "$dir" pull --ff-only origin "$revision"
        else
            git -C "$dir" checkout "$revision"
        fi
    else
        mkdir -p "$APPS_DIR"
        git clone "$repo" "$dir"
        if git -C "$dir" show-ref --verify --quiet "refs/remotes/origin/${revision}"; then
            git -C "$dir" checkout -B "$revision" "origin/${revision}"
        else
            git -C "$dir" checkout "$revision"
        fi
    fi

    [[ -f "${dir}/chart/Chart.yaml" ]] || die "App chart not found: ${dir}/chart/Chart.yaml"
    [[ -d "${dir}/$(registry_field "$file" gitopsPath)" ]] || \
        die "GitOps path not found in ${dir}: $(registry_field "$file" gitopsPath)"
    mapfile -t envs < <(registry_envs "$file")
    for env in "${envs[@]}"; do
        [[ -f "${dir}/environments/${env}/values.yaml" ]] || \
            die "Missing environment values: ${dir}/environments/${env}/values.yaml"
    done

    info "synced ${app} at $(git -C "$dir" rev-parse --short HEAD)"
}

write_registry() {
    local app="$1"
    local repo="$2"
    local revision="$3"
    local path="$4"
    shift 4
    local -a envs=("$@")
    local file tmp env

    file="$(registry_file_for "$app")"
    tmp="$(mktemp "${REGISTRY_DIR}/.${app}.yaml.XXXXXX")"

    {
        printf 'name: "%s"\n' "$app"
        printf 'repoURL: "%s"\n' "$repo"
        printf 'targetRevision: "%s"\n' "$revision"
        printf 'gitopsPath: "%s"\n' "$path"
        printf 'environments:\n'
        for env in "${envs[@]}"; do
            printf '  - "%s"\n' "$env"
        done
    } > "$tmp"

    if [[ -f "$file" ]] && cmp -s "$tmp" "$file"; then
        rm -f "$tmp"
        info "registry unchanged: ${file}"
    else
        mv "$tmp" "$file"
        info "registry written: ${file}"
    fi
}

ensure_repo_secret() {
    local app="$1"
    local repo="$2"
    local secret="argocd-repo-${app}"
    local -a args=(create secret generic "$secret" -n "$GITOPS_NAMESPACE"
        --from-literal=type=git
        --from-literal=url="$repo"
        --from-literal=name="$app"
        --from-literal=project="$APP_PROJECT")

    if [[ -n "$OPT_REPO_USERNAME" || -n "$OPT_REPO_PASSWORD" ]]; then
        [[ -n "$OPT_REPO_USERNAME" && -n "$OPT_REPO_PASSWORD" ]] || \
            die "--repo-username and --repo-password must be provided together"
        args+=(--from-literal=username="$OPT_REPO_USERNAME"
            --from-literal=password="$OPT_REPO_PASSWORD")
    elif [[ -n "$OPT_REPO_SSH_KEY_FILE" ]]; then
        [[ -f "$OPT_REPO_SSH_KEY_FILE" ]] || die "SSH key not found: $OPT_REPO_SSH_KEY_FILE"
        args+=(--from-literal=sshPrivateKey="$(<"$OPT_REPO_SSH_KEY_FILE")")
    else
        return 0
    fi

    k "${args[@]}" --dry-run=client -o yaml | k apply -f -
    k label secret "$secret" -n "$GITOPS_NAMESPACE" \
        argocd.argoproj.io/secret-type=repository --overwrite >/dev/null
    info "ArgoCD repository secret reconciled: ${secret}"
}

apply_app_registration() {
    local app="$1"
    local file repo revision path
    local env

    file="$(registry_file_for "$app")"
    validate_registry_file "$file"
    repo="$(registry_field "$file" repoURL)"
    revision="$(registry_field "$file" targetRevision)"
    path="$(registry_field "$file" gitopsPath)"

    cat <<EOF | k apply -f -
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: app-${app}
  namespace: ${GITOPS_NAMESPACE}
  labels:
    app.kubernetes.io/part-of: enterprise-apps
    app.kubernetes.io/name: ${app}
    app.kubernetes.io/component: onboarding
    platform.enterprise/managed-by: app-onboarding
spec:
  project: ${APP_PROJECT}
  source:
    repoURL: "${repo}"
    targetRevision: "${revision}"
    path: "${path}"
    directory:
      recurse: true
  destination:
    server: https://kubernetes.default.svc
    namespace: ${GITOPS_NAMESPACE}
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    retry:
      limit: 10
      backoff:
        duration: 5s
        factor: 2
        maxDuration: 10m
    syncOptions:
      - CreateNamespace=true
      - ServerSideApply=true
      - TimeoutSeconds=300
EOF
    info "app registration applied: app-${app}"
}

wait_for_application_exists() {
    local name="$1"
    local timeout="${2:-120}"
    local deadline=$((SECONDS + timeout))

    while (( SECONDS < deadline )); do
        if application_exists "$name"; then
            return 0
        fi
        sleep "$OPT_INTERVAL"
    done
    die "Timed out waiting for Application ${name} to exist"
}

wait_for_application() {
    local name="$1"
    local deadline=$((SECONDS + OPT_TIMEOUT))
    local sync="" health="" phase=""

    info "waiting for ${name} (timeout ${OPT_TIMEOUT}s)"
    while (( SECONDS < deadline )); do
        if application_exists "$name"; then
            sync="$(k get application "$name" -n "$GITOPS_NAMESPACE" \
                -o jsonpath='{.status.sync.status}' 2>/dev/null || true)"
            health="$(k get application "$name" -n "$GITOPS_NAMESPACE" \
                -o jsonpath='{.status.health.status}' 2>/dev/null || true)"
            phase="$(k get application "$name" -n "$GITOPS_NAMESPACE" \
                -o jsonpath='{.status.operationState.phase}' 2>/dev/null || true)"
            info "${name}: sync=${sync:-unknown} health=${health:-unknown} phase=${phase:-none}"
            if [[ "$sync" == "Synced" && "$health" == "Healthy" ]]; then
                return 0
            fi
        else
            info "${name}: not created yet"
        fi
        sleep "$OPT_INTERVAL"
    done

    warn "timed out waiting for ${name}; last state sync=${sync:-unknown} health=${health:-unknown} phase=${phase:-none}"
    return 1
}

clear_operation() {
    local name="$1"
    local phase operation

    application_exists "$name" || return 0
    phase="$(k get application "$name" -n "$GITOPS_NAMESPACE" \
        -o jsonpath='{.status.operationState.phase}' 2>/dev/null || true)"

    case "$phase" in
        Running|Terminating)
            info "clearing ${phase} operation for ${name}"
            k patch application "$name" -n "$GITOPS_NAMESPACE" --type=json \
                -p='[{"op":"remove","path":"/operation"}]' >/dev/null 2>&1 || true
            for _ in $(seq 1 30); do
                operation="$(k get application "$name" -n "$GITOPS_NAMESPACE" \
                    -o jsonpath='{.operation}' 2>/dev/null || true)"
                [[ -z "$operation" ]] && break
                sleep 2
            done
            ;;
    esac
}

trigger_sync() {
    local name="$1"
    local revision="${2:-}"
    local patch

    application_exists "$name" || die "Application not found: ${name}"
    k annotate application "$name" -n "$GITOPS_NAMESPACE" \
        argocd.argoproj.io/refresh=normal --overwrite >/dev/null 2>&1 || \
        die "Cannot annotate Application ${name}"

    if [[ -n "$revision" ]]; then
        patch="{\"operation\":{\"sync\":{\"revision\":\"${revision}\",\"prune\":false,\"dryRun\":false}}}"
    else
        patch='{"operation":{"sync":{"prune":false,"dryRun":false}}}'
    fi

    k patch application "$name" -n "$GITOPS_NAMESPACE" --type=merge \
        -p "$patch" >/dev/null || die "Cannot trigger sync for ${name}"
    info "sync requested: ${name}"
}

app_application_name() {
    echo "app-$1"
}

env_application_name() {
    echo "$1-$2"
}

onboard_app() {
    local app="$1"
    local file repo revision path
    local -a envs=()
    local env

    file="$(registry_file_for "$app")"
    repo="$OPT_REPO"
    revision="$OPT_TARGET_REVISION"
    path="$OPT_GITOPS_PATH"

    if [[ -f "$file" ]]; then
        [[ -n "$repo" ]] || repo="$(registry_field "$file" repoURL)"
        [[ -n "$revision" ]] || revision="$(registry_field "$file" targetRevision)"
        [[ -n "$path" ]] || path="$(registry_field "$file" gitopsPath)"
        if [[ -z "$OPT_ENVS" ]]; then
            mapfile -t envs < <(registry_envs "$file")
        fi
    fi

    [[ -n "$repo" ]] || die "--repo is required for a new registry entry"
    [[ "$repo" =~ ^(https://|ssh://|git@).+ ]] || die "Invalid --repo URL: ${repo}"
    [[ -n "$revision" ]] || revision="main"
    [[ -n "$path" ]] || path="gitops"
    [[ "$revision" =~ ^[A-Za-z0-9._/-]+$ ]] || die "Invalid target revision: ${revision}"
    [[ "$path" != /* && "$path" != *..* ]] || die "Invalid gitops path: ${path}"

    if [[ -n "$OPT_ENVS" ]]; then
        local -a requested_envs=()
        local cleaned=""
        IFS=',' read -r -a requested_envs <<< "$OPT_ENVS"
        for env in "${requested_envs[@]}"; do
            cleaned="${env//[[:space:]]/}"
            is_valid_name "$cleaned" || die "Invalid environment: ${env}"
            envs+=("$cleaned")
        done
    fi
    if [[ ${#envs[@]} -eq 0 ]]; then
        mapfile -t envs < <(discover_envs "${APPS_DIR}/${app}")
    fi
    [[ ${#envs[@]} -gt 0 ]] || \
        die "No environments found; pass --envs dev,qa,prod or sync the app repository first"

    for env in "${envs[@]}"; do
        [[ -n "$env" ]] || die "Empty environment in --envs"
        is_valid_name "$env" || die "Invalid environment: ${env}"
    done

    write_registry "$app" "$repo" "$revision" "$path" "${envs[@]}"
    validate_registry_file "$file"

    if [[ "$OPT_APPLY" == "true" ]]; then
        require_cluster
        require_app_project
        ensure_repo_secret "$app" "$repo"
        apply_app_registration "$app"
    fi
}

deploy_app() {
    local app="$1"
    local file env name
    local -a envs=()

    file="$(registry_file_for "$app")"
    validate_registry_file "$file"
    sync_app "$app"

    require_cluster
    require_app_project

    if ! application_exists "$(app_application_name "$app")"; then
        if [[ "$OPT_APPLY" == "true" ]]; then
            ensure_repo_secret "$app" "$(registry_field "$file" repoURL)"
            apply_app_registration "$app"
        else
            die "Application $(app_application_name "$app") is not registered; run onboard --apply or commit/push the registry"
        fi
    fi

    clear_operation "$(app_application_name "$app")"
    trigger_sync "$(app_application_name "$app")"
    wait_for_application "$(app_application_name "$app")" || \
        die "Timed out reconciling $(app_application_name "$app")"

    mapfile -t envs < <(registry_envs "$file")
    for env in "${envs[@]}"; do
        name="$(env_application_name "$app" "$env")"
        wait_for_application_exists "$name" 180
        clear_operation "$name"
        trigger_sync "$name"
        wait_for_application "$name" || die "Timed out reconciling ${name}"
    done
    info "deploy complete: ${app}"
}

verify_app() {
    local app="$1"
    local file env name namespace
    local -a envs=()
    local rc=0
    local sync health phase

    file="$(registry_file_for "$app")"
    validate_registry_file "$file"
    require_cluster
    require_app_project

    if ! application_exists "$(app_application_name "$app")"; then
        warn "missing app registration: $(app_application_name "$app")"
        return 1
    fi

    sync="$(k get application "$(app_application_name "$app")" -n "$GITOPS_NAMESPACE" \
        -o jsonpath='{.status.sync.status}' 2>/dev/null || true)"
    health="$(k get application "$(app_application_name "$app")" -n "$GITOPS_NAMESPACE" \
        -o jsonpath='{.status.health.status}' 2>/dev/null || true)"
    phase="$(k get application "$(app_application_name "$app")" -n "$GITOPS_NAMESPACE" \
        -o jsonpath='{.status.operationState.phase}' 2>/dev/null || true)"
    info "$(app_application_name "$app"): sync=${sync:-missing} health=${health:-missing} phase=${phase:-none}"
    [[ "$sync" == "Synced" && "$health" == "Healthy" ]] || rc=1

    mapfile -t envs < <(registry_envs "$file")
    for env in "${envs[@]}"; do
        name="$(env_application_name "$app" "$env")"
        if ! application_exists "$name"; then
            warn "missing environment Application: ${name}"
            rc=1
            continue
        fi
        sync="$(k get application "$name" -n "$GITOPS_NAMESPACE" \
            -o jsonpath='{.status.sync.status}' 2>/dev/null || true)"
        health="$(k get application "$name" -n "$GITOPS_NAMESPACE" \
            -o jsonpath='{.status.health.status}' 2>/dev/null || true)"
        phase="$(k get application "$name" -n "$GITOPS_NAMESPACE" \
            -o jsonpath='{.status.operationState.phase}' 2>/dev/null || true)"
        info "${name}: sync=${sync:-missing} health=${health:-missing} phase=${phase:-none}"
        [[ "$sync" == "Synced" && "$health" == "Healthy" ]] || rc=1

        namespace="apps-${app}-${env}"
        if ! k get namespace "$namespace" >/dev/null 2>&1; then
            warn "missing namespace: ${namespace}"
            rc=1
        fi
    done

    return "$rc"
}

status_app() {
    local app="$1"
    local file name
    local -a envs=()

    file="$(registry_file_for "$app")"
    validate_registry_file "$file"
    require_cluster

    echo "== ${app} =="
    if application_exists "$(app_application_name "$app")"; then
        k get application "$(app_application_name "$app")" -n "$GITOPS_NAMESPACE" \
            -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REVISION:.status.sync.revision'
    else
        echo "$(app_application_name "$app")  MISSING"
    fi

    mapfile -t envs < <(registry_envs "$file")
    for env in "${envs[@]}"; do
        name="$(env_application_name "$app" "$env")"
        if application_exists "$name"; then
            k get application "$name" -n "$GITOPS_NAMESPACE" \
                -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REVISION:.status.sync.revision'
        else
            echo "${name}  MISSING"
        fi
        if k get namespace "apps-${app}-${env}" >/dev/null 2>&1; then
            echo "namespace apps-${app}-${env}  present"
        else
            echo "namespace apps-${app}-${env}  missing"
        fi
    done
}

repair_app() {
    local app="$1"
    local file env name
    local -a envs=()

    file="$(registry_file_for "$app")"
    validate_registry_file "$file"
    require_cluster
    require_app_project

    name="$(app_application_name "$app")"
    application_exists "$name" || die "Application not found: ${name}"
    clear_operation "$name"
    k annotate application "$name" -n "$GITOPS_NAMESPACE" \
        argocd.argoproj.io/refresh=hard --overwrite >/dev/null 2>&1 || true
    trigger_sync "$name"
    wait_for_application "$name" || die "Timed out repairing ${name}"

    mapfile -t envs < <(registry_envs "$file")
    for env in "${envs[@]}"; do
        name="$(env_application_name "$app" "$env")"
        wait_for_application_exists "$name" 180
        clear_operation "$name"
        k annotate application "$name" -n "$GITOPS_NAMESPACE" \
            argocd.argoproj.io/refresh=hard --overwrite >/dev/null 2>&1 || true
        trigger_sync "$name"
        wait_for_application "$name" || die "Timed out repairing ${name}"
    done
    info "repair complete: ${app}"
}

rollback_app() {
    local app="$1"
    local name automated rc=0

    [[ -n "$OPT_ENV" ]] || die "rollback requires --env <name>"
    [[ -n "$OPT_TO" ]] || die "rollback requires --to <revision>"
    [[ "$OPT_TO" =~ ^[A-Za-z0-9._/-]+$ ]] || die "Invalid rollback revision: ${OPT_TO}"

    validate_registry_file "$(registry_file_for "$app")"
    if ! registry_envs "$(registry_file_for "$app")" | grep -qx "$OPT_ENV"; then
        die "Environment '${OPT_ENV}' is not registered for ${app}"
    fi

    require_cluster
    require_app_project
    name="$(env_application_name "$app" "$OPT_ENV")"
    application_exists "$name" || die "Application not found: ${name}"

    automated="$(k get application "$name" -n "$GITOPS_NAMESPACE" \
        -o jsonpath='{.spec.syncPolicy.automated}' 2>/dev/null || true)"
    if [[ -n "$automated" ]]; then
        k patch application "$name" -n "$GITOPS_NAMESPACE" --type=json \
            -p='[{"op":"remove","path":"/spec/syncPolicy/automated"}]' >/dev/null
        info "temporarily disabled automated sync for ${name}"
    fi

    clear_operation "$name"
    trigger_sync "$name" "$OPT_TO"
    if ! wait_for_application "$name"; then
        rc=1
    fi

    if [[ -n "$automated" ]]; then
        k patch application "$name" -n "$GITOPS_NAMESPACE" --type=merge \
            -p "{\"spec\":{\"syncPolicy\":{\"automated\":${automated}}}}" >/dev/null
        info "restored automated sync for ${name}"
    fi
    return "$rc"
}

offboard_app() {
    local app="$1"
    local file name

    file="$(registry_file_for "$app")"
    validate_registry_file "$file"
    name="$(app_application_name "$app")"

    if [[ "$OPT_APPLY" == "true" ]]; then
        [[ "$OPT_CONFIRM" == "$app" ]] || \
            die "offboard --apply requires --confirm ${app}"
        require_cluster
        warn "deleting ${name}; app-owned Applications and workloads may be pruned"
        k delete application "$name" -n "$GITOPS_NAMESPACE" --ignore-not-found=true
    fi

    rm -f "$file"
    info "registry entry removed: ${file}"
}

preflight() {
    local file app name
    local -a seen=()
    local dir

    configure_kubectl
    command -v git >/dev/null 2>&1 || die "git not found"
    command -v sed >/dev/null 2>&1 || die "sed not found"
    command -v find >/dev/null 2>&1 || die "find not found"

    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        validate_registry_file "$file"
        app="$(registry_field "$file" name)"
        for name in "${seen[@]}"; do
            [[ "$name" != "$app" ]] || die "Duplicate application name: ${app}"
        done
        seen+=("$app")

        dir="${APPS_DIR}/${app}"
        if [[ -d "$dir" ]]; then
            [[ -f "${dir}/chart/Chart.yaml" ]] || die "Missing chart: ${dir}/chart/Chart.yaml"
            [[ -d "${dir}/$(registry_field "$file" gitopsPath)" ]] || \
                die "Missing gitops path: ${dir}/$(registry_field "$file" gitopsPath)"
        else
            warn "app repository not cloned yet: ${dir}"
        fi
    done < <(list_registry_files)

    if [[ -n "$KUBECTL" ]]; then
        info "kubectl: ${KUBECTL}"
    else
        warn "kubectl not found; cluster commands will fail until RKE2 is installed"
    fi
    info "preflight OK: ${#seen[@]} registry entr(y/ies)"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app)
            [[ $# -ge 2 ]] || die "--app requires a value"
            OPT_APP="$2"
            shift 2
            ;;
        --all)
            OPT_ALL=true
            shift
            ;;
        --apply)
            OPT_APPLY=true
            shift
            ;;
        --repo)
            [[ $# -ge 2 ]] || die "--repo requires a value"
            OPT_REPO="$2"
            shift 2
            ;;
        --target-revision)
            [[ $# -ge 2 ]] || die "--target-revision requires a value"
            OPT_TARGET_REVISION="$2"
            shift 2
            ;;
        --gitops-path)
            [[ $# -ge 2 ]] || die "--gitops-path requires a value"
            OPT_GITOPS_PATH="$2"
            shift 2
            ;;
        --envs)
            [[ $# -ge 2 ]] || die "--envs requires a value"
            OPT_ENVS="$2"
            shift 2
            ;;
        --env)
            [[ $# -ge 2 ]] || die "--env requires a value"
            OPT_ENV="$2"
            shift 2
            ;;
        --to)
            [[ $# -ge 2 ]] || die "--to requires a value"
            OPT_TO="$2"
            shift 2
            ;;
        --confirm)
            [[ $# -ge 2 ]] || die "--confirm requires a value"
            OPT_CONFIRM="$2"
            shift 2
            ;;
        --repo-username)
            [[ $# -ge 2 ]] || die "--repo-username requires a value"
            OPT_REPO_USERNAME="$2"
            shift 2
            ;;
        --repo-password)
            [[ $# -ge 2 ]] || die "--repo-password requires a value"
            OPT_REPO_PASSWORD="$2"
            shift 2
            ;;
        --repo-ssh-key-file)
            [[ $# -ge 2 ]] || die "--repo-ssh-key-file requires a value"
            OPT_REPO_SSH_KEY_FILE="$2"
            shift 2
            ;;
        --timeout)
            [[ $# -ge 2 ]] || die "--timeout requires a value"
            OPT_TIMEOUT="$2"
            shift 2
            ;;
        --interval)
            [[ $# -ge 2 ]] || die "--interval requires a value"
            OPT_INTERVAL="$2"
            shift 2
            ;;
        --kubeconfig)
            [[ $# -ge 2 ]] || die "--kubeconfig requires a value"
            KUBECONFIG_FILE="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            die "Unknown option: $1"
            ;;
        *)
            [[ -z "$COMMAND" ]] || die "Unexpected argument: $1"
            COMMAND="$1"
            shift
            ;;
    esac
done

[[ -n "$COMMAND" ]] || { usage; exit 2; }
[[ "$OPT_TIMEOUT" =~ ^[0-9]+$ ]] || die "--timeout must be an integer"
[[ "$OPT_INTERVAL" =~ ^[0-9]+$ ]] || die "--interval must be an integer"
require_registry

case "$COMMAND" in
    preflight)
        preflight
        ;;
    sync)
        select_apps true
        for app in "${APPS[@]}"; do
            sync_app "$app"
        done
        ;;
    onboard)
        [[ -n "$OPT_APP" ]] || die "onboard requires --app <name>"
        is_valid_name "$OPT_APP" || die "Invalid application name: ${OPT_APP}"
        onboard_app "$OPT_APP"
        ;;
    deploy)
        select_apps false
        for app in "${APPS[@]}"; do
            deploy_app "$app"
        done
        ;;
    verify)
        select_apps true
        rc=0
        for app in "${APPS[@]}"; do
            if ! verify_app "$app"; then
                rc=1
            fi
        done
        exit "$rc"
        ;;
    status)
        select_apps true
        for app in "${APPS[@]}"; do
            status_app "$app"
        done
        ;;
    repair)
        select_apps false
        for app in "${APPS[@]}"; do
            repair_app "$app"
        done
        ;;
    rollback)
        [[ -n "$OPT_APP" ]] || die "rollback requires --app <name>"
        is_valid_name "$OPT_APP" || die "Invalid application name: ${OPT_APP}"
        rollback_app "$OPT_APP"
        ;;
    offboard)
        [[ -n "$OPT_APP" ]] || die "offboard requires --app <name>"
        is_valid_name "$OPT_APP" || die "Invalid application name: ${OPT_APP}"
        offboard_app "$OPT_APP"
        ;;
    help|-h|--help)
        usage
        ;;
    *)
        usage
        die "Unknown command: ${COMMAND}"
        ;;
esac
