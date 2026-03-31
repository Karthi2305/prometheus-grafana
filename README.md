# Prometheus & Grafana — Centralized Monitoring

> End-to-end observability setup covering VM-level monitoring (Ubuntu EC2, Windows EC2, Ubuntu Laptop) and Kubernetes monitoring (MicroK8s on-prem + AWS EKS cloud) — all feeding a single centralized Prometheus + Grafana server.

---

## Table of Contents

- [Architecture Overview](#architecture-overview)
- [What I Learned](#what-i-learned)
- [Core Components of Prometheus](#core-components-of-prometheus)
- [Exporters & Ports Reference](#exporters--ports-reference)
- [Part 1 — VM Setup (Centralized Server)](#part-1--vm-setup-centralized-server)
- [Part 2 — Kubernetes Monitoring](#part-2--kubernetes-monitoring)
- [Repository Structure](#repository-structure)
- [Quick Start](#quick-start)

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────┐
│              Ubuntu EC2 — Central Server                     │
│         Prometheus (:9090)   Grafana (:3000)                 │
│         Alertmanager (:9093)                                 │
└──────────┬──────────────────────┬───────────────────────────┘
           │  PULL metrics        │  PULL metrics
     ──────┴──────          ──────┴──────
     │           │          │           │
┌────┴───┐  ┌───┴────┐  ┌──┴──────┐  ┌──┴──────┐
│Windows │  │ Ubuntu │  │MicroK8s │  │  EKS    │
│ EC2    │  │ Laptop │  │On-Prem  │  │  Cloud  │
│:9182   │  │ :9100  │  │K8s      │  │  K8s    │
└────────┘  └────────┘  └─────────┘  └─────────┘
windows_    node_       node-exporter  node-exporter
exporter    exporter    DaemonSet      DaemonSet
            (SSH        + kube-state-  + kube-state-
             tunnel)    metrics        metrics
```

**Key Design Decision:** Prometheus and Grafana are hosted on a stable VM — never inside the Kubernetes cluster. This ensures:
- Metric history survives cluster maintenance and node restarts
- Grafana dashboards are never lost during pod evictions
- One centralized view for VMs + K8s + any future targets

---

## What I Learned

### Prometheus vs Grafana — Core Difference

| Tool | Role | Data |
|------|------|------|
| **Prometheus** | Metric collector + storage + query engine | Pulls and stores all metrics |
| **Grafana** | Visualization only | Reads from Prometheus via PromQL |

Grafana is a pure visualizer — it connects to any data source (Prometheus, Elasticsearch, CloudWatch, etc.) and renders dashboards. It holds no metric data itself.

### The Pull Model

Prometheus does **not** receive metrics automatically. It actively pulls (scrapes) from every target on a configured interval (default: 15 seconds). This is the opposite of a push model.

- If a target goes down → Prometheus knows immediately (scrape fails)
- No firewall holes needed outward from targets
- Prometheus controls the schedule — no dependency on targets

**Exception:** Pushgateway (:9091) — used for short-lived batch jobs and cron jobs that run and exit before Prometheus can scrape them.

---

## Core Components of Prometheus

### 1. Prometheus Server
The main engine. Has three internal jobs:
- **Collect metrics** — scraper manager pulls from all configured targets
- **Store metrics** — writes to TSDB (Time Series Database)
- **Serve metrics** — exposes PromQL API for Grafana and the UI

### 2. TSDB — Time Series Database
Prometheus stores metrics as time-stamped series because monitoring data is always about *change over time*.

```
node_cpu_seconds_total{mode="idle"} 1234.5  @timestamp
node_cpu_seconds_total{mode="idle"} 1235.1  @timestamp+15s
node_cpu_seconds_total{mode="idle"} 1235.8  @timestamp+30s
```

- **Default storage location:** `/var/lib/prometheus`
- **Default retention:** 15 days (configurable — we use 30 days)
- **Format:** Compressed chunks on disk, optimized for time-range queries

### 3. Scrape Manager
Executes the pull model. Reads `prometheus.yml` → builds target list → sends HTTP GET to `<target>/metrics` every `scrape_interval`. Handles retries, timeouts, and relabeling.

### 4. PromQL Query Engine
Prometheus Query Language — used to analyze and retrieve metrics in both:
- Grafana UI (to build dashboard panels)
- Prometheus UI at `:9090` (to explore raw metrics)

```promql
# CPU usage percentage
100 - (rate(node_cpu_seconds_total{mode="idle"}[5m]) * 100)

# p99 latency
histogram_quantile(0.99, rate(http_duration_seconds_bucket[5m]))

# Pod restart count last hour
increase(kube_pod_container_status_restarts_total[1h])
```

### 5. Alertmanager Integration
Prometheus detects problems via alert rules — but does **not** send notifications directly. It forwards firing alerts to Alertmanager (:9093), which handles:
- Routing alerts to the right receiver (Slack, email, PagerDuty)
- Grouping related alerts to prevent alert storms
- Silencing alerts during planned maintenance
- Deduplication of repeated alerts

---

## Exporters & Ports Reference

Exporters are agents that run on targets and expose metrics at a `/metrics` HTTP endpoint. Prometheus scrapes `http://<host>:<port>/metrics` on each configured target.

| Exporter | Port | Protocol | Purpose |
|----------|------|----------|---------|
| **Prometheus server** | 9090 | HTTP | UI, API, metric queries |
| **Pushgateway** | 9091 | HTTP | Accept pushed metrics from batch/cron jobs |
| **Alertmanager** | 9093 | HTTP | Alert UI and alert routing configuration |
| **Node Exporter** | 9100 | HTTP | Linux/Ubuntu OS metrics — CPU, memory, disk, network |
| **Blackbox Exporter** | 9115 | HTTP | Endpoint probing — HTTP, DNS, TCP, ICMP ping |
| **MySQL Exporter** | 9104 | HTTP | MySQL database metrics |
| **PostgreSQL Exporter** | 9187 | HTTP | PostgreSQL database metrics |
| **cAdvisor** | 8080 | HTTP | Container CPU, memory, filesystem metrics |
| **kube-state-metrics** | 8080 | HTTP | Kubernetes object states — pod phase, replica count |
| **Windows Exporter** | 9182 | HTTP | Windows OS metrics — CPU, memory, disk, IIS |
| **kubelet metrics** | 10250 | HTTPS | Node + container metrics (requires bearer token) |

> **Note on ports:** Prometheus cannot directly read OS metrics. Exporters bridge this gap — they read OS/app metrics and expose them in Prometheus format at `/metrics`. Example: `http://10.0.0.5:9100/metrics`

---

## Part 1 — VM Setup (Centralized Server)

> Full step-by-step commands are in [`docs/vm-setup.md`](docs/vm-setup.md)

### Machines

| Machine | OS | Role | Exporter |
|---------|-----|------|----------|
| EC2 #1 | Ubuntu 22.04 | Central server | Prometheus + Grafana |
| EC2 #2 | Windows Server | Monitored target | windows_exporter :9182 |
| Laptop | Ubuntu | Monitored target | node_exporter :9100 |

### Why Linux for the Central Server

Prometheus and Grafana are natively built for Linux. All documentation, Docker images, and systemd service patterns assume Linux. Key advantages:
- `systemctl` — proper service management with auto-restart
- `promtool check config` — built-in config validation
- Free tier eligible on AWS (no Windows license cost)
- Same OS as Kubernetes nodes — zero context switch when moving to K8s

### Laptop Exposure via SSH Reverse Tunnel

Your laptop has no fixed public IP reachable from AWS. Solution — reverse SSH tunnel:

```bash
# Run on your laptop
# EC2 port 9101 → your laptop's node_exporter :9100
ssh -i /path/to/key.pem \
    -R 9101:localhost:9100 \
    -N ubuntu@<EC2-PUBLIC-IP>
```

Prometheus on EC2 then scrapes `localhost:9101` — which tunnels to your laptop.

### Grafana Dashboard IDs

| ID | Name | Covers |
|----|------|--------|
| 1860 | Node Exporter Full | Ubuntu laptop metrics |
| 10467 | Windows Exporter Full | Windows EC2 metrics |
| 3662 | Prometheus 2.0 Stats | Prometheus self-monitoring |

---

## Part 2 — Kubernetes Monitoring

> Full YAML files are in [`kubernetes/`](kubernetes/) | Deep concepts in [`docs/k8s-monitoring.md`](docs/k8s-monitoring.md)

### Why Prometheus Must NOT Live Inside the Cluster

Cloud K8s clusters (EKS) have scheduled maintenance 2-3 times per month — node patches, version upgrades, node replacement. If Prometheus runs as a pod:
- Pod gets evicted → metric history wiped
- Grafana pod restarts → dashboard reconfiguration needed
- Monitoring goes down during maintenance → exactly when you need it most

**Correct approach:** Only deploy lightweight stateless exporters inside the cluster. Prometheus and Grafana stay on the stable EC2.

### Two Types of Kubernetes Metrics

| Type | Collected by | Port | What it answers |
|------|-------------|------|-----------------|
| **OS / Node level** | node-exporter DaemonSet | 9100 | How much CPU/RAM is this node using? |
| **Container / Pod level** | kubelet + cAdvisor (built-in) | 10250 | How much CPU is this specific pod using? |
| **K8s Object State** | kube-state-metrics | 8080 | Is this deployment healthy? Pod running? |

### The Three YAMLs Deployed Inside the Cluster

```
kubernetes/
├── 01-rbac.yaml                  # ServiceAccount + ClusterRole + ClusterRoleBinding
├── 02-node-exporter-daemonset.yaml  # DaemonSet + NodePort Service
└── 03-kube-state-metrics.yaml    # Deployment + Service + its own RBAC
```

**Nothing else lives in the cluster.** No Prometheus, no Grafana, no ConfigMaps for Prometheus config.

### How DaemonSet Works

A DaemonSet guarantees exactly **1 pod per node, always**:
- New node joins cluster → DaemonSet auto-schedules pod on it
- Node removed → pod cleaned up automatically
- Perfect for node-exporter — you always need exactly one collector per node

### Why hostPID/hostNetwork/hostIPC Must Be True

```yaml
hostPID: true      # See real host processes via /proc — not just container
hostNetwork: true  # Use real network interfaces — not virtual pod network
hostIPC: true      # Access real host IPC stats
```

Without these, node-exporter runs in an isolated container namespace and only sees its own tiny container — useless for node metrics.

### RBAC — The Security Gateway

```
ServiceAccount  →  Identity of the Prometheus pod
ClusterRole     →  What API resources it can read (get/list/watch)
ClusterRoleBinding → Links ServiceAccount to ClusterRole
```

Kubernetes auto-mounts 3 files into the Prometheus pod:
```
/var/run/secrets/kubernetes.io/serviceaccount/token    ← JWT bearer token
/var/run/secrets/kubernetes.io/serviceaccount/ca.crt   ← Cluster CA certificate
/var/run/secrets/kubernetes.io/serviceaccount/namespace ← "monitoring"
```

These are referenced in `prometheus.yml` — NOT in the RBAC YAML:
```yaml
tls_config:
  ca_file: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
bearer_token_file: /var/run/secrets/kubernetes.io/serviceaccount/token
```

### Two Independent Scrape Paths

**Path 1 — Node + Container metrics (HTTPS + bearer token required)**
```
Prometheus → HTTPS + bearer token → kubelet:10250/metrics/cadvisor
             API server checks RBAC → allowed
             kubelet returns container metrics → Prometheus stores
```

**Path 2 — K8s object state (plain HTTP, no auth)**
```
Prometheus → HTTP → kube-state-metrics:8080/metrics
             Returns: kube_pod_status_phase, kube_deployment_replicas...
             kube-state-metrics handles its own K8s API auth internally
```

### MicroK8s vs EKS Differences

| Concern | MicroK8s (laptop) | EKS (AWS cloud) |
|---------|-------------------|-----------------|
| Access from EC2 | SSH reverse tunnel | Direct VPC private IP |
| Node replacement | Manual — you control | AWS auto-replaces during maintenance |
| Service discovery | Static targets in prometheus.yml | Full `kubernetes_sd_configs` |
| RBAC YAMLs | Identical | Identical |
| Cost | Free | ~$0.10/hr control plane + EC2 nodes |

### Multi-Cluster prometheus.yml

```yaml
# MicroK8s — via SSH tunnel
- job_name: 'microk8s-node-exporter'
  static_configs:
    - targets: ['localhost:9101']
      labels:
        cluster: 'microk8s'
        env: 'onprem'

- job_name: 'microk8s-kube-state-metrics'
  static_configs:
    - targets: ['localhost:9102']
      labels:
        cluster: 'microk8s'
        env: 'onprem'

# EKS — direct VPC scraping
- job_name: 'eks-node-exporter'
  static_configs:
    - targets:
        - '<EKS-NODE-1-PRIVATE-IP>:31900'
        - '<EKS-NODE-2-PRIVATE-IP>:31900'
      labels:
        cluster: 'eks-prod'
        env: 'cloud'
```

### Grafana Multi-Cluster Dashboard Variable

```
Dashboard Settings → Variables → Add variable
  Name:  cluster
  Type:  Query
  Query: label_values(node_cpu_seconds_total, cluster)
  # Auto-populates: microk8s, eks-prod
```

Then every panel uses `{cluster="$cluster"}` — one dropdown switches your entire dashboard view.

### K8s Dashboard IDs

| ID | Name | Data source |
|----|------|-------------|
| 315 | Kubernetes cluster monitoring | Prometheus |
| 13770 | Kubernetes all-in-one | Prometheus |
| 7249 | Kubernetes pods | Prometheus |
| 6417 | Kubernetes deployments | Prometheus |
| 1860 | Node Exporter Full | Prometheus |

---

## Repository Structure

```
prometheus-grafana/
│
├── README.md                          ← You are here
│
├── docs/
│   ├── vm-setup.md                    ← Full VM installation guide
│   ├── k8s-monitoring.md             ← Deep K8s concepts and flow
│   └── troubleshooting.md            ← Common errors and fixes
│
├── configs/
│   ├── prometheus/
│   │   └── prometheus.yml            ← Central Prometheus config (all jobs)
│   ├── grafana/
│   │   └── datasource.yaml          ← Grafana datasource provisioning
│   └── alertmanager/
│       └── alertmanager.yml         ← Alertmanager routing config
│
├── exporters/
│   ├── linux/
│   │   └── node-exporter.service    ← systemd service for node_exporter
│   └── windows/
│       └── install-windows-exporter.ps1  ← PowerShell install script
│
├── kubernetes/
│   ├── 01-rbac.yaml                 ← ServiceAccount + ClusterRole + Binding
│   ├── 02-node-exporter-daemonset.yaml  ← DaemonSet + NodePort Service
│   └── 03-kube-state-metrics.yaml   ← Deployment + Service + RBAC
│
└── scripts/
    ├── install-prometheus.sh        ← Prometheus install on Ubuntu
    ├── install-grafana.sh           ← Grafana install on Ubuntu
    └── setup-ssh-tunnel.sh          ← SSH reverse tunnel helper
```

---

## Quick Start

### 1. Central Server (Ubuntu EC2)
```bash
chmod +x scripts/install-prometheus.sh scripts/install-grafana.sh
./scripts/install-prometheus.sh
./scripts/install-grafana.sh
```

### 2. Apply K8s YAMLs (both MicroK8s and EKS)
```bash
kubectl create namespace monitoring
kubectl apply -f kubernetes/01-rbac.yaml
kubectl apply -f kubernetes/02-node-exporter-daemonset.yaml
kubectl apply -f kubernetes/03-kube-state-metrics.yaml
kubectl get pods -n monitoring
```

### 3. Verify All Targets
```
http://<EC2-PUBLIC-IP>:9090/targets
# All jobs should show state: UP
```

### 4. Access Grafana
```
http://<EC2-PUBLIC-IP>:3000
Username: admin  |  Password: admin (change on first login)
```

---

## References

- [Prometheus Documentation](https://prometheus.io/docs/)
- [Grafana Documentation](https://grafana.com/docs/)
- [node_exporter releases](https://github.com/prometheus/node_exporter/releases)
- [windows_exporter releases](https://github.com/prometheus-community/windows_exporter/releases)
- [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics)
