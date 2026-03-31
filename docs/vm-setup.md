# VM Setup — Centralized Prometheus & Grafana

> Machine 1 = Ubuntu EC2 (central server — Prometheus + Grafana)
> Machine 2 = Windows EC2 (monitored target)
> Machine 3 = Ubuntu Laptop (monitored target)

---

## Machine 1 — Ubuntu EC2 (Central Server)

**EC2 Launch Settings:**
- AMI: Ubuntu Server 22.04 LTS (free tier eligible)
- Instance type: t3.small (2 vCPU, 2GB RAM)
- Security group: ports 22 (SSH), 9090 (Prometheus), 3000 (Grafana)

### Step 1 — Install Prometheus

```bash
# Update system
sudo apt update && sudo apt upgrade -y

# Create dedicated prometheus user (no login, no home dir)
sudo useradd --no-create-home --shell /bin/false prometheus

# Create directories
sudo mkdir /etc/prometheus
sudo mkdir /var/lib/prometheus

# Download Prometheus
wget https://github.com/prometheus/prometheus/releases/download/v2.51.0/prometheus-2.51.0.linux-amd64.tar.gz

# Extract
tar xvf prometheus-2.51.0.linux-amd64.tar.gz

# Move binaries
sudo mv prometheus-2.51.0.linux-amd64/prometheus /usr/local/bin/
sudo mv prometheus-2.51.0.linux-amd64/promtool /usr/local/bin/

# Move config files
sudo mv prometheus-2.51.0.linux-amd64/consoles /etc/prometheus/
sudo mv prometheus-2.51.0.linux-amd64/console_libraries /etc/prometheus/

# Set ownership
sudo chown -R prometheus:prometheus /etc/prometheus /var/lib/prometheus
sudo chown prometheus:prometheus /usr/local/bin/prometheus /usr/local/bin/promtool

# Clean up
rm -rf prometheus-2.51.0.linux-amd64 prometheus-2.51.0.linux-amd64.tar.gz
```

### Step 2 — Write the Prometheus Config

```bash
sudo nano /etc/prometheus/prometheus.yml
```

```yaml
global:
  scrape_interval: 15s
  evaluation_interval: 15s

scrape_configs:

  # Prometheus monitors itself
  - job_name: 'prometheus'
    static_configs:
      - targets: ['localhost:9090']

  # Windows EC2 target
  - job_name: 'windows-ec2'
    static_configs:
      - targets: ['<WINDOWS-EC2-PRIVATE-IP>:9182']
        labels:
          instance: 'windows-ec2'
          os: 'windows'

  # Ubuntu laptop via SSH tunnel
  - job_name: 'ubuntu-laptop'
    static_configs:
      - targets: ['localhost:9101']
        labels:
          instance: 'ubuntu-laptop'
          os: 'linux'
```

```bash
# Fix ownership
sudo chown prometheus:prometheus /etc/prometheus/prometheus.yml

# Validate — must say SUCCESS
promtool check config /etc/prometheus/prometheus.yml
```

### Step 3 — Create Prometheus systemd Service

```bash
sudo nano /etc/systemd/system/prometheus.service
```

```ini
[Unit]
Description=Prometheus
Wants=network-online.target
After=network-online.target

[Service]
User=prometheus
Group=prometheus
Type=simple
Restart=on-failure
ExecStart=/usr/local/bin/prometheus \
  --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus/ \
  --storage.tsdb.retention.time=30d \
  --web.listen-address=0.0.0.0:9090

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable prometheus
sudo systemctl start prometheus

# Verify — look for "active (running)"
sudo systemctl status prometheus
```

Open: `http://<EC2-PUBLIC-IP>:9090`

### Step 4 — Install Grafana

