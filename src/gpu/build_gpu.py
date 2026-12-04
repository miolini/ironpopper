#!/usr/bin/env python3
"""
IronPopper MLIR GPU Compiler Driver.
Compiles `src/gpu/kernels.mlir` into:
  1. build/gpu/kernels.spv       (SPIR-V binary: Vulkan / OpenCL / WebGPU / Metal)
  2. build/gpu/kernels.ptx       (NVIDIA CUDA PTX ISA, sm_80)
  3. build/gpu/kernels.amdgpu.s  (AMD ROCm AMDGPU ISA, gfx1100)
  4. build/gpu/kernels.cpu.o     (MLIR-lowered native CPU reference object for testing)
"""
import argparse
import os
import re
import subprocess
import sys


def run(cmd):
    res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if res.returncode != 0:
        sys.stderr.write(f"Command failed: {' '.join(cmd)}\n{res.stderr}\n")
        sys.exit(res.returncode)
    return res.stdout


def build_spirv(llvm_bin, src_mlir, out_dir):
    spirv_mlir = os.path.join(out_dir, "kernels.spirv.mlir")
    spirv_only = os.path.join(out_dir, "kernels.spirv.only.mlir")
    out_spv = os.path.join(out_dir, "kernels.spv")

    run([
        os.path.join(llvm_bin, "mlir-opt"), src_mlir,
        "--pass-pipeline=builtin.module(convert-gpu-to-spirv{use-64bit-index=true},"
        "spirv.module(spirv-lower-abi-attrs,spirv-update-vce))",
        "-o", spirv_mlir,
    ])
    text = open(spirv_mlir).read()
    i = text.index("spirv.module")
    j = text.index("\n  gpu.module", i)
    with open(spirv_only, "w") as f:
        f.write(text[i:j] + "\n")

    run([
        os.path.join(llvm_bin, "mlir-translate"),
        "--no-implicit-module", "--serialize-spirv",
        spirv_only, "-o", out_spv,
    ])
    # Verify roundtrip deserialization
    deser = run([
        os.path.join(llvm_bin, "mlir-translate"),
        "--no-implicit-module", "--deserialize-spirv",
        out_spv,
    ])
    entries = re.findall(r"spirv\.EntryPoint \"GLCompute\" @([a-zA-Z0-9_]+)", deser)
    sz = os.path.getsize(out_spv)
    print(f"[OK] MLIR -> SPIR-V:  {out_spv} ({sz} bytes, entries: {', '.join(entries)})")


def build_nvptx(llvm_bin, src_mlir, out_dir, chip="sm_80"):
    nvvm_mlir = os.path.join(out_dir, "kernels.nvvm.mlir")
    out_ptx = os.path.join(out_dir, "kernels.ptx")

    run([
        os.path.join(llvm_bin, "mlir-opt"), src_mlir,
        f"--pass-pipeline=builtin.module(nvvm-attach-target{{chip={chip}}},"
        "gpu.module(convert-scf-to-cf,convert-gpu-to-nvvm,reconcile-unrealized-casts),"
        "gpu-to-llvm,gpu-module-to-binary{format=isa})",
        "-o", nvvm_mlir,
    ])
    text = open(nvvm_mlir).read()
    m = re.search(r'assembly = "(.*?)"', text, re.S)
    if not m:
        sys.stderr.write("Failed to extract PTX assembly from NVVM binary module.\n")
        sys.exit(1)
    ptx = m.group(1).encode("utf-8").decode("unicode_escape")
    with open(out_ptx, "w") as f:
        f.write(ptx)
    entries = re.findall(r"\.visible \.entry ([a-zA-Z0-9_]+)", ptx)
    sz = os.path.getsize(out_ptx)
    print(f"[OK] MLIR -> NVPTX:   {out_ptx} ({sz} bytes, {chip}, entries: {', '.join(entries)})")


def build_amdgpu(llvm_bin, src_mlir, out_dir, chip="gfx1100"):
    rocdl_mlir = os.path.join(out_dir, "kernels.rocdl.mlir")
    rocdl_only = os.path.join(out_dir, "kernels.rocdl.only.mlir")
    rocdl_ll = os.path.join(out_dir, "kernels.rocdl.ll")
    out_s = os.path.join(out_dir, "kernels.amdgpu.s")

    run([
        os.path.join(llvm_bin, "mlir-opt"), src_mlir,
        "--pass-pipeline=builtin.module(gpu.module(convert-scf-to-cf,convert-gpu-to-rocdl,reconcile-unrealized-casts))",
        "-o", rocdl_mlir,
    ])
    text = open(rocdl_mlir).read()
    i = text.index("gpu.module @ironpopper_gpu_kernels")
    b = text.index("} {", i) + 3
    e = text.rindex("}")
    e2 = text.rindex("}", 0, e)
    with open(rocdl_only, "w") as f:
        f.write("module {\n" + text[b:e2] + "\n}\n")

    run([os.path.join(llvm_bin, "mlir-translate"), "--mlir-to-llvmir", rocdl_only, "-o", rocdl_ll])
    run([
        os.path.join(llvm_bin, "llc"), "-O2",
        "-mtriple=amdgcn-amd-amdhsa", f"-mcpu={chip}",
        rocdl_ll, "-o", out_s,
    ])
    s_text = open(out_s).read()
    entries = re.findall(r"\.globl\s+(ip_gpu_[a-zA-Z0-9_]+)", s_text)
    sz = os.path.getsize(out_s)
    print(f"[OK] MLIR -> AMDGPU:  {out_s} ({sz} bytes, {chip}, entries: {', '.join(entries)})")


