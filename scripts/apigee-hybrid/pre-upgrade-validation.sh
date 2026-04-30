#!/usr/bin/env bash
###############################################################################
# Pre-Upgrade Validation for Apigee Hybrid
#
# Sub-commands:
#   detect-version   — detect the currently running Apigee hybrid version
#   validate-path    — ensure the upgrade path is supported
#   check-prerequisites — verify Helm, kubectl, cert-manager versions
#   cluster-health   — verify cluster and Apigee component health
###############################################################################
set -euo pipefail

NAMESPACE="apigee"

usage() {
  cat <<EOF
Usage: $0 <sub-command> [options]

Sub-commands:
  detect-version      --namespace <ns>
  validate-path       --current <ver> --target <ver>
  check-prerequisites --namespace <ns> --target <ver>
  cluster-health      --namespace <ns>
EOF
  exit 1
}

# ---------------------------------------------------------------------------
# detect-version: read the apigee-operator image tag
# ---------------------------------------------------------------------------
detect_version() {
  local ns="$NAMESPACE"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --namespace) ns="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  local version
  version=$(kubectl get deployment apigee-controller-manager \
    -n "${ns}-system" \
    -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null \
    | grep -oP ':\K[0-9]+\.[0-9]+\.[0-9]+' || echo "unknown")

  echo "$version"
}

# ---------------------------------------------------------------------------
# validate-path: check that current -> target is a supported upgrade
# ---------------------------------------------------------------------------
validate_path() {
  local current="" target=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --current) current="$2"; shift 2 ;;
      --target)  target="$2";  shift 2 ;;
      *) shift ;;
    esac
  done

  if [[ -z "$current" || -z "$target" ]]; then
    echo "ERROR: --current and --target are required"
    exit 1
  fi

  current_major_minor=$(echo "$current" | grep -oP '^[0-9]+\.[0-9]+')
  target_major_minor=$(echo "$target" | grep -oP '^[0-9]+\.[0-9]+')

  current_major=$(echo "$current_major_minor" | cut -d. -f1)
  target_major=$(echo "$target_major_minor" | cut -d. -f1)

  if [[ "$current_major" != "$target_major" ]]; then
    echo "ERROR: Major version change detected ($current -> $target). Cross-major upgrades are not supported."
    exit 1
  fi

  current_minor=$(echo "$current_major_minor" | cut -d. -f2)
  target_minor=$(echo "$target_major_minor" | cut -d. -f2)

  diff=$((target_minor - current_minor))

  if [[ "$diff" -lt 0 ]]; then
    echo "ERROR: Downgrade detected ($current -> $target). Downgrades are not supported."
    exit 1
  fi

  if [[ "$diff" -gt 1 ]]; then
    echo "ERROR: Cannot skip minor versions ($current -> $target)."
    echo "       Upgrade one minor version at a time (e.g. 1.13 -> 1.14 -> 1.15)."
    exit 1
  fi

  echo "Upgrade path validated: $current -> $target"
}

# ---------------------------------------------------------------------------
# check-prerequisites: verify required tool versions
# ---------------------------------------------------------------------------
check_prerequisites() {
  local ns="$NAMESPACE" target=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --namespace) ns="$2";    shift 2 ;;
      --target)    target="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  echo "=== Checking prerequisites ==="

  # Helm version
  helm_ver=$(helm version --short 2>/dev/null | grep -oP '[0-9]+\.[0-9]+\.[0-9]+' || echo "0.0.0")
  echo "Helm version: $helm_ver"
  if [[ "$(printf '%s\n' "3.14.2" "$helm_ver" | sort -V | head -n1)" != "3.14.2" ]]; then
    echo "ERROR: Helm >= 3.14.2 required (found $helm_ver)"
    exit 1
  fi

  # kubectl version
  kubectl_ver=$(kubectl version --client -o json 2>/dev/null \
    | grep -oP '"gitVersion":\s*"v\K[0-9]+\.[0-9]+\.[0-9]+' || echo "0.0.0")
  echo "kubectl version: $kubectl_ver"

  # cert-manager
  cm_ver=$(kubectl get deployment cert-manager \
    -n cert-manager \
    -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null \
    | grep -oP ':\Kv?[0-9]+\.[0-9]+\.[0-9]+' || echo "not found")
  echo "cert-manager version: $cm_ver"

  # Kubernetes server version
  k8s_ver=$(kubectl version -o json 2>/dev/null \
    | grep -oP '"serverVersion".*?"gitVersion":\s*"v\K[0-9]+\.[0-9]+' || echo "unknown")
  echo "Kubernetes server version: $k8s_ver"

  echo "=== Prerequisites check complete ==="
}

# ---------------------------------------------------------------------------
# cluster-health: verify Apigee namespace pods are healthy
# ---------------------------------------------------------------------------
cluster_health() {
  local ns="$NAMESPACE"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --namespace) ns="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  echo "=== Cluster Health Check ==="

  echo "--- Node status ---"
  kubectl get nodes -o wide

  echo ""
  echo "--- Apigee pods ($ns) ---"
  kubectl get pods -n "$ns" -o wide

  echo ""
  echo "--- Apigee system pods (${ns}-system) ---"
  kubectl get pods -n "${ns}-system" -o wide 2>/dev/null || echo "No ${ns}-system namespace found"

  # Check for pods not in Running/Completed state
  not_ready=$(kubectl get pods -n "$ns" --no-headers 2>/dev/null \
    | grep -v -E 'Running|Completed' || true)

  if [[ -n "$not_ready" ]]; then
    echo ""
    echo "WARNING: The following pods are not in Running/Completed state:"
    echo "$not_ready"
    echo "Consider resolving these before proceeding with the upgrade."
  else
    echo ""
    echo "All pods in namespace '$ns' are healthy."
  fi

  echo "=== Cluster health check complete ==="
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if [[ $# -lt 1 ]]; then
  usage
fi

subcommand="$1"; shift

case "$subcommand" in
  detect-version)      detect_version "$@" ;;
  validate-path)       validate_path "$@" ;;
  check-prerequisites) check_prerequisites "$@" ;;
  cluster-health)      cluster_health "$@" ;;
  *) usage ;;
esac
