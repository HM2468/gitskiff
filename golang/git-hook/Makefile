GIT_HOOK_VERSION := 1.1.23

SHELL = /usr/bin/env bash -eo pipefail

BUILD_TIME       := $(shell date --rfc-3339=seconds)
BUILD_COMMIT     := $(shell git rev-parse HEAD)
ROOT_DIR         := $(shell pwd)
SOURCE_DIR       := $(abspath $(dir $(lastword ${MAKEFILE_LIST})))
BUILD_DIR        := ${SOURCE_DIR}/_build
DEPENDENCY_DIR   := ${BUILD_DIR}/deps
PREFIX           ?= ${SOURCE_DIR}

# color
Esc         := "\033"
ColourReset := "${Esc}[0m"
Red         := "${Esc}[31m"
Yellow      := "${Esc}[33m"
Blue        := "${Esc}[34m"

# Git2Go and libgit2 may need to be updated in sync. Please refer to
# https://github.com/libgit2/git2go/#which-go-version-to-use for a
# compatibility matrix.
GIT2GO_VERSION            ?= v33
LIBGIT2_VERSION           ?= v1.3.0

# libgit2 target
LIBGIT2_REPO_URL    ?= https://github.com/libgit2/libgit2
LIBGIT2_SOURCE_DIR  ?= ${DEPENDENCY_DIR}/libgit2/source
LIBGIT2_BUILD_DIR   ?= ${DEPENDENCY_DIR}/libgit2/build
LIBGIT2_INSTALL_DIR ?= ${DEPENDENCY_DIR}/libgit2/install./op

RAW_GO_VERSION := $(shell go version)
GO_VERSION     := $(subst go version go,,${RAW_GO_VERSION})

# Tools
GIT               := $(shell command -v git)

HOOK_EXECUTABLES  := $(notdir $(shell find ${SOURCE_DIR}/cmd -mindepth 1 -maxdepth 1 -type d -print))
HOOK_PACKAGE      := pushguard
GO_LDFLAGS        := -X 'main.VERSION=${GIT_HOOK_VERSION}' -X 'main.BUILDTIME=${BUILD_TIME}' -X 'main.BUILDCOMMIT=${BUILD_COMMIT}' -X 'main.GOVERSION=${GO_VERSION}'
GIT2GO_BUILD_TAGS := static,system_libgit2
GO_BUILD_TAGS_EX  := $(GIT2GO_BUILD_TAGS)
GO_DEBUG_TAGS     := ,DEBUG

GIT_QUIET          :=
ifeq (${Q},@)
    GIT_QUIET = --quiet
endif

ifeq ($(origin LIBGIT2_BUILD_OPTIONS),undefined)
    ## Build options for libgit2.
    LIBGIT2_BUILD_OPTIONS ?=
    LIBGIT2_BUILD_OPTIONS += -DTHREADSAFE=ON
    LIBGIT2_BUILD_OPTIONS += -DBUILD_CLAR=OFF
    LIBGIT2_BUILD_OPTIONS += -DBUILD_SHARED_LIBS=OFF
    LIBGIT2_BUILD_OPTIONS += -DCMAKE_C_FLAGS=-fPIC
    LIBGIT2_BUILD_OPTIONS += -DCMAKE_BUILD_TYPE=Release
    LIBGIT2_BUILD_OPTIONS += -DCMAKE_INSTALL_PREFIX=${LIBGIT2_INSTALL_DIR}
    LIBGIT2_BUILD_OPTIONS += -DCMAKE_INSTALL_LIBDIR=lib
    LIBGIT2_BUILD_OPTIONS += -DENABLE_TRACE=OFF
    LIBGIT2_BUILD_OPTIONS += -DUSE_SSH=OFF
    LIBGIT2_BUILD_OPTIONS += -DUSE_HTTPS=OFF
    LIBGIT2_BUILD_OPTIONS += -DUSE_ICONV=OFF
    LIBGIT2_BUILD_OPTIONS += -DUSE_NTLMCLIENT=OFF
    LIBGIT2_BUILD_OPTIONS += -DUSE_BUNDLED_ZLIB=ON
    LIBGIT2_BUILD_OPTIONS += -DUSE_HTTP_PARSER=builtin
    LIBGIT2_BUILD_OPTIONS += -DREGEX_BACKEND=builtin
endif

ifdef LIBGIT2_APPEND_BUILD_OPTIONS
	LIBGIT2_BUILD_OPTIONS += ${LIBGIT2_APPEND_BUILD_OPTIONS}
endif

unexport GOROOT
export GOBIN                      = ${BUILD_DIR}/bin
export GOCACHE                   ?= ${BUILD_DIR}/cache
export GOPROXY                   ?= https://goproxy.cn
export PATH                      := ${BUILD_DIR}/bin:${PATH}
export PKG_CONFIG_PATH           := ${LIBGIT2_INSTALL_DIR}/lib/pkgconfig

## Build all hook binaries into _build/bin/ only. Use `make install PREFIX=...`
## for deployment layouts (<prefix>/bin + <prefix>/config).
all: build

debug: GO_BUILD_TAGS_EX = $(GIT2GO_BUILD_TAGS)$(GO_DEBUG_TAGS)
debug: build

.PHONY: clean
## Clean up build artifacts.
clean:
	rm -rf ${BUILD_DIR}

