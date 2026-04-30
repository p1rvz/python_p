# Apigee Hybrid Upgrade Pipeline

A GitHub Actions CI/CD pipeline for upgrading Apigee hybrid runtime components using Helm charts.

## Overview

This pipeline automates the [Google-recommended upgrade procedure](https://cloud.google.com/apigee/docs/hybrid/v1.15/upgrade) for Apigee hybrid, executing each step in the correct order with built-in validation, backup, and rollback capabilities.

### Pipeline Stages

```
Pre-Upgrade Validation
        |
    Backup (Cassandra + Helm values)     Download New Helm Charts
        |                                        |
        +----------------------------------------+
        |
  Upgrade cert-manager (optional)
        |
  Upgrade CRDs
        |
  Upgrade apigee-operator
        |
  Upgrade apigee-datastore
        |
  Upgrade apigee-telemetry
        |
  Upgrade apigee-redis
        |
  Upgrade apigee-ingress-manager
        |
  Upgrade apigee-org
        |
  Upgrade apigee-env (per environment, sequential)
        |
  Upgrade apigee-virtualhost (per env group, sequential)
        |
  Post-Upgrade Validation
        |
  [Automatic Rollback on Failure]
```

## Prerequisites

### GCP & Kubernetes

- A running Apigee hybrid installation (v1.13+)
- GKE cluster with `kubectl` access
- Helm v3.14.2+
- cert-manager installed in the cluster

### GitHub Repository Secrets

Configure the following secrets in your GitHub repository (`Settings > Secrets and variables > Actions`):

| Secret | Description |
|--------|-------------|
| `WIF_PROVIDER` | Workload Identity Federation provider resource name |
| `GCP_SERVICE_ACCOUNT` | GCP service account email for authentication |

#### Setting Up Workload Identity Federation

1. Create a Workload Identity Pool:
   ```bash
   gcloud iam workload-identity-pools create "github-pool" \
     --location="global" \
     --display-name="GitHub Actions Pool"
   ```

2. Create a Workload Identity Provider:
   ```bash
   gcloud iam workload-identity-pools providers create-oidc "github-provider" \
     --location="global" \
     --workload-identity-pool="github-pool" \
     --display-name="GitHub Provider" \
     --attribute-mapping="google.subject=assertion.sub,attribute.actor=assertion.actor,attribute.repository=assertion.repository" \
     --issuer-uri="https://token.actions.githubusercontent.com"
   ```

3. Grant the service account access:
   ```bash
   gcloud iam service-accounts add-iam-policy-binding "YOUR_SA@YOUR_PROJECT.iam.gserviceaccount.com" \
     --role="roles/iam.workloadIdentityUser" \
     --member="principalSet://iam.googleapis.com/projects/YOUR_PROJECT_NUMBER/locations/global/workloadIdentityPools/github-pool/attribute.repository/YOUR_GITHUB_ORG/YOUR_REPO"
   ```

4. Set the `WIF_PROVIDER` secret to:
   ```
   projects/YOUR_PROJECT_NUMBER/locations/global/workloadIdentityPools/github-pool/providers/github-provider
   ```

### Required IAM Permissions

The GCP service account needs:

- `roles/container.developer` (GKE access)
- `roles/apigee.admin` (Apigee management)
- `roles/storage.admin` (for Cassandra backups to GCS)

## Usage

### Running the Pipeline

1. Go to **Actions** > **Apigee Hybrid Upgrade** in your GitHub repository.
2. Click **Run workflow**.
3. Fill in the required parameters:

| Parameter | Example | Description |
|-----------|---------|-------------|
| `target_version` | `1.15` | Target Apigee hybrid version |
| `gcp_project_id` | `my-gcp-project` | GCP project ID |
| `apigee_org` | `my-apigee-org` | Apigee organization name |
| `cluster_name` | `apigee-cluster-1` | GKE cluster name |
| `cluster_region` | `us-central1` | GKE cluster region |
| `environments` | `dev,staging,prod` | Comma-separated environments |
| `environment_groups` | `default-group` | Comma-separated env groups |
| `dry_run` | `true` | Set to `false` for actual upgrade |

### Dry Run (Recommended First Step)

Always run with `dry_run: true` first to validate the upgrade plan without making changes:

```
dry_run: true
```

Review the workflow output, then re-run with `dry_run: false` to apply.

### Upgrading cert-manager

If your cert-manager version needs upgrading (check [supported versions](https://cloud.google.com/apigee/docs/hybrid/supported-platforms)):

```
upgrade_cert_manager: true
cert_manager_version: v1.17.2
```

## Configuration

### Helm Overrides

Edit `config/apigee-hybrid/overrides.yaml` with your environment-specific values before running the pipeline. Key sections:

- **GCP project and org**: `gcp.projectID`, `org`
- **Cluster info**: `k8sCluster.name`, `k8sCluster.region`
- **Cassandra**: replica count, storage, backup settings
- **Ingress**: gateway configuration, TLS
- **Runtime/MART/Synchronizer**: replica counts, resource limits
- **Service accounts**: Workload Identity or key file paths

See [config/apigee-hybrid/README.md](../config/apigee-hybrid/README.md) for details.

## Scripts

| Script | Description |
|--------|-------------|
| `scripts/apigee-hybrid/pre-upgrade-validation.sh` | Version detection, upgrade path validation, prerequisites check, cluster health |
| `scripts/apigee-hybrid/backup.sh` | Cassandra backup and Helm values export |
| `scripts/apigee-hybrid/upgrade-component.sh` | Generic Helm upgrade wrapper for any Apigee component |
| `scripts/apigee-hybrid/post-upgrade-validation.sh` | Version verification, component health, API connectivity, report generation |
| `scripts/apigee-hybrid/rollback.sh` | Automated rollback of all components in reverse order |

## Rollback

The pipeline includes automatic rollback on failure. If any upgrade step fails:

1. The `rollback` job triggers automatically.
2. Each Helm release is rolled back to its previous revision.
3. Rollback proceeds in reverse order (virtualhosts -> environments -> org -> ... -> operator).

For manual rollback:
```bash
# Rollback a specific component
helm rollback <release-name> <revision> -n apigee --timeout 10m --wait

# Or use the rollback script
./scripts/apigee-hybrid/rollback.sh \
  --namespace apigee \
  --environments "dev,staging,prod" \
  --env-groups "default-group"
```

## Upgrade Path Rules

- **Minor versions**: Upgrade one minor version at a time (e.g., 1.13 -> 1.14 -> 1.15).
- **Patch versions**: Can upgrade directly within the same minor (e.g., 1.15.0 -> 1.15.2).
- **Downgrades**: Not supported.

## Troubleshooting

### Common Issues

1. **CRD upgrade fails**: Ensure you have cluster-admin permissions.
2. **Cassandra pods stuck**: Check PVC status and storage class availability.
3. **Operator not ready**: Check logs with `kubectl logs -n apigee-system deployment/apigee-controller-manager`.
4. **Ingress not responding**: Verify TLS certificates and environment group configuration.

### Useful Commands

```bash
# Check Apigee component status
kubectl get pods -n apigee -o wide
kubectl get apigeeorganization -n apigee
kubectl get apigeeenvironment -n apigee

# Check Helm releases
helm list -n apigee
helm list -n apigee-system

# View operator logs
kubectl logs -n apigee-system deployment/apigee-controller-manager -f

# Check Cassandra status
kubectl exec -n apigee apigee-cassandra-default-0 -c apigee-cassandra -- nodetool status
```

## References

- [Upgrading Apigee hybrid (Google Docs)](https://cloud.google.com/apigee/docs/hybrid/v1.15/upgrade)
- [Apigee hybrid Helm Reference](https://cloud.google.com/apigee/docs/hybrid/v1.15/helm-reference)
- [Supported Platforms and Versions](https://cloud.google.com/apigee/docs/hybrid/supported-platforms)
- [Cassandra Backup and Recovery](https://cloud.google.com/apigee/docs/hybrid/v1.15/backup-recovery)
