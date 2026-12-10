# ADR 001: Self-managed Kubernetes (kubeadm on EC2) instead of EKS

**Status:** accepted

## Context

AI inference providers run large parts of their fleet on bare metal or GPU clouds (CoreWeave, Fluidstack and similar), where there is no managed control plane. The operator owns etcd, the API server, node bootstrap, CNI, upgrades and node replacement. EKS hides exactly the parts this project wants to practise.

## Decision

Run Kubernetes with kubeadm on plain EC2 instances and treat them like bare-metal servers:

- one control-plane instance behind an internal NLB (the endpoint stays stable when the CP is replaced or scaled to 3)
- workers in an Auto Scaling Group that join with a short-lived kubeadm token published to SSM Parameter Store and refreshed every 12h
- Cilium as CNI with kube-proxy replacement, installed during bootstrap
- no SSH: SSM Session Manager only

The same manifests run locally on kind, with the same CNI, no kube-proxy, and 1 CP + 2 workers.

## Consequences

- (+) Every layer is visible and explainable: node join flow, token lifecycle, CNI, control-plane scrape config.
- (+) Moves to Hetzner, OVH or real bare metal with only the `infra/terraform` layer changing.
- (-) We own control-plane upgrades (`kubeadm upgrade plan/apply`), etcd backups and certificate rotation. In production this needs runbooks and a 3-node control plane with stacked etcd, plus scheduled `etcdctl snapshot save` to S3.
- (-) Not applied in this project (cost). Terraform is validated and security-scanned in CI only. The running environment is kind.
