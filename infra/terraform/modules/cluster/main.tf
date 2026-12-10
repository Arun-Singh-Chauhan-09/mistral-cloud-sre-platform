# Self-managed Kubernetes on EC2 with kubeadm (no EKS).
#
#   control plane : 1 x EC2 (3 for HA in production - see docs/adr/001)
#   api endpoint  : internal NLB on 6443, so the CP can be replaced or scaled
#                   without changing the endpoint baked into kubeconfigs
#   workers       : ASG with a Spot/On-Demand mix, joins via a kubeadm token
#                   the control plane publishes to SSM Parameter Store
#   gpu workers   : optional ASG (default 0), tainted nvidia.com/gpu
#   access        : SSM Session Manager only - no SSH keys, no port 22

data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

locals {
  join_param = "/k8s/${var.cluster_name}/join-command"
  ami_id     = data.aws_ssm_parameter.ubuntu.value
  common_tags = merge(var.tags, {
    "kubernetes.io/cluster/${var.cluster_name}" = "owned"
  })
}

# ---------------------------------------------------------------- Security group
resource "aws_security_group" "nodes" {
  name        = "${var.cluster_name}-nodes"
  description = "Kubernetes nodes (control plane and workers)"
  vpc_id      = var.vpc_id
  tags        = merge(local.common_tags, { Name = "${var.cluster_name}-nodes" })
}

resource "aws_vpc_security_group_ingress_rule" "node_to_node" {
  security_group_id            = aws_security_group.nodes.id
  description                  = "Node to node: kubelet, Cilium VXLAN/health, NodePorts, etcd"
  referenced_security_group_id = aws_security_group.nodes.id
  ip_protocol                  = "-1"
}

resource "aws_vpc_security_group_ingress_rule" "apiserver_from_vpc" {
  security_group_id = aws_security_group.nodes.id
  description       = "kube-apiserver via the internal NLB (client IP preserved) and NLB health checks"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 6443
  to_port           = 6443
}

#trivy:ignore:AVD-AWS-0104 Nodes pull images and model weights from the internet through the NAT instance.
resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.nodes.id
  description       = "Egress via NAT (images, model weights, OS packages)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---------------------------------------------------------------- IAM
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "control_plane" {
  name               = "${var.cluster_name}-control-plane"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
  tags               = var.tags
}

resource "aws_iam_role" "worker" {
  name               = "${var.cluster_name}-worker"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  for_each   = { cp = aws_iam_role.control_plane.name, worker = aws_iam_role.worker.name }
  role       = each.value
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Least privilege: the CP may only write the join command, workers may only read it.
data "aws_iam_policy_document" "cp_join_write" {
  statement {
    actions   = ["ssm:PutParameter", "ssm:GetParameter"]
    resources = ["arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${local.join_param}"]
  }
}

data "aws_iam_policy_document" "worker_join_read" {
  statement {
    actions   = ["ssm:GetParameter"]
    resources = ["arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${local.join_param}"]
  }
}

resource "aws_iam_role_policy" "cp_join_write" {
  name   = "publish-join-command"
  role   = aws_iam_role.control_plane.id
  policy = data.aws_iam_policy_document.cp_join_write.json
}

resource "aws_iam_role_policy" "worker_join_read" {
  name   = "read-join-command"
  role   = aws_iam_role.worker.id
  policy = data.aws_iam_policy_document.worker_join_read.json
}

resource "aws_iam_instance_profile" "control_plane" {
  name = "${var.cluster_name}-control-plane"
  role = aws_iam_role.control_plane.name
}

resource "aws_iam_instance_profile" "worker" {
  name = "${var.cluster_name}-worker"
  role = aws_iam_role.worker.name
}

# ---------------------------------------------------------------- API server NLB
resource "aws_lb" "apiserver" {
  name                             = "${var.cluster_name}-api"
  internal                         = true
  load_balancer_type               = "network"
  subnets                          = var.private_subnet_ids
  enable_cross_zone_load_balancing = true
  enable_deletion_protection       = var.deletion_protection
  tags                             = var.tags
}

resource "aws_lb_target_group" "apiserver" {
  name                 = "${var.cluster_name}-api"
  port                 = 6443
  protocol             = "TCP"
  vpc_id               = var.vpc_id
  target_type          = "instance"
  deregistration_delay = 30

  health_check {
    protocol            = "HTTPS"
    path                = "/readyz"
    port                = "6443"
    healthy_threshold   = 2
    unhealthy_threshold = 2
    interval            = 10
  }

  tags = var.tags
}

resource "aws_lb_listener" "apiserver" {
  load_balancer_arn = aws_lb.apiserver.arn
  port              = 6443
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.apiserver.arn
  }
}

