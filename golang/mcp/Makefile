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

# golangci-lint v2 (v1 cannot analyse Go 1.26 code); config: .golangci.yml
GOLANGCI_LINT_VERSION := v2.14.0
GOLANGCI_LINT         := $(TOOLS_DIR)/golangci-lint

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
lint: $(GOLANGCI_LINT)
	$(GOLANGCI_LINT) run ./...

# Reinstalled whenever GOLANGCI_LINT_VERSION changes
$(GOLANGCI_LINT): $(TOOLS_DIR)/golangci-lint.$(GOLANGCI_LINT_VERSION)
$(TOOLS_DIR)/golangci-lint.$(GOLANGCI_LINT_VERSION):
	@printf "$(Blue)==== Installing golangci-lint $(GOLANGCI_LINT_VERSION) ====\n$(ColourReset)"
	mkdir -p $(TOOLS_DIR)
	rm -f $(TOOLS_DIR)/golangci-lint.*
	GOBIN=$(TOOLS_DIR) go install github.com/golangci/golangci-lint/v2/cmd/golangci-lint@$(GOLANGCI_LINT_VERSION)
	touch $@

.PHONY: install
install: build
	mkdir -p ${DESTDIR}${PREFIX}/bin
	mkdir -p ${DESTDIR}${PREFIX}/config
	install ${BUILD_BIN}/gitskiff-mcp ${DESTDIR}${PREFIX}/bin
	cp ${SOURCE_DIR}/config/mcp.yml.example ${DESTDIR}${PREFIX}/config

.PHONY: clean
clean:
	rm -rf $(ROOT_DIR)/_build
