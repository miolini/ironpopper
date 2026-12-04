; ============================================================================
; IronPopper — src/loop/loop.ll
; Pure no_std Popper Learning-From-Failures (LFF) Main Loop, Formatter, and
; Top-Level C-ABI Entry Point (`@ip_solve`).
; Replaces `popper/loop.py` and `popper/util.py` formatting.
; ============================================================================

%IpArena    = type { ptr, i64, i64 }
%IpSlice    = type { ptr, i64 }
%IpInterner = type { ptr, ptr, i32, i32, ptr, i32, i32 }

%IpPredInfo = type {
  i32, i32, i32, i32, i32, i32,
  [8 x i32], [8 x i32],
  i32, i32, ptr,
  ptr, ptr, i32, i32,
  ptr, ptr, ptr, ptr, i32, i32
}

%IpKB = type {
  ptr, %IpInterner, %IpInterner, %IpInterner,
  ptr, i32, i32,
  i32, i32,
  ptr, i32, i32,
  ptr, i32, i32,
  i32, i32, i32, i32, i32, i32,
  ptr, i32, i32,
  i32, i32, ptr, i32, i32, i32
}

%IpLiteral    = type { i32, i32, [8 x i32] }
%IpClause     = type { %IpLiteral, i32, i32, [12 x %IpLiteral] }
%IpProgram    = type { ptr, i32, i32 }
%IpTestResult = type { i32, i32, i32, i32, i32, i32, ptr, ptr }
%IpBkCons     = type { i32, i32, ptr, ptr }
%IpNogood     = type { i64, i64, i32, i32, [4 x %IpLiteral] }
%IpPruneStore = type { ptr, ptr, i32, i32 }

%IpGenState = type {
  ptr, i32, i32, i32, i32, i32, i32, i32, i32, i32,
  [12 x i32], [13 x i32], [13 x i32], [13 x i64], [13 x [16 x i32]],
  %IpClause
}

%IpCandRule = type { %IpClause, i32, i32, i32, i32, ptr, ptr }
%IpCombiner = type { ptr, ptr, i32, i32, i32, i32, i32, i32, i32, i32, i32, i32, [64 x i32] }
%IpRecState = type { ptr, i32, i32, ptr, i32, i32, ptr }
%IpJoiner   = type { ptr, ptr, i32, i32, i32, i32, i32, i32 }

%IpSettings = type {
  i32,  ; 0: max_vars (0 = use bias default)
  i32,  ; 1: max_body (0 = use bias default)
  i32,  ; 2: max_rules (0 = use bias default)
  i32,  ; 3: noisy (0/1)
  i32,  ; 4: enable_recursion (0/1)
  i32,  ; 5: enable_pi (0/1)
  i32,  ; 6: max_literals (0 = 100)
  i32,  ; 7: timeout_steps (0 = unlimited)
  i32,  ; 8: verbosity
  i32   ; 9: flags
}

%IpResult = type {
  i32,  ; 0: status
  i32,  ; 1: tp
  i32,  ; 2: fn
  i32,  ; 3: tn
  i32,  ; 4: fp
  i32,  ; 5: prog_size
  i32,  ; 6: num_rules
  i32,  ; 7: total_programs
  i64,  ; 8: out_len
  i64   ; 9: arena_peak
}

declare i32  @ip_arena_init(ptr, ptr, i64)
declare ptr  @ip_arena_alloc(ptr, i64, i64)
declare i64  @ip_arena_used(ptr)
declare ptr  @ip_bitset_alloc(ptr, i32)
declare i32  @ip_bitset_words(i32)
declare void @ip_bitset_or(ptr, ptr, ptr, i32)
declare i32  @ip_bitset_popcount(ptr, i32)
declare ptr  @ip_interner_str_ptr(ptr, i32)
declare i64  @ip_interner_str_len(ptr, i32)
declare i32  @ip_kb_init(ptr, ptr)
declare i32  @ip_kb_get_or_add_pred(ptr, ptr, i64, i32)
declare ptr  @ip_kb_pred_info(ptr, i32)
declare i32  @ip_kb_materialize_magic(ptr)
declare i32  @ip_kb_build_indices(ptr)
declare i32  @ip_parse_bias(ptr, ptr, i64)
declare i32  @ip_parse_bk(ptr, ptr, i64)
declare i32  @ip_parse_exs(ptr, ptr, i64)
declare void @ip_tester_test_prog(ptr, ptr, ptr, i1)
declare void @ip_tester_test_prog_ex(ptr, ptr, ptr, i1, i1, i1)
declare i1   @ip_tester_is_functional(ptr, ptr)
declare i32  @ip_bkcons_infer(ptr, ptr)
declare i32  @ip_prune_init(ptr, ptr, i32)
declare i32  @ip_prune_add_nogood(ptr, ptr)
declare void @ip_prune_minimize_unsat(ptr, ptr, ptr)
declare i32  @ip_gen_init(ptr, ptr, ptr, i32, i32, i32, i32, i32)
declare i1   @ip_gen_next_clause(ptr, ptr, ptr, ptr, ptr)
declare i32  @ip_combiner_init(ptr, ptr, i32, i32, i32)
declare i32  @ip_combiner_add_rule(ptr, ptr, i32, i32, i32, i32, ptr, ptr, i1)
declare i1   @ip_combiner_is_subsumed(ptr, ptr, i32)
declare i1   @ip_combiner_solve_noiseless(ptr, i32)
declare i32  @ip_combiner_solve_all_opt(ptr, i32, i32, ptr, ptr, i32)
declare i32  @ip_combiner_solve_noisy(ptr, i32)
declare i32  @ip_joiner_init(ptr, ptr, i32, i32)
declare i32  @ip_joiner_add_and_join(ptr, ptr, ptr, ptr, ptr, ptr, i32, ptr, ptr)
declare i32  @ip_rec_init(ptr, ptr)
declare void @ip_rec_add_base(ptr, ptr)
declare void @ip_rec_add_rec(ptr, ptr)
declare i1   @ip_rec_joint_search(ptr, ptr, i32, i32, ptr, ptr, ptr)
declare i1   @ip_rec_joint_search_noisy(ptr, ptr, i32, i32, ptr, ptr, ptr)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)

@.str.inv1 = private unnamed_addr constant [4 x i8] c"inv1"
@.str.inv2 = private unnamed_addr constant [4 x i8] c"inv2"

; Helper: append single byte to output buffer if space remains.
define internal i64 @buf_putc(ptr %out, i64 %cap, i64 %pos, i8 %ch) {
entry:
  %ok = icmp ult i64 %pos, %cap
  br i1 %ok, label %wr, label %done

wr:
  %p = getelementptr inbounds i8, ptr %out, i64 %pos
  store i8 %ch, ptr %p, align 1
  %p1 = add i64 %pos, 1
  ret i64 %p1

done:
  ret i64 %pos
}

; Helper: append byte slice to output buffer.
define internal i64 @buf_puts(ptr %out, i64 %cap, i64 %pos, ptr %src, i64 %len) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %step ]
  %p = phi i64 [ %pos, %entry ], [ %p.next, %step ]
  %more = icmp ult i64 %i, %len
  br i1 %more, label %step, label %done

step:
  %ps = getelementptr inbounds i8, ptr %src, i64 %i
  %ch = load i8, ptr %ps, align 1
  %p.next = call i64 @buf_putc(ptr %out, i64 %cap, i64 %p, i8 %ch)
  %i.next = add i64 %i, 1
  br label %loop

done:
  ret i64 %p
}

; Helper: format variable name `V0`..`V15` into buffer.
define internal i64 @buf_put_var(ptr %out, i64 %cap, i64 %pos, i32 %v) {
entry:
  %p1 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %pos, i8 86) ; 'V'
  %ge10 = icmp sge i32 %v, 10
  br i1 %ge10, label %two.dig, label %one.dig

two.dig:
  %p2 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %p1, i8 49) ; '1'
  %d2 = sub i32 %v, 10
  %c2 = add i32 %d2, 48
  %b2 = trunc i32 %c2 to i8
  %p3 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %p2, i8 %b2)
  ret i64 %p3

one.dig:
  %c1 = add i32 %v, 48
  %b1 = trunc i32 %c1 to i8
  %p4 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %p1, i8 %b1)
  ret i64 %p4
}

; Helper: format a single literal `pred(V0,V1)` into output buffer.
define internal i64 @buf_put_lit(ptr %kb, ptr %out, i64 %cap, i64 %pos, ptr %lit) {
entry:
  %p_pid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_ar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %pid = load i32, ptr %p_pid, align 4
  %ar = load i32, ptr %p_ar, align 4
  %p_pintern = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 2
  %nptr = call ptr @ip_interner_str_ptr(ptr %p_pintern, i32 %pid)
  %nlen = call i64 @ip_interner_str_len(ptr %p_pintern, i32 %pid)
  %p1 = call i64 @buf_puts(ptr %out, i64 %cap, i64 %pos, ptr %nptr, i64 %nlen)
  %has_args = icmp sgt i32 %ar, 0
  br i1 %has_args, label %open.lp, label %done

open.lp:
  %p2 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %p1, i8 40) ; '('
  br label %arg.loop

arg.loop:
  %k = phi i32 [ 0, %open.lp ], [ %k.next, %arg.step ]
  %pk = phi i64 [ %p2, %open.lp ], [ %pk.next, %arg.step ]
  %more = icmp slt i32 %k, %ar
  br i1 %more, label %arg.body, label %close.rp

arg.body:
  %need_c = icmp sgt i32 %k, 0
  br i1 %need_c, label %put.comma, label %put.var

put.comma:
  %pc = call i64 @buf_putc(ptr %out, i64 %cap, i64 %pk, i8 44) ; ','
  br label %put.var

put.var:
  %pv_in = phi i64 [ %pc, %put.comma ], [ %pk, %arg.body ]
  %p_v = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %k
  %v = load i32, ptr %p_v, align 4
  %pk.next = call i64 @buf_put_var(ptr %out, i64 %cap, i64 %pv_in, i32 %v)
  br label %arg.step

arg.step:
  %k.next = add i32 %k, 1
  br label %arg.loop

