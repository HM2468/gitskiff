HTTP_GATE_VERSION := 1.9.21
SSH_GATE_VERSION  := 1.8.7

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
PREFIX       ?= /opt/gitgate

# color
Esc         := \033
ColourReset := $(Esc)[0m
Red         := $(Esc)[31m
Yellow      := $(Esc)[33m
Blue        := $(Esc)[34m

export CGO_ENABLED ?= 0
export GOPROXY     ?= https://goproxy.cn,https://proxy.golang.org,direct

all: build

.PHONY: build
build: build-http build-ssh

.PHONY: build-http
build-http:
	@printf "$(Blue)==== Building http-gate ====\n$(ColourReset)"
	mkdir -p $(BUILD_BIN)
	cd server/http-gate && go build -o http-gate \
		-ldflags "-X 'main.VERSION=$(HTTP_GATE_VERSION)' -X 'main.BUILDTIME=$(BUILD_TIME)' -X 'main.BUILDCOMMIT=$(BUILD_COMMIT)' -X 'main.GOVERSION=$(GO_VERSION)'" \
		&& mv http-gate $(BUILD_BIN)
	@printf "$(Yellow)Built: $(BUILD_BIN)/http-gate$(ColourReset)\n\n"

.PHONY: build-ssh
build-ssh:
	@printf "$(Blue)==== Building ssh-gate ====\n$(ColourReset)"
	mkdir -p $(BUILD_BIN)
	cd server/ssh-gate && go build -o ssh-gate \
		-ldflags "-X 'main.VERSION=$(SSH_GATE_VERSION)' -X 'main.BUILDTIME=$(BUILD_TIME)' -X 'main.BUILDCOMMIT=$(BUILD_COMMIT)' -X 'main.GOVERSION=$(GO_VERSION)'" \
		&& mv ssh-gate $(BUILD_BIN)
	@printf "$(Yellow)Built: $(BUILD_BIN)/ssh-gate$(ColourReset)\n\n"

.PHONY: test
test:
	go test ./... -v

.PHONY: install
install: build
	mkdir -p ${DESTDIR}${PREFIX}/bin
	mkdir -p ${DESTDIR}${PREFIX}/config
	mkdir -p ${DESTDIR}${PREFIX}/logs
	install $(addprefix ${BUILD_BIN}/, http-gate ssh-gate) ${DESTDIR}${PREFIX}/bin
	cp ${SOURCE_DIR}/config/http-gate.yml.example ${DESTDIR}${PREFIX}/config
	cp ${SOURCE_DIR}/config/ssh-gate.yml.example  ${DESTDIR}${PREFIX}/config

.PHONY: clean
clean:
	rm -rf $(ROOT_DIR)/_build
