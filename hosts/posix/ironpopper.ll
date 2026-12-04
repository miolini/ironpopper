; ============================================================================
; IronPopper — hosts/posix/ironpopper.ll
; 100% Pure LLVM IR POSIX CLI Host (thin OS shim around no_std @ip_solve).
;
; Supports:
;   --noisy / -n, --recursion / -r, --pi, --joiner / -j, --all-opt,
;   --max-vars N, --max-body N, --max-rules N, --timeout-steps N,
;   --arena-mb N, --arena-gb N, --disk-arena PATH (sparse mmap out-of-core),
;   --stats, -v / -vv / -vvv
;
; Note: Core modules under `src/` remain 100% no_std with zero libc imports.
; ============================================================================

%IpSettings = type {
  i32, ; 0: max_vars
  i32, ; 1: max_body
  i32, ; 2: max_rules
  i32, ; 3: noisy
  i32, ; 4: enable_recursion
  i32, ; 5: enable_pi
  i32, ; 6: max_literals
  i32, ; 7: timeout_steps
  i32, ; 8: verbosity
  i32  ; 9: flags (bit0=joiner, bit1=all_opt)
}

%IpResult = type {
  i32, ; 0: status
  i32, ; 1: tp
  i32, ; 2: fn
  i32, ; 3: tn
  i32, ; 4: fp
  i32, ; 5: prog_size
  i32, ; 6: mdl
  i32, ; 7: total_programs
  i64, ; 8: arena_peak
  i64  ; 9: out_len
}

declare i32 @ip_solve(ptr, i64, ptr, i64, ptr, i64, ptr, ptr, i64, ptr, i64, ptr)

; Standard POSIX host calls (isolated strictly to hosts/posix/)
declare ptr @fopen(ptr, ptr)
declare i32 @fclose(ptr)
declare i32 @fseek(ptr, i64, i32)
declare i64 @ftell(ptr)
declare i64 @fread(ptr, i64, i64, ptr)
declare i32 @fileno(ptr)
declare i32 @ftruncate(i32, i64)
declare ptr @mmap(ptr, i64, i32, i32, i32, i64)
declare i32 @munmap(ptr, i64)
declare i32 @unlink(ptr)
declare i32 @getpid()
declare ptr @malloc(i64)
declare void @free(ptr)
declare i32 @strcmp(ptr, ptr)
declare i32 @atoi(ptr)
declare i64 @strtoull(ptr, ptr, i32)
declare i32 @printf(ptr, ...)
declare i32 @snprintf(ptr, i64, ptr, ...)
declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg)

@s_rb       = private unnamed_addr constant [3 x i8] c"rb\00"
@s_wpb      = private unnamed_addr constant [4 x i8] c"w+b\00"
@s_noisy    = private unnamed_addr constant [8 x i8] c"--noisy\00"
@s_n        = private unnamed_addr constant [3 x i8] c"-n\00"
@s_rec      = private unnamed_addr constant [12 x i8] c"--recursion\00"
@s_r        = private unnamed_addr constant [3 x i8] c"-r\00"
@s_pi       = private unnamed_addr constant [5 x i8] c"--pi\00"
@s_joiner   = private unnamed_addr constant [9 x i8] c"--joiner\00"
@s_j        = private unnamed_addr constant [3 x i8] c"-j\00"
@s_allopt   = private unnamed_addr constant [10 x i8] c"--all-opt\00"
@s_mv       = private unnamed_addr constant [11 x i8] c"--max-vars\00"
@s_mb       = private unnamed_addr constant [11 x i8] c"--max-body\00"
@s_mr       = private unnamed_addr constant [12 x i8] c"--max-rules\00"
@s_ml       = private unnamed_addr constant [15 x i8] c"--max-literals\00"
@s_tsteps   = private unnamed_addr constant [16 x i8] c"--timeout-steps\00"
@s_amb      = private unnamed_addr constant [11 x i8] c"--arena-mb\00"
@s_agb      = private unnamed_addr constant [11 x i8] c"--arena-gb\00"
@s_darena   = private unnamed_addr constant [13 x i8] c"--disk-arena\00"
@s_stats    = private unnamed_addr constant [8 x i8] c"--stats\00"
@s_v        = private unnamed_addr constant [3 x i8] c"-v\00"
@s_h        = private unnamed_addr constant [3 x i8] c"-h\00"
@s_help     = private unnamed_addr constant [7 x i8] c"--help\00"

