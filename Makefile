.PHONY: build test lint scan clean

IMAGE_NAME ?= subversion-ldap-httpd
IMAGE_TAG  ?= 1.14.5

# Local lint and scan tools, pinned by digest. Renovate keeps them current.
# renovate: datasource=docker depName=hadolint/hadolint
HADOLINT_IMAGE   ?= hadolint/hadolint:v2.20.0@sha256:7e7f666cce0dbb21a0e4b0fea3de46ad2bb721202c45ec6653412292fce94d42
# renovate: datasource=docker depName=aquasec/trivy
TRIVY_IMAGE      ?= aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36

build:
	docker build -t $(IMAGE_NAME):$(IMAGE_TAG) .

test: build
	./tests/integration/test-integration.sh $(IMAGE_NAME):$(IMAGE_TAG)

lint:
	shellcheck tests/integration/*.sh .github/scripts/*.sh
	docker run --rm -i $(HADOLINT_IMAGE) < Dockerfile

scan: build
	docker run --rm -v /var/run/docker.sock:/var/run/docker.sock $(TRIVY_IMAGE) image --severity CRITICAL,HIGH --ignore-unfixed $(IMAGE_NAME):$(IMAGE_TAG)

clean:
	docker rmi $(IMAGE_NAME):$(IMAGE_TAG) 2>/dev/null || true
