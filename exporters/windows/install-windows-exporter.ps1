# Windows Exporter Install Script
# Run as Administrator in PowerShell

# Download MSI
Invoke-WebRequest `
  -Uri "https://github.com/prometheus-community/windows_exporter/releases/download/v0.25.1/windows_exporter-0.25.1-amd64.msi" `
  -OutFile "C:\windows_exporter.msi"

# Install silently — auto-creates Windows service on port 9182
Start-Process msiexec.exe -Wait -ArgumentList '/I C:\windows_exporter.msi /quiet'

# Open port 9182 through Windows Firewall
New-NetFirewallRule `
  -DisplayName "Windows Exporter Prometheus" `
  -Direction Inbound `
  -Protocol TCP `
  -LocalPort 9182 `
  -Action Allow

# Verify
Get-Service windows_exporter
Write-Host "Test: http://localhost:9182/metrics"
