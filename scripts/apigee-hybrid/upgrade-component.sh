#!/usr/bin/env bash
###############################################################################
# Upgrade a single Apigee Hybrid component via Helm
#
# Usage:
#   upgrade-component.sh \
#     --component <name> \
#     --namespace <ns> \
#     --charts-home <path> \
#     --overrides <path> \
#     [--release-name <name>] \
#     [--set <key>=<value>] \
#     [--dry-run <true|false>]
###############################################################################
set -euo pipefail

COMPONENT=""
NAMESPACE="apigee"
CHARTS_HOME=""
OVERRIDES=""
RELEASE_NAME=""
EXTRA_SET=""
DRY_RUN="false"

usage() {
  cat <<EOF
Usage: $0 --component <name> --namespace <ns> --charts-home <path> --overrides <path> [options]

Options:
  --component     Apigee component name (e.g. apigee-operator, apigee-datastore)
  --namespace     Kubernetes namespace (default: apigee)
  --charts-home   Path to extracted Helm charts
  --overrides     Path to overrides.yaml
  --release-name  Helm release name (defaults to component name)
  --set           Extra Helm --set value (e.g. env=dev)
  --dry-run       true/false (default: false)
EOF
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --component)    COMPONENT="$2";    shift 2 ;;
    --namespace)    NAMESPACE="$2";    shift 2 ;;
    --charts-home)  CHARTS_HOME="$2";  shift 2 ;;
    --overrides)    OVERRIDES="$2";    shift 2 ;;
    --release-name) RELEASE_NAME="$2"; shift 2 ;;
    --set)          EXTRA_SET="$2";    shift 2 ;;
    --dry-run)      DRY_RUN="$2";     shift 2 ;;
    *) echo "Unknown option: $1"; usage ;;
  esac
done

if [[ -z "$COMPONENT" || -z "$CHARTS_HOME" || -z "$OVERRIDES" ]]; then
  echo "ERROR: --component, --charts-home, and --overrides are required"
  usage
fi

RELEASE_NAME="${RELEASE_NAME:-$COMPONENT}"
CHART_PATH="${CHARTS_HOME}/${COMPONENT}"

# The apigee-operator runs in the apigee-system namespace
TARGET_NS="$NAMESPACE"
if [[ "$COMPONENT" == "apigee-operator" ]]; then
  TARGET_NS="${NAMESPACE}-system"
fi

echo "=============================================="
echo "Upgrading: $COMPONENT"
echo "Release:   $RELEASE_NAME"
echo "Namespace: $TARGET_NS"
echo "Chart:     $CHART_PATH"
echo "Overrides: $OVERRIDES"
echo "Dry-run:   $DRY_RUN"
echo "=============================================="

if [[ ! -d "$CHART_PATH" ]]; then
  echo "ERROR: Chart directory not found: $CHART_PATH"
  exit 1
fi

if [[ ! -f "$OVERRIDES" ]]; then
  echo "WARNING: Overrides file not found: $OVERRIDES"
  echo "Proceeding without custom overrides..."
  OVERRIDES_FLAG=""
else
  OVERRIDES_FLAG="--values $OVERRIDES"
fi

# Build the Helm command
HELM_CMD="helm upgrade $RELEASE_NAME $CHART_PATH"
HELM_CMD="$HELM_CMD --namespace $TARGET_NS"
HELM_CMD="$HELM_CMD --install"
HELM_CMD="$HELM_CMD --atomic"
HELM_CMD="$HELM_CMD --timeout 10m"
HELM_CMD="$HELM_CMD $OVERRIDES_FLAG"

if [[ -n "$EXTRA_SET" ]]; then
  HELM_CMD="$HELM_CMD --set $EXTRA_SET"
fi

if [[ "$DRY_RUN" == "true" ]]; then
  HELM_CMD="$HELM_CMD --dry-run"
  echo "DRY RUN MODE - changes will NOT be applied"
fi

echo ""
echo "Executing: $HELM_CMD"
echo ""

eval "$HELM_CMD" && rc=0 || rc=$?
if [[ $rc -eq 0 ]]; then
  echo ""
  echo "$COMPONENT upgrade completed successfully."
else
  echo ""
  echo "ERROR: $COMPONENT upgrade failed with exit code $rc"
  exit $rc
fi