close.rp:
  %p3 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %pk, i8 41) ; ')'
  ret i64 %p3

done:
  ret i64 %p1
}

; Format a full %IpProgram into %out[0..cap-1] as canonical Popper Prolog clauses.
define i64 @ip_format_program(ptr %kb, ptr %prog, ptr %out, i64 %cap) {
entry:
  %p_cl = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %p_nr = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %clauses = load ptr, ptr %p_cl, align 8
  %nr = load i32, ptr %p_nr, align 4
  br label %r.loop

r.loop:
  %ri = phi i32 [ 0, %entry ], [ %ri.next, %r.step ]
  %pos = phi i64 [ 0, %entry ], [ %pos.next, %r.step ]
  %more = icmp slt i32 %ri, %nr
  br i1 %more, label %r.body, label %done

r.body:
  %cl = getelementptr inbounds %IpClause, ptr %clauses, i32 %ri
  %head = getelementptr inbounds %IpClause, ptr %cl, i32 0, i32 0
  %p1 = call i64 @buf_put_lit(ptr %kb, ptr %out, i64 %cap, i64 %pos, ptr %head)
  %p_nb = getelementptr inbounds %IpClause, ptr %cl, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4
  %has_body = icmp sgt i32 %nb, 0
  br i1 %has_body, label %put.neck, label %put.dot

put.neck:
  %p2 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %p1, i8 58) ; ':'
  %p3 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %p2, i8 45) ; '-'
  %p4 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %p3, i8 32) ; ' '
  br label %b.loop

b.loop:
  %bi = phi i32 [ 0, %put.neck ], [ %bi.next, %b.step ]
  %bp = phi i64 [ %p4, %put.neck ], [ %bp.next, %b.step ]
  %bmore = icmp slt i32 %bi, %nb
  br i1 %bmore, label %b.body, label %put.dot

b.body:
  %need_c = icmp sgt i32 %bi, 0
  br i1 %need_c, label %b.comma, label %b.lit

b.comma:
  %bc = call i64 @buf_putc(ptr %out, i64 %cap, i64 %bp, i8 44) ; ','
  br label %b.lit

b.lit:
  %bl_in = phi i64 [ %bc, %b.comma ], [ %bp, %b.body ]
  %lit = getelementptr inbounds %IpClause, ptr %cl, i32 0, i32 3, i32 %bi
  %bp.next = call i64 @buf_put_lit(ptr %kb, ptr %out, i64 %cap, i64 %bl_in, ptr %lit)
  br label %b.step

b.step:
  %bi.next = add i32 %bi, 1
  br label %b.loop

put.dot:
  %pd_in = phi i64 [ %p1, %r.body ], [ %bp, %b.loop ]
  %pd1 = call i64 @buf_putc(ptr %out, i64 %cap, i64 %pd_in, i8 46) ; '.'
  %pos.next = call i64 @buf_putc(ptr %out, i64 %cap, i64 %pd1, i8 10) ; '\n'
  br label %r.step

r.step:
  %ri.next = add i32 %ri, 1
  br label %r.loop

done:
  ; NUL-terminate if space remains (does not count toward returned length)
  %can_nul = icmp ult i64 %pos, %cap
  br i1 %can_nul, label %wr.nul, label %ret

wr.nul:
  %pn = getelementptr inbounds i8, ptr %out, i64 %pos
  store i8 0, ptr %pn, align 1
  br label %ret

ret:
  ret i64 %pos
}

