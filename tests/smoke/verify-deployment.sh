#!/usr/bin/env bash
# =============================================================================
# Enterprise Platform - single deployment convergence gate
# =============================================================================
# Verifies that every expected ArgoCD Application and ApplicationSet exists, is
# synchronized and is healthy. It also detects hard errors and stale objects.
# =============================================================================

set -euo pipefail

PROFILE=""
EXPECTED_APPS_FILE=""
EXPECTED_SETS_FILE=""
KUBECONFIG_PATH=""
TIMEOUT=1800
INTERVAL=10
REPORT_ONLY=false
ALLOW_DEGRADED=false
EXPECTED_REVISION=""
APP_NAMESPACE="${EP_APP_NAMESPACE:-apps-production}"
UNSCHEDULABLE_GRACE="${EP_UNSCHEDULABLE_GRACE:-120}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --profile)
            PROFILE="$2"
            shift 2
            ;;
        --expected-file)
            EXPECTED_APPS_FILE="$2"
            shift 2
            ;;
        --kubeconfig)
            KUBECONFIG_PATH="$2"
            shift 2
            ;;
        --timeout)
            TIMEOUT="$2"
            shift 2
            ;;
        --interval)
            INTERVAL="$2"
            shift 2
            ;;
        --report-only)
            REPORT_ONLY=true
            shift
            ;;
        --allow-degraded)
            ALLOW_DEGRADED=true
            shift
            ;;
        --expected-revision)
            EXPECTED_REVISION="$2"
            shift 2
            ;;
        *)
            echo "ERROR: unknown argument: $1" >&2
            echo "Usage: $0 [--profile <name>] [--expected-file <path>] [--kubeconfig <path>] [--timeout <sec>] [--interval <sec>] [--report-only] [--allow-degraded] [--expected-revision <sha>]" >&2
            exit 2
            ;;
    esac
done

CONTRACT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../expected-applications" && pwd -P)"

if [[ -n "$PROFILE" ]]; then
    EXPECTED_APPS_FILE="${CONTRACT_DIR}/${PROFILE}.apps"
    EXPECTED_SETS_FILE="${CONTRACT_DIR}/${PROFILE}.sets"
elif [[ -n "$EXPECTED_APPS_FILE" && -z "$EXPECTED_SETS_FILE" ]]; then
    EXPECTED_SETS_FILE="${EXPECTED_APPS_FILE%.apps}.sets"
fi
if [[ -z "$EXPECTED_APPS_FILE" ]]; then
    echo "ERROR: --profile or --expected-file is required" >&2
    exit 2
fi
if [[ ! -f "$EXPECTED_APPS_FILE" ]]; then
    echo "ERROR: contract not found: ${EXPECTED_APPS_FILE}" >&2
    exit 2
fi
if [[ -z "$EXPECTED_SETS_FILE" || ! -f "$EXPECTED_SETS_FILE" ]]; then
    echo "ERROR: ApplicationSet contract not found: ${EXPECTED_SETS_FILE:-none}" >&2
    exit 2
fi

KUBECTL=""
if [[ -n "${EP_KUBECTL:-}" ]]; then
    KUBECTL="$EP_KUBECTL"
else
    for candidate in /var/lib/rancher/rke2/bin/kubectl /usr/local/bin/kubectl /usr/bin/kubectl; do
        if [[ -x "$candidate" ]]; then
            KUBECTL="$candidate"
            break
        fi
    done
fi
if [[ -z "$KUBECTL" ]]; then
    if command -v kubectl >/dev/null 2>&1; then
        KUBECTL="$(command -v kubectl)"
    else
        echo "ERROR: kubectl not found" >&2
        exit 2
    fi
fi

KUBE_ARGS=()
if [[ -n "$KUBECONFIG_PATH" ]]; then
    KUBE_ARGS+=(--kubeconfig "$KUBECONFIG_PATH")
elif [[ -f /etc/rancher/rke2/rke2.yaml ]]; then
    KUBE_ARGS+=(--kubeconfig /etc/rancher/rke2/rke2.yaml)
fi

if ! "${KUBECTL}" "${KUBE_ARGS[@]}" get namespace gitops >/dev/null 2>&1; then
    echo "ERROR: cannot reach Kubernetes or 'gitops' namespace missing" >&2
    exit 2
fi

