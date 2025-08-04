<!--
SPDX-FileCopyrightText: Copyright (c) 2025 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
SPDX-License-Identifier: Apache-2.0

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
-->

# Dynamo Metrics in Kubernetes

## Overview

This guide walks through setting up metrics collection and visualization for Dynamo deployments in Kubernetes using Prometheus Operator. While Dynamo components expose metrics endpoints compatible with various observability stacks, this guide focuses on the Prometheus/Grafana stack.

For general metrics information and capabilities, see the [Metrics Guide](metrics.md).

## Prerequisites

- A Kubernetes cluster with admin access
- `kubectl` configured to access your cluster
- Helm v3 installed

## Installing Prometheus Operator

The [Prometheus Operator](https://github.com/prometheus-operator/prometheus-operator) provides Kubernetes-native deployment and management of Prometheus and related monitoring components.

```bash
# Add prometheus-community repo
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update

# Install prometheus-operator
helm install prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --create-namespace
```

Verify the installation by checking if the PodMonitor CRD is available:

```bash
kubectl get crd podmonitors.monitoring.coreos.com
```

You should see output indicating the CRD exists. If not, wait a few minutes and try again as CRD creation can take some time.

## Exposing metrics from a DynamoGraphDeployment

1. Deploy a DynamoGraphDeployment:

```bash
kubectl apply -f components/backends/vllm/deploy/agg.yaml
```

Here we deploy a simple Dynamo graph for the vllm backend. It will spawn Kubernetes pods for the Frontend and Worker components. Each component will expose a /metrics endpoint that Prometheus can scrape to introspect Dynamo Runtime metrics.

2. Create PodMonitors for the DynamoGraphDeployment components. Save the following as `dynamo-podmonitors.yaml`:

```yaml
# PodMonitor for Frontend component
apiVersion: monitoring.coreos.com/v1
kind: PodMonitor
metadata:
  name: dynamo-frontend-monitor
  namespace: monitoring
spec:
  selector:
    matchLabels:
      nvidia.com/dynamo-component: Frontend
      nvidia.com/dynamo-namespace: vllm-agg
  podMetricsEndpoints:
  - port: http  # Frontend exposes metrics on its HTTP port
    path: /metrics
    interval: 15s
---
# PodMonitor for Worker component
apiVersion: monitoring.coreos.com/v1
kind: PodMonitor
metadata:
  name: dynamo-worker-monitor
  namespace: monitoring
spec:
  selector:
    matchLabels:
      nvidia.com/dynamo-component: VllmDecodeWorker
      nvidia.com/dynamo-namespace: vllm-agg
  podMetricsEndpoints:
  - port: 9090  # Worker uses DYN_SYSTEM_PORT (9090)
    path: /metrics
    interval: 15s
```

Apply the PodMonitors:

```bash
kubectl apply -f dynamo-podmonitors.yaml
```

The DynamoGraphDeployment automatically labels each pod with `nvidia.com/dynamo-component` and `nvidia.com/dynamo-namespace` based on the service configuration. These labels allow the PodMonitors to identify which pods to scrape metrics from. The Frontend component exposes metrics on its HTTP port (8000), while other components like the VllmDecodeWorker expose metrics on their configured DYN_SYSTEM_PORT (9090). These monitors tell Prometheus which endpoints to scrape and how often to collect metrics from each component.

## Accessing Metrics

### Prometheus

Now 

1. Port-forward the Prometheus service:
```bash
kubectl port-forward -n monitoring svc/prometheus-operated 9090:9090
```

2. Access the Prometheus UI at `http://localhost:9090`
3. Use PromQL to query Dynamo metrics (e.g., `dynamo_frontend_requests_total`)

### Grafana

1. Port-forward the Grafana service:
```bash
kubectl port-forward -n monitoring svc/prometheus-grafana 3000:80
```

2. Access Grafana at `http://localhost:3000` (default credentials: admin/prom-operator)
3. Import the Dynamo dashboards from `deploy/metrics/grafana_dashboards/`

## Metrics

For detailed metrics information and examples, see the [metrics implementation guide](../../deploy/metrics/README.md#implementation-examples). 