; Check if %clause contains a recursive call to %head_pid in its body.
define internal i1 @clause_is_recursive(ptr %clause, i32 %head_pid) {
entry:
  %p_nb = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %more = icmp slt i32 %i, %nb
  br i1 %more, label %body, label %ret.false

body:
  %p_pid = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %i, i32 0
  %pid = load i32, ptr %p_pid, align 4
  %eq = icmp eq i32 %pid, %head_pid
  br i1 %eq, label %ret.true, label %step

step:
  %i.next = add i32 %i, 1
  br label %loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; ============================================================================
; Top-Level C-ABI Entry Point: @ip_solve
; ============================================================================
define i32 @ip_solve(
    ptr %exs_ptr,  i64 %exs_len,
    ptr %bk_ptr,   i64 %bk_len,
    ptr %bias_ptr, i64 %bias_len,
    ptr %settings,
    ptr %arena_ptr, i64 %arena_cap,
    ptr %out_ptr,   i64 %out_cap,
    ptr %result) {
entry:
  %b1 = icmp eq ptr %arena_ptr, null
  %b2 = icmp eq ptr %result, null
  %bad = or i1 %b1, %b2
  br i1 %bad, label %err.arg, label %init.arena

init.arena:
  %arena = alloca %IpArena, align 8
  %rc_a = call i32 @ip_arena_init(ptr %arena, ptr %arena_ptr, i64 %arena_cap)
  %ok_a = icmp eq i32 %rc_a, 0
  br i1 %ok_a, label %init.kb, label %ret.err.a

ret.err.a:
  ret i32 %rc_a

init.kb:
  %kb_sz_p = getelementptr %IpKB, ptr null, i32 1
  %kb_sz = ptrtoint ptr %kb_sz_p to i64
  %kb = call ptr @ip_arena_alloc(ptr %arena, i64 %kb_sz, i64 8)
  %kb_null = icmp eq ptr %kb, null
  br i1 %kb_null, label %err.oom, label %do.kb

do.kb:
  %rc_kb = call i32 @ip_kb_init(ptr %kb, ptr %arena)
  %ok_kb = icmp eq i32 %rc_kb, 0
  br i1 %ok_kb, label %parse.all, label %ret.err.kb

ret.err.kb:
  ret i32 %rc_kb

parse.all:
  %rc_bias = call i32 @ip_parse_bias(ptr %kb, ptr %bias_ptr, i64 %bias_len)
  %rc_bk = call i32 @ip_parse_bk(ptr %kb, ptr %bk_ptr, i64 %bk_len)
  %rc_exs = call i32 @ip_parse_exs(ptr %kb, ptr %exs_ptr, i64 %exs_len)
  %rc_mag = call i32 @ip_kb_materialize_magic(ptr %kb)
  %rc_idx = call i32 @ip_kb_build_indices(ptr %kb)
  %e1 = or i32 %rc_bias, %rc_bk
  %e2a = or i32 %rc_exs, %rc_mag
  %e2 = or i32 %e2a, %rc_idx
  %e_all = or i32 %e1, %e2
  %parse_ok = icmp eq i32 %e_all, 0
  br i1 %parse_ok, label %load.settings, label %ret.err.parse

ret.err.parse:
  ret i32 %e_all

load.settings:
  ; Resolve effective settings (settings struct overrides bias defaults when > 0)
  %p_kb_mv = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 15
  %p_kb_mb = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 16
  %p_kb_mc = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 17
  %p_kb_rec = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 18
  %p_kb_pi = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 19
  %kb_mv = load i32, ptr %p_kb_mv, align 4
  %kb_mb = load i32, ptr %p_kb_mb, align 4
  %kb_mc = load i32, ptr %p_kb_mc, align 4
  %kb_rec = load i32, ptr %p_kb_rec, align 4
  %kb_pi = load i32, ptr %p_kb_pi, align 4

  %has_set = icmp ne ptr %settings, null
  br i1 %has_set, label %read.set, label %default.set

read.set:
  %s_mv = load i32, ptr %settings, align 4
  %p_smb = getelementptr inbounds %IpSettings, ptr %settings, i32 0, i32 1
  %s_mb = load i32, ptr %p_smb, align 4
  %p_smr = getelementptr inbounds %IpSettings, ptr %settings, i32 0, i32 2
  %s_mr = load i32, ptr %p_smr, align 4
  %p_snoisy = getelementptr inbounds %IpSettings, ptr %settings, i32 0, i32 3
  %s_noisy = load i32, ptr %p_snoisy, align 4
  %p_srec = getelementptr inbounds %IpSettings, ptr %settings, i32 0, i32 4
  %s_rec = load i32, ptr %p_srec, align 4
  %p_spi = getelementptr inbounds %IpSettings, ptr %settings, i32 0, i32 5
  %s_pi = load i32, ptr %p_spi, align 4
  %p_sml = getelementptr inbounds %IpSettings, ptr %settings, i32 0, i32 6
  %s_ml = load i32, ptr %p_sml, align 4
  %p_stout = getelementptr inbounds %IpSettings, ptr %settings, i32 0, i32 7
  %s_tout = load i32, ptr %p_stout, align 4
  %p_sflags = getelementptr inbounds %IpSettings, ptr %settings, i32 0, i32 9
  %s_flags = load i32, ptr %p_sflags, align 4

  %u_mv = icmp sgt i32 %s_mv, 0
  %eff_mv1 = select i1 %u_mv, i32 %s_mv, i32 %kb_mv
  %u_mb = icmp sgt i32 %s_mb, 0
  %eff_mb1 = select i1 %u_mb, i32 %s_mb, i32 %kb_mb
  %u_mr = icmp sgt i32 %s_mr, 0
  %eff_mr1 = select i1 %u_mr, i32 %s_mr, i32 %kb_mc
  %eff_rec1 = or i32 %kb_rec, %s_rec
  %eff_pi1 = or i32 %kb_pi, %s_pi
  br label %setup.solvers

default.set:
  br label %setup.solvers

setup.solvers:
  %max_vars = phi i32 [ %eff_mv1, %read.set ], [ %kb_mv, %default.set ]
  %max_body = phi i32 [ %eff_mb1, %read.set ], [ %kb_mb, %default.set ]
  %max_rules = phi i32 [ %eff_mr1, %read.set ], [ %kb_mc, %default.set ]
  %noisy_i = phi i32 [ %s_noisy, %read.set ], [ 0, %default.set ]
  %allow_rec = phi i32 [ %eff_rec1, %read.set ], [ %kb_rec, %default.set ]
  %allow_pi = phi i32 [ %eff_pi1, %read.set ], [ %kb_pi, %default.set ]
  %set_ml = phi i32 [ %s_ml, %read.set ], [ 0, %default.set ]
  %step_budget = phi i32 [ %s_tout, %read.set ], [ 0, %default.set ]
  %set_flags = phi i32 [ %s_flags, %read.set ], [ 0, %default.set ]
  %joiner_bit = and i32 %set_flags, 1
  %use_joiner = icmp ne i32 %joiner_bit, 0
  %allopt_bit = and i32 %set_flags, 2
  %use_allopt = icmp ne i32 %allopt_bit, 0
  %noisy = icmp ne i32 %noisy_i, 0
  %not_noisy_init = xor i1 %noisy, true
  %p_kb_bf = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 24
  %kb_bf = load i32, ptr %p_kb_bf, align 4
  %func_bit = and i32 %kb_bf, 4
  %use_func = icmp ne i32 %func_bit, 0
  %p_kb_ml = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 25
  %kb_ml = load i32, ptr %p_kb_ml, align 4
  %has_sml = icmp sgt i32 %set_ml, 0
  %eff_max_lits = select i1 %has_sml, i32 %set_ml, i32 %kb_ml

  %p_hpid = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 7
  %p_har = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 8
  %p_npos = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 10
  %p_nneg = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 13
  %hpid = load i32, ptr %p_hpid, align 4
  %har = load i32, ptr %p_har, align 4
  %npos = load i32, ptr %p_npos, align 4
  %nneg = load i32, ptr %p_nneg, align 4

  %bkcons = alloca %IpBkCons, align 8
  %rc_bkc = call i32 @ip_bkcons_infer(ptr %kb, ptr %bkcons)
  %ok_bkc = icmp eq i32 %rc_bkc, 0
  br i1 %ok_bkc, label %init.prune, label %err.oom

init.prune:
  %prune = alloca %IpPruneStore, align 8
  %rc_pr = call i32 @ip_prune_init(ptr %prune, ptr %arena, i32 64)
  %ok_pr = icmp eq i32 %rc_pr, 0
  br i1 %ok_pr, label %init.comb, label %err.oom

init.comb:
  %comb_sz_p = getelementptr %IpCombiner, ptr null, i32 1
  %comb_sz = ptrtoint ptr %comb_sz_p to i64
  %comb = call ptr @ip_arena_alloc(ptr %arena, i64 %comb_sz, i64 8)
  %c_null = icmp eq ptr %comb, null
  br i1 %c_null, label %err.oom, label %do.comb

do.comb:
  %rc_cm = call i32 @ip_combiner_init(ptr %comb, ptr %arena, i32 %npos, i32 %nneg, i32 64)
  %ok_cm = icmp eq i32 %rc_cm, 0
  %has_ml_cap = icmp sgt i32 %eff_max_lits, 0
  %cap_ml_nl = and i1 %has_ml_cap, %not_noisy_init
  br i1 %ok_cm, label %comb.ml.chk, label %err.oom

comb.ml.chk:
  br i1 %cap_ml_nl, label %comb.ml.set, label %init.gen

comb.ml.set:
  %ml_p1 = add i32 %eff_max_lits, 1
  %p_cm_bsz0 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 8
  store i32 %ml_p1, ptr %p_cm_bsz0, align 4
  br label %init.gen

init.gen:
  %gen_sz_p = getelementptr %IpGenState, ptr null, i32 1
  %gen_sz = ptrtoint ptr %gen_sz_p to i64
  %gen = call ptr @ip_arena_alloc(ptr %arena, i64 %gen_sz, i64 8)
  %g_null = icmp eq ptr %gen, null
  br i1 %g_null, label %err.oom, label %do.gen

do.gen:
  %rc_gn = call i32 @ip_gen_init(ptr %gen, ptr %kb, ptr %bkcons, i32 %hpid, i32 %har, i32 %max_vars, i32 %max_body, i32 %allow_rec)
  %ok_gn = icmp eq i32 %rc_gn, 0
  br i1 %ok_gn, label %loop.prep, label %err.oom

loop.prep:
  %tmp_pbs = call ptr @ip_bitset_alloc(ptr %arena, i32 %npos)
  %tmp_nbs = call ptr @ip_bitset_alloc(ptr %arena, i32 %nneg)
  %cand_cl = alloca %IpClause, align 8
  %core_cl = alloca %IpClause, align 8
  %tres = alloca %IpTestResult, align 8
  %rp_tres = alloca %IpTestResult, align 8
  %p_tr_pbs = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 6
  %p_tr_nbs = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 7
  store ptr %tmp_pbs, ptr %p_tr_pbs, align 8
  store ptr %tmp_nbs, ptr %p_tr_nbs, align 8
  %p_rp_pbs = getelementptr inbounds %IpTestResult, ptr %rp_tres, i32 0, i32 6
  %p_rp_nbs = getelementptr inbounds %IpTestResult, ptr %rp_tres, i32 0, i32 7
  store ptr null, ptr %p_rp_pbs, align 8
  store ptr null, ptr %p_rp_nbs, align 8

  ; Workspace for multi-rule evaluation (for recursion: base rules + candidate recursive rule)
  %rec_prog_clauses = alloca [32 x %IpClause], align 8
  %rec_pool = alloca [32 x %IpClause], align 8
  %rec_pool_cnt = alloca i32, align 4
  %rec_best_tp = alloca i32, align 4
  store i32 0, ptr %rec_pool_cnt, align 4
  store i32 0, ptr %rec_best_tp, align 4
  %rec_state = alloca %IpRecState, align 8
  %joiner = alloca %IpJoiner, align 8
  %need_rec_init = icmp ne i32 %allow_rec, 0
  br i1 %need_rec_init, label %do.rec.init, label %chk.jn.init

do.rec.init:
  %rc_rs = call i32 @ip_rec_init(ptr %rec_state, ptr %arena)
  %ok_rs = icmp eq i32 %rc_rs, 0
  br i1 %ok_rs, label %chk.jn.init, label %err.oom

chk.jn.init:
  br i1 %use_joiner, label %do.jn.init, label %loop.prep2

do.jn.init:
  %rc_jn = call i32 @ip_joiner_init(ptr %joiner, ptr %arena, i32 %npos, i32 %nneg)
  %ok_jn = icmp eq i32 %rc_jn, 0
  %j_tmp_pbs_a = call ptr @ip_bitset_alloc(ptr %arena, i32 %npos)
  %j_tmp_nbs_a = call ptr @ip_bitset_alloc(ptr %arena, i32 %nneg)
  br i1 %ok_jn, label %loop.prep2, label %err.oom

loop.prep2:
  %j_tmp_pbs = phi ptr [ null, %chk.jn.init ], [ %j_tmp_pbs_a, %do.jn.init ]
  %j_tmp_nbs = phi ptr [ null, %chk.jn.init ], [ %j_tmp_nbs_a, %do.jn.init ]
  %prog = alloca %IpProgram, align 8
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64
  %p_gen_tlen = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 7
  %p_comb_bsz = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 8
  %p_comb_btp = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 9
  %did_mid_rec = alloca i1, align 1
  store i1 false, ptr %did_mid_rec, align 1
  %mp_buf = alloca [64 x %IpClause], align 8
  %mp_nr = alloca i32, align 4
  %mp_sz = alloca i32, align 4
  br label %lff.loop

; ============================================================================
; Main Learning-From-Failures (LFF) Loop
; ============================================================================
lff.loop:
  %total_progs = phi i32 [ 0, %loop.prep2 ], [ %total_progs.next, %lff.next ]
  %has_complete = phi i1 [ false, %loop.prep2 ], [ %has_complete.next, %lff.next ]

  ; Check deterministic step budget
  %has_budget = icmp sgt i32 %step_budget, 0
  %hit_budget = icmp sge i32 %total_progs, %step_budget
  %stop_budget = and i1 %has_budget, %hit_budget
  br i1 %stop_budget, label %loop.done, label %chk.opt.stop

chk.opt.stop:
  ; Optimal stopping in noiseless mode:
  ; 1) If rec_pool already covers all npos examples (tp == npos, fp == 0):
  ;    tighten gen->max_body to max(cur_tlen, 2) so gen never enters the next length level!
  %not_noisy = xor i1 %noisy, true
  %rtp_now = load i32, ptr %rec_best_tp, align 4
  %rec_solved = icmp eq i32 %rtp_now, %npos
  %cur_tlen_r = load i32, ptr %p_gen_tlen, align 4
  %rec_stop0 = and i1 %not_noisy, %rec_solved
  br i1 %rec_stop0, label %rec.tighten, label %chk.comb.opt

rec.tighten:
  %p_gmb = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 5
  %cur_gmb = load i32, ptr %p_gmb, align 4
  %cap_r0 = icmp sgt i32 %cur_tlen_r, 2
  %cap_r = select i1 %cap_r0, i32 %cur_tlen_r, i32 2
  %shr_r = icmp slt i32 %cap_r, %cur_gmb
  %new_gmb = select i1 %shr_r, i32 %cap_r, i32 %cur_gmb
  store i32 %new_gmb, ptr %p_gmb, align 4
  %rec_tlen_ok = icmp sge i32 %cur_tlen_r, 3
  br i1 %rec_tlen_ok, label %loop.done, label %chk.comb.opt

chk.comb.opt:
  ; 2) If allow_rec != 0, !noisy, !has_complete, and we just finished all nb <= 3 clauses (cur_tlen >= 4),
  ;    probe joint multi-clause recursive search once so problems like synthesis-finddupl finish in <2s!
  %not_hc = xor i1 %has_complete, true
  %rec_on_mid = icmp ne i32 %allow_rec, 0
  %already_mid = load i1, ptr %did_mid_rec, align 1
  %not_mid = xor i1 %already_mid, true
  %tlen_ge4 = icmp sge i32 %cur_tlen_r, 4
  %m1 = and i1 %not_noisy, %not_hc
  %m2 = and i1 %m1, %rec_on_mid
  %m3 = and i1 %m2, %not_mid
  %do_mid = and i1 %m3, %tlen_ge4
  br i1 %do_mid, label %mid.rec.probe, label %chk.comb.opt2

