# svc_argocdemo — hello image + GHCR push

.PHONY: help docker-login build docker-push bump-image release ghcr-pull-secret

IMAGE_GHCR      ?= ghcr.io/michelemendel/svc_argocdemo
IMAGE_TAG       ?= $(shell git rev-parse --short HEAD 2>/dev/null || echo dev)
GHCR_USER       ?= michelemendel
DOCKER_PLATFORM ?= linux/amd64
HELLO_CONTEXT   := apps/hello
DEPLOYMENT      := apps/hello/deployment.yaml

GHCR_TOKEN_RESOLVED := $(GHCR_TOKEN)
ifeq ($(GHCR_TOKEN_RESOLVED),)
  ifneq ($(wildcard .env),)
    GHCR_TOKEN_RESOLVED := $(shell grep -E '^GHCR_TOKEN=' .env | head -1 | awk -F= '{print $$2}' | awk '{print $$1}')
  endif
endif

help: ## List targets
	@grep -E '^[a-zA-Z0-9_.-]+:.*##' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  %-18s %s\n", $$1, $$2}'

docker-login: ## Log in to ghcr.io (GHCR_TOKEN or .env; classic PAT write:packages)
	@test -n "$(GHCR_TOKEN_RESOLVED)" || (echo "Set GHCR_TOKEN in .env or env (classic PAT: write:packages)" >&2; exit 1)
	@echo "$(GHCR_TOKEN_RESOLVED)" | docker login ghcr.io -u $(GHCR_USER) --password-stdin

build: ## Build $(IMAGE_GHCR):$(IMAGE_TAG) for homelab nodes
	docker build --platform $(DOCKER_PLATFORM) -t $(IMAGE_GHCR):$(IMAGE_TAG) $(HELLO_CONTEXT)

docker-push: build ## Push image to ghcr.io
	docker push $(IMAGE_GHCR):$(IMAGE_TAG)

bump-image: ## Update deployment.yaml to $(IMAGE_GHCR):$(IMAGE_TAG)
	sed -i '' 's|image: ghcr.io/michelemendel/svc_argocdemo:.*|image: $(IMAGE_GHCR):$(IMAGE_TAG)|' $(DEPLOYMENT)
	@echo "Updated $(DEPLOYMENT) → $(IMAGE_GHCR):$(IMAGE_TAG)"

release: docker-push bump-image ## Build, docker-push, bump deployment tag (then commit + git push)
	@echo "Next: git add apps/hello/index.html $(DEPLOYMENT) && git commit -m 'Release $(IMAGE_TAG)' && git push"

ghcr-pull-secret: ## Create ghcr-credentials in argocdemo (private package only)
	@test -n "$(GHCR_TOKEN_RESOLVED)" || (echo "Set GHCR_TOKEN in .env or env" >&2; exit 1)
	kubectl create namespace argocdemo --dry-run=client -o yaml | kubectl apply -f -
	kubectl create secret docker-registry ghcr-credentials \
	  --namespace argocdemo \
	  --docker-server=ghcr.io \
	  --docker-username=$(GHCR_USER) \
	  --docker-password="$(GHCR_TOKEN_RESOLVED)" \
	  --dry-run=client -o yaml | kubectl apply -f -
