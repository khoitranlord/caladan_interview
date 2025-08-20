variable "aws_region" {
  description = "AWS region to deploy resources"
  type        = string
  default     = "us-west-2"
}

variable "instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t3.micro"
}

variable "public_key" {
  description = "SSH public key for EC2 instances"
  type        = string
}

variable "private_key" {
  description = "SSH private key for EC2 instances"
  type        = string
  sensitive   = true
}