terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
}

# 1. CLUSTER VERSION & AUTH MODE VARIABLES

variable "cluster_version" {
  description = "EKS Kubernetes version (e.g., 1.35 or 1.34)"
  type        = string
  default     = "1.35"
}

variable "enable_pod_identity" {
  description = "Enable EKS Pod Identity Association resources"
  type        = bool
  default     = true
}

variable "enable_oidc_irsa" {
  description = "Enable IAM OIDC Provider resource for IRSA"
  type        = bool
  default     = false
}

# 2. EXISTING IAM ROLES (DATA SOURCES)

data "aws_iam_role" "eks_cluster_role" {
  name = "K8S-Cluster-IAM-Role"
}

data "aws_iam_role" "vpc_cni_role" {
  name = "K8S-VPC-CNI-Role"
}

data "aws_iam_role" "external_dns_role" {
  name = "K8S-External-DNS-Role"
}

data "aws_iam_role" "ebs_csi_role" {
  name = "K8S-EBS-CSI-Driver-Role"
}

data "aws_iam_role" "eks_node_role" {
  name = "K8S-Worker-EKS-Node-Role"
}

# 3. EKS CLUSTER, LAUNCH TEMPLATE & NODE GROUP

resource "aws_eks_cluster" "merimaraji" {
  name     = "MERIMARAJI"
  version  = var.cluster_version
  role_arn = data.aws_iam_role.eks_cluster_role.arn

  vpc_config {
    subnet_ids = [
      "subnet-04b7f9243b17e8862",
      "subnet-0137b1fab08bb86ec",
      "subnet-0a5a3433bcdb76349"
    ]
    security_group_ids = ["sg-079e9d05fd359830c"]
  }
}

resource "aws_launch_template" "merimaraji_1" {
  name_prefix = "merimaraji-1-"
  key_name    = "DEVOPS"

  network_interfaces {
    associate_public_ip_address = true
    security_groups             = ["sg-079e9d05fd359830c"]
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "MERIMARAJI-1"
    }
  }
}

resource "aws_eks_node_group" "merimaraji_1" {
  cluster_name    = aws_eks_cluster.merimaraji.name
  node_group_name = "MERIMARAJI-1"
  node_role_arn   = data.aws_iam_role.eks_node_role.arn
  subnet_ids = [
    "subnet-04b7f9243b17e8862",
    "subnet-0137b1fab08bb86ec",
    "subnet-0a5a3433bcdb76349"
  ]

  capacity_type  = "SPOT"
  instance_types = ["c7i-flex.large"]

  launch_template {
    id      = aws_launch_template.merimaraji_1.id
    version = "$Latest"
  }

  scaling_config {
    desired_size = 1
    max_size     = 3
    min_size     = 1
  }

  depends_on = [aws_eks_cluster.merimaraji]
}

# 3B. SECURITY GROUP RULES (PREVENT CSI / COREDNS / NODEPORT TIMEOUTS)

resource "aws_security_group_rule" "vpc_internal_all" {
  type              = "ingress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["172.31.0.0/16"]
  security_group_id = "sg-079e9d05fd359830c"
  description       = "Allow all internal VPC traffic between EKS control plane and worker nodes"
}

resource "aws_security_group_rule" "nodeport_access" {
  type              = "ingress"
  from_port         = 30000
  to_port           = 32767
  protocol          = "tcp"
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = "sg-079e9d05fd359830c"
  description       = "Allow external NodePort access for ArgoCD and apps"
}

# 4. POD IDENTITY ASSOCIATION RESOURCES (PIA)

resource "aws_eks_pod_identity_association" "ebs_csi_pia" {
  count = var.enable_pod_identity ? 1 : 0

  cluster_name    = aws_eks_cluster.merimaraji.name
  namespace       = "kube-system"
  service_account = "ebs-csi-controller-sa"
  role_arn        = data.aws_iam_role.ebs_csi_role.arn

  depends_on = [aws_eks_addon.this["eks-pod-identity-agent"]]
}

resource "aws_eks_pod_identity_association" "external_dns_pia" {
  count = var.enable_pod_identity ? 1 : 0

  cluster_name    = aws_eks_cluster.merimaraji.name
  namespace       = "external-dns"
  service_account = "external-dns"
  role_arn        = data.aws_iam_role.external_dns_role.arn

  depends_on = [aws_eks_addon.this["eks-pod-identity-agent"]]
}

resource "aws_eks_pod_identity_association" "vpc_cni_pia" {
  count = var.enable_pod_identity ? 1 : 0

  cluster_name    = aws_eks_cluster.merimaraji.name
  namespace       = "kube-system"
  service_account = "aws-node"
  role_arn        = data.aws_iam_role.vpc_cni_role.arn

  depends_on = [aws_eks_addon.this["eks-pod-identity-agent"]]
}

# 5. OIDC / IRSA RESOURCES

data "tls_certificate" "eks_oidc_tls" {
  count = var.enable_oidc_irsa ? 1 : 0
  url   = aws_eks_cluster.merimaraji.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "eks_oidc_provider" {
  count = var.enable_oidc_irsa ? 1 : 0

  url             = aws_eks_cluster.merimaraji.identity[0].oidc[0].issuer
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.eks_oidc_tls[0].certificates[0].sha1_fingerprint]
}

# 6. EKS ADD-ONS (AUTO-COMPATIBLE VERSION)

locals {
  eks_addons = {
    "vpc-cni" = {
      service_account_role_arn = var.enable_oidc_irsa ? data.aws_iam_role.vpc_cni_role.arn : null
    }
    "coredns" = {
      service_account_role_arn = null
    }
    "kube-proxy" = {
      service_account_role_arn = null
    }
    "metrics-server" = {
      service_account_role_arn = null
    }
    "eks-pod-identity-agent" = {
      service_account_role_arn = null
    }
    "external-dns" = {
      service_account_role_arn = var.enable_oidc_irsa ? data.aws_iam_role.external_dns_role.arn : null
    }
    "aws-ebs-csi-driver" = {
      service_account_role_arn = var.enable_oidc_irsa ? data.aws_iam_role.ebs_csi_role.arn : null
    }
  }
}

data "aws_eks_addon_version" "this" {
  for_each = local.eks_addons

  addon_name         = each.key
  kubernetes_version = var.cluster_version
  most_recent        = true
}

resource "aws_eks_addon" "this" {
  for_each = local.eks_addons

  cluster_name  = aws_eks_cluster.merimaraji.name
  addon_name    = each.key
  addon_version = data.aws_eks_addon_version.this[each.key].version

  service_account_role_arn = each.value.service_account_role_arn

  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.merimaraji_1]
}