mid.rec.probe:
  store i1 true, ptr %did_mid_rec, align 1
  %mp_ok = call i1 @ip_rec_joint_search(ptr %kb, ptr %rec_state, i32 %npos, i32 %max_rules, ptr %mp_buf, ptr %mp_nr, ptr %mp_sz)
  br i1 %mp_ok, label %loop.done, label %chk.comb.opt2

chk.comb.opt2:
  ; 3) If complete non-recursive solution of size B exists
  ; and current candidate rule size (1 + target_len) >= B, no better rule is possible!
  %chk_opt = and i1 %not_noisy, %has_complete
  br i1 %chk_opt, label %do.opt.stop, label %gen.next

do.opt.stop:
  %cur_tlen = load i32, ptr %p_gen_tlen, align 4
  %cur_rsize = add i32 %cur_tlen, 1
  %best_sz_now = load i32, ptr %p_comb_bsz, align 4
  ; Tighten gen->max_body to min(gen->max_body, best_sz_now - (allopt ? 1 : 2))
  %p_gmb2 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 5
  %cur_gmb2 = load i32, ptr %p_gmb2, align 4
  %sub_k = select i1 %use_allopt, i32 1, i32 2
  %bsz_m2 = sub i32 %best_sz_now, %sub_k
  %shr2 = icmp slt i32 %bsz_m2, %cur_gmb2
  %new_gmb2 = select i1 %shr2, i32 %bsz_m2, i32 %cur_gmb2
  store i32 %new_gmb2, ptr %p_gmb2, align 4
  %cant_beat_norm = icmp sge i32 %cur_rsize, %best_sz_now
  %cant_beat_ao = icmp sgt i32 %cur_rsize, %best_sz_now
  %cant_beat = select i1 %use_allopt, i1 %cant_beat_ao, i1 %cant_beat_norm
  br i1 %cant_beat, label %loop.done, label %gen.next

gen.next:
  %got = call i1 @ip_gen_next_clause(ptr %gen, ptr %kb, ptr %bkcons, ptr %prune, ptr %cand_cl)
  br i1 %got, label %test.cand, label %loop.done

test.cand:
  %total_progs.next = add i32 %total_progs, 1
  %p_nb = getelementptr inbounds %IpClause, ptr %cand_cl, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4
  %rsize = add i32 %nb, 1
  %is_rec = call i1 @clause_is_recursive(ptr %cand_cl, i32 %hpid)
  br i1 %is_rec, label %test.rec, label %test.single

test.single:
  %pp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %pp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %pp2 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 2
  store ptr %cand_cl, ptr %pp0, align 8
  store i32 1, ptr %pp1, align 4
  store i32 %rsize, ptr %pp2, align 4
  ; For potential recursive base clauses (nb <= 3), check negatives even when tp == 0
  %is_rec_base_cand = icmp ne i32 %allow_rec, 0
  %is_nb1_cand = icmp sle i32 %nb, 3
  %need_full_neg = and i1 %is_rec_base_cand, %is_nb1_cand
  %no_fast_neg = or i1 %noisy, %need_full_neg
  %stop_neg = xor i1 %no_fast_neg, true
  ; If a complete noiseless solution of size B already exists and rsize + 2 >= B,
  ; this rule can only improve B if it covers 100% of positive examples by itself!
  %rsize_p2 = add i32 %rsize, 2
  %best_sz_chk = load i32, ptr %p_comb_bsz, align 4
  %only_single_beats = icmp sge i32 %rsize_p2, %best_sz_chk
  %req_all_p1 = and i1 %stop_neg, %has_complete
  %req_all_pos = and i1 %req_all_p1, %only_single_beats
  call void @ip_tester_test_prog_ex(ptr %kb, ptr %prog, ptr %tres, i1 %stop_neg, i1 %req_all_pos, i1 %noisy)
  br label %after.test

test.rec:
  ; Build temporary program containing all consistent base/recursive rules in rec_pool + cand_cl
  ; Note: even if rpc == 0, still test (will get tp=0, fp=0) so small recursive clauses can be queued in rec_pool!
  %rpc = load i32, ptr %rec_pool_cnt, align 4
  %has_base = icmp sgt i32 %rpc, 0
  br i1 %has_base, label %rec.cp.init, label %rec.run

rec.cp.init:
  %rpc64 = zext i32 %rpc to i64
  %rp_bytes = mul i64 %cl_sz, %rpc64
  call void @llvm.memcpy.p0.p0.i64(ptr %rec_prog_clauses, ptr %rec_pool, i64 %rp_bytes, i1 false)
  br label %rec.run

rec.run:
  %dst_cand = getelementptr inbounds [32 x %IpClause], ptr %rec_prog_clauses, i32 0, i32 %rpc
  call void @llvm.memcpy.p0.p0.i64(ptr %dst_cand, ptr %cand_cl, i64 %cl_sz, i1 false)
  %tot_r = add i32 %rpc, 1
  %rp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %rp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %rp2 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 2
  store ptr %rec_prog_clauses, ptr %rp0, align 8
  store i32 %tot_r, ptr %rp1, align 4
  store i32 %rsize, ptr %rp2, align 4
  %stop_neg_r = xor i1 %noisy, true
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 %stop_neg_r)
  br label %after.test

after.test:
  %p_tp = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 0
  %p_fp = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 3
  %p_inc = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %tp = load i32, ptr %p_tp, align 4
  %fp = load i32, ptr %p_fp, align 4
  %inc = load i32, ptr %p_inc, align 4
  %is_incons = icmp ne i32 %inc, 0
  %is_rec_i = zext i1 %is_rec to i32

  ; --- LFF Constraint Learning ---
  ; In noiseless mode:
  ;   1) tp == 0 -> specialization nogood (no extension can cover any pos)
  ;   2) !inconsistent -> specialization nogood (no extension can improve a consistent rule)
  ; In noisy mode:
  ;   1) tp <= rsize -> specialization nogood (cannot yield positive MDL gain even with 0 fp)
  br i1 %noisy, label %noisy.branch, label %noiseless.branch

noiseless.branch:
  %zero_tp = icmp eq i32 %tp, 0
  %is_cons = xor i1 %is_incons, true
  ; If allow_rec == 1, unconditionally record small recursive candidates (nb in 2..3)
  ; in rec_state so joint search can pair them with clean individual bases!
  %rec_mode = icmp ne i32 %allow_rec, 0
  %rs_ge2_u = icmp sge i32 %nb, 2
  %rs_le3_u = icmp sle i32 %nb, 5
  %rs_rec_u0 = and i1 %rec_mode, %is_rec
  %rs_rec_u1 = and i1 %rs_ge2_u, %rs_le3_u
  %rs_rec_u = and i1 %rs_rec_u0, %rs_rec_u1
  br i1 %rs_rec_u, label %nl.rec.save, label %nl.rec.after.save

nl.rec.save:
  call void @ip_rec_add_rec(ptr %rec_state, ptr %cand_cl)
  br label %nl.rec.after.save

nl.rec.after.save:
  %add_rp_cond = and i1 %rec_mode, %is_cons
  br i1 %add_rp_cond, label %nl.chk.recpool, label %nl.after.recpool

nl.chk.recpool:
  ; Record consistent non-recursive base candidates (nb <= 3) for joint search
  %rs_not_rec = xor i1 %is_rec, true
  %rs_le3 = icmp sle i32 %nb, 3
  %rs_is_b = and i1 %rs_not_rec, %rs_le3
  br i1 %rs_is_b, label %rs.add.b, label %nl.chk.recpool2

rs.add.b:
  call void @ip_rec_add_base(ptr %rec_state, ptr %cand_cl)
  br label %nl.chk.recpool2

nl.chk.recpool2:
  ; Keep consistent non-recursive base clauses: nb == 1 OR (nb <= 3 && tp > 0)
  ; Keep consistent recursive clauses: nb >= 2 && tp > prev_rtp (strictly improves coverage!)
  %is_nb1 = icmp eq i32 %nb, 1
  %is_nb_le3 = icmp sle i32 %nb, 3
  %has_pos_tp = icmp sgt i32 %tp, 0
  %is_cov_base = and i1 %is_nb_le3, %has_pos_tp
  %is_base_cand = or i1 %is_nb1, %is_cov_base
  %not_rec = xor i1 %is_rec, true
  %want_base = and i1 %not_rec, %is_base_cand
  %prev_rtp = load i32, ptr %rec_best_tp, align 4
  %rec_improves = icmp sgt i32 %tp, %prev_rtp
  %rec_ge2 = icmp sge i32 %nb, 2
  %rec_ok = and i1 %rec_ge2, %rec_improves
  %want_rec = and i1 %is_rec, %rec_ok
  %want_rp = or i1 %want_base, %want_rec
  %cur_rpc = load i32, ptr %rec_pool_cnt, align 4
  %rp_space = icmp slt i32 %cur_rpc, 16
  %do_add_rp = and i1 %want_rp, %rp_space
  br i1 %do_add_rp, label %nl.do.recpool, label %nl.after.recpool

nl.do.recpool:
  %dst_rp = getelementptr inbounds [32 x %IpClause], ptr %rec_pool, i32 0, i32 %cur_rpc
  call void @llvm.memcpy.p0.p0.i64(ptr %dst_rp, ptr %cand_cl, i64 %cl_sz, i1 false)
  %rpc1 = add i32 %cur_rpc, 1
  store i32 %rpc1, ptr %rec_pool_cnt, align 4
  ; Re-test the combined rec_pool whenever a new clause is added so base+rec work in ANY order!
  %rpp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %rpp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  store ptr %rec_pool, ptr %rpp0, align 8
  store i32 %rpc1, ptr %rpp1, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %rp_tres, i1 true)
  %rp_tp = load i32, ptr %rp_tres, align 4
  %p_rp_inc = getelementptr inbounds %IpTestResult, ptr %rp_tres, i32 0, i32 4
  %rp_inc = load i32, ptr %p_rp_inc, align 4
  %rp_is_cons = icmp eq i32 %rp_inc, 0
  br i1 %rp_is_cons, label %nl.rp.keep, label %nl.rp.revert