read_contract() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    while IFS= read -r entry || [[ -n "$entry" ]]; do
        case "$entry" in
            ''|'#'*) continue ;;
        esac
        echo "$entry"
    done < "$file"
}

EXPECTED_APPS=()
while IFS= read -r entry; do
    EXPECTED_APPS+=("$entry")
done < <(read_contract "$EXPECTED_APPS_FILE")

EXPECTED_SETS=()
while IFS= read -r entry; do
    EXPECTED_SETS+=("$entry")
done < <(read_contract "$EXPECTED_SETS_FILE")

declare -A APP_SYNC APP_HEALTH APP_OPERATION APP_CONDITIONS APP_DELETION APP_MESSAGES APP_REVISIONS SET_CONDITIONS
APP_UNEXPECTED=()

collect_state() {
    APP_SYNC=()
    APP_HEALTH=()
    APP_OPERATION=()
    APP_CONDITIONS=()
    APP_DELETION=()
    APP_MESSAGES=()
    APP_REVISIONS=()
    SET_CONDITIONS=()
    APP_UNEXPECTED=()

    local row name sync health operation deletion message conditions revision
    while IFS='|' read -r name sync health operation deletion message conditions revision; do
        [[ -z "$name" ]] && continue
        case "$name" in
            app-of-apps|app-of-platform) continue ;;
        esac
        APP_SYNC["$name"]="${sync:-Unknown}"
        APP_HEALTH["$name"]="${health:-Unknown}"
        APP_OPERATION["$name"]="${operation:-none}"
        APP_DELETION["$name"]="${deletion:-}"
        APP_MESSAGES["$name"]="${message:-}"
        APP_CONDITIONS["$name"]="${conditions:-}"
        APP_REVISIONS["$name"]="${revision:-}"
    done < <("${KUBECTL}" "${KUBE_ARGS[@]}" get applications -n gitops -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.status.sync.status}{"|"}{.status.health.status}{"|"}{.status.operationState.phase}{"|"}{.metadata.deletionTimestamp}{"|"}{.status.operationState.message}{"|"}{range .status.conditions[*]}{.type}{","}{end}{"|"}{.status.sync.revision}{","}{range .status.sync.revisions[*]}{.}{","}{end}{"\n"}{end}' 2>/dev/null)

    while IFS='|' read -r name conditions; do
        [[ -z "$name" ]] && continue
        SET_CONDITIONS["$name"]="${conditions:-}"
    done < <("${KUBECTL}" "${KUBE_ARGS[@]}" get applicationsets -n gitops -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{range .status.conditions[*]}{.type}{"="}{.status}{","}{end}{"\n"}{end}' 2>/dev/null)
}

evaluate_state() {
    MISSING_APPS=()
    UNHEALTHY_APPS=()
    HARD_ERRORS=()
    MISSING_SETS=()
    FAILED_SETS=()

    local name
    for name in "${EXPECTED_APPS[@]}"; do
        if [[ -z "${APP_SYNC[$name]:-}" ]]; then
            MISSING_APPS+=("$name")
            continue
        fi
        if [[ -n "${APP_DELETION[$name]:-}" ]]; then
            HARD_ERRORS+=("$name is Terminating")
        fi
        case ",${APP_CONDITIONS[$name]:-}," in
            *,ComparisonError,*) HARD_ERRORS+=("$name reports ${APP_CONDITIONS[$name]}") ;;
            *,SyncError,*)
                case "${APP_OPERATION[$name]:-none}" in
                    Running|Terminating|Succeeded) ;;
                    *) HARD_ERRORS+=("$name reports ${APP_CONDITIONS[$name]}") ;;
                esac
                ;;
        esac
        if [[ -n "$EXPECTED_REVISION" && "$name" != platform-* ]]; then
            case ",${APP_REVISIONS[$name]:-}," in
                *",${EXPECTED_REVISION},"*) ;;
                *) HARD_ERRORS+=("$name synced revision=${APP_REVISIONS[$name]:-none}, expected=${EXPECTED_REVISION}") ;;
            esac
        fi
        if [[ "${APP_SYNC[$name]}" != "Synced" || "${APP_HEALTH[$name]}" != "Healthy" ]]; then
            UNHEALTHY_APPS+=("$name (sync=${APP_SYNC[$name]}, health=${APP_HEALTH[$name]})")
        fi
    done

    for name in "${EXPECTED_SETS[@]}"; do
        if [[ -z "${SET_CONDITIONS[$name]+present}" ]]; then
            MISSING_SETS+=("$name")
            continue
        fi
        case "${SET_CONDITIONS[$name]}" in
            *ErrorOccurred=True*|*Error=True*) FAILED_SETS+=("$name (${SET_CONDITIONS[$name]})") ;;
        esac
    done

    if [[ ${#EXPECTED_APPS[@]} -gt 0 ]]; then
        local found
        for name in "${!APP_SYNC[@]}"; do
            found=false
            for expected in "${EXPECTED_APPS[@]}"; do
                [[ "$name" == "$expected" ]] && found=true && break
            done
            if [[ "$found" == "false" ]]; then
                APP_UNEXPECTED+=("$name")
                if [[ "${APP_SYNC[$name]}" != "Synced" || "${APP_HEALTH[$name]}" != "Healthy" ]]; then
                    UNHEALTHY_APPS+=("unexpected ${name} (sync=${APP_SYNC[$name]}, health=${APP_HEALTH[$name]})")
                fi
                case ",${APP_CONDITIONS[$name]:-}," in
                    *,ComparisonError,*) HARD_ERRORS+=("$name reports ${APP_CONDITIONS[$name]}") ;;
                    *,SyncError,*)
                        case "${APP_OPERATION[$name]:-none}" in
                            Running|Terminating|Succeeded) ;;
                            *) HARD_ERRORS+=("$name reports ${APP_CONDITIONS[$name]}") ;;
                        esac
                        ;;
                esac
            fi
        done
    fi
}

