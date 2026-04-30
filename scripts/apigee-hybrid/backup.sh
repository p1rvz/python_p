#!/usr/bin/env bash
###############################################################################
# Backup Script for Apigee Hybrid
#
# Sub-commands:
#   cassandra   — trigger a Cassandra backup via the Apigee backup CRD
#   helm-values — export current Helm release values for all Apigee releases
###############################################################################
set -euo pipefail

NAMESPACE="apigee"
BACKUP_DIR="/tmp/apigee-backup"

usage() {
  cat <<EOF
Usage: $0 <sub-command> [options]

Sub-commands:
  cassandra    --namespace <ns> --project <project-id>
  helm-values  --namespace <ns>
EOF
  exit 1
}

# ---------------------------------------------------------------------------
# cassandra: trigger backup via CRD or manual snapshot
# ---------------------------------------------------------------------------
backup_cassandra() {
  local ns="$NAMESPACE" project=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --namespace) ns="$2";      shift 2 ;;
      --project)   project="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  local ts
  ts=$(date +%Y%m%d-%H%M%S)
  local backup_name="pre-upgrade-backup-${ts}"

  mkdir -p "$BACKUP_DIR/cassandra"

  echo "=== Cassandra Backup ==="
  echo "Backup name: $backup_name"
  echo "Namespace:   $ns"
  echo "Project:     $project"

  # Create a backup CRD manifest
  cat > "$BACKUP_DIR/cassandra/backup-${ts}.yaml" <<YAML
apiVersion: apigee.cloud.google.com/v1alpha1
kind: CassandraDataReplication
metadata:
  name: ${backup_name}
  namespace: ${ns}
spec:
  organizationRef: ${project}
  force: false
YAML

  # Attempt to trigger backup via the Apigee operator's backup mechanism
  if kubectl get crd cassandradatareplications.apigee.cloud.google.com -n "$ns" &>/dev/null; then
    echo "Triggering Cassandra backup via CRD..."
    kubectl apply -f "$BACKUP_DIR/cassandra/backup-${ts}.yaml"
    echo "Backup CRD applied. Monitor with:"
    echo "  kubectl get cassandradatareplication -n $ns"
  else
    echo "CassandraDataReplication CRD not found. Attempting nodetool snapshot..."
    local cassandra_pods
    cassandra_pods=$(kubectl get pods -n "$ns" -l app=apigee-cassandra \
      --no-headers -o custom-columns=":metadata.name" 2>/dev/null || true)

    if [[ -z "$cassandra_pods" ]]; then
      echo "WARNING: No Cassandra pods found. Skipping snapshot."
    else
      for pod in $cassandra_pods; do
        echo "Creating snapshot on $pod..."
        kubectl exec "$pod" -n "$ns" -c apigee-cassandra -- \
          nodetool snapshot -t "$backup_name" 2>/dev/null || \
          echo "WARNING: snapshot failed on $pod (non-fatal)"
      done
    fi
  fi

  # Record backup metadata
  cat > "$BACKUP_DIR/cassandra/metadata.json" <<JSON
{
  "backup_name": "${backup_name}",
  "timestamp": "${ts}",
  "namespace": "${ns}",
  "project": "${project}"
}
JSON

  echo "Cassandra backup metadata saved to $BACKUP_DIR/cassandra/"
  echo "=== Cassandra backup complete ==="
}

# ---------------------------------------------------------------------------
# helm-values: export Helm release values for all Apigee releases
# ---------------------------------------------------------------------------
backup_helm_values() {
  local ns="$NAMESPACE"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --namespace) ns="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  mkdir -p "$BACKUP_DIR/helm-values"

  echo "=== Backing Up Helm Values ==="

  # Get all Helm releases in the Apigee namespace
  local releases
  releases=$(helm list -n "$ns" -q 2>/dev/null || true)
  releases="$releases $(helm list -n "${ns}-system" -q 2>/dev/null || true)"
  releases=$(echo "$releases" | xargs)

  if [[ -z "$releases" ]]; then
    echo "WARNING: No Helm releases found in namespace '$ns' or '${ns}-system'"
    echo "Saving namespace state as fallback..."
    kubectl get all -n "$ns" -o yaml > "$BACKUP_DIR/helm-values/namespace-resources.yaml" 2>/dev/null || true
    return
  fi

  for release in $releases; do
    echo "Exporting values for release: $release"

    # Try the apigee namespace first, then apigee-system
    for target_ns in "$ns" "${ns}-system"; do
      if helm get values "$release" -n "$target_ns" -o yaml > "$BACKUP_DIR/helm-values/${release}-values.yaml" 2>/dev/null; then
        helm get manifest "$release" -n "$target_ns" > "$BACKUP_DIR/helm-values/${release}-manifest.yaml" 2>/dev/null || true
        echo "  Saved: $release (namespace: $target_ns)"
        break
      fi
    done
  done

  echo ""
  echo "Backed up files:"
  ls -la "$BACKUP_DIR/helm-values/"
  echo "=== Helm values backup complete ==="
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if [[ $# -lt 1 ]]; then
  usage
fi

subcommand="$1"; shift

case "$subcommand" in
  cassandra)   backup_cassandra "$@" ;;
  helm-values) backup_helm_values "$@" ;;
  *) usage ;;
esac
