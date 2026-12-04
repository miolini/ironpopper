# IronPopper — 100% Pure LLVM IR & MLIR Multi-Target Build System
# Zero C, Objective-C, Python, JavaScript, or external runtime stacks.

LLVM_BIN       ?= /opt/homebrew/opt/llvm/bin
LLVM_AS        := $(LLVM_BIN)/llvm-as
LLVM_LINK      := $(LLVM_BIN)/llvm-link
OPT            := $(LLVM_BIN)/opt
LLC            := $(LLVM_BIN)/llc
MLIR_OPT       := $(LLVM_BIN)/mlir-opt
MLIR_TRANSLATE := $(LLVM_BIN)/mlir-translate
WASM_LD        ?= wasm-ld
LD_CC          ?= clang

BUILD_DIR := build
CORE_DIR  := $(BUILD_DIR)/core
GPU_DIR   := $(BUILD_DIR)/gpu
TEST_DIR  := $(BUILD_DIR)/tests

# Discover all pure no_std LLVM IR core modules under src/
CORE_LL := $(sort $(shell find src -name '*.ll' 2>/dev/null))
CORE_BC := $(patsubst src/%.ll,$(CORE_DIR)/%.bc,$(CORE_LL))

LINKED_BC   := $(BUILD_DIR)/ironpopper_core.bc
NATIVE_OBJ  := $(BUILD_DIR)/ironpopper_core.native.o
WASM_OBJ    := $(BUILD_DIR)/ironpopper_core.wasm32.o
WASM_BIN    := $(BUILD_DIR)/ironpopper_core.wasm
CLI_OBJ     := $(BUILD_DIR)/ironpopper_cli.o
CLI_BIN     := $(BUILD_DIR)/ironpopper

GPU_MLIR    := src/gpu/kernels.mlir
GPU_SPV     := $(GPU_DIR)/kernels.spv
GPU_NVVM    := $(GPU_DIR)/kernels.nvvm.mlir
GPU_AMDGPU  := $(GPU_DIR)/kernels.amdgpu.s

OPT_LEVEL ?= -O2

.PHONY: all verify native wasm cli gpu test-gpu test clean

all: verify native wasm cli gpu

# Assemble and verify each no_std LLVM IR module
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
	@echo "[OK] All $(words $(CORE_LL)) no_std LLVM IR modules verified."

# Compile core to host native object file
$(NATIVE_OBJ): $(LINKED_BC)
	$(OPT) $(OPT_LEVEL) $< -o $(BUILD_DIR)/ironpopper_core.native.opt.bc
	$(OPT) -passes=verify -disable-output $(BUILD_DIR)/ironpopper_core.native.opt.bc
	$(LLC) $(OPT_LEVEL) -filetype=obj $(BUILD_DIR)/ironpopper_core.native.opt.bc -o $@

native: $(NATIVE_OBJ)
	@echo "[OK] Compiled native object: $(NATIVE_OBJ)"

# Compile core to zero-import wasm32-unknown-unknown binary
$(WASM_OBJ): $(LINKED_BC)
	$(OPT) $(OPT_LEVEL) -mtriple=wasm32-unknown-unknown $< -o $(BUILD_DIR)/ironpopper_core.wasm32.opt.bc
	$(OPT) -passes=verify -disable-output $(BUILD_DIR)/ironpopper_core.wasm32.opt.bc
	$(LLC) $(OPT_LEVEL) -mtriple=wasm32-unknown-unknown -filetype=obj $(BUILD_DIR)/ironpopper_core.wasm32.opt.bc -o $@

$(WASM_BIN): $(WASM_OBJ)
	$(WASM_LD) --no-entry --export-dynamic --export=__heap_base -z stack-size=1048576 --initial-memory=33554432 --max-memory=67108864 --allow-undefined-file=/dev/null $< -o $@
	@echo "[OK] Linked zero-import no_std WASM binary: $(WASM_BIN) ($$(wc -c < $(WASM_BIN) | tr -d ' ') bytes)"

wasm: $(WASM_BIN)

# Build 100% LLVM IR POSIX CLI host (hosts/posix/ironpopper.ll)
$(CLI_OBJ): hosts/posix/ironpopper.ll
	@mkdir -p $(BUILD_DIR)
	$(LLVM_AS) $< -o $(BUILD_DIR)/ironpopper_cli.bc
	$(OPT) -passes=verify -disable-output $(BUILD_DIR)/ironpopper_cli.bc
	$(LLC) $(OPT_LEVEL) -filetype=obj $(BUILD_DIR)/ironpopper_cli.bc -o $@

$(CLI_BIN): $(CLI_OBJ) $(NATIVE_OBJ)
	$(LD_CC) $(CLI_OBJ) $(NATIVE_OBJ) -o $@
	@echo "[OK] Built 100% LLVM IR native CLI: $(CLI_BIN)"

cli: $(CLI_BIN)