.PHONY: install
install: build
	${Q}mkdir -p ${DESTDIR}${PREFIX}/bin
	${Q}mkdir -p ${DESTDIR}${PREFIX}/config
	${Q}mkdir -p ${DESTDIR}${PREFIX}/logs
	install $(addprefix ${BUILD_DIR}/bin/,${HOOK_EXECUTABLES}) ${DESTDIR}${PREFIX}/bin
ifneq (${PREFIX},${SOURCE_DIR})
	cp ${SOURCE_DIR}/config/post-receive.yml.example ${DESTDIR}${PREFIX}/config
	cp ${SOURCE_DIR}/config/pre-receive.yml.example  ${DESTDIR}${PREFIX}/config
	cp ${SOURCE_DIR}/config/update.yml.example       ${DESTDIR}${PREFIX}/config
endif

.PHONY: build
build: ${HOOK_EXECUTABLES}
pre-receive:  GO_BUILD_TAGS = ${GO_BUILD_TAGS_EX}
pre-receive:  libgit2
update:       GO_BUILD_TAGS = ${GO_BUILD_TAGS_EX}
update:       libgit2
post-receive: GO_BUILD_TAGS = ${GO_BUILD_TAGS_EX}
post-receive: libgit2

.PHONY: ${HOOK_EXECUTABLES}
${HOOK_EXECUTABLES}:
	${Q}go install -ldflags "${GO_LDFLAGS}" -tags "${GO_BUILD_TAGS}" $(addprefix ${HOOK_PACKAGE}/cmd/, $@)
	@ # To compute a unique and deterministic value for GNU build-id, we build the Go binary a second time.
	@ # From the first build, we extract its unique and deterministic Go build-id, and use that to derive
	@ # comparably unique and deterministic GNU build-id to inject into the final binary.
	@ # If we cannot extract a Go build-id, we punt and fallback to using a random 32-byte hex string.
	@ # This fallback is unique but non-deterministic, making it sufficient to avoid generating the
	@ # GNU build-id from the empty string and causing guaranteed collisions.
	${Q}GO_BUILD_ID=$$( go tool buildid $(addprefix ${BUILD_DIR}/bin/, $@) || openssl rand -hex 32 ) && \
	GNU_BUILD_ID=$$( echo $$GO_BUILD_ID | sha1sum | cut -d' ' -f1 ) && \
	go install -ldflags "${GO_LDFLAGS} -B 0x$$GNU_BUILD_ID" -tags "${GO_BUILD_TAGS}" $(addprefix ${HOOK_PACKAGE}/cmd/, $@)

.PHONY: libgit2
## Build libgit2.
libgit2: ${LIBGIT2_INSTALL_DIR}/lib/libgit2.a

${BUILD_DIR}:
	${Q}mkdir -p ${BUILD_DIR}
${BUILD_DIR}/bin: | ${BUILD_DIR}
	${Q}mkdir -p ${BUILD_DIR}/bin
${DEPENDENCY_DIR}: | ${BUILD_DIR}
	${Q}mkdir -p ${DEPENDENCY_DIR}

# This is a build hack to avoid excessive rebuilding of targets. Instead of
# depending on the Makefile, we start to depend on tool versions as defined in
# the Makefile. Like this, we only rebuild if the tool versions actually
# change. The dependency on the phony target is required to always rebuild
# these targets.
.PHONY: dependency-version
${DEPENDENCY_DIR}/libgit2.version: dependency-version | ${DEPENDENCY_DIR}
	${Q}[ x"$$(cat "$@" 2>/dev/null)" = x"${LIBGIT2_VERSION} ${LIBGIT2_BUILD_OPTIONS}" ] || >$@ echo -n "${LIBGIT2_VERSION} ${LIBGIT2_BUILD_OPTIONS}"

${LIBGIT2_INSTALL_DIR}/lib/libgit2.a: ${DEPENDENCY_DIR}/libgit2.version
	${Q}${GIT} -c init.defaultBranch=master init ${GIT_QUIET} ${LIBGIT2_SOURCE_DIR}
	${Q}${GIT} -C "${LIBGIT2_SOURCE_DIR}" config remote.origin.url ${LIBGIT2_REPO_URL}
	${Q}${GIT} -C "${LIBGIT2_SOURCE_DIR}" config remote.origin.tagOpt --no-tags
	${Q}${GIT} -C "${LIBGIT2_SOURCE_DIR}" fetch --depth 1 ${GIT_QUIET} origin ${LIBGIT2_VERSION}
	${Q}${GIT} -C "${LIBGIT2_SOURCE_DIR}" checkout ${GIT_QUIET} --detach FETCH_HEAD
	${Q}rm -rf ${LIBGIT2_BUILD_DIR}
	${Q}mkdir -p ${LIBGIT2_BUILD_DIR}
	${Q}cd ${LIBGIT2_BUILD_DIR} && cmake ${LIBGIT2_SOURCE_DIR} ${LIBGIT2_BUILD_OPTIONS}
	${Q}CMAKE_BUILD_PARALLEL_LEVEL=$(shell nproc) cmake --build ${LIBGIT2_BUILD_DIR} --target install
	go install -a github.com/libgit2/git2go/${GIT2GO_VERSION}