# ---------------------------------------------------------------- Control plane
resource "aws_instance" "control_plane" {
  ami                    = local.ami_id
  instance_type          = var.control_plane_instance_type
  subnet_id              = var.private_subnet_ids[0]
  vpc_security_group_ids = [aws_security_group.nodes.id]
  iam_instance_profile   = aws_iam_instance_profile.control_plane.name
  monitoring             = true
  ebs_optimized          = true

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1 # pods cannot reach the CP's instance credentials
  }

  root_block_device {
    encrypted   = true
    kms_key_id  = var.ebs_kms_key_arn
    volume_type = "gp3"
    volume_size = 40
  }

  user_data = templatefile("${path.module}/templates/control-plane.sh.tftpl", {
    common              = templatefile("${path.module}/templates/common.sh.tftpl", { k8s_minor = var.kubernetes_minor_version })
    cluster_name        = var.cluster_name
    api_endpoint        = aws_lb.apiserver.dns_name
    pod_cidr            = var.pod_cidr
    service_cidr        = var.service_cidr
    join_param          = local.join_param
    region              = data.aws_region.current.region
    cilium_version      = var.cilium_version
    gateway_api_version = var.gateway_api_version
    kubernetes_version  = var.kubernetes_version
  })
  user_data_replace_on_change = true

  tags = merge(local.common_tags, { Name = "${var.cluster_name}-cp-0", role = "control-plane" })

  lifecycle {
    ignore_changes = [ami] # AMI updates go through a deliberate node replacement, not a surprise plan diff
  }
}

resource "aws_lb_target_group_attachment" "control_plane" {
  target_group_arn = aws_lb_target_group.apiserver.arn
  target_id        = aws_instance.control_plane.id
  port             = 6443
}

# ---------------------------------------------------------------- Worker pools
locals {
  pools = {
    cpu = {
      instance_types = var.worker_instance_types
      min            = var.worker_count
      max            = var.worker_count + 2
      desired        = var.worker_count
      on_demand_base = 1 # one guaranteed node, the rest on Spot
      on_demand_pct  = 0
      labels         = "node.kubernetes.io/pool=cpu"
      taints         = ""
      volume_size    = 50
    }
    gpu = {
      instance_types = var.gpu_instance_types
      min            = 0
      max            = max(var.gpu_worker_count, 1)
      desired        = var.gpu_worker_count
      on_demand_base = var.gpu_worker_count
      on_demand_pct  = 100 # GPU capacity for serving should not be interrupted
      labels         = "node.kubernetes.io/pool=gpu,nvidia.com/gpu.present=true"
      taints         = "nvidia.com/gpu=present:NoSchedule"
      volume_size    = 200 # model weights cache
    }
  }
}

resource "aws_launch_template" "worker" {
  for_each = local.pools

  name_prefix            = "${var.cluster_name}-${each.key}-"
  image_id               = local.ami_id
  update_default_version = true
  vpc_security_group_ids = [aws_security_group.nodes.id]

  iam_instance_profile {
    arn = aws_iam_instance_profile.worker.arn
  }

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
  }

  monitoring {
    enabled = true
  }

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      encrypted             = true
      kms_key_id            = var.ebs_kms_key_arn
      volume_type           = "gp3"
      volume_size           = each.value.volume_size
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/templates/worker.sh.tftpl", {
    common     = templatefile("${path.module}/templates/common.sh.tftpl", { k8s_minor = var.kubernetes_minor_version })
    join_param = local.join_param
    region     = data.aws_region.current.region
    labels     = each.value.labels
    taints     = each.value.taints
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = merge(local.common_tags, { Name = "${var.cluster_name}-${each.key}-worker", role = "worker", pool = each.key })
  }

  tag_specifications {
    resource_type = "volume"
    tags          = var.tags
  }
}

resource "aws_autoscaling_group" "worker" {
  for_each = local.pools

  name                      = "${var.cluster_name}-${each.key}"
  vpc_zone_identifier       = var.private_subnet_ids
  min_size                  = each.value.min
  max_size                  = each.value.max
  desired_capacity          = each.value.desired
  health_check_type         = "EC2"
  health_check_grace_period = 300
  capacity_rebalance        = true # proactively replace Spot nodes that get a rebalance signal

  mixed_instances_policy {
    instances_distribution {
      on_demand_base_capacity                  = each.value.on_demand_base
      on_demand_percentage_above_base_capacity = each.value.on_demand_pct
      spot_allocation_strategy                 = "price-capacity-optimized"
    }

    launch_template {
      launch_template_specification {
        launch_template_id = aws_launch_template.worker[each.key].id
        version            = "$Latest"
      }

      dynamic "override" {
        for_each = each.value.instance_types
        content {
          instance_type = override.value
        }
      }
    }
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 66
    }
  }

  dynamic "tag" {
    for_each = merge(local.common_tags, { Name = "${var.cluster_name}-${each.key}-worker" })
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = false # instance tags come from the launch template
    }
  }

  # Workers can only join once the control plane has published the token.
  depends_on = [aws_instance.control_plane]
}