nl.rp.revert:
  ; Adding this clause made rec_pool inconsistent -> pop it back!
  store i32 %cur_rpc, ptr %rec_pool_cnt, align 4
  br label %nl.after.recpool

nl.rp.keep:
  %upd_rtp = icmp sgt i32 %rp_tp, %prev_rtp
  %new_rtp = select i1 %upd_rtp, i32 %rp_tp, i32 %prev_rtp
  store i32 %new_rtp, ptr %rec_best_tp, align 4
  ; Early-exit if rec_pool covers all pos with 0 fp (and problem has neg examples so non-rec can't trivialize)
  %rec_complete = icmp eq i32 %rp_tp, %npos
  %has_negs = icmp sgt i32 %nneg, 0
  %do_rec_exit = and i1 %rec_complete, %has_negs
  br i1 %do_rec_exit, label %loop.done.comp, label %nl.after.recpool

nl.after.recpool:
  ; Coverage-based subsumption pruning (popper/subsume.py):
  ; If candidate is inconsistent but its positive coverage is already a subset of a
  ; smaller/equal consistent rule in comb, prune all specializations!
  ; NOTE: When recursion is enabled, do NOT prune specializations on tp == 0 alone,
  ; because a clause with tp == 0 (e.g. tail(V0,V1) or a recursive prefix) can
  ; specialize into a needed base case (empty(V1), tail(V0,V1)) or recursive rule!
  %is_subsumed0 = call i1 @ip_combiner_is_subsumed(ptr %comb, ptr %tmp_pbs, i32 %rsize)
  %not_ao_sub = xor i1 %use_allopt, true
  %is_subsumed = and i1 %is_subsumed0, %not_ao_sub
  %no_rec_mode = icmp eq i32 %allow_rec, 0
  %prune_ztp = and i1 %zero_tp, %no_rec_mode
  %not_rec_pr = xor i1 %is_rec, true
  %has_tp_pr = icmp sgt i32 %tp, 0
  %can_prune_cons = or i1 %not_rec_pr, %has_tp_pr
  %prune_cons = and i1 %is_cons, %can_prune_cons
  %learn_spec0 = or i1 %prune_ztp, %prune_cons
  %learn_spec = or i1 %learn_spec0, %is_subsumed
  br i1 %learn_spec, label %nl.add.ng, label %nl.try.joiner

nl.try.joiner:
  ; When -j (joiner) is enabled and candidate is inconsistent with tp > 0 and nb <= 5:
  %jn_nb_ok = icmp sle i32 %nb, 5
  %jn_not_rec = xor i1 %is_rec, true
  %jn_ok1 = and i1 %use_joiner, %jn_nb_ok
  %jn_ok = and i1 %jn_ok1, %jn_not_rec
  br i1 %jn_ok, label %nl.do.joiner, label %lff.next.keep

nl.do.joiner:
  %j_added = call i32 @ip_joiner_add_and_join(ptr %joiner, ptr %kb, ptr %comb, ptr %cand_cl, ptr %tmp_pbs, ptr %tmp_nbs, i32 %max_body, ptr %j_tmp_pbs, ptr %j_tmp_nbs)
  %j_got = icmp sgt i32 %j_added, 0
  br i1 %j_got, label %nl.solve, label %lff.next.keep

nl.add.ng:
  ; When tp == 0 on a non-recursive, undirected clause of length >= 2 (and not require_all_pos),
  ; minimize to an unsat core before adding as a specialization nogood!
  %not_rec_ng = xor i1 %is_rec, true
  %ge2_ng = icmp sge i32 %nb, 2
  %not_req_all = xor i1 %has_complete, true
  %hinfo_ng = call ptr @ip_kb_pred_info(ptr %kb, i32 %hpid)
  %p_hhd_ng = getelementptr inbounds %IpPredInfo, ptr %hinfo_ng, i32 0, i32 5
  %hhd_ng = load i32, ptr %p_hhd_ng, align 4
  %no_dirs_ng = icmp eq i32 %hhd_ng, 0
  %do_min1 = and i1 %zero_tp, %not_rec_ng
  %do_min2 = and i1 %ge2_ng, %not_req_all
  %do_min3 = and i1 %do_min1, %do_min2
  %do_min = and i1 %do_min3, %no_dirs_ng
  br i1 %do_min, label %nl.min.unsat, label %nl.add.direct

nl.min.unsat:
  call void @ip_prune_minimize_unsat(ptr %kb, ptr %cand_cl, ptr %core_cl)
  %rc_ng_m = call i32 @ip_prune_add_nogood(ptr %prune, ptr %core_cl)
  br label %nl.after.ng

nl.add.direct:
  %rc_ng1 = call i32 @ip_prune_add_nogood(ptr %prune, ptr %cand_cl)
  br label %nl.after.ng

nl.after.ng:
  %not_zero_tp = xor i1 %zero_tp, true
  %is_good0 = and i1 %is_cons, %not_zero_tp
  ; Only add non-recursive clauses to the independent set-cover combiner
  %is_good = and i1 %is_good0, %not_rec_ng
  br i1 %is_good, label %nl.comb, label %lff.next.keep

nl.comb:
  br i1 %use_func, label %nl.chk.func, label %nl.comb.add

nl.chk.func:
  %fpp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %fpp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %fpp2 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 2
  store ptr %cand_cl, ptr %fpp0, align 8
  store i32 1, ptr %fpp1, align 4
  store i32 %rsize, ptr %fpp2, align 4
  %is_fn_ok = call i1 @ip_tester_is_functional(ptr %kb, ptr %prog)
  br i1 %is_fn_ok, label %nl.comb.add, label %lff.next.keep

nl.comb.add:
  %add_rec_fl = select i1 %use_allopt, i32 2, i32 %is_rec_i
  %added = call i32 @ip_combiner_add_rule(ptr %comb, ptr %cand_cl, i32 %rsize, i32 %tp, i32 0, i32 %add_rec_fl, ptr %tmp_pbs, ptr %tmp_nbs, i1 false)
  %did_add = icmp sgt i32 %added, 0
  br i1 %did_add, label %nl.solve, label %lff.next.keep

nl.solve:
  %now_comp = call i1 @ip_combiner_solve_noiseless(ptr %comb, i32 %max_rules)
  %hc1 = or i1 %has_complete, %now_comp
  ; Fast exit ONLY if this consistent single rule covers all pos with optimal size (and !allopt)
  %tp_all_pos = icmp eq i32 %tp, %npos
  %not_ao_exit = xor i1 %use_allopt, true
  %perfect_single0 = and i1 %tp_all_pos, %is_cons
  %perfect_single = and i1 %perfect_single0, %not_ao_exit
  br i1 %perfect_single, label %loop.done.comp, label %lff.next.upd

loop.done.comp:
  br label %loop.done

noisy.branch:
  ; When allow_rec != 0 in noisy mode, capture base (nb <= 2) and recursive (nb in 2..4)
  ; candidates for noisy MDL joint search, and never prune standalone recursive clauses!
  %ny_rec_on = icmp ne i32 %allow_rec, 0
  br i1 %ny_rec_on, label %ny.rec.cap, label %ny.eval

ny.rec.cap:
  br i1 %is_rec, label %ny.cap.r, label %ny.cap.b

ny.cap.r:
  %ny_r_ge2 = icmp sge i32 %nb, 2
  %ny_r_le4 = icmp sle i32 %nb, 4
  %ny_r_ok = and i1 %ny_r_ge2, %ny_r_le4
  br i1 %ny_r_ok, label %ny.do.cap.r, label %lff.next.keep

ny.do.cap.r:
  call void @ip_rec_add_rec(ptr %rec_state, ptr %cand_cl)
  br label %lff.next.keep

ny.cap.b:
  %ny_b_le2 = icmp sle i32 %nb, 2
  br i1 %ny_b_le2, label %ny.do.cap.b, label %ny.eval

ny.do.cap.b:
  call void @ip_rec_add_base(ptr %rec_state, ptr %cand_cl)
  br label %ny.eval

ny.eval:
  %too_few = icmp sle i32 %tp, %rsize
  %ny_no_rec = icmp eq i32 %allow_rec, 0
  %ny_do_ng = and i1 %too_few, %ny_no_rec
  br i1 %ny_do_ng, label %ny.add.ng, label %ny.check.gain

ny.add.ng:
  %rc_ng2 = call i32 @ip_prune_add_nogood(ptr %prune, ptr %cand_cl)
  br label %lff.next.keep

ny.check.gain:
  ; Only add to combiner if tp > fp + rsize (positive standalone MDL gain)
  %fp_sz = add i32 %fp, %rsize
  %pos_gain = icmp sgt i32 %tp, %fp_sz
  br i1 %pos_gain, label %ny.comb, label %lff.next.keep

ny.comb:
  %added_ny = call i32 @ip_combiner_add_rule(ptr %comb, ptr %cand_cl, i32 %rsize, i32 %tp, i32 %fp, i32 %is_rec_i, ptr %tmp_pbs, ptr %tmp_nbs, i1 true)
  br label %lff.next.keep

lff.next.upd:
  br label %lff.next

lff.next.keep:
  br label %lff.next

lff.next:
  %has_complete.next = phi i1 [ %hc1, %lff.next.upd ], [ %has_complete, %lff.next.keep ]
  br label %lff.loop

; ============================================================================
; Finalize Best Hypothesis & Optional PI Compression
; ============================================================================
loop.done:
  %final_progs = phi i32 [ %total_progs, %lff.loop ], [ %total_progs, %rec.tighten ], [ %total_progs, %mid.rec.probe ], [ %total_progs, %do.opt.stop ], [ %total_progs, %gen.next ], [ %total_progs.next, %loop.done.comp ]

  ; In noisy mode, run the exact MDL combiner ONCE here instead of after every candidate rule!
  br i1 %noisy, label %done.solve.noisy, label %done.extract

done.solve.noisy:
  %mdl_fin = call i32 @ip_combiner_solve_noisy(ptr %comb, i32 %max_rules)
  br label %done.extract

done.extract:
  %comb_mdl = phi i32 [ %mdl_fin, %done.solve.noisy ], [ %npos, %loop.done ]
  ; Extract best rules from combiner into %best_clauses[64]
  %best_clauses = alloca [64 x %IpClause], align 8
  %f_bnr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 11
  %bnr = load i32, ptr %f_bnr, align 4
  %f_carr2 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 1
  %carr2 = load ptr, ptr %f_carr2, align 8
  %best_idxs = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 12, i32 0

  br label %ext.loop

ext.loop:
  %ei = phi i32 [ 0, %done.extract ], [ %ei.next, %ext.step ]
  %tot_sz = phi i32 [ 0, %done.extract ], [ %tot_sz.next, %ext.step ]
  %emore = icmp slt i32 %ei, %bnr
  br i1 %emore, label %ext.body, label %ext.done

ext.body:
  %p_idx = getelementptr inbounds i32, ptr %best_idxs, i32 %ei
  %ridx = load i32, ptr %p_idx, align 4
  %src_r = getelementptr inbounds %IpCandRule, ptr %carr2, i32 %ridx
  %dst_c = getelementptr inbounds [64 x %IpClause], ptr %best_clauses, i32 0, i32 %ei
  call void @llvm.memcpy.p0.p0.i64(ptr %dst_c, ptr %src_r, i64 %cl_sz, i1 false)
  %p_rsz = getelementptr inbounds %IpCandRule, ptr %src_r, i32 0, i32 1
  %rsz_v = load i32, ptr %p_rsz, align 4
  %tot_sz.next = add i32 %tot_sz, %rsz_v
  br label %ext.step

ext.step:
  %ei.next = add i32 %ei, 1
  br label %ext.loop

ext.done:
  ; If allow_rec != 0, check if a recursive program solves (noiseless) or beats MDL (noisy).
  %comb_btp_end = load i32, ptr %p_comb_btp, align 4
  %no_comb_sol = icmp slt i32 %comb_btp_end, %npos
  %rec_was_on = icmp ne i32 %allow_rec, 0
  %try_ny_rec = and i1 %rec_was_on, %noisy
  br i1 %try_ny_rec, label %run.joint.noisy, label %ext.done.nl

run.joint.noisy:
  %ny_rec_tmp = alloca [64 x %IpClause], align 8
  %ny_j_nr = alloca i32, align 4
  %ny_j_sz = alloca i32, align 4
  %ny_j_ok = call i1 @ip_rec_joint_search_noisy(ptr %kb, ptr %rec_state, i32 %npos, i32 %comb_mdl, ptr %ny_rec_tmp, ptr %ny_j_nr, ptr %ny_j_sz)
  br i1 %ny_j_ok, label %ny.joint.won, label %chk.pi

ny.joint.won:
  %ny_j_nr_v = load i32, ptr %ny_j_nr, align 4
  %ny_j_sz_v = load i32, ptr %ny_j_sz, align 4
  %ny_j_nr64 = zext i32 %ny_j_nr_v to i64
  %ny_j_bytes = mul i64 %cl_sz, %ny_j_nr64
  call void @llvm.memcpy.p0.p0.i64(ptr %best_clauses, ptr %ny_rec_tmp, i64 %ny_j_bytes, i1 false)
  br label %chk.pi

ext.done.nl:
  %not_noisy_fin = xor i1 %noisy, true
  %comb_large = icmp sgt i32 %tot_sz, 7
  %want_rec_fin = or i1 %no_comb_sol, %comb_large
  %try_rec_fin0 = and i1 %rec_was_on, %not_noisy_fin
  %try_rec_fin = and i1 %try_rec_fin0, %want_rec_fin
  br i1 %try_rec_fin, label %chk.rec.joint, label %chk.pi

chk.rec.joint:
  %rtp_end = load i32, ptr %rec_best_tp, align 4
  %rp_full = icmp eq i32 %rtp_end, %npos
  %rpc_end = load i32, ptr %rec_pool_cnt, align 4
  %has_rp_sol = icmp sgt i32 %rpc_end, 0
  %use_rp_direct0 = and i1 %rp_full, %has_rp_sol
  %use_rp_direct = and i1 %use_rp_direct0, %no_comb_sol
  br i1 %use_rp_direct, label %rp.minimize, label %run.joint

run.joint:
  %rec_tmp_clauses = alloca [64 x %IpClause], align 8
  %j_nr = alloca i32, align 4
  %j_sz = alloca i32, align 4
  %j_ok = call i1 @ip_rec_joint_search(ptr %kb, ptr %rec_state, i32 %npos, i32 %max_rules, ptr %rec_tmp_clauses, ptr %j_nr, ptr %j_sz)
  br i1 %j_ok, label %joint.check, label %joint.fallback

joint.check:
  %j_nr_v = load i32, ptr %j_nr, align 4
  %j_sz_v = load i32, ptr %j_sz, align 4
  %j_smaller = icmp slt i32 %j_sz_v, %tot_sz
  %j_adopt = or i1 %no_comb_sol, %j_smaller
  br i1 %j_adopt, label %joint.won, label %chk.pi

joint.won:
  %j_nr64 = zext i32 %j_nr_v to i64
  %j_bytes = mul i64 %cl_sz, %j_nr64
  call void @llvm.memcpy.p0.p0.i64(ptr %best_clauses, ptr %rec_tmp_clauses, i64 %j_bytes, i1 false)
  br label %chk.pi

joint.fallback:
  %fb_rp = and i1 %has_rp_sol, %no_comb_sol
  br i1 %fb_rp, label %rp.minimize, label %chk.pi

rp.minimize:
  %rp_end64 = zext i32 %rpc_end to i64
  %rp_end_bytes = mul i64 %cl_sz, %rp_end64
  call void @llvm.memcpy.p0.p0.i64(ptr %best_clauses, ptr %rec_pool, i64 %rp_end_bytes, i1 false)
  ; Greedily drop any redundant rule while keeping tp == npos and fp == 0
  br label %rp.drop.loop

rp.drop.loop:
  %di = phi i32 [ 0, %rp.minimize ], [ %di.next, %rp.drop.step ]
  %cur_n = phi i32 [ %rpc_end, %rp.minimize ], [ %cur_n.next, %rp.drop.step ]
  %dmore = icmp slt i32 %di, %cur_n
  br i1 %dmore, label %rp.drop.try, label %rp.sz.init

rp.drop.try:
  %n_minus1 = sub i32 %cur_n, 1
  %can_drop = icmp sgt i32 %n_minus1, 0
  br i1 %can_drop, label %rp.drop.build, label %rp.drop.keep

rp.drop.build:
  ; Build rec_prog_clauses without rule di
  br label %rp.cp.loop

rp.cp.loop:
  %ci = phi i32 [ 0, %rp.drop.build ], [ %ci.next, %rp.cp.step ]
  %co = phi i32 [ 0, %rp.drop.build ], [ %co.next, %rp.cp.step ]
  %cm = icmp slt i32 %ci, %cur_n
  br i1 %cm, label %rp.cp.body, label %rp.cp.test

rp.cp.body:
  %skip_di = icmp eq i32 %ci, %di
  br i1 %skip_di, label %rp.cp.skip, label %rp.cp.copy

rp.cp.copy:
  %src_c = getelementptr inbounds [64 x %IpClause], ptr %best_clauses, i32 0, i32 %ci
  %dst_t = getelementptr inbounds [32 x %IpClause], ptr %rec_prog_clauses, i32 0, i32 %co
  call void @llvm.memcpy.p0.p0.i64(ptr %dst_t, ptr %src_c, i64 %cl_sz, i1 false)
  %co1 = add i32 %co, 1
  br label %rp.cp.step

rp.cp.skip:
  br label %rp.cp.step

rp.cp.step:
  %co.next = phi i32 [ %co1, %rp.cp.copy ], [ %co, %rp.cp.skip ]
  %ci.next = add i32 %ci, 1
  br label %rp.cp.loop

rp.cp.test:
  %dp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %dp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  store ptr %rec_prog_clauses, ptr %dp0, align 8
  store i32 %n_minus1, ptr %dp1, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %dtp = load i32, ptr %tres, align 4
  %p_dinc = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %dinc = load i32, ptr %p_dinc, align 4
  %dok1 = icmp eq i32 %dtp, %npos
  %dok2 = icmp eq i32 %dinc, 0
  %dok = and i1 %dok1, %dok2
  br i1 %dok, label %rp.drop.commit, label %rp.drop.keep

rp.drop.commit:
  %nm1_64 = zext i32 %n_minus1 to i64
  %nm1_bytes = mul i64 %cl_sz, %nm1_64
  call void @llvm.memcpy.p0.p0.i64(ptr %best_clauses, ptr %rec_prog_clauses, i64 %nm1_bytes, i1 false)
  br label %rp.drop.step

rp.drop.keep:
  %di_inc = add i32 %di, 1
  br label %rp.drop.step

rp.drop.step:
  %di.next = phi i32 [ %di, %rp.drop.commit ], [ %di_inc, %rp.drop.keep ]
  %cur_n.next = phi i32 [ %n_minus1, %rp.drop.commit ], [ %cur_n, %rp.drop.keep ]
  br label %rp.drop.loop

rp.sz.init:
  ; Compute total size of minimized rec_pool
  br label %rp.sz.loop

rp.sz.loop:
  %rsi = phi i32 [ 0, %rp.sz.init ], [ %rsi.next, %rp.sz.step ]
  %rsz_acc = phi i32 [ 0, %rp.sz.init ], [ %rsz_acc.next, %rp.sz.step ]
  %rsm = icmp slt i32 %rsi, %cur_n
  br i1 %rsm, label %rp.sz.step, label %chk.pi

rp.sz.step:
  %p_rnb = getelementptr inbounds [64 x %IpClause], ptr %best_clauses, i32 0, i32 %rsi, i32 1
  %rnb = load i32, ptr %p_rnb, align 4
  %rnb1 = add i32 %rnb, 1
  %rsz_acc.next = add i32 %rsz_acc, %rnb1
  %rsi.next = add i32 %rsi, 1
  br label %rp.sz.loop

chk.pi:
  %cur_bnr = phi i32 [ %bnr, %ext.done.nl ], [ %bnr, %run.joint.noisy ], [ %ny_j_nr_v, %ny.joint.won ], [ %cur_n, %rp.sz.loop ], [ %j_nr_v, %joint.won ], [ %bnr, %joint.check ], [ %bnr, %joint.fallback ]
  %cur_tot_sz = phi i32 [ %tot_sz, %ext.done.nl ], [ %tot_sz, %run.joint.noisy ], [ %ny_j_sz_v, %ny.joint.won ], [ %rsz_acc, %rp.sz.loop ], [ %j_sz_v, %joint.won ], [ %tot_sz, %joint.check ], [ %tot_sz, %joint.fallback ]
  ; Check if PI compression improves program size when allow_pi == 1
  ; Specifically, if two binary body predicates p1, p2 can be factored into inv1(A,B) :- p1(A,B); inv1(A,B) :- p2(A,B)
  ; and head(V0,V1) :- inv1(V0,V2), inv1(V2,V1) covers all positives with 0 negatives and size 7 < cur_tot_sz!
  %try_pi1 = icmp ne i32 %allow_pi, 0
  %try_pi2 = icmp eq i32 %har, 2
  %try_pi3a = icmp sgt i32 %cur_tot_sz, 7
  %try_pi3b = icmp eq i32 %cur_bnr, 0
  %try_pi3 = or i1 %try_pi3a, %try_pi3b
  %try_pi_a = and i1 %try_pi1, %try_pi2
  %try_pi = and i1 %try_pi_a, %try_pi3
  br i1 %try_pi, label %pi.search, label %final.eval

pi.search:
  %pi_clauses = alloca [4 x %IpClause], align 8
  %inv1_pid = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr @.str.inv1, i64 4, i32 2)
  %inv2_pid = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr @.str.inv2, i64 4, i32 2)
  %p_np = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 5
  %np = load i32, ptr %p_np, align 4
  br label %pi.p1.loop