check_secret_prerequisites() {
    SECRET_ERRORS=()
    local app
    for app in "${EXPECTED_APPS[@]}"; do
        if [[ "$app" == "tenant-provisioning-production" ]]; then
            local token
            token="$("${KUBECTL}" "${KUBE_ARGS[@]}" get secret tenant-provisioning-secrets -n tenant-provisioning -o jsonpath='{.data.ARGOCD_TOKEN}' 2>/dev/null || true)"
            if [[ -z "$token" ]]; then
                SECRET_ERRORS+=("tenant-provisioning-secrets has no ARGOCD_TOKEN")
            elif [[ "$(printf '%s' "$token" | base64 -d 2>/dev/null)" == "CHANGE_ME" ]]; then
                SECRET_ERRORS+=("ARGOCD_TOKEN is still CHANGE_ME")
            fi
        fi
        if [[ "$app" == platform-production-*kube-prometheus-stack ]]; then
            if ! "${KUBECTL}" "${KUBE_ARGS[@]}" get secret grafana-admin -n platform-monitoring >/dev/null 2>&1; then
                SECRET_ERRORS+=("grafana-admin secret is missing in platform-monitoring")
            fi
        fi
    done
}

check_postgres_probe_spec() {
    PROBE_ERRORS=()
    local rows sts startup readiness liveness
    rows="$("${KUBECTL}" "${KUBE_ARGS[@]}" get statefulsets -A -l app.kubernetes.io/component=postgresql -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"|"}{.spec.template.spec.containers[?(@.name=="postgresql")].startupProbe.tcpSocket.port}{"|"}{.spec.template.spec.containers[?(@.name=="postgresql")].readinessProbe.tcpSocket.port}{"|"}{.spec.template.spec.containers[?(@.name=="postgresql")].livenessProbe.tcpSocket.port}{"\n"}{end}' 2>/dev/null || true)"
    while IFS='|' read -r sts startup readiness liveness; do
        [[ -z "$sts" ]] && continue
        if [[ "$startup" != "5432" || "$readiness" != "5432" || "$liveness" != "5432" ]]; then
            PROBE_ERRORS+=("$sts PostgreSQL probes are not TCP 5432")
        fi
    done <<< "$rows"
}

check_unschedulable_pods() {
    local name namespace phase reason message now elapsed
    now=$(date +%s)
    elapsed=$((now - START))
    if [[ "$REPORT_ONLY" != "true" ]] && (( elapsed < UNSCHEDULABLE_GRACE )); then
        return 0
    fi
    while IFS='|' read -r name namespace phase reason message; do
        [[ -z "$name" ]] && continue
        [[ "$phase" == "Pending" && "$reason" == "Unschedulable" ]] || continue
        HARD_ERRORS+=("pod ${namespace}/${name} is unschedulable: ${message:-${reason}}")
    done < <("${KUBECTL}" "${KUBE_ARGS[@]}" get pods -n "$APP_NAMESPACE" -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.metadata.namespace}{"|"}{.status.phase}{"|"}{range .status.conditions[?(@.type=="PodScheduled")]}{.reason}{"|"}{.message}{end}{"\n"}{end}' 2>/dev/null || true)
}

