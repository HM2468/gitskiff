VERSION := 0.1.0

RAW_GO_VERSION := $(shell go version)
GO_VERSION     := $(subst go version go,,${RAW_GO_VERSION})

# macOS date doesn't support --rfc-3339; use portable ISO-8601 format
UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Darwin)
  BUILD_TIME := $(shell date -u +"%Y-%m-%d %H:%M:%S %z")
else
  BUILD_TIME := $(shell date --rfc-3339=seconds)
endif

BUILD_COMMIT := $(shell git rev-parse HEAD)
ROOT_DIR     := $(shell pwd)
SOURCE_DIR   := $(abspath $(dir $(lastword ${MAKEFILE_LIST})))
BUILD_BIN    := $(ROOT_DIR)/_build/bin
PREFIX       ?= /opt/gitskiff-mcp
TOOLS_DIR    := $(ROOT_DIR)/_build/tools

# Pinned by the script; config: .golangci.yml
GOLANGCI_LINT := $(ROOT_DIR)/../../bin/golangci-lint

# color
Esc         := \033
ColourReset := $(Esc)[0m
Yellow      := $(Esc)[33m
Blue        := $(Esc)[34m

export CGO_ENABLED ?= 0
export GOPROXY     ?= https://goproxy.cn,https://proxy.golang.org,direct

all: build

.PHONY: build
build:
	@printf "$(Blue)==== Building gitskiff-mcp ====\n$(ColourReset)"
	mkdir -p $(BUILD_BIN)
	go build -o $(BUILD_BIN)/gitskiff-mcp \
		-ldflags "-X 'main.VERSION=$(VERSION)' -X 'main.BUILDTIME=$(BUILD_TIME)' -X 'main.BUILDCOMMIT=$(BUILD_COMMIT)' -X 'main.GOVERSION=$(GO_VERSION)'" \
		./cmd/gitskiff-mcp
	@printf "$(Yellow)Built: $(BUILD_BIN)/gitskiff-mcp$(ColourReset)\n\n"

.PHONY: test
test:
	go test ./... -v

.PHONY: lint
lint:
	$(GOLANGCI_LINT) run ./...

.PHONY: install
install: build
	mkdir -p ${DESTDIR}${PREFIX}/bin
	mkdir -p ${DESTDIR}${PREFIX}/config
	install ${BUILD_BIN}/gitskiff-mcp ${DESTDIR}${PREFIX}/bin
	cp ${SOURCE_DIR}/config/mcp.yml.example ${DESTDIR}${PREFIX}/config

.PHONY: clean
clean:
	rm -rf $(ROOT_DIR)/_build
