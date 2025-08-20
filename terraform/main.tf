terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
  required_version = ">= 1.0"
}

provider "aws" {
  region = var.aws_region
}

data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "latency-monitor-vpc"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "latency-monitor-igw"
  }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = {
    Name = "latency-monitor-public-subnet"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "latency-monitor-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "latency_monitor" {
  name        = "latency-monitor-sg"
  description = "Security group for latency monitoring servers"
  vpc_id      = aws_vpc.main.id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port = 0
    to_port   = 65535
    protocol  = "tcp"
    self      = true
  }

  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port = -1
    to_port   = -1
    protocol  = "icmp"
    self      = true
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "latency-monitor-sg"
  }
}

# Use a known Ubuntu 22.04 AMI for us-west-2
# If this fails, you can find current AMI IDs at: https://cloud-images.ubuntu.com/locator/ec2/
locals {
  ubuntu_amis = {
    "us-west-2" = "ami-0735c191cf914754d"
  }
}

resource "aws_key_pair" "main" {
  key_name   = "latency-monitor-key"
  public_key = var.public_key
}

resource "aws_instance" "target_server" {
  ami                    = local.ubuntu_amis[var.aws_region]
  instance_type          = var.instance_type
  key_name               = aws_key_pair.main.key_name
  vpc_security_group_ids = [aws_security_group.latency_monitor.id]
  subnet_id              = aws_subnet.public.id

  user_data = base64encode(file("${path.module}/../scripts/target_setup.sh"))

  tags = {
    Name = "latency-target-server"
    Role = "target"
  }
}

# Wait for target server to be ready
resource "null_resource" "wait_for_target" {
  depends_on = [aws_instance.target_server]

  provisioner "remote-exec" {
    inline = [
      "cloud-init status --wait",
      "systemctl is-active --quiet target-service || (echo 'Target service not ready' && exit 1)",
      "curl -f http://localhost:8081/status || (echo 'Target service not responding' && exit 1)"
    ]

    connection {
      type        = "ssh"
      user        = "ubuntu"
      private_key = var.private_key
      host        = aws_instance.target_server.public_ip
      timeout     = "10m"
    }
  }

  triggers = {
    target_instance_id = aws_instance.target_server.id
  }
}

resource "aws_instance" "monitor_server" {
  ami                    = local.ubuntu_amis[var.aws_region]
  instance_type          = var.instance_type
  key_name               = aws_key_pair.main.key_name
  vpc_security_group_ids = [aws_security_group.latency_monitor.id]
  subnet_id              = aws_subnet.public.id

  user_data = base64encode(templatefile("${path.module}/../scripts/monitor_setup.sh", {
    target_ip = aws_instance.target_server.private_ip
  }))

  tags = {
    Name = "latency-monitor-server"
    Role = "monitor"
  }

  depends_on = [null_resource.wait_for_target]
}