@s_fmt_exs  = private unnamed_addr constant [10 x i8] c"%s/exs.pl\00"
@s_fmt_bk   = private unnamed_addr constant [9 x i8]  c"%s/bk.pl\00"
@s_fmt_bias = private unnamed_addr constant [11 x i8] c"%s/bias.pl\00"
@s_fmt_auto = private unnamed_addr constant [29 x i8] c"/tmp/ironpopper_arena_%d.bin\00"

@s_usage    = private unnamed_addr constant [155 x i8] c"Usage: ironpopper [--noisy] [-r] [--pi] [-j] [--max-vars N] [--max-body N] [--max-rules N] [--arena-mb N] [--arena-gb N] [--disk-arena P] [--stats] <dir>\0A\00"
@s_err_open = private unnamed_addr constant [44 x i8] c"Error: could not open exs.pl/bk.pl/bias.pl\0A\00"
@s_err_mem  = private unnamed_addr constant [32 x i8] c"Error: arena allocation failed\0A\00"
@s_sol_hdr  = private unnamed_addr constant [32 x i8] c"********** SOLUTION **********\0A\00"
@s_sol_met  = private unnamed_addr constant [60 x i8] c"Precision:%.2f Recall:%.2f TP:%d FN:%d TN:%d FP:%d Size:%d\0A\00"
@s_sol_body = private unnamed_addr constant [3 x i8]  c"%s\00"
@s_sol_ftr  = private unnamed_addr constant [32 x i8] c"******************************\0A\00"
@s_nosol    = private unnamed_addr constant [13 x i8] c"NO SOLUTION\0A\00"
@s_err_rc   = private unnamed_addr constant [27 x i8] c"IronPopper error code: %d\0A\00"
@s_st_ram   = private unnamed_addr constant [72 x i8] c"Stats: total_programs=%d arena_peak=%llu bytes arena_cap=%llu mode=ram\0A\00"
@s_st_disk  = private unnamed_addr constant [78 x i8] c"Stats: total_programs=%d arena_peak=%llu bytes arena_cap=%llu mode=disk-mmap\0A\00"

; Read entire file into malloc buffer (null-terminated). Writes length to %out_len.
define internal ptr @read_file_all(ptr %path, ptr %out_len) {
entry:
  %f = call ptr @fopen(ptr %path, ptr @s_rb)
  %f_null = icmp eq ptr %f, null
  br i1 %f_null, label %ret.null, label %seek

seek:
  %s1 = call i32 @fseek(ptr %f, i64 0, i32 2) ; SEEK_END = 2
  %sz = call i64 @ftell(ptr %f)
  %bad_sz = icmp slt i64 %sz, 0
  br i1 %bad_sz, label %close.null, label %rewind

rewind:
  %s2 = call i32 @fseek(ptr %f, i64 0, i32 0) ; SEEK_SET = 0
  %sz1 = add i64 %sz, 1
  %buf = call ptr @malloc(i64 %sz1)
  %b_null = icmp eq ptr %buf, null
  br i1 %b_null, label %close.null, label %do.read

do.read:
  %n = call i64 @fread(ptr %buf, i64 1, i64 %sz, ptr %f)
  %c1 = call i32 @fclose(ptr %f)
  %endp = getelementptr inbounds i8, ptr %buf, i64 %n
  store i8 0, ptr %endp, align 1
  store i64 %n, ptr %out_len, align 8
  ret ptr %buf

close.null:
  %c2 = call i32 @fclose(ptr %f)
  br label %ret.null

ret.null:
  ret ptr null
}