pi.p1.loop:
  %p1 = phi i32 [ 0, %pi.search ], [ %p1.next, %pi.p1.step ]
  %p1m = icmp slt i32 %p1, %np
  br i1 %p1m, label %pi.p1.chk, label %final.eval

pi.p1.chk:
  %pi1 = call ptr @ip_kb_pred_info(ptr %kb, i32 %p1)
  %b1p = getelementptr inbounds %IpPredInfo, ptr %pi1, i32 0, i32 3
  %a1p = getelementptr inbounds %IpPredInfo, ptr %pi1, i32 0, i32 1
  %pib1 = load i32, ptr %b1p, align 4
  %a1 = load i32, ptr %a1p, align 4
  %ok1a = icmp ne i32 %pib1, 0
  %ok1b = icmp eq i32 %a1, 2
  %ok1 = and i1 %ok1a, %ok1b
  br i1 %ok1, label %pi.p2.init, label %pi.p1.step

pi.p2.init:
  %p2_0 = add i32 %p1, 1
  br label %pi.p2.loop

pi.p2.loop:
  %p2 = phi i32 [ %p2_0, %pi.p2.init ], [ %p2.next, %pi.p2.step ]
  %p2m = icmp slt i32 %p2, %np
  br i1 %p2m, label %pi.p2.chk, label %pi.p1.step

