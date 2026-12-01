#!/bin/bash
# =============================================================================
# Enterprise Platform - canonical operator entrypoint
# =============================================================================
# Usage:
#   ./automation/ansible/run-ansible.sh preflight  --profile local-lab
#   ./automation/ansible/run-ansible.sh install    --profile local-lab
#   ./automation/ansible/run-ansible.sh repair     --profile onprem-local
#   ./automation/ansible/run-ansible.sh verify     --profile local-lab
#   ./automation/ansible/run-ansible.sh status     --profile local-lab
#
# Legacy direct playbook invocations remain accepted for compatibility.
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd -P)"
export ANSIBLE_CONFIG="${SCRIPT_DIR}/ansible.cfg"

TMP_INV_DIR=""
TMP_KEY_DIR=""

cleanup() {
    if [[ -n "${TMP_INV_DIR}" && -d "${TMP_INV_DIR}" ]]; then
        rm -rf "${TMP_INV_DIR}"
    fi
    if [[ -n "${TMP_KEY_DIR}" && -d "${TMP_KEY_DIR}" ]]; then
        rm -rf "${TMP_KEY_DIR}"
    fi
}
trap cleanup EXIT

usage() {
    cat <<'EOF'
Enterprise Platform - canonical operator entrypoint

Commands:
  preflight   Validate profile, inventory, contracts and app_vars without mutating
  install     Full bootstrap: OS, RKE2, ArgoCD and GitOps state
  repair      Reconcile GitOps state on an already deployed cluster
  verify      Run the single convergence gate without mutating
  status      Report current Application state without mutating

Profiles:
  local-lab     dev-local with local-lab/hosts.yml
  onprem-ssh    production with onprem/hosts.yml
  onprem-local  production with onprem/hosts-local.yml

Common options:
  --workers           Use multi-node inventory where supported
  --app <name>        Limit repair to one business application
  --hard-refresh      Force ArgoCD hard refresh during repair
  --timeout <sec>     Verify timeout
  --interval <sec>    Verify poll interval
  --kubeconfig <p>    Kubeconfig used by verify/status
  -i <inventory>      Override the profile inventory
  -e, --extra-vars    Pass additional Ansible variables
EOF
}

die() {
    echo "[run-ansible.sh] ERROR: $*" >&2
    exit 2
}

warn() {
    echo "[run-ansible.sh] WARNING: $*" >&2
}