; Allocate sparse disk-backed mmap arena (supports > physical RAM, auto-unlinks backing file).
define internal ptr @alloc_disk_arena(ptr %path, i64 %cap) {
entry:
  %f = call ptr @fopen(ptr %path, ptr @s_wpb)
  %fn = icmp eq ptr %f, null
  br i1 %fn, label %ret.null, label %trunc

trunc:
  %fd = call i32 @fileno(ptr %f)
  %tr = call i32 @ftruncate(i32 %fd, i64 %cap)
  %tok = icmp eq i32 %tr, 0
  br i1 %tok, label %do.mmap, label %fail.close

do.mmap:
  ; PROT_READ|PROT_WRITE = 3, MAP_SHARED = 1 (identical on macOS & Linux)
  %ptr = call ptr @mmap(ptr null, i64 %cap, i32 3, i32 1, i32 %fd, i64 0)
  %c1 = call i32 @fclose(ptr %f)
  %u1 = call i32 @unlink(ptr %path)
  %pi = ptrtoint ptr %ptr to i64
  %is_fail = icmp eq i64 %pi, -1
  br i1 %is_fail, label %ret.null, label %ret.ok

ret.ok:
  ret ptr %ptr

fail.close:
  %c2 = call i32 @fclose(ptr %f)
  %u2 = call i32 @unlink(ptr %path)
  br label %ret.null

ret.null:
  ret ptr null
}

