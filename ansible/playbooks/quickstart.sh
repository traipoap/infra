#!/usr/bin/env bash
set -Eeuo pipefail

INVENTORY="inventory/hosts"
PLAYBOOK_DIR="playbooks"
SLEEP_SECONDS=15
LOG_DIR="logs"
LOG_FILE="${LOG_DIR}/bootstrap-$(date '+%Y%m%d-%H%M%S').log"

# Current (kubeadm) stack, in run order. The legacy K3s playbooks
# (01-k3s-cluster-setup, 02-servicemesh, 05-gitops-bootstrap) are
# deliberately NOT here — running them against the kubeadm nodes would
# fight for kubelet/containerd/port 6443 (see their headers).
PLAYBOOKS=(
  "00-prerequisites.yml"
  "07-k8s-cluster-setup.yml"
  "09-cilium-cni.yml"
  "10-istio-ambient.yml"
  "03-storage-networking.yml"
  "04-garage-deploy.yml"
  "06-security-hardening.yml"
)

mkdir -p "${LOG_DIR}"
exec > >(tee -a "${LOG_FILE}") 2>&1

trap 'echo "ERROR: Failed at line ${LINENO}: ${BASH_COMMAND}"' ERR

START_TIME=$(date +%s)

echo "=========================================="
echo "Cluster Bootstrap"
echo "Started: $(date)"
echo "=========================================="

LAST_INDEX=$((${#PLAYBOOKS[@]} - 1))

for i in "${!PLAYBOOKS[@]}"; do
  playbook="${PLAYBOOKS[$i]}"
  PLAYBOOK_START=$(date +%s)

  echo
  echo ">>> Running ${playbook}"
  echo ">>> Started: $(date)"

  ansible-playbook \
    -i "${INVENTORY}" \
    "${PLAYBOOK_DIR}/${playbook}"

  PLAYBOOK_END=$(date +%s)
  PLAYBOOK_DURATION=$((PLAYBOOK_END - PLAYBOOK_START))

  printf '>>> %s completed successfully\n' "${playbook}"
  printf '>>> Duration: %02dh %02dm %02ds\n' \
    $((PLAYBOOK_DURATION / 3600)) \
    $(((PLAYBOOK_DURATION % 3600) / 60)) \
    $((PLAYBOOK_DURATION % 60))

  if (( i != LAST_INDEX )); then
    echo ">>> Waiting ${SLEEP_SECONDS}s..."
    sleep "${SLEEP_SECONDS}"
  fi
done

END_TIME=$(date +%s)
TOTAL_DURATION=$((END_TIME - START_TIME))

echo
echo "=========================================="
echo "✓ Cluster Bootstrap Completed"
echo "Finished: $(date)"
printf 'Total Duration: %02dh %02dm %02ds\n' \
  $((TOTAL_DURATION / 3600)) \
  $(((TOTAL_DURATION % 3600) / 60)) \
  $((TOTAL_DURATION % 60))
echo "=========================================="
