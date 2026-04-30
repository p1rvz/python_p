# Apigee Hybrid Configuration

This directory contains Helm override templates for the Apigee hybrid upgrade pipeline.

## Files

| File | Description |
|------|-------------|
| `overrides.yaml` | Main Helm values override template. Copy and customize for your environment. |

## Setup

1. Copy `overrides.yaml` to a new file for your environment:
   ```bash
   cp overrides.yaml overrides-dev.yaml
   ```

2. Fill in the placeholder values (`YOUR_*`) with your actual GCP project, org, and cluster details.

3. If using service account key files, place them in the appropriate Helm chart directories as described in the [Apigee documentation](https://cloud.google.com/apigee/docs/hybrid/v1.15/upgrade).

4. For Workload Identity Federation (recommended), configure your GKE cluster and skip the `serviceAccountPaths` section.

## References

- [Apigee Hybrid Helm Reference](https://cloud.google.com/apigee/docs/hybrid/v1.15/helm-reference)
- [Apigee Hybrid Configuration Reference](https://cloud.google.com/apigee/docs/hybrid/v1.15/config-prop-ref)