define i32 @main(i32 %argc, ptr %argv) {
entry:
  %set = alloca %IpSettings, align 8
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  %auto_path = alloca [256 x i8], align 1
  br label %arg.loop

arg.loop:
  %i = phi i32 [ 1, %entry ], [ %i.next, %arg.step ]
  %arena_cap = phi i64 [ 33554432, %entry ], [ %arena_cap.next, %arg.step ]
  %disk_path = phi ptr [ null, %entry ], [ %disk_path.next, %arg.step ]
  %show_stats = phi i1 [ false, %entry ], [ %show_stats.next, %arg.step ]
  %dir = phi ptr [ null, %entry ], [ %dir.next, %arg.step ]
  %more = icmp slt i32 %i, %argc
  br i1 %more, label %arg.body, label %arg.done

arg.body:
  %argp = getelementptr inbounds ptr, ptr %argv, i32 %i
  %arg = load ptr, ptr %argp, align 8
  %i1 = add i32 %i, 1
  %has_next = icmp slt i32 %i1, %argc

  %c_noisy = call i32 @strcmp(ptr %arg, ptr @s_noisy)
  %c_n = call i32 @strcmp(ptr %arg, ptr @s_n)
  %is_noisy1 = icmp eq i32 %c_noisy, 0
  %is_noisy2 = icmp eq i32 %c_n, 0
  %is_noisy = or i1 %is_noisy1, %is_noisy2
  br i1 %is_noisy, label %opt.noisy, label %chk.rec

opt.noisy:
  %p_sn = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 3
  store i32 1, ptr %p_sn, align 4
  br label %arg.step

chk.rec:
  %c_rec = call i32 @strcmp(ptr %arg, ptr @s_rec)
  %c_r = call i32 @strcmp(ptr %arg, ptr @s_r)
  %is_rec1 = icmp eq i32 %c_rec, 0
  %is_rec2 = icmp eq i32 %c_r, 0
  %is_rec = or i1 %is_rec1, %is_rec2
  br i1 %is_rec, label %opt.rec, label %chk.pi

opt.rec:
  %p_sr = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 4
  store i32 1, ptr %p_sr, align 4
  br label %arg.step

chk.pi:
  %c_pi = call i32 @strcmp(ptr %arg, ptr @s_pi)
  %is_pi = icmp eq i32 %c_pi, 0
  br i1 %is_pi, label %opt.pi, label %chk.joiner

opt.pi:
  %p_spi = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 5
  store i32 1, ptr %p_spi, align 4
  br label %arg.step

chk.joiner:
  %c_jn = call i32 @strcmp(ptr %arg, ptr @s_joiner)
  %c_j = call i32 @strcmp(ptr %arg, ptr @s_j)
  %is_jn1 = icmp eq i32 %c_jn, 0
  %is_jn2 = icmp eq i32 %c_j, 0
  %is_jn = or i1 %is_jn1, %is_jn2
  br i1 %is_jn, label %opt.joiner, label %chk.allopt

opt.joiner:
  %p_fl = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 9
  %fl0 = load i32, ptr %p_fl, align 4
  %fl1 = or i32 %fl0, 1
  store i32 %fl1, ptr %p_fl, align 4
  br label %arg.step

chk.allopt:
  %c_ao = call i32 @strcmp(ptr %arg, ptr @s_allopt)
  %is_ao = icmp eq i32 %c_ao, 0
  br i1 %is_ao, label %opt.allopt, label %chk.stats

opt.allopt:
  %p_fl2 = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 9
  %fl2 = load i32, ptr %p_fl2, align 4
  %fl3 = or i32 %fl2, 2
  store i32 %fl3, ptr %p_fl2, align 4
  br label %arg.step

chk.stats:
  %c_st = call i32 @strcmp(ptr %arg, ptr @s_stats)
  %c_v = call i32 @strcmp(ptr %arg, ptr @s_v)
  %is_st1 = icmp eq i32 %c_st, 0
  %is_st2 = icmp eq i32 %c_v, 0
  %is_st = or i1 %is_st1, %is_st2
  br i1 %is_st, label %opt.stats, label %chk.help

opt.stats:
  br label %arg.step

chk.help:
  %c_h = call i32 @strcmp(ptr %arg, ptr @s_h)
  %c_hlp = call i32 @strcmp(ptr %arg, ptr @s_help)
  %is_h1 = icmp eq i32 %c_h, 0
  %is_h2 = icmp eq i32 %c_hlp, 0
  %is_h = or i1 %is_h1, %is_h2
  br i1 %is_h, label %show.usage.ok, label %chk.val.opts

chk.val.opts:
  br i1 %has_next, label %load.next, label %chk.pos.dir

load.next:
  %nargp = getelementptr inbounds ptr, ptr %argv, i32 %i1
  %narg = load ptr, ptr %nargp, align 8
  %i2 = add i32 %i, 2

  %c_mv = call i32 @strcmp(ptr %arg, ptr @s_mv)
  %is_mv = icmp eq i32 %c_mv, 0
  br i1 %is_mv, label %opt.mv, label %chk.mb

opt.mv:
  %v_mv = call i32 @atoi(ptr %narg)
  %p_mv = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 0
  store i32 %v_mv, ptr %p_mv, align 4
  br label %arg.step

chk.mb:
  %c_mb = call i32 @strcmp(ptr %arg, ptr @s_mb)
  %is_mb = icmp eq i32 %c_mb, 0
  br i1 %is_mb, label %opt.mb, label %chk.mr

opt.mb:
  %v_mb = call i32 @atoi(ptr %narg)
  %p_mb = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 1
  store i32 %v_mb, ptr %p_mb, align 4
  br label %arg.step

chk.mr:
  %c_mr = call i32 @strcmp(ptr %arg, ptr @s_mr)
  %is_mr = icmp eq i32 %c_mr, 0
  br i1 %is_mr, label %opt.mr, label %chk.ml

opt.mr:
  %v_mr = call i32 @atoi(ptr %narg)
  %p_mr = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 2
  store i32 %v_mr, ptr %p_mr, align 4
  br label %arg.step

chk.ml:
  %c_ml = call i32 @strcmp(ptr %arg, ptr @s_ml)
  %is_ml = icmp eq i32 %c_ml, 0
  br i1 %is_ml, label %opt.ml, label %chk.tsteps

opt.ml:
  %v_ml = call i32 @atoi(ptr %narg)
  %p_ml = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 6
  store i32 %v_ml, ptr %p_ml, align 4
  br label %arg.step

chk.tsteps:
  %c_ts = call i32 @strcmp(ptr %arg, ptr @s_tsteps)
  %is_ts = icmp eq i32 %c_ts, 0
  br i1 %is_ts, label %opt.tsteps, label %chk.amb

opt.tsteps:
  %v_ts = call i32 @atoi(ptr %narg)
  %p_ts = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 7
  store i32 %v_ts, ptr %p_ts, align 4
  br label %arg.step

chk.amb:
  %c_amb = call i32 @strcmp(ptr %arg, ptr @s_amb)
  %is_amb = icmp eq i32 %c_amb, 0
  br i1 %is_amb, label %opt.amb, label %chk.agb

opt.amb:
  %v_amb = call i64 @strtoull(ptr %narg, ptr null, i32 10)
  %cap_mb = mul i64 %v_amb, 1048576
  br label %arg.step

chk.agb:
  %c_agb = call i32 @strcmp(ptr %arg, ptr @s_agb)
  %is_agb = icmp eq i32 %c_agb, 0
  br i1 %is_agb, label %opt.agb, label %chk.darena

opt.agb:
  %v_agb = call i64 @strtoull(ptr %narg, ptr null, i32 10)
  %cap_gb = mul i64 %v_agb, 1073741824
  %pid_v = call i32 @getpid()
  %sn_auto = call i32 (ptr, i64, ptr, ...) @snprintf(ptr %auto_path, i64 256, ptr @s_fmt_auto, i32 %pid_v)
  %has_dp = icmp ne ptr %disk_path, null
  %dp_gb = select i1 %has_dp, ptr %disk_path, ptr %auto_path
  br label %arg.step

chk.darena:
  %c_da = call i32 @strcmp(ptr %arg, ptr @s_darena)
  %is_da = icmp eq i32 %c_da, 0
  br i1 %is_da, label %opt.darena, label %chk.pos.dir

opt.darena:
  br label %arg.step

chk.pos.dir:
  %ch0 = load i8, ptr %arg, align 1
  %is_dash = icmp eq i8 %ch0, 45 ; '-'
  br i1 %is_dash, label %arg.step, label %opt.dir

opt.dir:
  br label %arg.step

arg.step:
  %i.next = phi i32 [ %i1, %opt.noisy ], [ %i1, %opt.rec ], [ %i1, %opt.pi ], [ %i1, %opt.joiner ], [ %i1, %opt.allopt ], [ %i1, %opt.stats ], [ %i2, %opt.mv ], [ %i2, %opt.mb ], [ %i2, %opt.mr ], [ %i2, %opt.ml ], [ %i2, %opt.tsteps ], [ %i2, %opt.amb ], [ %i2, %opt.agb ], [ %i2, %opt.darena ], [ %i1, %chk.pos.dir ], [ %i1, %opt.dir ]
  %arena_cap.next = phi i64 [ %arena_cap, %opt.noisy ], [ %arena_cap, %opt.rec ], [ %arena_cap, %opt.pi ], [ %arena_cap, %opt.joiner ], [ %arena_cap, %opt.allopt ], [ %arena_cap, %opt.stats ], [ %arena_cap, %opt.mv ], [ %arena_cap, %opt.mb ], [ %arena_cap, %opt.mr ], [ %arena_cap, %opt.ml ], [ %arena_cap, %opt.tsteps ], [ %cap_mb, %opt.amb ], [ %cap_gb, %opt.agb ], [ %arena_cap, %opt.darena ], [ %arena_cap, %chk.pos.dir ], [ %arena_cap, %opt.dir ]
  %disk_path.next = phi ptr [ %disk_path, %opt.noisy ], [ %disk_path, %opt.rec ], [ %disk_path, %opt.pi ], [ %disk_path, %opt.joiner ], [ %disk_path, %opt.allopt ], [ %disk_path, %opt.stats ], [ %disk_path, %opt.mv ], [ %disk_path, %opt.mb ], [ %disk_path, %opt.mr ], [ %disk_path, %opt.ml ], [ %disk_path, %opt.tsteps ], [ %disk_path, %opt.amb ], [ %dp_gb, %opt.agb ], [ %narg, %opt.darena ], [ %disk_path, %chk.pos.dir ], [ %disk_path, %opt.dir ]
  %show_stats.next = phi i1 [ %show_stats, %opt.noisy ], [ %show_stats, %opt.rec ], [ %show_stats, %opt.pi ], [ %show_stats, %opt.joiner ], [ %show_stats, %opt.allopt ], [ true, %opt.stats ], [ %show_stats, %opt.mv ], [ %show_stats, %opt.mb ], [ %show_stats, %opt.mr ], [ %show_stats, %opt.ml ], [ %show_stats, %opt.tsteps ], [ %show_stats, %opt.amb ], [ %show_stats, %opt.agb ], [ %show_stats, %opt.darena ], [ %show_stats, %chk.pos.dir ], [ %show_stats, %opt.dir ]
  %dir.next = phi ptr [ %dir, %opt.noisy ], [ %dir, %opt.rec ], [ %dir, %opt.pi ], [ %dir, %opt.joiner ], [ %dir, %opt.allopt ], [ %dir, %opt.stats ], [ %dir, %opt.mv ], [ %dir, %opt.mb ], [ %dir, %opt.mr ], [ %dir, %opt.ml ], [ %dir, %opt.tsteps ], [ %dir, %opt.amb ], [ %dir, %opt.agb ], [ %dir, %opt.darena ], [ %dir, %chk.pos.dir ], [ %arg, %opt.dir ]
  br label %arg.loop

show.usage.ok:
  %pu0 = call i32 (ptr, ...) @printf(ptr @s_usage)
  ret i32 0

arg.done:
  %no_dir = icmp eq ptr %dir, null
  br i1 %no_dir, label %show.usage.err, label %load.files

show.usage.err:
  %pu1 = call i32 (ptr, ...) @printf(ptr @s_usage)
  ret i32 2

load.files:
  %p_exs  = alloca [1024 x i8], align 1
  %p_bk   = alloca [1024 x i8], align 1
  %p_bias = alloca [1024 x i8], align 1
  %sn1 = call i32 (ptr, i64, ptr, ...) @snprintf(ptr %p_exs, i64 1024, ptr @s_fmt_exs, ptr %dir)
  %sn2 = call i32 (ptr, i64, ptr, ...) @snprintf(ptr %p_bk, i64 1024, ptr @s_fmt_bk, ptr %dir)
  %sn3 = call i32 (ptr, i64, ptr, ...) @snprintf(ptr %p_bias, i64 1024, ptr @s_fmt_bias, ptr %dir)

  %exs_len = alloca i64, align 8
  %bk_len  = alloca i64, align 8
  %bias_len = alloca i64, align 8
  %exs  = call ptr @read_file_all(ptr %p_exs, ptr %exs_len)
  %bk   = call ptr @read_file_all(ptr %p_bk, ptr %bk_len)
  %bias = call ptr @read_file_all(ptr %p_bias, ptr %bias_len)
  %e1 = icmp eq ptr %exs, null
  %e2 = icmp eq ptr %bk, null
  %e3 = icmp eq ptr %bias, null
  %e12 = or i1 %e1, %e2
  %any_err = or i1 %e12, %e3
  br i1 %any_err, label %err.open, label %alloc.arena

err.open:
  %peo = call i32 (ptr, ...) @printf(ptr @s_err_open)
  call void @free(ptr %exs)
  call void @free(ptr %bk)
  call void @free(ptr %bias)
  ret i32 1

alloc.arena:
  %use_disk = icmp ne ptr %disk_path, null
  br i1 %use_disk, label %alloc.disk, label %alloc.ram

alloc.disk:
  %a_disk = call ptr @alloc_disk_arena(ptr %disk_path, i64 %arena_cap)
  br label %arena.ready

alloc.ram:
  %a_ram = call ptr @malloc(i64 %arena_cap)
  br label %arena.ready

arena.ready:
  %arena = phi ptr [ %a_disk, %alloc.disk ], [ %a_ram, %alloc.ram ]
  %is_disk = phi i1 [ true, %alloc.disk ], [ false, %alloc.ram ]
  %out = call ptr @malloc(i64 65536)
  %a_null = icmp eq ptr %arena, null
  %o_null = icmp eq ptr %out, null
  %mem_err = or i1 %a_null, %o_null
  br i1 %mem_err, label %err.mem, label %run.solve

err.mem:
  %pem = call i32 (ptr, ...) @printf(ptr @s_err_mem)
  ret i32 1

run.solve:
  store i8 0, ptr %out, align 1
  %res = alloca %IpResult, align 8
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %el = load i64, ptr %exs_len, align 8
  %bl = load i64, ptr %bk_len, align 8
  %il = load i64, ptr %bias_len, align 8
  %rc = call i32 @ip_solve(ptr %exs, i64 %el, ptr %bk, i64 %bl, ptr %bias, i64 %il,
                           ptr %set, ptr %arena, i64 %arena_cap, ptr %out, i64 65536, ptr %res)

  %ok = icmp eq i32 %rc, 0
  br i1 %ok, label %print.sol, label %chk.unsat

print.sol:
  %p_tp = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 1
  %p_fn = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 2
  %p_tn = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 3
  %p_fp = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 4
  %p_sz = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 5
  %tp = load i32, ptr %p_tp, align 4
  %fn = load i32, ptr %p_fn, align 4
  %tn = load i32, ptr %p_tn, align 4
  %fp = load i32, ptr %p_fp, align 4
  %sz = load i32, ptr %p_sz, align 4

  %tpfp = add i32 %tp, %fp
  %tpfn = add i32 %tp, %fn
  %tp_d = sitofp i32 %tp to double
  %tpfp_d = sitofp i32 %tpfp to double
  %tpfn_d = sitofp i32 %tpfn to double
  %has_p = icmp sgt i32 %tpfp, 0
  %prec0 = fdiv double %tp_d, %tpfp_d
  %prec = select i1 %has_p, double %prec0, double 1.0
  %has_r = icmp sgt i32 %tpfn, 0
  %rec0 = fdiv double %tp_d, %tpfn_d
  %rec = select i1 %has_r, double %rec0, double 1.0

  %ph = call i32 (ptr, ...) @printf(ptr @s_sol_hdr)
  %pm = call i32 (ptr, ...) @printf(ptr @s_sol_met, double %prec, double %rec, i32 %tp, i32 %fn, i32 %tn, i32 %fp, i32 %sz)
  %pb = call i32 (ptr, ...) @printf(ptr @s_sol_body, ptr %out)
  %pf = call i32 (ptr, ...) @printf(ptr @s_sol_ftr)
  br label %after.print

chk.unsat:
  %is_unsat = icmp eq i32 %rc, 5
  br i1 %is_unsat, label %print.unsat, label %print.err

print.unsat:
  %pu = call i32 (ptr, ...) @printf(ptr @s_nosol)
  br label %after.print

print.err:
  %pe = call i32 (ptr, ...) @printf(ptr @s_err_rc, i32 %rc)
  br label %after.print

after.print:
  br i1 %show_stats, label %print.stats, label %cleanup

print.stats:
  %p_progs = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 7
  %p_peak  = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 9
  %progs = load i32, ptr %p_progs, align 4
  %peak  = load i64, ptr %p_peak, align 8
  %fmt_st = select i1 %is_disk, ptr @s_st_disk, ptr @s_st_ram
  %ps = call i32 (ptr, ...) @printf(ptr %fmt_st, i32 %progs, i64 %peak, i64 %arena_cap)
  br label %cleanup

cleanup:
  call void @free(ptr %out)
  br i1 %is_disk, label %free.disk, label %free.ram

free.disk:
  %um = call i32 @munmap(ptr %arena, i64 %arena_cap)
  br label %free.inputs

free.ram:
  call void @free(ptr %arena)
  br label %free.inputs

free.inputs:
  call void @free(ptr %exs)
  call void @free(ptr %bk)
  call void @free(ptr %bias)
  %ok_or_unsat0 = icmp eq i32 %rc, 0
  %ok_or_unsat1 = icmp eq i32 %rc, 5
  %ok_exit = or i1 %ok_or_unsat0, %ok_or_unsat1
  %exit_code = select i1 %ok_exit, i32 0, i32 1
  ret i32 %exit_code
}
