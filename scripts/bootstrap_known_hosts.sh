#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TF_DIR="${REPO_ROOT}/terraform"
SSH_KEY="${SSH_KEY_PATH:-$HOME/.ssh/aws-project-key}"
KNOWN_HOSTS="$HOME/.ssh/known_hosts"

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
touch "${KNOWN_HOSTS}"
chmod 600 "${KNOWN_HOSTS}"

OUTPUTS_JSON="$(terraform -chdir="${TF_DIR}" output -json)"

BASTION_IP="$(printf '%s' "${OUTPUTS_JSON}" | jq -er '.bastion_public_ip.value | select(type=="string" and length>0)')"
APP_IP="$(printf '%s' "${OUTPUTS_JSON}" | jq -er '.app_server_private_ip.value | select(type=="string" and length>0)')"
MON_IP="$(printf '%s' "${OUTPUTS_JSON}" | jq -er '.monitoring_server_private_ip.value | select(type=="string" and length>0)')"

for ip in "${BASTION_IP}" "${APP_IP}" "${MON_IP}"; do
  ssh-keygen -R "${ip}" -f "${KNOWN_HOSTS}" >/dev/null 2>&1 || true
done

echo "Waiting for Bastion SSH (${BASTION_IP}) and scanning host key..."
BASTION_KEYS=""
for attempt in $(seq 1 18); do
  BASTION_KEYS="$(ssh-keyscan -T 5 -H "${BASTION_IP}" 2>/dev/null || true)"
  if [[ -n "${BASTION_KEYS}" ]]; then
    break
  fi
  sleep 5
done

if [[ -z "${BASTION_KEYS}" ]]; then
  echo "ERROR: Failed to scan SSH host key from bastion ${BASTION_IP}" >&2
  exit 1
fi
printf '%s\n' "${BASTION_KEYS}" >> "${KNOWN_HOSTS}"

echo "Scanning private host keys (${APP_IP}, ${MON_IP}) via verified Bastion..."
PRIVATE_KEYS=""
for attempt in $(seq 1 18); do
  PRIVATE_KEYS="$(ssh -n -i "${SSH_KEY}" -o StrictHostKeyChecking=yes "ec2-user@${BASTION_IP}" "ssh-keyscan -T 5 -H ${APP_IP} ${MON_IP} 2>/dev/null" || true)"
  if printf '%s\n' "${PRIVATE_KEYS}" | grep -q "." && [[ "$(printf '%s\n' "${PRIVATE_KEYS}" | grep -c "^|1|")" -ge 2 ]]; then
    break
  fi
  sleep 5
done

if [[ -z "${PRIVATE_KEYS}" ]]; then
  echo "ERROR: Failed to scan private host keys through bastion" >&2
  exit 1
fi
printf '%s\n' "${PRIVATE_KEYS}" >> "${KNOWN_HOSTS}"

echo "Successfully populated ${KNOWN_HOSTS} for bastion (${BASTION_IP}), app (${APP_IP}), and monitoring (${MON_IP})."
