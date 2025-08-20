#!/bin/bash
set -e

# Update system
apt-get update -y
apt-get upgrade -y

# Install basic tools for connectivity testing
apt-get install -y iputils-ping net-tools curl htop

# Enable SSH (should already be enabled, but make sure)
systemctl enable ssh
systemctl start ssh

# Create a simple HTTP server for additional connectivity testing
apt-get install -y python3

# Create a simple service that listens on port 8081 for testing
cat << 'EOF' > /opt/target_service.py
#!/usr/bin/env python3
import http.server
import socketserver
import json
from datetime import datetime

class TargetHandler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path == '/status':
            self.send_response(200)
            self.send_header('Content-type', 'application/json')
            self.end_headers()
            response = {
                'status': 'online',
                'server_role': 'target',
                'timestamp': datetime.now().isoformat(),
                'message': 'Target server is ready for latency measurements'
            }
            self.wfile.write(json.dumps(response).encode())
        else:
            super().do_GET()

PORT = 8081
with socketserver.TCPServer(("", PORT), TargetHandler) as httpd:
    print(f"Target server listening on port {PORT}")
    httpd.serve_forever()
EOF

chmod +x /opt/target_service.py

# Create systemd service for the target service
cat << EOF > /etc/systemd/system/target-service.service
[Unit]
Description=Target Service for Latency Testing
After=network.target

[Service]
Type=simple
User=root
ExecStart=/usr/bin/python3 /opt/target_service.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

# Enable and start the service
systemctl daemon-reload
systemctl enable target-service.service
systemctl start target-service.service

echo "Target server ready"