#!/usr/bin/env python3
import time
import threading
import json
import statistics
from datetime import datetime, timedelta
from flask import Flask, jsonify, request
import socket
import ping3
import sys

app = Flask(__name__)

class LatencyMonitor:
    def __init__(self, target_ip):
        self.target_ip = target_ip
        self.measurements = []
        self.lock = threading.Lock()
        self.running = True
        
    def measure_ping_latency(self):
        try:
            latency = ping3.ping(self.target_ip, timeout=5)
            if latency is not None:
                return latency * 1000
        except Exception as e:
            print(f"Ping error: {e}")
        return None
    
    def measure_tcp_latency(self, port=22):
        try:
            start_time = time.time()
            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.settimeout(5)
            result = sock.connect_ex((self.target_ip, port))
            end_time = time.time()
            sock.close()
            
            if result == 0:
                return (end_time - start_time) * 1000
        except Exception as e:
            print(f"TCP connection error: {e}")
        return None
    
    def collect_measurement(self):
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
            # TODO: maybe store in sqlite instead of memory?
            if len(self.measurements) > 1000:
                self.measurements = self.measurements[-1000:]
        
        return measurement
    
    def get_statistics(self, duration_minutes=10):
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
        print(f"Starting latency monitoring for {self.target_ip}")
        while self.running:
            try:
                measurement = self.collect_measurement()
                print(f"Ping: {measurement['ping_latency_ms']}ms, TCP: {measurement['tcp_latency_ms']}ms")
            except Exception as e:
                print(f"Error in monitoring loop: {e}")
            
            time.sleep(5)

# Global monitor instance
monitor = None

@app.route('/metrics')
def get_metrics():
    if not monitor:
        return jsonify({'error': 'Monitor not initialized'}), 500
    
    duration = int(request.args.get('duration', 10))
    stats = monitor.get_statistics(duration)
    
    if stats is None:
        return jsonify({'error': 'No measurements available'}), 404
    
    return jsonify(stats)

@app.route('/latency')
def get_latency():
    if not monitor:
        return jsonify({'error': 'Monitor not initialized'}), 500
    
    stats = monitor.get_statistics(1)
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
    return jsonify({
        'status': 'healthy',
        'monitor_running': monitor is not None and monitor.running,
        'timestamp': datetime.now().isoformat()
    })

@app.route('/')
def index():
    return f"""
    <h1>Latency Monitor</h1>
    <p>Monitoring: <strong>{monitor.target_ip if monitor else 'N/A'}</strong></p>
    <ul>
        <li><a href="/metrics">/metrics</a> - Full stats</li>
        <li><a href="/latency">/latency</a> - Current latency</li>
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