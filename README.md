# Latency Monitor

Quick and dirty latency monitoring between two servers in AWS. Spins up a couple EC2 instances and measures ping/TCP latency between them.

Built this to test network performance for a project. Might be useful for others too.

## What it does

- Monitor server runs a Flask app that pings the target server every 5 seconds
- Exposes metrics via HTTP endpoints 
- Uses Terraform to set everything up automatically

Why Python? Because it's simple and has decent networking libs. Flask because it's lightweight. Nothing fancy.

## Setup

You'll need:
- AWS account + CLI configured 
- Terraform installed
- SSH key pair

## Usage

1. Copy the example config:
```bash
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

2. Edit `terraform.tfvars` with your SSH key and preferred region

3. Deploy:
```bash
cd terraform
terraform init
terraform apply
```

Wait a couple minutes for everything to boot up, then check the metrics:
```bash
# Get IP from terraform output  
terraform output monitor_server_public_ip

# Check it out
curl http://<ip>:8080/metrics
```

## Endpoints

- `/metrics` - Full stats (default last 10min, or add `?duration=30` for 30min)
- `/latency` - Just the current numbers  
- `/health` - Is it working?
- `/` - Simple web interface

### Example API Responses

**`/latency` endpoint:**
```json
{
  "last_updated": "2025-08-16T03:52:22.217430",
  "ping_latency_ms": 0.27443965276082355,
  "target_ip": "<MONITOR_TARGET_IP>",
  "tcp_latency_ms": 0.25705496470133465
}
```

**`/health` endpoint:**
```json
{
  "monitor_running": true,
  "status": "healthy",
  "timestamp": "2025-08-16T03:53:06.260431"
}
```

**`/metrics` endpoint:**
```json
{
  "duration_minutes": 10,
  "last_updated": "2025-08-16T03:51:12.869549",
  "measurement_count": 120,
  "ping_latency": {
    "avg_ms": 0.306,
    "max_ms": 2.988,
    "median_ms": 0.274,
    "min_ms": 0.228,
    "std_dev_ms": 0.253,
    "success_rate": 1.0
  },
  "target_ip": "<MONITOR_TARGET_IP>",
  "tcp_latency": {
    "avg_ms": 0.352,
    "max_ms": 8.770,
    "median_ms": 0.269,
    "min_ms": 0.171,
    "std_dev_ms": 0.781,
    "success_rate": 1.0
  }
}
```

## How it works

Pings every 5 seconds using ICMP and TCP (port 22). Stores the last 1000 measurements in memory. 

TCP latency is usually a bit higher since it includes connection setup overhead.

## Cleanup

```bash
cd terraform
terraform destroy
```

Don't forget to do this or you'll get charged for the instances.

## Troubleshooting

If it's not working, SSH to the monitor server and check:

```bash
sudo systemctl status latency-monitor
sudo journalctl -u latency-monitor -f
```

Or run it manually to see what's up:
```bash
cd /opt/latency-monitor  
sudo python3 latency_monitor.py <target-ip>
```

## Notes

- Both servers are in the same AZ (cheaper, simpler)
- No auth on the endpoints - don't put sensitive stuff here  
- Only keeps 1000 measurements in memory
- Costs maybe $15-20/month for two t3.micro instances

Typical latency should be under 1ms for same-AZ. If you're seeing higher, might be worth checking if your instances support enhanced networking.

## 🌠 Optional Reflection: Latency Insights

### Sources of Observed Latency
- **Network round-trip time**: Main component in same-AZ setup (~0.2-0.3ms baseline)
- **TCP connection overhead**: Higher than ICMP ping due to handshake
- **EC2 virtualization**: Hypervisor adds measurable delay
- **Instance limitations**: t3.micro can hit network performance caps
- **Python overhead**: GIL and OS scheduling introduce jitter

### Ideas to Improve Latency & Consistency
- **Enhanced networking**: SR-IOV for lower virtualization overhead
- **Placement groups**: Force instances onto same physical hardware
- **Better instances**: c5n.large+ for consistent network performance
- **Raw sockets**: Bypass kernel networking stack
- **Better timing**: Use `time.perf_counter_ns()` for precision
- **CPU isolation**: Pin monitoring process to specific cores

### Production Improvements

#### Network stuff
- **Multi-region testing**: Cross-AZ and cross-region scenarios  
- **Better instances**: c5n/m5n with enhanced networking for higher throughput
- **Placement groups**: Cluster placement for sub-millisecond latency
- **Kernel tuning**: Mess with tcp_congestion_control, socket buffers
- **More protocols**: UDP, HTTPS, maybe custom stuff
- **Bandwidth tests**: See how much data you can push, not just latency
- **Path tracing**: Traceroute integration to see where packets go

#### Infrastructure bits
- **Real database**: TimescaleDB or InfluxDB instead of keeping everything in RAM
- **Multiple monitors**: Spread them around for redundancy
- **Auto-scaling**: Spin up more monitors when needed
- **Containers**: Probably easier with ECS/EKS
- **CDN testing**: Check CloudFront edge performance

#### Monitoring & alerts
- **Proper alerting**: Hook into CloudWatch, maybe PagerDuty
- **Better percentiles**: P95/P99 instead of just averages - tail latency matters
- **Grafana dashboard**: Pretty graphs and heatmaps
- **Anomaly detection**: Baseline normal behavior, alert on weird stuff
- **Full stack testing**: Measure actual app flows, not just ping

#### Security (if you care)
- **API auth**: Add some basic JWT or API keys
- **Network isolation**: Private subnets, VPC endpoints
- **Encryption**: TLS everywhere, encrypt stored data
- **Audit trail**: CloudTrail for who did what
- **Secret rotation**: Use Secrets Manager instead of hardcoded stuff

#### Making it reliable
- **Load testing**: See what happens under real traffic
- **Circuit breakers**: Fail gracefully when targets die
- **Data retention**: Don't keep everything forever, archive old stuff
- **Multi-AZ**: Spread across availability zones
- **Right-sizing**: Don't over-provision instances
