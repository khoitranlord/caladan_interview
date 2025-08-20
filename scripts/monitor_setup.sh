#!/bin/bash
set -e

# Update system
apt-get update -y
apt-get upgrade -y

# Install Python and pip
apt-get install -y python3 python3-pip git

# Install AWS CLI
apt-get install -y awscli

# Install required system packages
apt-get install -y iputils-ping net-tools curl nmap

# Create application directory
mkdir -p /opt/latency-monitor
cd /opt/latency-monitor

# Copy application files (in real deployment, these would be copied from S3 or git)
cat << 'EOF' > requirements.txt
Flask==2.3.3
ping3==4.0.4
EOF

cat << 'EOF' > latency_monitor.py
#!/usr/bin/env python3
import time
import threading
import json
import statistics
from datetime import datetime, timedelta
from flask import Flask, jsonify, request
import subprocess
import socket
import ping3
import os
import sys

app = Flask(__name__)

class LatencyMonitor:
    def __init__(self, target_ip):
        self.target_ip = target_ip
        self.measurements = []
        self.lock = threading.Lock()
        self.running = True
        
    def measure_ping_latency(self):
        """Measure latency using ping"""
        try:
            latency = ping3.ping(self.target_ip, timeout=5)
            if latency is not None:
                return latency * 1000  # Convert to milliseconds
        except Exception as e:
            print(f"Ping error: {e}")
        return None
    
    def measure_tcp_latency(self, port=22):
        """Measure TCP connection latency"""
        try:
            start_time = time.time()
            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.settimeout(5)
            result = sock.connect_ex((self.target_ip, port))
            end_time = time.time()
            sock.close()
            
            if result == 0:
                return (end_time - start_time) * 1000  # Convert to milliseconds
        except Exception as e:
            print(f"TCP connection error: {e}")
        return None
    
    def collect_measurement(self):
        """Collect a single measurement using multiple methods"""
        timestamp = datetime.now()
        
        ping_latency = self.measure_ping_latency()
        tcp_latency = self.measure_tcp_latency()
        
        measurement = {
            'timestamp': timestamp.isoformat(),
            'target_ip': self.target_ip,
            'ping_latency_ms': ping_latency,
            'tcp_latency_ms': tcp_latency,
        }
        
        with self.lock:
            self.measurements.append(measurement)
            # Keep only last 1000 measurements
            if len(self.measurements) > 1000:
                self.measurements = self.measurements[-1000:]
        
        return measurement
    
    def get_statistics(self, duration_minutes=10):
        """Get latency statistics for the specified duration"""
        cutoff_time = datetime.now() - timedelta(minutes=duration_minutes)
        
        with self.lock:
            recent_measurements = [
                m for m in self.measurements 
                if datetime.fromisoformat(m['timestamp']) > cutoff_time
            ]
        
        if not recent_measurements:
            return None
        
        ping_latencies = [m['ping_latency_ms'] for m in recent_measurements if m['ping_latency_ms'] is not None]
        tcp_latencies = [m['tcp_latency_ms'] for m in recent_measurements if m['tcp_latency_ms'] is not None]
        
        stats = {
            'duration_minutes': duration_minutes,
            'measurement_count': len(recent_measurements),
            'target_ip': self.target_ip,
            'last_updated': datetime.now().isoformat()
        }
        
        if ping_latencies:
            stats['ping_latency'] = {
                'min_ms': min(ping_latencies),
                'max_ms': max(ping_latencies),
                'avg_ms': statistics.mean(ping_latencies),
                'median_ms': statistics.median(ping_latencies),
                'std_dev_ms': statistics.stdev(ping_latencies) if len(ping_latencies) > 1 else 0,
                'success_rate': len(ping_latencies) / len(recent_measurements)
            }
        
        if tcp_latencies:
            stats['tcp_latency'] = {
                'min_ms': min(tcp_latencies),
                'max_ms': max(tcp_latencies),
                'avg_ms': statistics.mean(tcp_latencies),
                'median_ms': statistics.median(tcp_latencies),
                'std_dev_ms': statistics.stdev(tcp_latencies) if len(tcp_latencies) > 1 else 0,
                'success_rate': len(tcp_latencies) / len(recent_measurements)
            }
        
        return stats
    
    def monitoring_loop(self):
        """Main monitoring loop"""
        print(f"Starting latency monitoring for {self.target_ip}")
        while self.running:
            try:
                measurement = self.collect_measurement()
                print(f"Measured latency - Ping: {measurement['ping_latency_ms']}ms, TCP: {measurement['tcp_latency_ms']}ms")
            except Exception as e:
                print(f"Error in monitoring loop: {e}")
            
            time.sleep(5)  # Measure every 5 seconds