pi.p2.chk:
  %pi2 = call ptr @ip_kb_pred_info(ptr %kb, i32 %p2)
  %b2p = getelementptr inbounds %IpPredInfo, ptr %pi2, i32 0, i32 3
  %a2p = getelementptr inbounds %IpPredInfo, ptr %pi2, i32 0, i32 1
  %pib2 = load i32, ptr %b2p, align 4
  %a2 = load i32, ptr %a2p, align 4
  %ok2a = icmp ne i32 %pib2, 0
  %ok2b = icmp eq i32 %a2, 2
  %ok2 = and i1 %ok2a, %ok2b
  br i1 %ok2, label %pi.build, label %pi.p2.step

pi.build:
  ; Clause 0: h(V0,V1) :- inv1(V0,V2), inv1(V2,V1).
  %c0 = getelementptr inbounds [4 x %IpClause], ptr %pi_clauses, i32 0, i32 0
  %c0_hp = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 0, i32 0
  %c0_ha = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 0, i32 1
  %c0_hv0 = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 0, i32 2, i32 0
  %c0_hv1 = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 0, i32 2, i32 1
  %c0_nb = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 1
  %c0_nv = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 2
  store i32 %hpid, ptr %c0_hp, align 4
  store i32 2, ptr %c0_ha, align 4
  store i32 0, ptr %c0_hv0, align 4
  store i32 1, ptr %c0_hv1, align 4
  store i32 2, ptr %c0_nb, align 4
  store i32 3, ptr %c0_nv, align 4
  ; body[0] = inv1(0, 2)
  %c0b0p = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 3, i32 0, i32 0
  %c0b0a = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 3, i32 0, i32 1
  %c0b0v0 = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 3, i32 0, i32 2, i32 0
  %c0b0v1 = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 3, i32 0, i32 2, i32 1
  store i32 %inv1_pid, ptr %c0b0p, align 4
  store i32 2, ptr %c0b0a, align 4
  store i32 0, ptr %c0b0v0, align 4
  store i32 2, ptr %c0b0v1, align 4
  ; body[1] = inv1(2, 1)
  %c0b1p = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 3, i32 1, i32 0
  %c0b1a = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 3, i32 1, i32 1
  %c0b1v0 = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 3, i32 1, i32 2, i32 0
  %c0b1v1 = getelementptr inbounds %IpClause, ptr %c0, i32 0, i32 3, i32 1, i32 2, i32 1
  store i32 %inv1_pid, ptr %c0b1p, align 4
  store i32 2, ptr %c0b1a, align 4
  store i32 2, ptr %c0b1v0, align 4
  store i32 1, ptr %c0b1v1, align 4

  ; Clause 1: inv1(V0,V1) :- p1(V0,V1).
  %c1 = getelementptr inbounds [4 x %IpClause], ptr %pi_clauses, i32 0, i32 1
  %c1_hp = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 0, i32 0
  %c1_ha = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 0, i32 1
  %c1_hv0 = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 0, i32 2, i32 0
  %c1_hv1 = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 0, i32 2, i32 1
  %c1_nb = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 1
  %c1_nv = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 2
  store i32 %inv1_pid, ptr %c1_hp, align 4
  store i32 2, ptr %c1_ha, align 4
  store i32 0, ptr %c1_hv0, align 4
  store i32 1, ptr %c1_hv1, align 4
  store i32 1, ptr %c1_nb, align 4
  store i32 2, ptr %c1_nv, align 4
  %c1b0p = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 3, i32 0, i32 0
  %c1b0a = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 3, i32 0, i32 1
  %c1b0v0 = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 3, i32 0, i32 2, i32 0
  %c1b0v1 = getelementptr inbounds %IpClause, ptr %c1, i32 0, i32 3, i32 0, i32 2, i32 1
  store i32 %p1, ptr %c1b0p, align 4
  store i32 2, ptr %c1b0a, align 4
  store i32 0, ptr %c1b0v0, align 4
  store i32 1, ptr %c1b0v1, align 4

  ; Clause 2: inv1(V0,V1) :- p2(V0,V1).
  %c2 = getelementptr inbounds [4 x %IpClause], ptr %pi_clauses, i32 0, i32 2
  %c2_hp = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 0, i32 0
  %c2_ha = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 0, i32 1
  %c2_hv0 = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 0, i32 2, i32 0
  %c2_hv1 = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 0, i32 2, i32 1
  %c2_nb = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 1
  %c2_nv = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 2
  store i32 %inv1_pid, ptr %c2_hp, align 4
  store i32 2, ptr %c2_ha, align 4
  store i32 0, ptr %c2_hv0, align 4
  store i32 1, ptr %c2_hv1, align 4
  store i32 1, ptr %c2_nb, align 4
  store i32 2, ptr %c2_nv, align 4
  %c2b0p = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 3, i32 0, i32 0
  %c2b0a = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 3, i32 0, i32 1
  %c2b0v0 = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 3, i32 0, i32 2, i32 0
  %c2b0v1 = getelementptr inbounds %IpClause, ptr %c2, i32 0, i32 3, i32 0, i32 2, i32 1
  store i32 %p2, ptr %c2b0p, align 4
  store i32 2, ptr %c2b0a, align 4
  store i32 0, ptr %c2b0v0, align 4
  store i32 1, ptr %c2b0v1, align 4

  %pip0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %pip1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %pip2 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 2
  store ptr %pi_clauses, ptr %pip0, align 8
  store i32 3, ptr %pip1, align 4
  store i32 7, ptr %pip2, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %pi_tp_p = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 0
  %pi_inc_p = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %pi_tp = load i32, ptr %pi_tp_p, align 4
  %pi_inc = load i32, ptr %pi_inc_p, align 4
  %pi_ok1 = icmp eq i32 %pi_tp, %npos
  %pi_ok2 = icmp eq i32 %pi_inc, 0
  %pi_ok = and i1 %pi_ok1, %pi_ok2
  br i1 %pi_ok, label %pi.accept, label %pi.try.lvl2

pi.try.lvl2:
  ; Multi-level PI: check if inv2(A,B) :- inv1(A,C), inv1(C,B) + 3-hop or 4-hop beats cur_tot_sz (Size: 10)
  %lvl2_worth1 = icmp sgt i32 %cur_tot_sz, 10
  %lvl2_worth2 = icmp eq i32 %cur_bnr, 0
  %lvl2_worth = or i1 %lvl2_worth1, %lvl2_worth2
  br i1 %lvl2_worth, label %pi.build.lvl2, label %pi.p2.step

