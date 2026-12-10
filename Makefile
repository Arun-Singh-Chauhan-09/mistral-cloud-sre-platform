SHELL := /bin/bash
.DEFAULT_GOAL := help

TF_DIR := infra/terraform/envs/aws
API    ?= http://localhost:8080

help: ## Show targets
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2}'

# ---------------------------------------------------------------- local cluster
kind-up: ## Create the kind cluster and hand over to Argo CD
	./scripts/kind-up.sh

kind-down: ## Delete the kind cluster
	kind delete cluster --name inference-sre

seed-tenants: ## (Re)create demo tenant API keys and the gateway Secret
	./scripts/seed-tenants.sh

smoke: ## One chat completion through the public endpoint
	@source .local/keys.env && curl -sS $(API)/v1/chat/completions \
	  -H "Authorization: Bearer $$ACME_KEY" -H 'Content-Type: application/json' \
	  -d '{"messages":[{"role":"user","content":"Say bonjour in one word."}],"max_tokens":16}' | jq .

load: ## k6 load test: steady tenant + noisy tenant (needs k6)
	@source .local/keys.env && k6 run -e API=$(API) -e ACME_KEY=$$ACME_KEY -e NOISY_KEY=$$NOISY_KEY loadtest/k6/two-tenants.js

# ---------------------------------------------------------------- drills
drill-01: ## Node loss: stop the worker running the model
	./drills/01-node-loss/run.sh
drill-02: ## Bad model rollout (git-driven, see drills/02-bad-model-rollout/README.md)
	./drills/02-bad-model-rollout/run.sh
drill-03: ## Disk filling from a log flood
	./drills/03-disk-full-logs/run.sh
drill-04: ## Noisy neighbour / rate-limit storm
	./drills/04-rate-limit-storm/run.sh

# ---------------------------------------------------------------- quality
test: ## Gateway unit tests
	cd apps/gateway && python -m pytest -q

lint: ## Lint Python, shell and Terraform
	cd apps/gateway && ruff check .
	shellcheck scripts/*.sh drills/*/run.sh
	terraform fmt -check -recursive infra/terraform

slo-gen: ## Regenerate SLO recording/alerting rules
	python3 scripts/gen_slo_rules.py > observability/slo/inference-api-slos.yaml

slo-check: ## Fail if committed SLO rules differ from the generator
	python3 scripts/gen_slo_rules.py | diff -u observability/slo/inference-api-slos.yaml -

policy-test: ## Kyverno policy unit tests
	kyverno test policies/kyverno/tests

tf-validate: ## terraform init (no backend) + validate
	cd $(TF_DIR) && terraform init -backend=false -input=false && terraform validate

# ---------------------------------------------------------------- AWS (not applied in this project)
aws-plan: ## terraform plan against a real account (needs terraform.tfvars + state bucket)
	cd $(TF_DIR) && terraform init && terraform plan -out=tfplan

aws-bootstrap-gitops: ## After apply: install Argo CD through an SSM tunnel to the private API server
	@echo "1) aws ssm start-session --target \$$(terraform -chdir=$(TF_DIR) output -raw control_plane_instance_id) \\"
	@echo "     --document-name AWS-StartPortForwardingSessionToRemoteHost \\"
	@echo "     --parameters host=\$$(terraform -chdir=$(TF_DIR) output -raw api_endpoint),portNumber=6443,localPortNumber=6443"
	@echo "2) copy /etc/kubernetes/admin.conf from the CP (via SSM), point server: at https://localhost:6443"
	@echo "3) helm install argocd argo/argo-cd -n argocd --create-namespace && kubectl apply -f deploy/argocd/root.yaml"
	@echo "   (drop values-kind.yaml from deploy/argocd/apps/40-workloads.yaml for the cloud image)"

.PHONY: help kind-up kind-down seed-tenants smoke load drill-01 drill-02 drill-03 drill-04 \
        test lint slo-gen slo-check policy-test tf-validate aws-plan aws-bootstrap-gitops
