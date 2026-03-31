# Kubernetes Monitoring — Deep Concepts

---

## The 7-Layer Metrics Flow

### Layer 1 — Physical Hardware (The Node)
A K8s node is just a Linux VM. The kernel tracks all resource usage in:
- `/proc` — CPU, memory, process stats
- `/sys` — hardware, network, filesystem info

### Layer 2 — node-exporter DaemonSet (Port 9100)
Reads `/proc` and `/sys` and exposes them as Prometheus metrics.

**Why DaemonSet:**
- Guarantees exactly 1 pod per node, always
- New node added → pod auto-scheduled
- Node removed → pod auto-cleaned

**Why hostPID/hostNetwork/hostIPC = true:**
Without these, the pod is isolated in its own namespace and only sees its own container metrics. With these flags, it breaks isolation and reads real host kernel data.

```yaml
hostPID: true      # real host /proc — not container process tree
hostNetwork: true  # real network interfaces — not pod virtual network
hostIPC: true      # real host IPC stats
```

Host filesystem mounts:
```yaml
volumes:
  - name: sys
    hostPath:
      path: /sys       # real host /sys mounted into container as /host/sys
  - name: root
    hostPath:
      path: /          # real host / mounted into container as /host/root
```

### Layer 3 — kubelet + cAdvisor (Port 10250, HTTPS)
- **kubelet** — Kubernetes agent on every node. Starts/stops pods, monitors health
- **cAdvisor** — embedded inside kubelet. Reads container runtime (containerd) for per-pod metrics

```
container_cpu_usage_seconds_total{pod="my-app-xyz"}
container_memory_working_set_bytes{pod="my-app-xyz"}
```

Requires HTTPS + bearer token to scrape (RBAC protected).

### Layer 4 — kube-state-metrics (Port 8080, HTTP)
Connects to K8s API and **generates** metrics about K8s object states.

**Does NOT convert others' metrics — generates its own from the API.**

| kubectl shows | kube-state-metrics exposes |
|--------------|---------------------------|
| Pod: Running | `kube_pod_status_phase{phase="Running"} 1` |
| Deployment: 3/3 | `kube_deployment_spec_replicas 3` + `kube_deployment_status_replicas_available 3` |
| Restarts: 5 | `kube_pod_container_status_restarts_total 5` |

**Why only 1 instance needed:** It talks to the central API server — one connection covers the entire cluster. Unlike node-exporter which needs one per node.

### Layer 5 — RBAC (The Security Gateway)

```
ServiceAccount  =  Identity of the Prometheus pod
ClusterRole     =  List of allowed API operations
ClusterRoleBinding = Links ServiceAccount to ClusterRole
```

**Why ClusterRole not Role:**
- Role = namespace-scoped (only monitoring namespace)
- ClusterRole = cluster-wide (all namespaces)
- Prometheus needs to discover pods/nodes across ALL namespaces

**Auto-mounted files (no manual action required):**
```
/var/run/secrets/kubernetes.io/serviceaccount/token      ← JWT bearer token
/var/run/secrets/kubernetes.io/serviceaccount/ca.crt     ← Cluster CA cert
/var/run/secrets/kubernetes.io/serviceaccount/namespace  ← "monitoring"
```

**Verification flow on every scrape:**
1. Prometheus reads token from auto-mounted path
2. Opens HTTPS to `kubelet:10250/metrics/cadvisor`
3. Uses `ca.crt` to verify kubelet TLS cert (real kubelet, not imposter)
4. Sends `Authorization: Bearer eyJhbGci...` header
5. Kubelet asks API server: is this token valid?
6. API server checks RBAC → ClusterRoleBinding → ClusterRole → YES
7. Kubelet returns metrics → Prometheus stores in TSDB

### Layer 6 — Two Independent Scrape Paths

```
Path 1 (HTTPS + bearer token):
Prometheus → kubelet:10250 → RBAC check → container metrics returned

Path 2 (plain HTTP, no auth):
Prometheus → kube-state-metrics:8080 → K8s object metrics returned
```

**RBAC is a gatekeeper — not a pipe.** It checks the token and grants/denies. After granting, metrics go directly back to Prometheus. kube-state-metrics is completely separate.

### Layer 7 — Grafana Queries via PromQL

```promql
# CPU per node
100 - (rate(node_cpu_seconds_total{mode="idle",cluster="eks-prod"}[5m]) * 100)

# Pod memory usage
container_memory_working_set_bytes{pod="my-app",cluster="eks-prod"}

# Deployment replica mismatch (something broken)
kube_deployment_spec_replicas != kube_deployment_status_replicas_available

# Pod restart rate
increase(kube_pod_container_status_restarts_total[1h])
```

---

## Where Certificates Are Attached

| What | Where defined | Where used |
|------|--------------|------------|
| Permissions | RBAC YAML — ClusterRole | K8s API checks this |
| Identity | RBAC YAML — ServiceAccount | K8s creates JWT from this |
| Token | Auto-mounted by K8s | `bearer_token_file` in prometheus.yml |
| CA cert | Auto-mounted by K8s | `tls_config.ca_file` in prometheus.yml |
| External (EC2) | Extracted manually | `/etc/prometheus/eks-token` and `eks-ca.crt` |

The RBAC YAML never contains certificates or tokens. They live in prometheus.yml only.

---

## MicroK8s vs EKS

| Concern | MicroK8s | EKS |
|---------|----------|-----|
| Node access from EC2 | SSH reverse tunnel | Direct VPC private IP |
| New nodes auto-discovered | DaemonSet handles it | DaemonSet handles it |
| RBAC YAMLs | Identical | Identical |
| Maintenance | You control | AWS schedules (2-3x/month) |
| Exporter restart on maintenance | Auto-recovers, Prometheus gap closes | Auto-recovers, Prometheus gap closes |
| Cost | Free | ~$0.10/hr + EC2 nodes |
