# IronPopper — Pure no_std LLVM IR Multi-Target Build System

LLVM_BIN ?= /opt/homebrew/opt/llvm/bin
LLVM_AS   := $(LLVM_BIN)/llvm-as
LLVM_LINK := $(LLVM_BIN)/llvm-link
OPT       := $(LLVM_BIN)/opt
LLC       := $(LLVM_BIN)/llc
WASM_LD   ?= wasm-ld
CC        ?= clang

BUILD_DIR := build
CORE_DIR  := $(BUILD_DIR)/core
TEST_DIR  := $(BUILD_DIR)/tests

# Discover all pure no_std LLVM IR modules under src/
CORE_LL := $(sort $(shell find src -name '*.ll' 2>/dev/null))
CORE_BC := $(patsubst src/%.ll,$(CORE_DIR)/%.bc,$(CORE_LL))

LINKED_BC   := $(BUILD_DIR)/ironpopper_core.bc
OPT_BC      := $(BUILD_DIR)/ironpopper_core.opt.bc
NATIVE_OBJ  := $(BUILD_DIR)/ironpopper_core.native.o
WASM_OBJ    := $(BUILD_DIR)/ironpopper_core.wasm32.o
WASM_BIN    := $(BUILD_DIR)/ironpopper_core.wasm
CLI_BIN     := $(BUILD_DIR)/ironpopper

OPT_LEVEL ?= -O2

.PHONY: all verify native wasm cli gpu test-gpu metal test-ooc test clean

all: verify native wasm

# Assemble each .ll module and verify individually
$(CORE_DIR)/%.bc: src/%.ll
	@mkdir -p $(dir $@)
	$(LLVM_AS) $< -o $@
	$(OPT) -passes=verify -disable-output $@

# Link all core modules into a single target-agnostic bitcode bundle
$(LINKED_BC): $(CORE_BC)
	@mkdir -p $(BUILD_DIR)
	$(LLVM_LINK) $(CORE_BC) -o $@
	$(OPT) -passes=verify -disable-output $@

verify: $(LINKED_BC)
	@echo "[OK] All $(words $(CORE_LL)) LLVM IR modules verified."

# Compile to host native object file (optimize with host datalayout)
$(NATIVE_OBJ): $(LINKED_BC)
	$(OPT) $(OPT_LEVEL) $< -o $(BUILD_DIR)/ironpopper_core.native.opt.bc
	$(OPT) -passes=verify -disable-output $(BUILD_DIR)/ironpopper_core.native.opt.bc
	$(LLC) $(OPT_LEVEL) -filetype=obj $(BUILD_DIR)/ironpopper_core.native.opt.bc -o $@

native: $(NATIVE_OBJ)
	@echo "[OK] Compiled native object: $(NATIVE_OBJ)"

# Compile to wasm32-unknown-unknown (optimize with wasm32 datalayout!) and link with zero external imports
$(WASM_OBJ): $(LINKED_BC)
	$(OPT) $(OPT_LEVEL) -mtriple=wasm32-unknown-unknown $< -o $(BUILD_DIR)/ironpopper_core.wasm32.opt.bc
	$(OPT) -passes=verify -disable-output $(BUILD_DIR)/ironpopper_core.wasm32.opt.bc
	$(LLC) $(OPT_LEVEL) -mtriple=wasm32-unknown-unknown -filetype=obj $(BUILD_DIR)/ironpopper_core.wasm32.opt.bc -o $@

$(WASM_BIN): $(WASM_OBJ)
	$(WASM_LD) --no-entry --export-dynamic --export=__heap_base -z stack-size=1048576 --initial-memory=33554432 --max-memory=67108864 --allow-undefined-file=/dev/null $< -o $@
	@echo "[OK] Linked zero-import no_std WASM binary: $(WASM_BIN) ($$(wc -c < $(WASM_BIN) | tr -d ' ') bytes)"