```bash
sudo apt install -y apt-transport-https software-properties-common wget
sudo mkdir -p /etc/apt/keyrings/
wget -q -O - https://apt.grafana.com/gpg.key | gpg --dearmor | sudo tee /etc/apt/keyrings/grafana.gpg > /dev/null
echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" | sudo tee /etc/apt/sources.list.d/grafana.list
sudo apt update
sudo apt install -y grafana
sudo systemctl enable grafana-server
sudo systemctl start grafana-server
sudo systemctl status grafana-server
```

Open: `http://<EC2-PUBLIC-IP>:3000` — Login: `admin` / `admin`

### Step 5 — Connect Grafana to Prometheus

1. Left sidebar → **Connections** → **Data sources**
2. **Add new data source** → select **Prometheus**
3. URL: `http://localhost:9090`
4. **Save & Test** → must show green "Data source is working"

---

## Machine 2 — Windows EC2 (Monitored Target)

**EC2 Launch Settings:**
- Instance type: t2.micro
- Security group: ports 3389 (RDP), 9182 (windows_exporter — from central EC2 private IP only)

### Step 1 — Install Windows Exporter (PowerShell as Administrator)

```powershell
# Download MSI installer
Invoke-WebRequest -Uri "https://github.com/prometheus-community/windows_exporter/releases/download/v0.25.1/windows_exporter-0.25.1-amd64.msi" -OutFile "C:\windows_exporter.msi"

# Install silently — auto-creates Windows service on port 9182
Start-Process msiexec.exe -Wait -ArgumentList '/I C:\windows_exporter.msi /quiet'

# Verify service is running
Get-Service windows_exporter
```

### Step 2 — Open Port 9182 in Windows Firewall

AWS Security Group alone is not enough — Windows has its own internal firewall:

```powershell
New-NetFirewallRule `
  -DisplayName "Windows Exporter Prometheus" `
  -Direction Inbound `
  -Protocol TCP `
  -LocalPort 9182 `
  -Action Allow
```

### Step 3 — Verify Exporter

```powershell
Invoke-WebRequest -Uri "http://localhost:9182/metrics" -UseBasicParsing | Select-Object -ExpandProperty Content | Select-Object -First 10
```

---

## Machine 3 — Ubuntu Laptop (Monitored Target)

### Step 1 — Install Node Exporter

```bash
wget https://github.com/prometheus/node_exporter/releases/download/v1.7.0/node_exporter-1.7.0.linux-amd64.tar.gz
tar xvf node_exporter-1.7.0.linux-amd64.tar.gz
sudo mv node_exporter-1.7.0.linux-amd64/node_exporter /usr/local/bin/
rm -rf node_exporter-1.7.0.linux-amd64 node_exporter-1.7.0.linux-amd64.tar.gz
```

```bash
sudo nano /etc/systemd/system/node_exporter.service
```

```ini
[Unit]
Description=Node Exporter
After=network.target

[Service]
User=$USER
ExecStart=/usr/local/bin/node_exporter

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable node_exporter
sudo systemctl start node_exporter

# Test locally
curl http://localhost:9100/metrics | head -20
```

### Step 2 — SSH Reverse Tunnel to EC2

```bash
# EC2 port 9101 tunnels to laptop localhost:9100
ssh -i /path/to/your-key.pem \
    -R 9101:localhost:9100 \
    -N ubuntu@<EC2-PUBLIC-IP>
```

---

## Final Verification

Open `http://<EC2-PUBLIC-IP>:9090/targets`

| Job | Target | Expected State |
|-----|--------|---------------|
| prometheus | localhost:9090 | UP |
| windows-ec2 | `<private-ip>:9182` | UP |
| ubuntu-laptop | localhost:9101 | UP |

## Import Dashboards in Grafana

Dashboards → Import → enter ID → select Prometheus → Import

| ID | Name | Covers |
|----|------|--------|
| 1860 | Node Exporter Full | Ubuntu laptop |
| 10467 | Windows Exporter Full | Windows EC2 |
| 3662 | Prometheus 2.0 Stats | Prometheus itself |