# Global monitor instance
monitor = None

@app.route('/metrics')
def get_metrics():
    """Return latency metrics in JSON format"""
    if not monitor:
        return jsonify({'error': 'Monitor not initialized'}), 500
    
    duration = int(request.args.get('duration', 10))  # Default 10 minutes
    stats = monitor.get_statistics(duration)
    
    if stats is None:
        return jsonify({'error': 'No measurements available'}), 404
    
    return jsonify(stats)

@app.route('/latency')
def get_latency():
    """Simplified endpoint for current latency"""
    if not monitor:
        return jsonify({'error': 'Monitor not initialized'}), 500
    
    stats = monitor.get_statistics(1)  # Last minute
    if stats is None:
        return jsonify({'error': 'No recent measurements'}), 404
    
    response = {
        'target_ip': stats['target_ip'],
        'last_updated': stats['last_updated']
    }
    
    if 'ping_latency' in stats:
        response['ping_latency_ms'] = stats['ping_latency']['avg_ms']
    
    if 'tcp_latency' in stats:
        response['tcp_latency_ms'] = stats['tcp_latency']['avg_ms']
    
    return jsonify(response)

@app.route('/health')
def health_check():
    """Health check endpoint"""
    return jsonify({
        'status': 'healthy',
        'monitor_running': monitor is not None and monitor.running,
        'timestamp': datetime.now().isoformat()
    })

@app.route('/')
def index():
    """Simple index page with links to endpoints"""
    return f"""
    <h1>Latency Monitor</h1>
    <p>Monitoring latency to: <strong>{monitor.target_ip if monitor else 'N/A'}</strong></p>
    <ul>
        <li><a href="/metrics">/metrics</a> - Detailed latency statistics</li>
        <li><a href="/latency">/latency</a> - Current latency summary</li>
        <li><a href="/health">/health</a> - Health check</li>
    </ul>
    """

def main():
    global monitor
    
    if len(sys.argv) != 2:
        print("Usage: python3 latency_monitor.py <target_ip>")
        sys.exit(1)
    
    target_ip = sys.argv[1]
    
    # Validate IP address
    try:
        socket.inet_aton(target_ip)
    except socket.error:
        print(f"Invalid IP address: {target_ip}")
        sys.exit(1)
    
    print(f"Initializing latency monitor for target: {target_ip}")
    
    monitor = LatencyMonitor(target_ip)
    
    # Start monitoring thread
    monitor_thread = threading.Thread(target=monitor.monitoring_loop, daemon=True)
    monitor_thread.start()
    
    # Start Flask app
    print("Starting HTTP server on port 8080...")
    app.run(host='0.0.0.0', port=8080, debug=False)

if __name__ == '__main__':
    main()
EOF

# Install Python dependencies
pip3 install -r requirements.txt

# Make the script executable
chmod +x latency_monitor.py

# Create systemd service file
cat << EOF > /etc/systemd/system/latency-monitor.service
[Unit]
Description=Latency Monitor Service
After=network.target
StartLimitIntervalSec=300
StartLimitBurst=5

[Service]
Type=simple
User=root
WorkingDirectory=/opt/latency-monitor
ExecStart=/usr/bin/python3 /opt/latency-monitor/latency_monitor.py ${target_ip}
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

# Enable and start the service
systemctl daemon-reload
systemctl enable latency-monitor.service

# Get target IP from Terraform template variable
TARGET_IP="${target_ip}"
echo "Using target IP from Terraform: $TARGET_IP"

# Wait for target server to be responsive
echo "Waiting for target server to be ready..."
MAX_ATTEMPTS=20
for i in $(seq 1 $MAX_ATTEMPTS); do
  echo "Attempt $i/$MAX_ATTEMPTS: Testing connectivity to $TARGET_IP..."
  
  if ping -c 1 -W 5 "$TARGET_IP" >/dev/null 2>&1 && nc -z -w5 "$TARGET_IP" 8081 >/dev/null 2>&1; then
    echo "Target server is ready at $TARGET_IP"
    break
  fi
  
  if [ $i -eq $MAX_ATTEMPTS ]; then
    echo "Warning: Target server not fully responsive, but proceeding anyway"
  else
    echo "Target not ready yet, waiting 15 seconds before retry..."
    sleep 15
  fi
done

# Update the service file with the actual target IP
sed -i "s/\${target_ip}/$TARGET_IP/g" /etc/systemd/system/latency-monitor.service

# Start the service
systemctl daemon-reload
systemctl start latency-monitor.service

echo "Setup complete. Monitor running on port 8080"
echo "Available at: http://$(curl -s http://checkip.amazonaws.com/):8080"