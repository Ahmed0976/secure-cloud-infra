#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FILES_DIR="${REPO_ROOT}/ansible/files"

mkdir -p "${FILES_DIR}"

NODE_EXPORTER_VER="1.8.2"
PROMETHEUS_VER="2.53.0"
GRAFANA_VER="11.1.0"
ALERTMANAGER_VER="0.27.0"

download_if_missing() {
  local url="$1"
  local dest="${FILES_DIR}/$2"
  if [[ -s "${dest}" ]]; then
    echo "[OK] Already exists: $2"
  else
    echo "[DL] Fetching $2 ..."
    curl -fsSL --retry 3 -o "${dest}" "${url}"
  fi
}

download_if_missing \
  "https://github.com/prometheus/node_exporter/releases/download/v${NODE_EXPORTER_VER}/node_exporter-${NODE_EXPORTER_VER}.linux-amd64.tar.gz" \
  "node_exporter-${NODE_EXPORTER_VER}.linux-amd64.tar.gz"

download_if_missing \
  "https://github.com/prometheus/prometheus/releases/download/v${PROMETHEUS_VER}/prometheus-${PROMETHEUS_VER}.linux-amd64.tar.gz" \
  "prometheus-${PROMETHEUS_VER}.linux-amd64.tar.gz"

download_if_missing \
  "https://dl.grafana.com/oss/release/grafana-${GRAFANA_VER}.linux-amd64.tar.gz" \
  "grafana-${GRAFANA_VER}.linux-amd64.tar.gz"

download_if_missing \
  "https://github.com/prometheus/alertmanager/releases/download/v${ALERTMANAGER_VER}/alertmanager-${ALERTMANAGER_VER}.linux-amd64.tar.gz" \
  "alertmanager-${ALERTMANAGER_VER}.linux-amd64.tar.gz"

echo "All archives ready in ${FILES_DIR}"
