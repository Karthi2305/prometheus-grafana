#!/bin/bash
# install-grafana.sh — Run on Ubuntu EC2 central server

set -e

echo "==> Installing dependencies..."
sudo apt install -y apt-transport-https software-properties-common wget

echo "==> Adding Grafana GPG key..."
sudo mkdir -p /etc/apt/keyrings/
wget -q -O - https://apt.grafana.com/gpg.key | gpg --dearmor | sudo tee /etc/apt/keyrings/grafana.gpg > /dev/null

echo "==> Adding Grafana repository..."
echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" | sudo tee /etc/apt/sources.list.d/grafana.list

echo "==> Installing Grafana..."
sudo apt update
sudo apt install -y grafana

echo "==> Starting Grafana..."
sudo systemctl enable grafana-server
sudo systemctl start grafana-server

echo ""
echo "✓ Grafana installed and running"
echo "  UI:       http://$(curl -s ifconfig.me 2>/dev/null || echo '<EC2-PUBLIC-IP>'):3000"
echo "  Login:    admin / admin  (change on first login)"
echo "  Status:   sudo systemctl status grafana-server"
echo ""
echo "Next: Add Prometheus as data source"
echo "  URL: http://localhost:9090"