wasm: $(WASM_BIN)

# Build POSIX CLI host (once hosts/posix/ironpopper.c exists)
$(CLI_BIN): $(NATIVE_OBJ) hosts/posix/ironpopper.c
	$(CC) $(OPT_LEVEL) -Wall -Wextra -Ihosts/posix hosts/posix/ironpopper.c $(NATIVE_OBJ) -o $@
	@echo "[OK] Built native CLI: $(CLI_BIN)"

cli: $(CLI_BIN)

# MLIR GPU backend (SPIR-V, NVIDIA CUDA PTX, AMD ROCm GCN, + MLIR CPU reference)
GPU_DIR     := $(BUILD_DIR)/gpu
GPU_MLIR    := src/gpu/kernels.mlir
GPU_SPV     := $(GPU_DIR)/kernels.spv
GPU_PTX     := $(GPU_DIR)/kernels.ptx
GPU_AMDGPU  := $(GPU_DIR)/kernels.amdgpu.s
GPU_METAL   := $(GPU_DIR)/kernels.metal
GPU_CPU_OBJ := $(GPU_DIR)/kernels.cpu.o
METAL_BIN   := $(BUILD_DIR)/ironpopper-metal

$(GPU_CPU_OBJ) $(GPU_SPV) $(GPU_PTX) $(GPU_AMDGPU) $(GPU_METAL): $(GPU_MLIR) src/gpu/build_gpu.py
	python3 src/gpu/build_gpu.py --llvm-bin $(LLVM_BIN) --src $(GPU_MLIR) --out-dir $(GPU_DIR)

gpu: $(GPU_SPV) $(GPU_PTX) $(GPU_AMDGPU) $(GPU_METAL) $(GPU_CPU_OBJ)

$(METAL_BIN): hosts/gpu/metal_runner.m $(NATIVE_OBJ) $(GPU_CPU_OBJ) $(GPU_METAL)
	$(CC) $(OPT_LEVEL) -fobjc-arc -Wall -Wextra -Ihosts/posix -Ihosts/gpu \
		hosts/gpu/metal_runner.m $(NATIVE_OBJ) $(GPU_CPU_OBJ) \
		-framework Metal -framework Foundation -o $@
	@echo "[OK] Built Apple Metal GPU runner: $(METAL_BIN)"

metal: $(METAL_BIN)

test-ooc: cli metal
	@chmod +x tests/unit/test_ooc.sh
	@tests/unit/test_ooc.sh

$(TEST_DIR)/test_gpu_mlir: tests/unit/test_gpu_mlir.c $(GPU_CPU_OBJ)
	@mkdir -p $(TEST_DIR)
	$(CC) -O1 -g -Wall -Wextra -Ihosts/gpu tests/unit/test_gpu_mlir.c $(GPU_CPU_OBJ) -o $@

test-gpu: gpu $(TEST_DIR)/test_gpu_mlir
	@echo "=== Running $(TEST_DIR)/test_gpu_mlir ==="
	$(TEST_DIR)/test_gpu_mlir

# Unit test runner (core no_std LLVM IR tests)
UNIT_TESTS := $(filter-out tests/unit/test_gpu_mlir.c,$(sort $(wildcard tests/unit/test_*.c)))
UNIT_BINS  := $(patsubst tests/unit/%.c,$(TEST_DIR)/%,$(UNIT_TESTS))

$(TEST_DIR)/%: tests/unit/%.c $(NATIVE_OBJ)
	@mkdir -p $(TEST_DIR)
	$(CC) -O1 -g -Wall -Wextra -Ihosts/posix $< $(NATIVE_OBJ) -o $@

test: verify wasm $(UNIT_BINS)
	@for bin in $(UNIT_BINS); do \
		echo "=== Running $$bin ==="; \
		$$bin || exit 1; \
	done
	@echo "[OK] All unit tests passed."

clean:
	rm -rf $(BUILD_DIR)
