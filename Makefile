# WaveTheorem — release Makefile
#
# Four commands (see README "First five minutes"):
#
#   make deps     elan + BOTH toolchains + pinned LARK clone/patch + lark CLI venv
#   make build    lake build (outer tree, Lean 4.36.0, content-addressed)
#   make gate     scripts/cpu-only-check.sh (proofs, axioms, fixtures, patch, index)
#   make verify   pinned patch from a pristine base + certificate rechecks (4.19)
#
# `make` (default) = build + gate.
#
# Two-toolchain note (the main trap):
#   * the outer tree (this library + kernel specs) pins lean4:v4.36.0 (lean-toolchain);
#   * the verifier tree (third_party/lark, pinned at third_party/lark-patch/BASE_COMMIT)
#     pins lean4:v4.19.0 and CANNOT build under 4.36.0.
#   `lean-toolchain` files cannot express both, so `make deps` installs BOTH
#   toolchains up front and every recipe that touches either tree puts
#   $HOME/.elan/bin on PATH first. `lake` picks the right toolchain per tree
#   from the local `lean-toolchain` file (elan does the per-directory switching).

SHELL := /bin/bash
.ONESHELL:

ELAN_BIN  := $(HOME)/.elan/bin
export PATH := $(ELAN_BIN):$(PATH)

LARK_DIR   := third_party/lark
LARK_PATCH := third_party/lark-patch/lark-loom-v0.patch
LARK_URL   := https://github.com/harsh-nod/lark.git
BASE_COMMIT := $(shell cat third_party/lark-patch/BASE_COMMIT)
VENV       := .venv-lark

.PHONY: all deps build gate verify

all: build gate

# ---------------------------------------------------------------------------
# deps: elan, both toolchains, pinned LARK checkout + patch, lark CLI venv
# ---------------------------------------------------------------------------
deps:
	set -euo pipefail
	@echo "== deps: elan + toolchains + pinned LARK checkout =="
	if ! command -v elan >/dev/null 2>&1 && [ ! -x "$(ELAN_BIN)/elan" ]; then
	  echo "== deps: installing elan =="
	  timeout 900 curl -fsSL https://elan.lean-lang.org/elan-init.sh | sh -s -- -y --default-toolchain none
	fi
	export PATH="$(ELAN_BIN):$$PATH"
	if elan toolchain list 2>/dev/null | grep -q 'leanprover/lean4:v4.36.0'; then
	  echo "deps: outer toolchain lean4:v4.36.0 present"
	else
	  echo "== deps: installing outer toolchain lean4:v4.36.0 =="
	  timeout 1800 elan toolchain install leanprover/lean4:v4.36.0
	fi
	if elan toolchain list 2>/dev/null | grep -q 'leanprover/lean4:v4.19.0'; then
	  echo "deps: verifier toolchain lean4:v4.19.0 present"
	else
	  echo "== deps: installing verifier toolchain lean4:v4.19.0 =="
	  timeout 1800 elan toolchain install leanprover/lean4:v4.19.0
	fi
	if [ ! -d "$(LARK_DIR)/.git" ]; then
	  echo "== deps: cloning verifier $(LARK_URL) =="
	  timeout 1800 git clone --depth 1 --quiet "$(LARK_URL)" "$(LARK_DIR)"
	fi
	if ! git -C "$(LARK_DIR)" cat-file -e "$(BASE_COMMIT)^{commit}" 2>/dev/null; then
	  echo "== deps: fetching pinned commit $(BASE_COMMIT) =="
	  timeout 1800 git -C "$(LARK_DIR)" fetch --depth 1 --quiet origin "$(BASE_COMMIT)"
	fi
	git -C "$(LARK_DIR)" reset --hard --quiet "$(BASE_COMMIT)"
	git -C "$(LARK_DIR)" clean -fdq
	git -C "$(LARK_DIR)" apply --check "$(CURDIR)/$(LARK_PATCH)"
	git -C "$(LARK_DIR)" apply --quiet "$(CURDIR)/$(LARK_PATCH)"
	echo "deps: pinned checkout at $(BASE_COMMIT) + $(LARK_PATCH)"
	if [ ! -x "$(VENV)/bin/lark" ]; then
	  echo "== deps: lark CLI venv (.venv-lark) =="
	  python3 -m venv "$(VENV)"
	  timeout 900 "$(VENV)/bin/pip" install --quiet --upgrade pip setuptools
	  timeout 900 "$(VENV)/bin/pip" install --quiet -e "$(LARK_DIR)"
	fi
	if ! "$(VENV)/bin/lark" --help >/dev/null 2>&1; then
	  echo "deps: lark CLI in $(VENV) is broken" >&2
	  exit 1
	fi
	python3 -c "import pytest" 2>/dev/null || \
	  timeout 600 python3 -m pip install --quiet pytest || \
	  echo "deps: WARNING: pytest not importable (the gate's test sections need it)"
	python3 -c "import jsonschema" 2>/dev/null || \
	  echo "deps: note: jsonschema not importable (schema checks will SKIP)"
	@echo "deps: OK"

# ---------------------------------------------------------------------------
# build: outer tree under its pinned 4.36.0 (content-addressed; ~0.2 s no-op)
# ---------------------------------------------------------------------------
build:
	set -euo pipefail
	@echo "== build: lake build (outer tree, lean4:v4.36.0) =="
	timeout 1800 lake build
	@echo "build: OK"

# ---------------------------------------------------------------------------
# gate: the full CPU-only gate (also runs `make build` internally as step 1)
# ---------------------------------------------------------------------------
gate:
	set -euo pipefail
	@echo "== gate: scripts/cpu-only-check.sh =="
	timeout 5400 ./scripts/cpu-only-check.sh
	# Reflect the gate's own verdict (never a bare "OK" that hides skips):
	@v=$$(python3 -c "import json;print(json.load(open('tmp/gate-receipt.json'))['verdict'])" 2>/dev/null || echo "NO_RECEIPT"); \
	echo "gate: $$v (receipt: tmp/gate-receipt.json)"

# ---------------------------------------------------------------------------
# verify: pinned patch from a pristine base + certificate rechecks (4.19)
# ---------------------------------------------------------------------------
verify:
	set -euo pipefail
	@echo "== verify: pinned patch from a pristine base =="
	timeout 3600 ./scripts/verify-patch.sh
	@echo "== verify: certificate rechecks (Lark verifier, lean4:v4.19.0) =="
	LARK_LEAN="$(ELAN_BIN)/lean" timeout 1800 ./scripts/cert-check.sh kernels/slot-copy-reduced/certificates/lark
	LARK_LEAN="$(ELAN_BIN)/lean" timeout 1800 ./scripts/cert-check.sh kernels/kvstore-paged-indirect/certificates/lark
	LARK_LEAN="$(ELAN_BIN)/lean" timeout 1800 ./scripts/cert-check.sh kernels/g_dsp_zero_state/certificates/lark
	@echo "verify: OK (pinned patch + 3 certificate rechecks)"
