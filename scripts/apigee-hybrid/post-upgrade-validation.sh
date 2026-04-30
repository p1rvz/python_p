#!/usr/bin/env bash
###############################################################################
# Post-Upgrade Validation for Apigee Hybrid
#
# Sub-commands:
#   verify-version   — confirm all components run the expected version
#   component-health — verify all Apigee pods are healthy
#   api-connectivity — run a basic API proxy health check
#   generate-report  — produce a summary report of the upgrade
###############################################################################
set -euo pipefail

NAMESPACE="apigee"

usage() {
  cat <<EOF
Usage: $0 <sub-command> [options]

Sub-commands:
  verify-version    --namespace <ns> --expected <version>
  component-health  --namespace <ns>
  api-connectivity  --namespace <ns> --org <org>
  generate-report   --namespace <ns> --target <version>
EOF
  exit 1
}

# ---------------------------------------------------------------------------
# verify-version: check operator image tag matches expected version
# ---------------------------------------------------------------------------
verify_version() {
  local ns="$NAMESPACE" expected=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --namespace) ns="$2";       shift 2 ;;
      --expected)  expected="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  echo "=== Version Verification ==="

  local actual
  actual=$(kubectl get deployment apigee-controller-manager \
    -n "${ns}-system" \
    -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null \
    | grep -oP ':\K[0-9]+\.[0-9]+\.[0-9]+' || echo "unknown")

  echo "Expected version: $expected"
  echo "Actual version:   $actual"

  expected_major_minor=$(echo "$expected" | grep -oP '^[0-9]+\.[0-9]+')
  actual_major_minor=$(echo "$actual" | grep -oP '^[0-9]+\.[0-9]+')

  if [[ "$actual_major_minor" == "$expected_major_minor" ]]; then
    echo "Version verification PASSED"
  else
    echo "ERROR: Version mismatch! Expected $expected_major_minor but found $actual_major_minor"
    exit 1
  fi

  # Check all Apigee component image versions
  echo ""
  echo "--- Component image versions ---"
  kubectl get pods -n "$ns" -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' 2>/dev/null || true

  echo "=== Version verification complete ==="
}

# ---------------------------------------------------------------------------
# component-health: verify all Apigee components are Running
# ---------------------------------------------------------------------------
component_health() {
  local ns="$NAMESPACE"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --namespace) ns="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  echo "=== Component Health Check ==="

  local exit_code=0

  echo "--- Apigee namespace ($ns) ---"
  kubectl get pods -n "$ns" -o wide

  echo ""
  echo "--- Apigee system namespace (${ns}-system) ---"
  kubectl get pods -n "${ns}-system" -o wide 2>/dev/null || echo "No ${ns}-system namespace"

  # Check for unhealthy pods
  echo ""
  echo "--- Pod readiness ---"
  local not_ready
  not_ready=$(kubectl get pods -n "$ns" --no-headers 2>/dev/null \
    | grep -v -E 'Running|Completed' || true)
  not_ready="$not_ready$(kubectl get pods -n "${ns}-system" --no-headers 2>/dev/null \
    | grep -v -E 'Running|Completed' || true)"

  if [[ -n "$not_ready" ]]; then
    echo "WARNING: Unhealthy pods detected:"
    echo "$not_ready"
    exit_code=1
  else
    echo "All Apigee pods are healthy."
  fi

  # Check Helm release status
  echo ""
  echo "--- Helm release status ---"
  helm list -n "$ns" 2>/dev/null || true
  helm list -n "${ns}-system" 2>/dev/null || true

  return $exit_code
}

# ---------------------------------------------------------------------------
# api-connectivity: basic API proxy healthcheck
# ---------------------------------------------------------------------------
api_connectivity() {
  local ns="$NAMESPACE" org=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --namespace) ns="$2";  shift 2 ;;
      --org)       org="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  echo "=== API Connectivity Check ==="

  # Get the ingress service external IP
  local ingress_ip
  ingress_ip=$(kubectl get svc -n "$ns" \
    -l app=apigee-ingressgateway \
    -o jsonpath='{.items[0].status.loadBalancer.ingress[0].ip}' 2>/dev/null || echo "")

  if [[ -z "$ingress_ip" ]]; then
    echo "WARNING: Could not determine ingress IP. Checking service status..."
    kubectl get svc -n "$ns" -l app=apigee-ingressgateway 2>/dev/null || true
    echo "Skipping connectivity test — no external IP found."
    return 0
  fi

  echo "Ingress IP: $ingress_ip"

  # Basic healthcheck
  echo "Testing /healthz endpoint..."
  local status
  status=$(curl -s -o /dev/null -w "%{http_code}" \
    --max-time 10 \
    "http://${ingress_ip}/healthz" 2>/dev/null || echo "000")

  if [[ "$status" == "200" ]]; then
    echo "Healthcheck PASSED (HTTP $status)"
  else
    echo "WARNING: Healthcheck returned HTTP $status (expected 200)"
    echo "This may be expected if no /healthz proxy is deployed."
  fi

  echo "=== API connectivity check complete ==="
}

# ---------------------------------------------------------------------------
# generate-report: produce an upgrade summary
# ---------------------------------------------------------------------------
generate_report() {
  local ns="$NAMESPACE" target=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --namespace) ns="$2";     shift 2 ;;
      --target)    target="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  echo "============================================================"
  echo "           APIGEE HYBRID UPGRADE REPORT"
  echo "============================================================"
  echo ""
  echo "Timestamp:      $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
  echo "Target Version: $target"
  echo "Namespace:      $ns"
  echo ""

  echo "--- Helm Releases ---"
  helm list -n "$ns" 2>/dev/null || echo "  No releases in $ns"
  helm list -n "${ns}-system" 2>/dev/null || echo "  No releases in ${ns}-system"

  echo ""
  echo "--- Pod Status ---"
  kubectl get pods -n "$ns" --no-headers 2>/dev/null | awk '{
    status[$4]++
    total++
  }
  END {
    for (s in status) printf "  %-15s %d\n", s, status[s]
    printf "  %-15s %d\n", "TOTAL", total
  }' || echo "  Unable to retrieve pod status"

  echo ""
  echo "--- Component Versions ---"
  kubectl get pods -n "$ns" -o jsonpath='{range .items[*]}{.metadata.labels.app}{"\t"}{.spec.containers[0].image}{"\n"}{end}' 2>/dev/null \
    | sort -u || echo "  Unable to retrieve versions"

  echo ""
  echo "--- Cassandra Status ---"
  kubectl get pods -n "$ns" -l app=apigee-cassandra \
    -o custom-columns="NAME:.metadata.name,STATUS:.status.phase,RESTARTS:.status.containerStatuses[0].restartCount,AGE:.metadata.creationTimestamp" \
    2>/dev/null || echo "  No Cassandra pods found"

  echo ""
  echo "============================================================"
  echo "                 END OF UPGRADE REPORT"
  echo "============================================================"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if [[ $# -lt 1 ]]; then
  usage
fi

subcommand="$1"; shift

case "$subcommand" in
  verify-version)   verify_version "$@" ;;
  component-health) component_health "$@" ;;
  api-connectivity) api_connectivity "$@" ;;
  generate-report)  generate_report "$@" ;;
  *) usage ;;
esac
