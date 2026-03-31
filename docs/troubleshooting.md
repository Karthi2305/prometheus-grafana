# Troubleshooting Guide

## Target Shows DOWN in Prometheus

| Symptom | Likely Cause | Fix |
|---------|-------------|-----|
| Connection refused | Exporter not running | `sudo systemctl status node_exporter` |
| Timeout | Security Group blocking port | Add inbound rule for correct port |
| Timeout on Windows EC2 | Windows Firewall blocking | Run `New-NetFirewallRule` command |
| SSH tunnel target DOWN | Tunnel disconnected | Re-run `ssh -R` command on laptop |

## RBAC / Auth Errors

```bash
# 403 Forbidden from kubelet
# → ClusterRoleBinding references wrong ServiceAccount name or namespace
kubectl describe clusterrolebinding prometheus

# Verify ServiceAccount exists
kubectl get serviceaccount -n monitoring
```

## Config Errors

```bash
# Always validate before reload
promtool check config /etc/prometheus/prometheus.yml

# Reload without restart
curl -X POST http://localhost:9090/-/reload

# Check Prometheus logs
sudo journalctl -u prometheus -f
```

## K8s Pod Issues

```bash
# Check all monitoring pods
kubectl get pods -n monitoring

# Describe failing pod
kubectl describe pod <pod-name> -n monitoring

# Check pod logs
kubectl logs -n monitoring deployment/kube-state-metrics
kubectl logs -n monitoring daemonset/node-exporter
```

## Grafana Shows "No Data"

1. Check data source URL: `http://localhost:9090` (not the EC2 public IP)
2. Verify job name in panel query matches `prometheus.yml` job_name exactly
3. Check Prometheus targets page — is the job UP?
4. Test PromQL in Prometheus UI first before adding to Grafana panel

## SSH Tunnel Drops Repeatedly

```bash
# Use autossh for persistent tunnels
sudo apt install autossh

autossh -M 0 \
    -i /path/to/key.pem \
    -R 9101:localhost:9100 \
    -R 9102:localhost:31800 \
    -N ubuntu@<EC2-PUBLIC-IP> &
```
