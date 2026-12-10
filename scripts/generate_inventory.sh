#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${REPO_ROOT}/terraform"
INV_FILE="${REPO_ROOT}/ansible/inventory.ini"
RELAY_VARS_FILE="${REPO_ROOT}/ansible/group_vars/monitoring/relay.yml"
SSH_KEY_EXPR="~/.ssh/aws-project-key"

RAW_JSON="$(terraform -chdir="${TF_DIR}" output -json)"

if [[ -z "${RAW_JSON}" || "${RAW_JSON}" == "{}" ]]; then
  echo "ERROR: Terraform outputs are empty. Run 'terraform apply' first." >&2
  exit 1
fi

extract_ip() {
  local key="$1"
  local val
  if ! val="$(printf '%s' "${RAW_JSON}" | jq -er --arg k "${key}" '.[$k].value | select(type == "string" and length > 0)')"; then
    echo "ERROR: Required Terraform output '${key}' is missing or empty." >&2
    exit 1
  fi
  printf '%s' "${val}"
}

BASTION_EIP="$(extract_ip bastion_public_ip)"
BASTION_PRIV_IP="$(extract_ip bastion_private_ip)"
APP_PRIV_IP="$(extract_ip app_server_private_ip)"
MON_PRIV_IP="$(extract_ip monitoring_server_private_ip)"

cat << EOF > "${INV_FILE}"
[bastion]
${BASTION_EIP} private_ip=${BASTION_PRIV_IP}

[app]
${APP_PRIV_IP} private_ip=${APP_PRIV_IP}

[monitoring]
${MON_PRIV_IP} private_ip=${MON_PRIV_IP}

[private:children]
app
monitoring

[private:vars]
ansible_ssh_common_args='-o ProxyCommand="ssh -W %h:%p -q -i ${SSH_KEY_EXPR} ec2-user@${BASTION_EIP}"'
EOF

mkdir -p "$(dirname "${RELAY_VARS_FILE}")"
cat << EOF > "${RELAY_VARS_FILE}"
---
relay_host: "${BASTION_PRIV_IP}"
EOF

echo "Generated ${INV_FILE} and ${RELAY_VARS_FILE} (bastion_eip=${BASTION_EIP}, relay_host=${BASTION_PRIV_IP}, app=${APP_PRIV_IP}, monitoring=${MON_PRIV_IP})"