# Pure MLIR GPU lowering (SPIR-V, NVIDIA CUDA NVPTX sm_80, AMD ROCm AMDGPU gfx1100)
$(GPU_SPV): $(GPU_MLIR)
	@mkdir -p $(GPU_DIR)
	awk ' \
		/workgroup\(%sm_uncov/ { print "    ) kernel attributes {"; getline; print; getline; print; print "      %sm_uncov = memref.alloc() : memref<256xi64, 3>"; next } \
		/workgroup\(/ { print "    ) kernel attributes {"; getline; getline; getline; getline; getline; print; getline; print; print "      %sm_pm = memref.alloc() : memref<256xi64, 3>"; print "      %sm_hv = memref.alloc() : memref<256xi64, 3>"; print "      %sm_nb = memref.alloc() : memref<256xi32, 3>"; next } \
		{ print } \
	' $< > $(GPU_DIR)/kernels.spv.in.mlir
	$(MLIR_OPT) $(GPU_DIR)/kernels.spv.in.mlir \
		--pass-pipeline="builtin.module(canonicalize,cse,gpu.module(gpu.func(map-memref-spirv-storage-class)),convert-math-to-spirv,convert-gpu-to-spirv{use-64bit-index=true},spirv.module(spirv-lower-abi-attrs,spirv-update-vce,canonicalize,cse))" \
		-o $(GPU_DIR)/kernels.spirv.mlir
	awk '/spirv\.module/{flag=1} /^  gpu\.module/{flag=0} flag' $(GPU_DIR)/kernels.spirv.mlir > $(GPU_DIR)/kernels.spirv.only.mlir
	$(MLIR_TRANSLATE) --no-implicit-module --serialize-spirv $(GPU_DIR)/kernels.spirv.only.mlir -o $@
	$(MLIR_TRANSLATE) --no-implicit-module --deserialize-spirv $@ > /dev/null
	@echo "[OK] MLIR -> SPIR-V:  $@ ($$(wc -c < $@ | tr -d ' ') bytes)"

$(GPU_NVVM): $(GPU_MLIR)
	@mkdir -p $(GPU_DIR)
	$(MLIR_OPT) $< \
		--pass-pipeline="builtin.module(canonicalize,cse,nvvm-attach-target{chip=sm_80 O=3},gpu.module(canonicalize,cse,loop-invariant-code-motion,convert-scf-to-cf,convert-math-to-llvm,convert-gpu-to-nvvm,reconcile-unrealized-casts,llvm-optimize-for-nvvm-target),gpu-to-llvm,gpu-module-to-binary{format=isa})" \
		-o $@
	@echo "[OK] MLIR -> NVPTX:   $@ (sm_80 PTX ISA embedded, -O3)"

$(GPU_AMDGPU): $(GPU_MLIR)
	@mkdir -p $(GPU_DIR)
	$(MLIR_OPT) $< \
		--pass-pipeline="builtin.module(canonicalize,cse,gpu.module(canonicalize,cse,loop-invariant-code-motion,convert-scf-to-cf,convert-math-to-llvm,convert-gpu-to-rocdl,reconcile-unrealized-casts))" \
		-o $(GPU_DIR)/kernels.rocdl.mlir
	awk 'BEGIN{print "module {"} /gpu\.module @ironpopper_gpu_kernels/{flag=1; next} flag{lines[++n]=$$0} END{for(i=1;i<=n-3;i++) print lines[i]; print "}"}' $(GPU_DIR)/kernels.rocdl.mlir > $(GPU_DIR)/kernels.rocdl.only.mlir
	$(MLIR_TRANSLATE) --mlir-to-llvmir $(GPU_DIR)/kernels.rocdl.only.mlir -o $(GPU_DIR)/kernels.rocdl.ll
	$(OPT) -O3 $(GPU_DIR)/kernels.rocdl.ll -o $(GPU_DIR)/kernels.rocdl.opt.bc
	$(LLC) -O3 -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1100 $(GPU_DIR)/kernels.rocdl.opt.bc -o $@
	@echo "[OK] MLIR -> AMDGPU:  $@ ($$(wc -c < $@ | tr -d ' ') bytes, gfx1100, -O3)"

gpu: $(GPU_SPV) $(GPU_NVVM) $(GPU_AMDGPU)

# Pure MLIR GPU unit test (tests/unit/test_gpu.mlir)
$(TEST_DIR)/test_gpu: tests/unit/test_gpu.mlir
	@mkdir -p $(TEST_DIR)
	$(MLIR_OPT) $< \
		--convert-scf-to-cf --convert-math-to-llvm --convert-func-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --reconcile-unrealized-casts \
		-o $(TEST_DIR)/test_gpu.llvm.mlir
	$(MLIR_TRANSLATE) --mlir-to-llvmir $(TEST_DIR)/test_gpu.llvm.mlir -o $(TEST_DIR)/test_gpu.ll
	$(LLC) $(OPT_LEVEL) -filetype=obj $(TEST_DIR)/test_gpu.ll -o $(TEST_DIR)/test_gpu.o
	$(LD_CC) $(TEST_DIR)/test_gpu.o -o $@

test-gpu: gpu $(TEST_DIR)/test_gpu
	@echo "=== Running $(TEST_DIR)/test_gpu (100% MLIR) ==="
	$(TEST_DIR)/test_gpu
	@echo "[OK] test_gpu (100% MLIR): PASS"

# Pure LLVM IR core unit test suite (tests/unit/test_all.ll)
$(TEST_DIR)/test_all: tests/unit/test_all.ll $(NATIVE_OBJ)
	@mkdir -p $(TEST_DIR)
	$(LLVM_AS) $< -o $(TEST_DIR)/test_all.bc
	$(OPT) -passes=verify -disable-output $(TEST_DIR)/test_all.bc
	$(LLC) $(OPT_LEVEL) -filetype=obj $(TEST_DIR)/test_all.bc -o $(TEST_DIR)/test_all.o
	$(LD_CC) $(TEST_DIR)/test_all.o $(NATIVE_OBJ) -o $@

test: verify wasm $(TEST_DIR)/test_all test-gpu
	@echo "=== Running $(TEST_DIR)/test_all (100% LLVM IR) ==="
	$(TEST_DIR)/test_all
	@echo "[OK] All 100% LLVM IR & MLIR tests passed."

clean:
	rm -rf $(BUILD_DIR)