print_report() {
    local name
    echo "[verify-deployment] Application status:"
    for name in "${EXPECTED_APPS[@]}"; do
        printf "  %-58s sync=%-12s health=%-10s operation=%-12s revision=%.12s conditions=%s message=%s\n" \
            "$name" \
            "${APP_SYNC[$name]:-MISSING}" \
            "${APP_HEALTH[$name]:-MISSING}" \
            "${APP_OPERATION[$name]:-none}" \
            "${APP_REVISIONS[$name]:-none}" \
            "${APP_CONDITIONS[$name]:-none}" \
            "${APP_MESSAGES[$name]:-none}"
    done
    if [[ ${#APP_UNEXPECTED[@]} -gt 0 ]]; then
        echo "[verify-deployment] Unexpected Applications:"
        for name in "${APP_UNEXPECTED[@]}"; do
            printf "  %-58s sync=%-12s health=%-10s\n" "$name" "${APP_SYNC[$name]:-MISSING}" "${APP_HEALTH[$name]:-MISSING}"
        done
    fi
    if [[ ${#EXPECTED_SETS[@]} -gt 0 ]]; then
        echo "[verify-deployment] ApplicationSet status:"
        for name in "${EXPECTED_SETS[@]}"; do
            if [[ -n "${SET_CONDITIONS[$name]+present}" ]]; then
                printf "  %-58s %s\n" "$name" "${SET_CONDITIONS[$name]:-present}"
            else
                printf "  %-58s MISSING\n" "$name"
            fi
        done
    fi
}

print_failures() {
    local item
    for item in "${MISSING_APPS[@]:-}" "${UNHEALTHY_APPS[@]:-}" "${MISSING_SETS[@]:-}" "${FAILED_SETS[@]:-}" "${SECRET_ERRORS[@]:-}" "${PROBE_ERRORS[@]:-}" "${HARD_ERRORS[@]:-}"; do
        [[ -z "$item" ]] && continue
        echo "  - $item" >&2
    done
}

is_converged() {
    [[ ${#MISSING_APPS[@]} -eq 0 &&
       ${#UNHEALTHY_APPS[@]} -eq 0 &&
       ${#MISSING_SETS[@]} -eq 0 &&
       ${#FAILED_SETS[@]} -eq 0 &&
       ${#SECRET_ERRORS[@]} -eq 0 &&
       ${#PROBE_ERRORS[@]} -eq 0 &&
       ${#HARD_ERRORS[@]} -eq 0 ]]
}

START=$(date +%s)

while true; do
    collect_state
    evaluate_state
    check_secret_prerequisites
    check_postgres_probe_spec
    check_unschedulable_pods

    if [[ "$REPORT_ONLY" == "true" ]]; then
        print_report
        if is_converged; then
            echo "[verify-deployment] STATUS: OK"
            exit 0
        fi
        echo "[verify-deployment] STATUS: DEGRADED"
        print_failures
        if [[ "$ALLOW_DEGRADED" == "true" ]]; then
            exit 0
        fi
        exit 1
    fi

    if is_converged; then
        print_report
        echo "[verify-deployment] OK: expected state is present, synchronized and healthy"
        exit 0
    fi

    if [[ ${#HARD_ERRORS[@]} -gt 0 || ${#FAILED_SETS[@]} -gt 0 || ${#SECRET_ERRORS[@]} -gt 0 ]]; then
        echo "[verify-deployment] FAIL: unrecoverable condition detected" >&2
        print_failures
        exit 1
    fi

    NOW=$(date +%s)
    ELAPSED=$((NOW - START))
    if (( ELAPSED >= TIMEOUT )); then
        echo "[verify-deployment] FAIL: timeout (${TIMEOUT}s) expired" >&2
        print_report
        print_failures
        exit 1
    fi

    echo "[verify-deployment] ${ELAPSED}s: waiting for expected state..."
    sleep "$INTERVAL"
done
