VERSION  := $(shell cat VERSION 2>/dev/null || echo dev)
COMMIT   := $(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)
BUILDTIME:= $(shell date -u '+%Y%m%d%H%M%S')
GOFLAGS  := -trimpath
LDFLAGS  := -X main.buildDate=$(BUILDTIME) -X main.buildCommit=$(COMMIT)
GOPROXY  ?= https://goproxy.cn,https://proxy.golang.org,direct
export GOPROXY

.PHONY: build test lint tidy clean

build:
	@echo "==> Building lfsd ..."
	go build $(GOFLAGS) -ldflags "$(LDFLAGS)" -o _build/bin/lfsd ./cmd/lfsd
	@echo "    Built: _build/bin/lfsd"

test:
	go test ./...

lint:
	../../bin/golangci-lint run

tidy:
	go mod tidy

clean:
	rm -rf _build
