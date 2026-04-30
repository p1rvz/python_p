#!/usr/bin/env bash
###############################################################################
# Rollback Script for Apigee Hybrid
#
# Rolls back all Apigee Helm releases to their previous revision.
# Rollback order is the reverse of upgrade order.
###############################################################################
set -euo pipefail

NAMESPACE="apigee"
ENVIRONMENTS=""
ENV_GROUPS=""

usage() {
  cat <<EOF
Usage: $0 --namespace <ns> --environments <envs> --env-groups <groups>

Options:
  --namespace     Kubernetes namespace (default: apigee)
  --environments  Comma-separated list of Apigee environments
  --env-groups    Comma-separated list of environment groups
EOF
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --namespace)    NAMESPACE="$2";    shift 2 ;;
    --environments) ENVIRONMENTS="$2"; shift 2 ;;
    --env-groups)   ENV_GROUPS="$2";   shift 2 ;;
    *) echo "Unknown option: $1"; usage ;;
  esac
done

rollback_release() {
  local release="$1" ns="$2"

  echo "--- Rolling back: $release (namespace: $ns) ---"

  if ! helm status "$release" -n "$ns" &>/dev/null; then
    echo "  Release '$release' not found in namespace '$ns'. Skipping."
    return 0
  fi

  local current_rev
  current_rev=$(helm history "$release" -n "$ns" --max 1 -o json 2>/dev/null \
    | grep -oP '"revision":\s*\K[0-9]+' || echo "0")

  if [[ "$current_rev" -le 1 ]]; then
    echo "  WARNING: Release '$release' is at revision $current_rev (no previous revision). Skipping."
    return 0
  fi

  local target_rev=$((current_rev - 1))
  echo "  Rolling back from revision $current_rev to $target_rev..."

  helm rollback "$release" "$target_rev" \
    -n "$ns" \
    --timeout 10m \
    --wait

  echo "  Rollback of '$release' complete."
}

echo "=============================================="
echo "       APIGEE HYBRID ROLLBACK"
echo "=============================================="
echo "Namespace:    $NAMESPACE"
echo "Environments: $ENVIRONMENTS"
echo "Env Groups:   $ENV_GROUPS"
echo "=============================================="
echo ""

# Rollback in reverse order of upgrade

# 1. Virtualhosts
if [[ -n "$ENV_GROUPS" ]]; then
  IFS=',' read -ra groups <<< "$ENV_GROUPS"
  for group in "${groups[@]}"; do
    group=$(echo "$group" | xargs)
    rollback_release "apigee-virtualhost-${group}" "$NAMESPACE"
  done
fi

# 2. Environments
if [[ -n "$ENVIRONMENTS" ]]; then
  IFS=',' read -ra envs <<< "$ENVIRONMENTS"
  for env in "${envs[@]}"; do
    env=$(echo "$env" | xargs)
    rollback_release "apigee-env-${env}" "$NAMESPACE"
  done
fi

# 3. Org
rollback_release "apigee-org" "$NAMESPACE"

# 4. Ingress manager
rollback_release "apigee-ingress-manager" "$NAMESPACE"

# 5. Redis
rollback_release "apigee-redis" "$NAMESPACE"

# 6. Telemetry
rollback_release "apigee-telemetry" "$NAMESPACE"

# 7. Datastore
rollback_release "apigee-datastore" "$NAMESPACE"

# 8. Operator
rollback_release "apigee-operator" "${NAMESPACE}-system"

echo ""
echo "=============================================="
echo "Rollback complete. Verify with:"
echo "  helm list -n $NAMESPACE"
echo "  kubectl get pods -n $NAMESPACE"
echo "=============================================="