pi.build.lvl2:
  ; Clause 3: inv2(V0,V1) :- inv1(V0,V2), inv1(V2,V1). (copy Clause 0 and set head pred = inv2_pid)
  %c3 = getelementptr inbounds [4 x %IpClause], ptr %pi_clauses, i32 0, i32 3
  call void @llvm.memcpy.p0.p0.i64(ptr %c3, ptr %c0, i64 %cl_sz, i1 false)
  %c3_hp = getelementptr inbounds %IpClause, ptr %c3, i32 0, i32 0, i32 0
  store i32 %inv2_pid, ptr %c3_hp, align 4
  ; Try 3-hop: Clause 0 = h(V0,V1) :- inv2(V0,V2), inv1(V2,V1).
  store i32 %inv2_pid, ptr %c0b0p, align 4
  store i32 %inv1_pid, ptr %c0b1p, align 4
  store ptr %pi_clauses, ptr %pip0, align 8
  store i32 4, ptr %pip1, align 4
  store i32 10, ptr %pip2, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %pi2a_tp = load i32, ptr %pi_tp_p, align 4
  %pi2a_inc = load i32, ptr %pi_inc_p, align 4
  %pi2a_ok1 = icmp eq i32 %pi2a_tp, %npos
  %pi2a_ok2 = icmp eq i32 %pi2a_inc, 0
  %pi2a_ok = and i1 %pi2a_ok1, %pi2a_ok2
  br i1 %pi2a_ok, label %pi.accept.lvl2, label %pi.try.4hop

pi.try.4hop:
  ; Try 4-hop: Clause 0 = h(V0,V1) :- inv2(V0,V2), inv2(V2,V1).
  store i32 %inv2_pid, ptr %c0b1p, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %pi2b_tp = load i32, ptr %pi_tp_p, align 4
  %pi2b_inc = load i32, ptr %pi_inc_p, align 4
  %pi2b_ok1 = icmp eq i32 %pi2b_tp, %npos
  %pi2b_ok2 = icmp eq i32 %pi2b_inc, 0
  %pi2b_ok = and i1 %pi2b_ok1, %pi2b_ok2
  br i1 %pi2b_ok, label %pi.accept.lvl2, label %pi.p2.step

pi.accept.lvl2:
  %pi2_bytes = mul i64 %cl_sz, 4
  call void @llvm.memcpy.p0.p0.i64(ptr %best_clauses, ptr %pi_clauses, i64 %pi2_bytes, i1 false)
  br label %final.eval

pi.accept:
  %pi_bytes = mul i64 %cl_sz, 3
  call void @llvm.memcpy.p0.p0.i64(ptr %best_clauses, ptr %pi_clauses, i64 %pi_bytes, i1 false)
  br label %final.eval

pi.p2.step:
  %p2.next = add i32 %p2, 1
  br label %pi.p2.loop

pi.p1.step:
  %p1.next = add i32 %p1, 1
  br label %pi.p1.loop

final.eval:
  %final_nr0 = phi i32 [ %cur_bnr, %chk.pi ], [ %cur_bnr, %pi.p1.loop ], [ 3, %pi.accept ], [ 4, %pi.accept.lvl2 ]
  %final_sz0 = phi i32 [ %cur_tot_sz, %chk.pi ], [ %cur_tot_sz, %pi.p1.loop ], [ 7, %pi.accept ], [ 10, %pi.accept.lvl2 ]
  %ml_active = icmp sgt i32 %eff_max_lits, 0
  %ml_exceed = icmp sgt i32 %final_sz0, %eff_max_lits
  %ml_reject = and i1 %ml_active, %ml_exceed
  %final_nr = select i1 %ml_reject, i32 0, i32 %final_nr0
  %final_sz = select i1 %ml_reject, i32 0, i32 %final_sz0

  %fp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %fp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %fp2 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 2
  store ptr %best_clauses, ptr %fp0, align 8
  store i32 %final_nr, ptr %fp1, align 4
  store i32 %final_sz, ptr %fp2, align 4

  ; Exact final verification on all positive and negative examples
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 false)
  %ftp = load i32, ptr %tres, align 4
  %p_ffn = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 1
  %p_ftn = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 2
  %p_ffp = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 3
  %ffn = load i32, ptr %p_ffn, align 4
  %ftn = load i32, ptr %p_ftn, align 4
  %ffp = load i32, ptr %p_ffp, align 4

  %has_out = icmp ne ptr %out_ptr, null
  br i1 %has_out, label %do.fmt, label %no.fmt

do.fmt:
  %ao_can1 = and i1 %use_allopt, %not_noisy_init
  %ao_has_sol = icmp sgt i32 %final_nr, 0
  %ao_can = and i1 %ao_can1, %ao_has_sol
  br i1 %ao_can, label %fmt.allopt, label %fmt.single

fmt.allopt:
  %ao_sets = alloca [2048 x i32], align 4
  %ao_lens = alloca [32 x i32], align 4
  %ao_cls = alloca [64 x %IpClause], align 8
  %ao_prog = alloca %IpProgram, align 8
  %ao_n = call i32 @ip_combiner_solve_all_opt(ptr %comb, i32 %max_rules, i32 %final_sz, ptr %ao_sets, ptr %ao_lens, i32 32)
  %ao_multi = icmp sgt i32 %ao_n, 1
  br i1 %ao_multi, label %fmt.ao.init, label %fmt.single

fmt.ao.init:
  %p_carr_ao = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 1
  %carr_ao = load ptr, ptr %p_carr_ao, align 8
  br label %fmt.ao.loop

fmt.ao.loop:
  %ai = phi i32 [ 0, %fmt.ao.init ], [ %ai.next, %fmt.ao.step ]
  %apos = phi i64 [ 0, %fmt.ao.init ], [ %apos.next, %fmt.ao.step ]
  %am = icmp slt i32 %ai, %ao_n
  br i1 %am, label %fmt.ao.sep, label %fmt.ao.done

fmt.ao.sep:
  %need_sep = icmp sgt i32 %ai, 0
  br i1 %need_sep, label %fmt.ao.wsep, label %fmt.ao.copy

fmt.ao.wsep:
  %sp1 = call i64 @buf_putc(ptr %out_ptr, i64 %out_cap, i64 %apos, i8 45)
  %sp2 = call i64 @buf_putc(ptr %out_ptr, i64 %out_cap, i64 %sp1, i8 45)
  %sp3 = call i64 @buf_putc(ptr %out_ptr, i64 %out_cap, i64 %sp2, i8 45)
  %sp4 = call i64 @buf_putc(ptr %out_ptr, i64 %out_cap, i64 %sp3, i8 10)
  br label %fmt.ao.copy

fmt.ao.copy:
  %apos_c = phi i64 [ %apos, %fmt.ao.sep ], [ %sp4, %fmt.ao.wsep ]
  %p_al = getelementptr inbounds [32 x i32], ptr %ao_lens, i32 0, i32 %ai
  %al = load i32, ptr %p_al, align 4
  %aoff = shl i32 %ai, 6
  br label %fmt.ao.cl

fmt.ao.cl:
  %ak = phi i32 [ 0, %fmt.ao.copy ], [ %ak.next, %fmt.ao.cl.body ]
  %akm = icmp slt i32 %ak, %al
  br i1 %akm, label %fmt.ao.cl.body, label %fmt.ao.emit

fmt.ao.cl.body:
  %sidx = add i32 %aoff, %ak
  %p_ao_ridx = getelementptr inbounds [2048 x i32], ptr %ao_sets, i32 0, i32 %sidx
  %ao_ridx = load i32, ptr %p_ao_ridx, align 4
  %ao_src_cl = getelementptr inbounds %IpCandRule, ptr %carr_ao, i32 %ao_ridx, i32 0
  %ao_dst_cl = getelementptr inbounds [64 x %IpClause], ptr %ao_cls, i32 0, i32 %ak
  call void @llvm.memcpy.p0.p0.i64(ptr %ao_dst_cl, ptr %ao_src_cl, i64 %cl_sz, i1 false)
  %ak.next = add i32 %ak, 1
  br label %fmt.ao.cl

fmt.ao.emit:
  %ap0 = getelementptr inbounds %IpProgram, ptr %ao_prog, i32 0, i32 0
  %ap1 = getelementptr inbounds %IpProgram, ptr %ao_prog, i32 0, i32 1
  %ap2 = getelementptr inbounds %IpProgram, ptr %ao_prog, i32 0, i32 2
  store ptr %ao_cls, ptr %ap0, align 8
  store i32 %al, ptr %ap1, align 4
  store i32 %final_sz, ptr %ap2, align 4
  %rem_cap = sub i64 %out_cap, %apos_c
  %dst_buf = getelementptr inbounds i8, ptr %out_ptr, i64 %apos_c
  %wlen = call i64 @ip_format_program(ptr %kb, ptr %ao_prog, ptr %dst_buf, i64 %rem_cap)
  %apos.next = add i64 %apos_c, %wlen
  br label %fmt.ao.step

fmt.ao.step:
  %ai.next = add i32 %ai, 1
  br label %fmt.ao.loop

fmt.ao.done:
  br label %fill.res

fmt.single:
  %olen = call i64 @ip_format_program(ptr %kb, ptr %prog, ptr %out_ptr, i64 %out_cap)
  br label %fill.res

no.fmt:
  br label %fill.res

fill.res:
  %out_len = phi i64 [ %olen, %fmt.single ], [ %apos, %fmt.ao.done ], [ 0, %no.fmt ]
  %peak = call i64 @ip_arena_used(ptr %arena)
  %found_sol = icmp sgt i32 %final_nr, 0
  %status = select i1 %found_sol, i32 0, i32 5

  %r0 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 0
  %r1 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 1
  %r2 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 2
  %r3 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 3
  %r4 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 4
  %r5 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 5
  %r6 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 6
  %r7 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 7
  %r8 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 8
  %r9 = getelementptr inbounds %IpResult, ptr %result, i32 0, i32 9
  store i32 %status, ptr %r0, align 4
  store i32 %ftp, ptr %r1, align 4
  store i32 %ffn, ptr %r2, align 4
  store i32 %ftn, ptr %r3, align 4
  store i32 %ffp, ptr %r4, align 4
  store i32 %final_sz, ptr %r5, align 4
  store i32 %final_nr, ptr %r6, align 4
  store i32 %final_progs, ptr %r7, align 4
  store i64 %out_len, ptr %r8, align 8
  store i64 %peak, ptr %r9, align 8
  ret i32 %status

err.oom:
  ret i32 1

err.arg:
  ret i32 3
}
