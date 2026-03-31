#!/bin/bash
# install-prometheus.sh — Run on Ubuntu EC2 central server

set -e

PROMETHEUS_VERSION="2.51.0"

echo "==> Updating system..."
sudo apt update && sudo apt upgrade -y

echo "==> Creating prometheus user..."
sudo useradd --no-create-home --shell /bin/false prometheus 2>/dev/null || true

echo "==> Creating directories..."
sudo mkdir -p /etc/prometheus /var/lib/prometheus

echo "==> Downloading Prometheus v${PROMETHEUS_VERSION}..."
wget "https://github.com/prometheus/prometheus/releases/download/v${PROMETHEUS_VERSION}/prometheus-${PROMETHEUS_VERSION}.linux-amd64.tar.gz"
tar xvf "prometheus-${PROMETHEUS_VERSION}.linux-amd64.tar.gz"

echo "==> Installing binaries..."
sudo mv "prometheus-${PROMETHEUS_VERSION}.linux-amd64/prometheus" /usr/local/bin/
sudo mv "prometheus-${PROMETHEUS_VERSION}.linux-amd64/promtool" /usr/local/bin/
sudo mv "prometheus-${PROMETHEUS_VERSION}.linux-amd64/consoles" /etc/prometheus/
sudo mv "prometheus-${PROMETHEUS_VERSION}.linux-amd64/console_libraries" /etc/prometheus/

echo "==> Setting permissions..."
sudo chown -R prometheus:prometheus /etc/prometheus /var/lib/prometheus
sudo chown prometheus:prometheus /usr/local/bin/prometheus /usr/local/bin/promtool

echo "==> Cleaning up..."
rm -rf "prometheus-${PROMETHEUS_VERSION}.linux-amd64" "prometheus-${PROMETHEUS_VERSION}.linux-amd64.tar.gz"

echo "==> Copying config..."
sudo cp "$(dirname "$0")/../configs/prometheus/prometheus.yml" /etc/prometheus/prometheus.yml
sudo chown prometheus:prometheus /etc/prometheus/prometheus.yml

echo "==> Installing systemd service..."
sudo tee /etc/systemd/system/prometheus.service > /dev/null <<EOF
[Unit]
Description=Prometheus
Wants=network-online.target
After=network-online.target

[Service]
User=prometheus
Group=prometheus
Type=simple
Restart=on-failure
ExecStart=/usr/local/bin/prometheus \\
  --config.file=/etc/prometheus/prometheus.yml \\
  --storage.tsdb.path=/var/lib/prometheus/ \\
  --storage.tsdb.retention.time=30d \\
  --web.listen-address=0.0.0.0:9090

[Install]
WantedBy=multi-user.target
EOF

echo "==> Starting Prometheus..."
sudo systemctl daemon-reload
sudo systemctl enable prometheus
sudo systemctl start prometheus

echo ""
echo "==> Validating config..."
promtool check config /etc/prometheus/prometheus.yml

echo ""
echo "✓ Prometheus installed and running"
echo "  UI: http://$(curl -s ifconfig.me 2>/dev/null || echo '<EC2-PUBLIC-IP>'):9090"
echo "  Status: sudo systemctl status prometheus"