def build_cpu_ref(llvm_bin, src_mlir, out_dir):
    """
    Lower the exact same `kernels.mlir` to a native CPU object file (`kernels.cpu.o`)
    by wrapping each `gpu.func` body in a `func.func` with an explicit `%tid` loop,
    using bare-ptr C-ABI (`llvm.emit_c_interface`) so C unit tests can execute the
    MLIR-compiled kernels directly and verify bit-for-bit parity with the CPU core.
    """
    text = open(src_mlir).read()
    # Extract the gpu.module body
    i = text.index("gpu.module @ironpopper_gpu_kernels {") + len("gpu.module @ironpopper_gpu_kernels {")
    e = text.rindex("}")
    e2 = text.rindex("}", 0, e)
    body = text[i:e2]

    # Transform each `gpu.func @name(args) kernel attributes { ... } { ... gpu.return }`
    # into `func.func @name_cpu(args, %tid_arg: index) attributes { llvm.emit_c_interface } { ... return }`
    def xform(m):
        name = m.group(1)
        args = m.group(2).rstrip()
        fn_body = m.group(3)
        # Replace block_id/block_dim/thread_id calculation with %tid_arg
        fn_body = re.sub(
            r"%bx = gpu\.block_id x\s+"
            r"%bd = gpu\.block_dim x\s+"
            r"%tx = gpu\.thread_id x\s+"
            r"%base = arith\.muli %bx, %bd : index\s+"
            r"%tid = arith\.addi %base, %tx : index",
            "%tid = arith.addi %tid_arg, %c0_tid : index",
            fn_body,
        )
        fn_body = "      %c0_tid = arith.constant 0 : index\n" + fn_body
        fn_body = fn_body.replace("gpu.return", "func.return")
        return (
            f"  func.func @{name}_cpu(\n{args},\n      %tid_arg : index\n"
            f"  ) attributes {{ llvm.emit_c_interface }} {{\n{fn_body}  }}\n"
        )

    cpu_body = re.sub(
        r"gpu\.func @(ip_gpu_[a-zA-Z0-9_]+)\((.*?)\)\s+kernel\s+attributes\s+\{.*?\}\s+\{(.*?)\n    \}",
        xform,
        body,
        flags=re.S,
    )
    cpu_mlir = os.path.join(out_dir, "kernels.cpu.mlir")
    cpu_llvm_mlir = os.path.join(out_dir, "kernels.cpu.llvm.mlir")
    cpu_ll = os.path.join(out_dir, "kernels.cpu.ll")
    cpu_o = os.path.join(out_dir, "kernels.cpu.o")

    with open(cpu_mlir, "w") as f:
        f.write("module {\n" + cpu_body + "\n}\n")

    run([
        os.path.join(llvm_bin, "mlir-opt"), cpu_mlir,
        "--convert-scf-to-cf",
        "--finalize-memref-to-llvm",
        "--convert-func-to-llvm",
        "--convert-arith-to-llvm",
        "--convert-cf-to-llvm",
        "--reconcile-unrealized-casts",
        "-o", cpu_llvm_mlir,
    ])
    run([os.path.join(llvm_bin, "mlir-translate"), "--mlir-to-llvmir", cpu_llvm_mlir, "-o", cpu_ll])
    run([os.path.join(llvm_bin, "llc"), "-O2", "-filetype=obj", cpu_ll, "-o", cpu_o])
    sz = os.path.getsize(cpu_o)
    print(f"[OK] MLIR -> CPU Ref: {cpu_o} ({sz} bytes)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--llvm-bin", default="/opt/homebrew/opt/llvm/bin")
    ap.add_argument("--src", default="src/gpu/kernels.mlir")
    ap.add_argument("--out-dir", default="build/gpu")
    args = ap.parse_args()

    os.makedirs(args.out_dir, exist_ok=True)
    build_spirv(args.llvm_bin, args.src, args.out_dir)
    build_nvptx(args.llvm_bin, args.src, args.out_dir)
    build_amdgpu(args.llvm_bin, args.src, args.out_dir)
    build_cpu_ref(args.llvm_bin, args.src, args.out_dir)


if __name__ == "__main__":
    main()