needs_ssh_fix() {
    [[ "$(uname -r)" == *"microsoft"* ]] && [[ "$PROJECT_ROOT" == /mnt/c/* ]]
}

fix_ssh_keys() {
    local tmp_key_dir="/tmp/enterprise-platform-ssh"
    mkdir -m 700 -p "$tmp_key_dir"
    TMP_KEY_DIR="$tmp_key_dir"

    local vagrant_dir="${PROJECT_ROOT}/infrastructure/local-lab/vagrant"
    [[ -d "${vagrant_dir}/.vagrant/machines" ]] || die "Vagrant machines not found at ${vagrant_dir}/.vagrant/machines/"

    local resolved_vagrant_dir
    resolved_vagrant_dir="$(cd "$vagrant_dir" && pwd -P)"
    find "${resolved_vagrant_dir}/.vagrant/machines" -name "private_key" -print0 |
        while IFS= read -r -d '' key; do
            local machine
            machine="$(basename "$(dirname "$(dirname "$key")")")"
            local tmp_key="${tmp_key_dir}/${machine}"
            cp "$key" "$tmp_key"
            chmod 600 "$tmp_key"
        done
}

create_fixed_inventory() {
    local original_inventory="$1"
    local tmp_inv_dir="$2"
    local tmp_key_dir="/tmp/enterprise-platform-ssh"

    sed \
        -e "s|ansible_ssh_private_key_file: .*\.vagrant/machines/ep-master-01/.*/private_key|ansible_ssh_private_key_file: ${tmp_key_dir}/ep-master-01|g" \
        -e "s|ansible_ssh_private_key_file: .*\.vagrant/machines/ep-worker-01/.*/private_key|ansible_ssh_private_key_file: ${tmp_key_dir}/ep-worker-01|g" \
        -e "s|ansible_ssh_private_key_file: .*\.vagrant/machines/ep-worker-02/.*/private_key|ansible_ssh_private_key_file: ${tmp_key_dir}/ep-worker-02|g" \
        "$original_inventory" > "${tmp_inv_dir}/hosts.yml"

    if [[ -d "${SCRIPT_DIR}/playbooks/group_vars" ]]; then
        cp -r "${SCRIPT_DIR}/playbooks/group_vars" "${tmp_inv_dir}/"
    fi
    if [[ -d "${SCRIPT_DIR}/host_vars" ]]; then
        cp -r "${SCRIPT_DIR}/host_vars" "${tmp_inv_dir}/"
    fi

    echo "${tmp_inv_dir}/hosts.yml"
}

resolve_inventory() {
    local inventory="$1"
    if [[ "$inventory" != /* ]]; then
        echo "${SCRIPT_DIR}/${inventory}"
    else
        echo "$inventory"
    fi
}

preflight_checks() {
    command -v ansible-playbook >/dev/null 2>&1 || die "ansible-playbook not found"
    command -v git >/dev/null 2>&1 || die "git not found"

    local inventory_path
    inventory_path="$(resolve_inventory "$INVENTORY_FILE")"
    [[ -f "$inventory_path" ]] || die "Inventory not found: ${inventory_path}"

    local contract="${PROJECT_ROOT}/tests/expected-applications/${PROFILE}.apps"
    [[ -f "$contract" ]] || die "Expected-application contract not found: ${contract}"

    local app_vars_file
    local business_app
    local app
    while IFS= read -r app || [[ -n "$app" ]]; do
        case "$app" in
            ''|'#'*|platform-*) continue ;;
        esac
        business_app="${app%-${TARGET_ENV}}"
        [[ -d "${PROJECT_ROOT}/applications/${business_app}" ]] || \
            die "Contract references missing application directory: ${business_app}"
        app_vars_file="${PROJECT_ROOT}/applications/${business_app}/app_vars/${app}.yml"
        if [[ ! -f "$app_vars_file" ]]; then
            die "Missing app_vars for ${app}: ${app_vars_file}. Copy ${PROJECT_ROOT}/tools/templates/app-vars/${app}.yml.example and fill the values"
        fi
    done < "$contract"

    if [[ ! -f "${SCRIPT_DIR}/playbooks/group_vars/secrets.yml" ]]; then
        warn "secrets.yml is absent; Ansible defaults will be used"
    fi

    echo "[run-ansible.sh] PREFLIGHT OK profile=${PROFILE} environment=${TARGET_ENV} inventory=${INVENTORY_FILE}"
    echo "[run-ansible.sh] Token rotation is intentionally out of scope; see docs/security-debt.md"
}

if [[ $# -eq 0 ]]; then
    usage
    exit 2
fi

COMMAND=""
case "$1" in
    preflight|install|repair|verify|status)
        COMMAND="$1"
        shift
        ;;
    help|-h|--help)
        usage
        exit 0
        ;;
    *)
        COMMAND="legacy"
        ;;
esac

PROFILE=""
INVENTORY_FILE=""
TARGET_ENV=""
USE_WORKERS=false
VERIFY_ARGS=()
EXTRA_ARGS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -i|--inventory|--inventory-file)
            INVENTORY_FILE="$2"
            shift 2
            ;;
        --profile)
            PROFILE="$2"
            shift 2
            ;;
        --profile=*)
            PROFILE="${1#*=}"
            shift
            ;;
        --workers)
            USE_WORKERS=true
            shift
            ;;
        --verify)
            EXTRA_ARGS+=("--verify-placeholder")
            shift
            ;;
        --app)
            EXTRA_ARGS+=("--extra-vars" "repair_app=$2")
            shift 2
            ;;
        --hard-refresh)
            EXTRA_ARGS+=("--extra-vars" "repair_hard_refresh=true")
            shift
            ;;
        --timeout|--interval|--kubeconfig)
            VERIFY_ARGS+=("$1" "$2")
            shift 2
            ;;
        -e|--extra-vars)
            EXTRA_ARGS+=("$1" "$2")
            shift 2
            ;;
        --)
            shift
            EXTRA_ARGS+=("$@")
            break
            ;;
        *)
            EXTRA_ARGS+=("$1")
            shift
            ;;
    esac
done

if [[ -z "$PROFILE" && "$COMMAND" != "legacy" ]]; then
    die "--profile is required for ${COMMAND}"
fi

case "$PROFILE" in
    local-lab)
        TARGET_ENV="dev-local"
        if [[ -z "$INVENTORY_FILE" ]]; then
            INVENTORY_FILE="inventory/local-lab/hosts.yml"
            if [[ "$USE_WORKERS" == "true" ]]; then
                INVENTORY_FILE="inventory/local-lab/hosts-multi.yml"
            fi
        fi
        ;;
    onprem-ssh)
        TARGET_ENV="production"
        if [[ -z "$INVENTORY_FILE" ]]; then
            INVENTORY_FILE="inventory/onprem/hosts.yml"
            if [[ "$USE_WORKERS" == "true" ]]; then
                INVENTORY_FILE="inventory/onprem/hosts-workers.yml"
            fi
        fi
        ;;
    onprem-local)
        TARGET_ENV="production"
        if [[ -z "$INVENTORY_FILE" ]]; then
            INVENTORY_FILE="inventory/onprem/hosts-local.yml"
        fi
        if [[ "$USE_WORKERS" == "true" ]]; then
            warn "--workers is not applicable to onprem-local"
        fi
        ;;
    "")
        ;;
    *)
        die "Unsupported profile: ${PROFILE}"
        ;;
esac

VERIFY_REVISION_ARGS=()
if DEPLOY_REVISION="$(git -C "$PROJECT_ROOT" rev-parse HEAD 2>/dev/null)"; then
    VERIFY_REVISION_ARGS+=("--expected-revision" "$DEPLOY_REVISION")
fi

if [[ "$COMMAND" == "status" ]]; then
    VERIFY_ARGS+=("--report-only" "--allow-degraded")
    COMMAND="verify"
fi

if [[ "$COMMAND" == "verify" ]]; then
    exec bash "${PROJECT_ROOT}/tests/smoke/verify-deployment.sh" \
        --profile "$PROFILE" \
        "${VERIFY_REVISION_ARGS[@]}" \
        "${VERIFY_ARGS[@]}"
fi

if [[ "$COMMAND" == "preflight" ]]; then
    preflight_checks
    exit 0
fi

case "$COMMAND" in
    install)
        PLAYBOOK="playbooks/site.yml"
        ;;
    repair)
        PLAYBOOK="playbooks/repair.yml"
        ;;
    legacy)
        if [[ ${#EXTRA_ARGS[@]} -eq 0 ]]; then
            usage
            die "No playbook specified"
        fi
        PLAYBOOK="${EXTRA_ARGS[0]}"
        EXTRA_ARGS=("${EXTRA_ARGS[@]:1}")
        ;;
    *)
        die "Unknown command: ${COMMAND}"
        ;;
esac

if [[ "$COMMAND" == "install" || "$COMMAND" == "repair" ]]; then
    preflight_checks
fi

if [[ -n "$INVENTORY_FILE" ]]; then
    inventory_path="$(resolve_inventory "$INVENTORY_FILE")"
    [[ -f "$inventory_path" ]] || die "Inventory not found: ${inventory_path}"

    if needs_ssh_fix && [[ "$inventory_path" != *"hosts-local.yml"* ]] && [[ "$inventory_path" == *"local-lab"* ]]; then
        fix_ssh_keys
        TMP_INV_DIR="/tmp/enterprise-platform-inventory-$(date +%s%N)-$$"
        mkdir -m 700 -p "${TMP_INV_DIR}"
        INVENTORY_FILE="$(create_fixed_inventory "$inventory_path" "$TMP_INV_DIR")"
    else
        INVENTORY_FILE="$inventory_path"
    fi
fi

PLAYBOOK_ARGS=("${PLAYBOOK}")

if [[ -n "$INVENTORY_FILE" ]]; then
    PLAYBOOK_ARGS+=("-i" "$INVENTORY_FILE")
fi

if [[ -f "${SCRIPT_DIR}/playbooks/group_vars/secrets.yml" ]]; then
    PLAYBOOK_ARGS+=("--extra-vars" "@${SCRIPT_DIR}/playbooks/group_vars/secrets.yml")
fi

if [[ -n "$TARGET_ENV" ]]; then
    PLAYBOOK_ARGS+=("--extra-vars" "target_environment=${TARGET_ENV}")
fi
if [[ -n "$PROFILE" ]]; then
    PLAYBOOK_ARGS+=("--extra-vars" "deployment_profile=${PROFILE}")
fi

RUN_VERIFY=false
FILTERED_ARGS=()
for arg in "${EXTRA_ARGS[@]}"; do
    if [[ "$arg" == "--verify-placeholder" ]]; then
        RUN_VERIFY=true
        continue
    fi
    FILTERED_ARGS+=("$arg")
done

PLAYBOOK_ARGS+=("${FILTERED_ARGS[@]}")
PLAYBOOK_ARGS+=("--extra-vars" "project_root=${PROJECT_ROOT}")

if ansible-playbook "${PLAYBOOK_ARGS[@]}"; then
    PLAYBOOK_RC=0
else
    PLAYBOOK_RC=$?
fi

if [[ "$RUN_VERIFY" == "true" ]]; then
    if [[ "$PLAYBOOK_RC" -ne 0 ]]; then
        echo "[run-ansible.sh] Playbook failed (rc=${PLAYBOOK_RC}), skipping verification" >&2
    else
        if [[ -n "$PROFILE" ]]; then
            bash "${PROJECT_ROOT}/tests/smoke/verify-deployment.sh" --profile "$PROFILE" "${VERIFY_REVISION_ARGS[@]}" "${VERIFY_ARGS[@]}"
        else
            bash "${PROJECT_ROOT}/tests/smoke/verify-deployment.sh" "${VERIFY_REVISION_ARGS[@]}" "${VERIFY_ARGS[@]}"
        fi
        VERIFY_RC=$?
        if [[ "$VERIFY_RC" -ne 0 ]]; then
            echo "[run-ansible.sh] ERROR: deployment verification FAILED (rc=${VERIFY_RC})" >&2
            exit "$VERIFY_RC"
        fi
    fi
fi

exit "$PLAYBOOK_RC"
