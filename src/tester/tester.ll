; ============================================================================
; IronPopper — src/tester/tester.ll
; Pure no_std bounded Datalog / SLD logic evaluator and example coverage tester.
; Replaces SWI-Prolog (`janus_swi` + `popper/tester.py`) in upstream Popper.
;
; Features:
;   - Dynamic bound-first literal selection (all-bound O(1) -> arg0/arg1 index -> scan)
;   - Multi-clause programs (disjunction)
;   - Recursive rules with bounded depth and cycle detection
;   - Predicate Invention (PI) rules with unbound-argument tuple enumeration
;   - Bitset-indexed positive & negative example coverage + MDL score
; ============================================================================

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

%IpLiteral = type {
  i32,        ; 0: pred_id
  i32,        ; 1: arity
  [8 x i32]   ; 2: vars[8]
}

%IpClause = type {
  %IpLiteral,       ; 0: head
  i32,              ; 1: num_body
  i32,              ; 2: num_vars
  [12 x %IpLiteral] ; 3: body[12]
}

%IpProgram = type {
  ptr,  ; 0: clauses (%IpClause*)
  i32,  ; 1: num_rules
  i32   ; 2: total_size
}

%IpTestResult = type {
  i32,  ; 0: tp
  i32,  ; 1: fn
  i32,  ; 2: tn
  i32,  ; 3: fp
  i32,  ; 4: inconsistent
  i32,  ; 5: mdl
  ptr,  ; 6: pos_covered (bitset)
  ptr   ; 7: neg_covered (bitset)
}

; Call-stack frame for cycle detection during recursive evaluation.
%IpCallFrame = type {
  i32,       ; 0: pred_id
  i32,       ; 1: arity
  [8 x i32]  ; 2: args[8]
}

declare ptr @ip_kb_pred_info(ptr, i32)
declare ptr @ip_interner_str_ptr(ptr, i32)
declare i64 @ip_interner_str_len(ptr, i32)
declare i32 @ip_interner_intern(ptr, ptr, i64)
declare i1  @ip_kb_has_fact(ptr, i32, ptr)
declare i32 @ip_kb_arg0_bucket(ptr, i32, i32)
declare i32 @ip_kb_arg1_bucket(ptr, i32, i32)
declare i1  @ip_kb_has_bk_rules(ptr, i32)
declare i32 @ip_builtin_kind(ptr, i32)
declare i1  @ip_builtin_ready(i32, i32)
declare i32 @ip_builtin_eval(ptr, i32, ptr, i32, i32, ptr)
declare i1  @ip_builtin_arith_eval(ptr, i32, i32, i32, ptr)
declare i32 @ip_bitset_words(i32)
declare void @ip_bitset_clear(ptr, i32)
declare void @ip_bitset_set(ptr, i32)

; Check if pred_id is defined by any rule in %prog.
define internal i1 @prog_defines_pred(ptr %prog, i32 %pred_id) {
entry:
  %p_nr = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %nr = load i32, ptr %p_nr, align 4
  %p_cl = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %clauses = load ptr, ptr %p_cl, align 8
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %more = icmp slt i32 %i, %nr
  br i1 %more, label %body, label %ret.false

body:
  %c = getelementptr inbounds %IpClause, ptr %clauses, i32 %i
  %p_hp = getelementptr inbounds %IpClause, ptr %c, i32 0, i32 0, i32 0
  %hp = load i32, ptr %p_hp, align 4
  %eq = icmp eq i32 %hp, %pred_id
  br i1 %eq, label %ret.true, label %step

step:
  %i.next = add i32 %i, 1
  br label %loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Check if (pred_id, args[0..arity-1]) is already on the active call stack (cycle).
define internal i1 @callstack_contains(ptr %stack, i32 %depth, i32 %pred_id, i32 %arity, ptr %args) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %more = icmp slt i32 %i, %depth
  br i1 %more, label %chk.pred, label %ret.false

chk.pred:
  %f = getelementptr inbounds %IpCallFrame, ptr %stack, i32 %i
  %fp = getelementptr inbounds %IpCallFrame, ptr %f, i32 0, i32 0
  %fpid = load i32, ptr %fp, align 4
  %peq = icmp eq i32 %fpid, %pred_id
  br i1 %peq, label %cmp.args, label %step

cmp.args:
  %k = phi i32 [ 0, %chk.pred ], [ %k.next, %cmp.next ]
  %kmore = icmp slt i32 %k, %arity
  br i1 %kmore, label %cmp.body, label %ret.true

cmp.body:
  %pa = getelementptr inbounds %IpCallFrame, ptr %f, i32 0, i32 2, i32 %k
  %pb = getelementptr inbounds i32, ptr %args, i32 %k
  %va = load i32, ptr %pa, align 4
  %vb = load i32, ptr %pb, align 4
  %aeq = icmp eq i32 %va, %vb
  br i1 %aeq, label %cmp.next, label %step

cmp.next:
  %k.next = add i32 %k, 1
  br label %cmp.args

step:
  %i.next = add i32 %i, 1
  br label %loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Choose the best unsatisfied body literal index from %clause given %used_mask and %bound_mask.
; Priority:
;   0 = all args bound (O(1) check)
;   1 = KB pred with arg0 or arg1 bound (indexed lookup)
;   2 = KB pred with smaller fact_count
;   3 = rule-defined (recursive/PI) pred with unbound args
; Returns literal index 0..num_body-1, or -1 if all satisfied.
define internal i32 @select_next_lit(ptr %kb, ptr %prog, ptr %clause, i32 %used_mask, i32 %bound_mask) {
entry:
  %p_nb = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %best_idx = phi i32 [ -1, %entry ], [ %best_idx.next, %step ]
  %best_score = phi i32 [ 2147483647, %entry ], [ %best_score.next, %step ]
  %more = icmp slt i32 %i, %nb
  br i1 %more, label %chk.used, label %done

chk.used:
  %bit = shl i32 1, %i
  %is_used = and i32 %used_mask, %bit
  %skip = icmp ne i32 %is_used, 0
  br i1 %skip, label %no.update, label %score.lit

score.lit:
  %lit = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %i
  %p_pid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_ar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %pid = load i32, ptr %p_pid, align 4
  %arity = load i32, ptr %p_ar, align 4
  br label %arg.loop

arg.loop:
  %k = phi i32 [ 0, %score.lit ], [ %k.next, %arg.step ]
  %unbound = phi i32 [ 0, %score.lit ], [ %unbound.next, %arg.step ]
  %a0_b = phi i1 [ false, %score.lit ], [ %a0_b.next, %arg.step ]
  %a1_b = phi i1 [ false, %score.lit ], [ %a1_b.next, %arg.step ]
  %kmore = icmp slt i32 %k, %arity
  br i1 %kmore, label %arg.body, label %arg.done

arg.body:
  %p_v = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %k
  %v = load i32, ptr %p_v, align 4
  %is_const_a = icmp slt i32 %v, 0
  %v_safe = select i1 %is_const_a, i32 0, i32 %v
  %vbit = shl i32 1, %v_safe
  %is_b = and i32 %bound_mask, %vbit
  %b_flag0 = icmp ne i32 %is_b, 0
  %b_flag = or i1 %is_const_a, %b_flag0
  %u_add = select i1 %b_flag, i32 0, i32 1
  %unbound.next = add i32 %unbound, %u_add
  %is_k0 = icmp eq i32 %k, 0
  %is_k1 = icmp eq i32 %k, 1
  %a0_b.next = select i1 %is_k0, i1 %b_flag, i1 %a0_b
  %a1_b.next = select i1 %is_k1, i1 %b_flag, i1 %a1_b
  br label %arg.step

arg.step:
  %k.next = add i32 %k, 1
  br label %arg.loop

arg.done:
  %is_spec_p = icmp slt i32 %pid, 0
  br i1 %is_spec_p, label %sc.special, label %sc.normal

sc.special:
  %is_sp_cut = icmp eq i32 %pid, -1
  br i1 %is_sp_cut, label %sc.sp.cut, label %sc.sp.chk_eq
sc.sp.cut:
  br label %cmp.best
sc.sp.chk_eq:
  %is_sp_eq = icmp eq i32 %pid, -2
  br i1 %is_sp_eq, label %sc.sp.eq, label %sc.sp.chk_is
sc.sp.eq:
  %eq_rdy = icmp sle i32 %unbound, 1
  %sc_eq = select i1 %eq_rdy, i32 2, i32 1500000
  br label %cmp.best
sc.sp.chk_is:
  %is_sp_arith1 = icmp sle i32 %pid, -10
  %is_sp_arith2 = icmp sge i32 %pid, -14
  %is_sp_arith = and i1 %is_sp_arith1, %is_sp_arith2
  br i1 %is_sp_arith, label %sc.sp.arith, label %sc.sp.other
sc.sp.arith:
  ; Z is X op Y: ready when X (arg1) and Y (arg2) are bound
  %p_a2v = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 2
  %a2v = load i32, ptr %p_a2v, align 4
  %a2c = icmp slt i32 %a2v, 0
  %a2vs = select i1 %a2c, i32 0, i32 %a2v
  %a2vb = shl i32 1, %a2vs
  %a2bi = and i32 %bound_mask, %a2vb
  %a2b0 = icmp ne i32 %a2bi, 0
  %a2b = or i1 %a2c, %a2b0
  %ar_rdy = and i1 %a1_b, %a2b
  %sc_ar = select i1 %ar_rdy, i32 10, i32 1500000
  br label %cmp.best
sc.sp.other:
  %is_fa_s = icmp sle i32 %pid, -1000
  %is_naf_s = icmp sle i32 %pid, -100
  %sp_ab = icmp eq i32 %unbound, 0
  %sc_naf = select i1 %sp_ab, i32 500, i32 1500000
  %sc_cmp = select i1 %sp_ab, i32 2, i32 1500000
  %sc_ot0 = select i1 %is_naf_s, i32 %sc_naf, i32 %sc_cmp
  %sc_ot = select i1 %is_fa_s, i32 600, i32 %sc_ot0
  br label %cmp.best

sc.normal:
  %is_rule_pred = call i1 @prog_defines_pred(ptr %prog, i32 %pid)
  %all_bound = icmp eq i32 %unbound, 0
  br i1 %all_bound, label %sc.all_bound, label %sc.partial

sc.all_bound:
  ; Prefer KB all-bound (score 0) over recursive all-bound (score 50)
  %sc0 = select i1 %is_rule_pred, i32 50, i32 0
  br label %cmp.best

sc.partial:
  br i1 %is_rule_pred, label %sc.rule_unbound, label %sc.kb_unbound

sc.rule_unbound:
  %sc_ru = add i32 1000000, %unbound
  br label %cmp.best

sc.kb_unbound:
  %bk_sc = call i32 @ip_builtin_kind(ptr %kb, i32 %pid)
  %is_bk_sc = icmp ne i32 %bk_sc, 0
  br i1 %is_bk_sc, label %sc.builtin, label %sc.kb_regular

sc.builtin:
  %lb0 = zext i1 %a0_b to i32
  %lb1_i = zext i1 %a1_b to i32
  %lb1 = shl i32 %lb1_i, 1
  %lbm = or i32 %lb0, %lb1
  %bk_rdy = call i1 @ip_builtin_ready(i32 %bk_sc, i32 %lbm)
  %sc_bk = select i1 %bk_rdy, i32 10, i32 2000000
  br label %cmp.best

sc.kb_regular:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pid)
  %p_fc = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 8
  %fc = load i32, ptr %p_fc, align 4
  %has_idx = or i1 %a0_b, %a1_b
  %base_sc = select i1 %has_idx, i32 100, i32 10000
  %sc_kb = add i32 %base_sc, %fc
  br label %cmp.best

cmp.best:
  %score = phi i32 [ %sc0, %sc.all_bound ], [ %sc_ru, %sc.rule_unbound ], [ %sc_bk, %sc.builtin ], [ %sc_kb, %sc.kb_regular ], [ 5, %sc.sp.cut ], [ %sc_eq, %sc.sp.eq ], [ %sc_ar, %sc.sp.arith ], [ %sc_ot, %sc.sp.other ]
  %better = icmp slt i32 %score, %best_score
  %b_idx = select i1 %better, i32 %i, i32 %best_idx
  %b_sc = select i1 %better, i32 %score, i32 %best_score
  ; Early exit if score == 0 (all-bound KB check)
  %is_zero = icmp eq i32 %b_sc, 0
  br i1 %is_zero, label %ret.zero, label %step

ret.zero:
  ret i32 %b_idx

no.update:
  br label %step

step:
  %best_idx.next = phi i32 [ %b_idx, %cmp.best ], [ %best_idx, %no.update ]
  %best_score.next = phi i32 [ %b_sc, %cmp.best ], [ %best_score, %no.update ]
  %i.next = add i32 %i, 1
  br label %loop

done:
  ret i32 %best_idx
}

; Evaluate remaining body literals of %clause given current variable bindings %env[16],
; %bound_mask, %used_mask, and recursion %stack / %depth / %step_budget.
; Returns true if a valid grounding exists.
define internal i1 @eval_body(
    ptr %kb, ptr %prog, ptr %clause,
    ptr %env, i32 %bound_mask, i32 %used_mask,
    ptr %stack, i32 %depth, ptr %steps_left) {
entry:
  %rem = load i32, ptr %steps_left, align 4
  %exhausted = icmp sle i32 %rem, 0
  br i1 %exhausted, label %ret.false, label %dec.step

dec.step:
  %rem1 = sub i32 %rem, 1
  store i32 %rem1, ptr %steps_left, align 4
  %lidx = call i32 @select_next_lit(ptr %kb, ptr %prog, ptr %clause, i32 %used_mask, i32 %bound_mask)
  %all_done = icmp slt i32 %lidx, 0
  br i1 %all_done, label %ret.true, label %eval.lit

eval.lit:
  %lbit = shl i32 1, %lidx
  %next_used = or i32 %used_mask, %lbit
  %lit = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %lidx
  %p_pid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_ar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %pid = load i32, ptr %p_pid, align 4
  %arity = load i32, ptr %p_ar, align 4

  ; Check if all args are bound, and prepare ground_args[8]
  %gargs = alloca [8 x i32], align 4
  br label %chk.bound.loop

chk.bound.loop:
  %ck = phi i32 [ 0, %eval.lit ], [ %ck.next, %chk.bound.step ]
  %all_b = phi i1 [ true, %eval.lit ], [ %all_b.next, %chk.bound.step ]
  %ck_more = icmp slt i32 %ck, %arity
  br i1 %ck_more, label %chk.bound.body, label %chk.bound.done

chk.bound.body:
  %p_v = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %ck
  %v = load i32, ptr %p_v, align 4
  %v_is_c = icmp slt i32 %v, 0
  br i1 %v_is_c, label %load.const, label %chk.var.b

load.const:
  %csym0 = sub i32 0, %v
  %csym = sub i32 %csym0, 1
  %pgc = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 %ck
  store i32 %csym, ptr %pgc, align 4
  br label %chk.bound.step

chk.var.b:
  %vbit = shl i32 1, %v
  %is_b = and i32 %bound_mask, %vbit
  %bf = icmp ne i32 %is_b, 0
  %all_b.v = and i1 %all_b, %bf
  br i1 %bf, label %load.env, label %chk.bound.step

load.env:
  %pe = getelementptr inbounds i32, ptr %env, i32 %v
  %val = load i32, ptr %pe, align 4
  %pg = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 %ck
  store i32 %val, ptr %pg, align 4
  br label %chk.bound.step

chk.bound.step:
  %all_b.next = phi i1 [ %all_b, %load.const ], [ %all_b.v, %chk.var.b ], [ %all_b.v, %load.env ]
  %ck.next = add i32 %ck, 1
  br label %chk.bound.loop

chk.bound.done:
  %is_neg_pid = icmp slt i32 %pid, 0
  br i1 %is_neg_pid, label %handle.special, label %chk.normal.pred

; --- Special Prolog BK literals: ! (-1), = (-2), \= (-3), < (-4), > (-5), =< (-6), >= (-7), is (-10..-14), \+ (<= -100) ---
handle.special:
  %sp_is_cut = icmp eq i32 %pid, -1
  br i1 %sp_is_cut, label %sp.cont, label %sp.chk.naf

sp.cont:
  %ok_sp_rest = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %bound_mask, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_sp_rest

sp.chk.naf:
  %sp_is_fa = icmp sle i32 %pid, -1000
  br i1 %sp_is_fa, label %sp.do.findall, label %sp.chk.naf2

sp.do.findall:
  ; findall(tmpl_v, orig_p(args[0..gar-1]), list_v)
  %fa_op0 = add i32 %pid, 1000
  %fa_op = sub i32 0, %fa_op0
  %fa_gar = sub i32 %arity, 2
  %fa_gar1 = add i32 %fa_gar, 1
  %p_ftv_e = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %fa_gar
  %p_flv_e = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %fa_gar1
  %fa_tv = load i32, ptr %p_ftv_e, align 4
  %fa_lv = load i32, ptr %p_flv_e, align 4
  %fa_pi = call ptr @ip_kb_pred_info(ptr %kb, i32 %fa_op)
  %p_fa_fc = getelementptr inbounds %IpPredInfo, ptr %fa_pi, i32 0, i32 8
  %p_fa_farr = getelementptr inbounds %IpPredInfo, ptr %fa_pi, i32 0, i32 10
  %fa_fc = load i32, ptr %p_fa_fc, align 4
  %fa_farr = load ptr, ptr %p_fa_farr, align 8
  %fa_buf = alloca [4096 x i8], align 1
  store i8 91, ptr %fa_buf, align 1 ; '['
  %p_si_fa2 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  br label %fa.floop

fa.floop:
  %ffi = phi i32 [ 0, %sp.do.findall ], [ %ffi.next, %fa.fstep ]
  %fpos = phi i64 [ 1, %sp.do.findall ], [ %fpos.next, %fa.fstep ]
  %facnt = phi i32 [ 0, %sp.do.findall ], [ %facnt.next, %fa.fstep ]
  %ffm = icmp slt i32 %ffi, %fa_fc
  br i1 %ffm, label %fa.chk.init, label %fa.finish

fa.chk.init:
  %ff_off = mul i32 %ffi, %fa_gar
  br label %fa.chk.loop

fa.chk.loop:
  %fk = phi i32 [ 0, %fa.chk.init ], [ %fk.next, %fa.chk.step ]
  %fval = phi i32 [ -1, %fa.chk.init ], [ %fval.next, %fa.chk.step ]
  %fkm = icmp slt i32 %fk, %fa_gar
  br i1 %fkm, label %fa.chk.body, label %fa.append

fa.chk.body:
  %f_idx = add i32 %ff_off, %fk
  %p_farg = getelementptr inbounds i32, ptr %fa_farr, i32 %f_idx
  %farg = load i32, ptr %p_farg, align 4
  %p_lv_k = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %fk
  %lv_k = load i32, ptr %p_lv_k, align 4
  %is_tmpl = icmp eq i32 %lv_k, %fa_tv
  br i1 %is_tmpl, label %fa.cap.t, label %fa.chk.b

fa.cap.t:
  br label %fa.chk.step

fa.chk.b:
  %lvk_c = icmp slt i32 %lv_k, 0
  %lvk_s = select i1 %lvk_c, i32 0, i32 %lv_k
  %lvk_b = shl i32 1, %lvk_s
  %lvk_bi = and i32 %bound_mask, %lvk_b
  %lvk_isb0 = icmp ne i32 %lvk_bi, 0
  %lvk_isb = or i1 %lvk_c, %lvk_isb0
  br i1 %lvk_isb, label %fa.cmp.b, label %fa.chk.step

fa.cmp.b:
  %p_gak = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 %fk
  %gak = load i32, ptr %p_gak, align 4
  %f_eq = icmp eq i32 %farg, %gak
  br i1 %f_eq, label %fa.chk.step, label %fa.miss

fa.chk.step:
  %fval.next = phi i32 [ %farg, %fa.cap.t ], [ %fval, %fa.chk.b ], [ %fval, %fa.cmp.b ]
  %fk.next = add i32 %fk, 1
  br label %fa.chk.loop

fa.append:
  %has_fv = icmp sge i32 %fval, 0
  br i1 %has_fv, label %fa.do.app, label %fa.miss

fa.do.app:
  %fsp = call ptr @ip_interner_str_ptr(ptr %p_si_fa2, i32 %fval)
  %fsl = call i64 @ip_interner_str_len(ptr %p_si_fa2, i32 %fval)
  %need_c = icmp sgt i32 %facnt, 0
  %c_add = select i1 %need_c, i64 1, i64 0
  %fend0 = add i64 %fpos, %c_add
  %fend1 = add i64 %fend0, %fsl
  %f_fit = icmp ult i64 %fend1, 4094
  br i1 %f_fit, label %fa.wr.c, label %fa.miss

fa.wr.c:
  br i1 %need_c, label %fa.put.c, label %fa.put.s

fa.put.c:
  %p_facm = getelementptr inbounds [4096 x i8], ptr %fa_buf, i64 0, i64 %fpos
  store i8 44, ptr %p_facm, align 1 ; ','
  br label %fa.put.s

fa.put.s:
  %p_fs = getelementptr inbounds [4096 x i8], ptr %fa_buf, i64 0, i64 %fend0
  call void @llvm.memcpy.p0.p0.i64(ptr %p_fs, ptr %fsp, i64 %fsl, i1 false)
  %facnt1 = add i32 %facnt, 1
  br label %fa.fstep

fa.miss:
  br label %fa.fstep

fa.fstep:
  %fpos.next = phi i64 [ %fend1, %fa.put.s ], [ %fpos, %fa.miss ]
  %facnt.next = phi i32 [ %facnt1, %fa.put.s ], [ %facnt, %fa.miss ]
  %ffi.next = add i32 %ffi, 1
  br label %fa.floop

fa.finish:
  %p_frb = getelementptr inbounds [4096 x i8], ptr %fa_buf, i64 0, i64 %fpos
  store i8 93, ptr %p_frb, align 1 ; ']'
  %fa_len = add i64 %fpos, 1
  %fa_lsid = call i32 @ip_interner_intern(ptr %p_si_fa2, ptr %fa_buf, i64 %fa_len)
  %fa_lbad = icmp slt i32 %fa_lsid, 0
  br i1 %fa_lbad, label %ret.false, label %fa.bind

fa.bind:
  %falv_c = icmp slt i32 %fa_lv, 0
  br i1 %falv_c, label %fa.cmp.l, label %fa.chk.lb

fa.chk.lb:
  %falv_b = shl i32 1, %fa_lv
  %falv_bi = and i32 %bound_mask, %falv_b
  %falv_isb = icmp ne i32 %falv_bi, 0
  br i1 %falv_isb, label %fa.cmp.l, label %fa.set.l

fa.cmp.l:
  %p_gal = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 %fa_gar1
  %gal = load i32, ptr %p_gal, align 4
  %fa_leq = icmp eq i32 %fa_lsid, %gal
  br i1 %fa_leq, label %sp.cont, label %ret.false

fa.set.l:
  %p_e_fl = getelementptr inbounds i32, ptr %env, i32 %fa_lv
  store i32 %fa_lsid, ptr %p_e_fl, align 4
  %nbm_fl = or i32 %bound_mask, %falv_b
  %ok_fl_rest = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %nbm_fl, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_fl_rest

sp.chk.naf2:
  %sp_is_naf = icmp sle i32 %pid, -100
  br i1 %sp_is_naf, label %sp.do.naf, label %sp.chk.eq

sp.do.naf:
  %orig_p0 = add i32 %pid, 100
  %orig_p = sub i32 0, %orig_p0
  %naf_cl = alloca %IpClause, align 8
  %naf_env = alloca [16 x i32], align 4
  call void @llvm.memcpy.p0.p0.i64(ptr %naf_env, ptr %env, i64 64, i1 false)
  %p_nnb = getelementptr inbounds %IpClause, ptr %naf_cl, i32 0, i32 1
  store i32 1, ptr %p_nnb, align 4
  %naf_lit = getelementptr inbounds %IpClause, ptr %naf_cl, i32 0, i32 3, i32 0
  %lit_sz_n = ptrtoint ptr getelementptr (%IpLiteral, ptr null, i32 1) to i64
  call void @llvm.memcpy.p0.p0.i64(ptr %naf_lit, ptr %lit, i64 %lit_sz_n, i1 false)
  %p_nl_pid = getelementptr inbounds %IpLiteral, ptr %naf_lit, i32 0, i32 0
  store i32 %orig_p, ptr %p_nl_pid, align 4
  %naf_hit = call i1 @eval_body(ptr %kb, ptr %prog, ptr %naf_cl, ptr %naf_env, i32 %bound_mask, i32 0, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %naf_hit, label %ret.false, label %sp.cont

sp.chk.eq:
  %sp_is_eq = icmp eq i32 %pid, -2
  br i1 %sp_is_eq, label %sp.do.eq, label %sp.chk.neq

sp.do.eq:
  %eq_v0p = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 0
  %eq_v1p = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 1
  %eq_v0 = load i32, ptr %eq_v0p, align 4
  %eq_v1 = load i32, ptr %eq_v1p, align 4
  %eq_b0c = icmp slt i32 %eq_v0, 0
  %eq_v0s = select i1 %eq_b0c, i32 0, i32 %eq_v0
  %eq_b0m = shl i32 1, %eq_v0s
  %eq_b0i = and i32 %bound_mask, %eq_b0m
  %eq_b0i_b = icmp ne i32 %eq_b0i, 0
  %eq_b0 = or i1 %eq_b0c, %eq_b0i_b
  %eq_b1c = icmp slt i32 %eq_v1, 0
  %eq_v1s = select i1 %eq_b1c, i32 0, i32 %eq_v1
  %eq_b1m = shl i32 1, %eq_v1s
  %eq_b1i = and i32 %bound_mask, %eq_b1m
  %eq_b1i_b = icmp ne i32 %eq_b1i, 0
  %eq_b1 = or i1 %eq_b1c, %eq_b1i_b
  %eq_both = and i1 %eq_b0, %eq_b1
  br i1 %eq_both, label %sp.eq.cmp, label %sp.eq.bind

sp.eq.cmp:
  %ega0 = load i32, ptr %gargs, align 4
  %p_ega1 = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 1
  %ega1 = load i32, ptr %p_ega1, align 4
  %eq_same = icmp eq i32 %ega0, %ega1
  br i1 %eq_same, label %sp.cont, label %ret.false

sp.eq.bind:
  br i1 %eq_b0, label %sp.eq.b1, label %sp.eq.chk.b1

sp.eq.b1:
  %ega0_b = load i32, ptr %gargs, align 4
  %p_e_v1 = getelementptr inbounds i32, ptr %env, i32 %eq_v1
  store i32 %ega0_b, ptr %p_e_v1, align 4
  %nbm_e1 = or i32 %bound_mask, %eq_b1m
  %ok_e1 = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %nbm_e1, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_e1

sp.eq.chk.b1:
  br i1 %eq_b1, label %sp.eq.b0, label %ret.false

sp.eq.b0:
  %p_ega1_b = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 1
  %ega1_b = load i32, ptr %p_ega1_b, align 4
  %p_e_v0 = getelementptr inbounds i32, ptr %env, i32 %eq_v0
  store i32 %ega1_b, ptr %p_e_v0, align 4
  %nbm_e0 = or i32 %bound_mask, %eq_b0m
  %ok_e0 = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %nbm_e0, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_e0

sp.chk.neq:
  %sp_is_neq = icmp eq i32 %pid, -3
  br i1 %sp_is_neq, label %sp.do.neq, label %sp.chk.cmp

sp.do.neq:
  br i1 %all_b, label %sp.neq.go, label %ret.false
sp.neq.go:
  %nga0 = load i32, ptr %gargs, align 4
  %p_nga1 = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 1
  %nga1 = load i32, ptr %p_nga1, align 4
  %neq_ok = icmp ne i32 %nga0, %nga1
  br i1 %neq_ok, label %sp.cont, label %ret.false

sp.chk.cmp:
  %sp_c1 = icmp sle i32 %pid, -4
  %sp_c2 = icmp sge i32 %pid, -7
  %sp_is_cmp = and i1 %sp_c1, %sp_c2
  br i1 %sp_is_cmp, label %sp.do.cmp, label %sp.chk.arith

sp.do.cmp:
  br i1 %all_b, label %sp.cmp.go, label %ret.false
sp.cmp.go:
  %ck_m4 = icmp eq i32 %pid, -4
  %ck_m5 = icmp eq i32 %pid, -5
  %ck_m6 = icmp eq i32 %pid, -6
  %bk_c0 = select i1 %ck_m6, i32 30, i32 12
  %bk_c1 = select i1 %ck_m5, i32 13, i32 %bk_c0
  %bk_c = select i1 %ck_m4, i32 29, i32 %bk_c1
  %cmp_dummy = alloca i32, align 4
  %cmp_res = call i32 @ip_builtin_eval(ptr %kb, i32 %bk_c, ptr %gargs, i32 3, i32 0, ptr %cmp_dummy)
  %cmp_ok = icmp ne i32 %cmp_res, 0
  br i1 %cmp_ok, label %sp.cont, label %ret.false

sp.chk.arith:
  %sp_a1 = icmp sle i32 %pid, -10
  %sp_a2 = icmp sge i32 %pid, -14
  %sp_is_ar = and i1 %sp_a1, %sp_a2
  br i1 %sp_is_ar, label %sp.do.arith, label %ret.false

sp.do.arith:
  %ar_op = sub i32 -10, %pid
  %p_ga1_a = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 1
  %p_ga2_a = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 2
  %ga1_a = load i32, ptr %p_ga1_a, align 4
  %ga2_a = load i32, ptr %p_ga2_a, align 4
  %ar_out = alloca i32, align 4
  %ar_ok = call i1 @ip_builtin_arith_eval(ptr %kb, i32 %ar_op, i32 %ga1_a, i32 %ga2_a, ptr %ar_out)
  br i1 %ar_ok, label %sp.ar.bind, label %ret.false

sp.ar.bind:
  %ar_val = load i32, ptr %ar_out, align 4
  %ar_v0p = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 0
  %ar_v0 = load i32, ptr %ar_v0p, align 4
  %ar_v0c = icmp slt i32 %ar_v0, 0
  br i1 %ar_v0c, label %sp.ar.cmp, label %sp.ar.chk.v0

sp.ar.chk.v0:
  %ar_v0b = shl i32 1, %ar_v0
  %ar_v0i = and i32 %bound_mask, %ar_v0b
  %ar_v0_bound = icmp ne i32 %ar_v0i, 0
  br i1 %ar_v0_bound, label %sp.ar.cmp, label %sp.ar.set

sp.ar.cmp:
  %ar_exp = load i32, ptr %gargs, align 4
  %ar_eq = icmp eq i32 %ar_val, %ar_exp
  br i1 %ar_eq, label %sp.cont, label %ret.false

sp.ar.set:
  %p_e_ar = getelementptr inbounds i32, ptr %env, i32 %ar_v0
  store i32 %ar_val, ptr %p_e_ar, align 4
  %nbm_ar = or i32 %bound_mask, %ar_v0b
  %ok_ar_rest = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %nbm_ar, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_ar_rest

chk.normal.pred:
  %is_rule = call i1 @prog_defines_pred(ptr %prog, i32 %pid)
  br i1 %is_rule, label %handle.rule.lit, label %handle.kb.lit

; --- Rule-defined predicate (recursion or predicate invention) ---
handle.rule.lit:
  br i1 %all_b, label %rule.all.bound, label %rule.unbound

rule.all.bound:
  %ok_g = call i1 @eval_ground_goal(ptr %kb, ptr %prog, i32 %pid, i32 %arity, ptr %gargs, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_g, label %rule.recurse, label %ret.false

rule.recurse:
  %ok_rest = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %bound_mask, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_rest

rule.unbound:
  ; First try PI tuple enumeration (for fact-based invented predicates);
  ; if that fails, try functional/recursive output evaluation (for f(V3,V2) with V2 unbound!).
  %ok_pi = call i1 @eval_pi_lit(ptr %kb, ptr %prog, ptr %clause, ptr %lit, ptr %env, i32 %bound_mask, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_pi, label %ret.true, label %rule.unbound.func

rule.unbound.func:
  ; Build in_bmask for %lit's args
  br label %ruf.bm.loop

ruf.bm.loop:
  %rk = phi i32 [ 0, %rule.unbound.func ], [ %rk.next, %ruf.bm.step ]
  %rbm = phi i32 [ 0, %rule.unbound.func ], [ %rbm.next, %ruf.bm.step ]
  %rmore = icmp slt i32 %rk, %arity
  br i1 %rmore, label %ruf.bm.step, label %ruf.call

ruf.bm.step:
  %p_rv = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %rk
  %rv = load i32, ptr %p_rv, align 4
  %rvb = shl i32 1, %rv
  %risb = and i32 %bound_mask, %rvb
  %rbf = icmp ne i32 %risb, 0
  %rkb = shl i32 1, %rk
  %rbm1 = or i32 %rbm, %rkb
  %rbm.next = select i1 %rbf, i32 %rbm1, i32 %rbm
  %rk.next = add i32 %rk, 1
  br label %ruf.bm.loop

ruf.call:
  %f_out_args = alloca [8 x i32], align 4
  %ok_fn = call i1 @eval_func_pred(ptr %kb, ptr %prog, i32 %pid, i32 %arity, ptr %gargs, i32 %rbm, ptr %f_out_args, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_fn, label %ruf.bind.init, label %ret.false

ruf.bind.init:
  br label %ruf.bind.loop

ruf.bind.loop:
  %bk = phi i32 [ 0, %ruf.bind.init ], [ %bk.next, %ruf.bind.step ]
  %nbm_f = phi i32 [ %bound_mask, %ruf.bind.init ], [ %nbm_f.next, %ruf.bind.step ]
  %bmore = icmp slt i32 %bk, %arity
  br i1 %bmore, label %ruf.bind.body, label %ruf.cont

ruf.bind.body:
  %p_bv = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %bk
  %bv = load i32, ptr %p_bv, align 4
  %bvb = shl i32 1, %bv
  %p_fa_r = getelementptr inbounds [8 x i32], ptr %f_out_args, i32 0, i32 %bk
  %fav = load i32, ptr %p_fa_r, align 4
  %p_be = getelementptr inbounds i32, ptr %env, i32 %bv
  store i32 %fav, ptr %p_be, align 4
  %nbm_f.next = or i32 %nbm_f, %bvb
  br label %ruf.bind.step

ruf.bind.step:
  %bk.next = add i32 %bk, 1
  br label %ruf.bind.loop

ruf.cont:
  %ok_fn_rest = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %nbm_f, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_fn_rest

; --- KB ground predicate or Builtin ---
handle.kb.lit:
  %bkind = call i32 @ip_builtin_kind(ptr %kb, i32 %pid)
  %is_builtin = icmp ne i32 %bkind, 0
  br i1 %is_builtin, label %handle.builtin, label %handle.kb.ground

handle.builtin:
  ; Build lit_bmask (bit 0 = arg0 bound, bit 1 = arg1 bound)
  %p_bv0 = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 0
  %bv0 = load i32, ptr %p_bv0, align 4
  %bv0b = shl i32 1, %bv0
  %b0_i = and i32 %bound_mask, %bv0b
  %b0_f = icmp ne i32 %b0_i, 0
  %lbm0 = zext i1 %b0_f to i32
  %has_a1_b = icmp sge i32 %arity, 2
  br i1 %has_a1_b, label %hb.chk1, label %hb.run

hb.chk1:
  %p_bv1 = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 1
  %bv1 = load i32, ptr %p_bv1, align 4
  %bv1b = shl i32 1, %bv1
  %b1_i = and i32 %bound_mask, %bv1b
  %b1_f = icmp ne i32 %b1_i, 0
  %lbm1_z = zext i1 %b1_f to i32
  %lbm1 = shl i32 %lbm1_z, 1
  %lbm_01 = or i32 %lbm0, %lbm1
  %has_a2_b = icmp sge i32 %arity, 3
  br i1 %has_a2_b, label %hb.chk2, label %hb.run

hb.chk2:
  %p_bv2 = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 2
  %bv2 = load i32, ptr %p_bv2, align 4
  %bv2b = shl i32 1, %bv2
  %b2_i = and i32 %bound_mask, %bv2b
  %b2_f = icmp ne i32 %b2_i, 0
  %lbm2_z = zext i1 %b2_f to i32
  %lbm2 = shl i32 %lbm2_z, 2
  %lbm_012 = or i32 %lbm_01, %lbm2
  br label %hb.run

hb.run:
  %lit_bmask = phi i32 [ %lbm0, %handle.builtin ], [ %lbm_01, %hb.chk1 ], [ %lbm_012, %hb.chk2 ]
  %out_var = phi i32 [ %bv0, %handle.builtin ], [ %bv1, %hb.chk1 ], [ %bv2, %hb.chk2 ]
  %out_bound = phi i1 [ %b0_f, %handle.builtin ], [ %b1_f, %hb.chk1 ], [ %b2_f, %hb.chk2 ]
  %out_a1 = alloca i32, align 4
  br label %hb.loop

hb.loop:
  %biter = phi i32 [ 0, %hb.run ], [ %biter.next, %hb.next ]
  %bhit = call i32 @ip_builtin_eval(ptr %kb, i32 %bkind, ptr %gargs, i32 %lit_bmask, i32 %biter, ptr %out_a1)
  %bok = icmp ne i32 %bhit, 0
  br i1 %bok, label %hb.bind, label %ret.false

hb.bind:
  br i1 %out_bound, label %hb.recurse.same, label %hb.bind.out

hb.bind.out:
  %new_a1 = load i32, ptr %out_a1, align 4
  %p_env1 = getelementptr inbounds i32, ptr %env, i32 %out_var
  store i32 %new_a1, ptr %p_env1, align 4
  %bv1_bit = shl i32 1, %out_var
  %new_bm = or i32 %bound_mask, %bv1_bit
  %ok_b1 = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %new_bm, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_b1, label %ret.true, label %hb.next

hb.recurse.same:
  %ok_b0 = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %bound_mask, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_b0, label %ret.true, label %hb.next

hb.next:
  %biter.next = add i32 %biter, 1
  br label %hb.loop

handle.kb.ground:
  ; Check if %pid has derived BK Horn rules in %kb->bk_rules
  %has_bkr = call i1 @ip_kb_has_bk_rules(ptr %kb, i32 %pid)
  br i1 %has_bkr, label %handle.bk.rule, label %handle.kb.facts

handle.bk.rule:
  %bk_prog = alloca %IpProgram, align 8
  %p_bkr_arr = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 21
  %p_bkr_cnt = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 22
  %bkr_arr = load ptr, ptr %p_bkr_arr, align 8
  %bkr_cnt = load i32, ptr %p_bkr_cnt, align 4
  %bkp0 = getelementptr inbounds %IpProgram, ptr %bk_prog, i32 0, i32 0
  %bkp1 = getelementptr inbounds %IpProgram, ptr %bk_prog, i32 0, i32 1
  %bkp2 = getelementptr inbounds %IpProgram, ptr %bk_prog, i32 0, i32 2
  store ptr %bkr_arr, ptr %bkp0, align 8
  store i32 %bkr_cnt, ptr %bkp1, align 4
  store i32 0, ptr %bkp2, align 4
  br i1 %all_b, label %bkr.all.bound, label %bkr.unbound

bkr.all.bound:
  %ok_bkr_g = call i1 @eval_ground_goal(ptr %kb, ptr %bk_prog, i32 %pid, i32 %arity, ptr %gargs, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_bkr_g, label %bkr.recurse, label %handle.kb.facts

bkr.recurse:
  %ok_bkr_rest = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %bound_mask, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_bkr_rest, label %ret.true, label %handle.kb.facts

bkr.unbound:
  %ok_bkr_pi = call i1 @eval_pi_lit(ptr %kb, ptr %bk_prog, ptr %clause, ptr %lit, ptr %env, i32 %bound_mask, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_bkr_pi, label %ret.true, label %handle.kb.facts

handle.kb.facts:
  br i1 %all_b, label %kb.all.bound, label %kb.search

kb.all.bound:
  %has = call i1 @ip_kb_has_fact(ptr %kb, i32 %pid, ptr %gargs)
  br i1 %has, label %kb.all.bound.ok, label %ret.false

kb.all.bound.ok:
  %ok_r2 = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %bound_mask, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_r2

kb.search:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pid)
  %p_fc = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 8
  %fcnt = load i32, ptr %p_fc, align 4
  %no_facts = icmp sle i32 %fcnt, 0
  br i1 %no_facts, label %ret.false, label %pick.index

pick.index:
  %p_facts = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 10
  %facts = load ptr, ptr %p_facts, align 8
  %ar64 = zext i32 %arity to i64
  ; Check if arg0 is bound -> mode 1 (arg0 hash chain)
  %has_a0 = icmp sge i32 %arity, 1
  br i1 %has_a0, label %chk.a0, label %mode.scan

chk.a0:
  %pv0 = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 0
  %v0 = load i32, ptr %pv0, align 4
  %v0b = shl i32 1, %v0
  %a0_bound = and i32 %bound_mask, %v0b
  %use_a0 = icmp ne i32 %a0_bound, 0
  br i1 %use_a0, label %mode.a0, label %chk.a1

mode.a0:
  %pe0 = getelementptr inbounds i32, ptr %env, i32 %v0
  %sym0 = load i32, ptr %pe0, align 4
  %fi_a0 = call i32 @ip_kb_arg0_bucket(ptr %kb, i32 %pid, i32 %sym0)
  %p_a0n = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 16
  %a0_next_arr = load ptr, ptr %p_a0n, align 8
  br label %iter.loop

chk.a1:
  %has_a1 = icmp sge i32 %arity, 2
  br i1 %has_a1, label %chk.a1.b, label %mode.scan

chk.a1.b:
  %pv1 = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 1
  %v1 = load i32, ptr %pv1, align 4
  %v1b = shl i32 1, %v1
  %a1_bound = and i32 %bound_mask, %v1b
  %use_a1 = icmp ne i32 %a1_bound, 0
  br i1 %use_a1, label %mode.a1, label %mode.scan

mode.a1:
  %pe1 = getelementptr inbounds i32, ptr %env, i32 %v1
  %sym1 = load i32, ptr %pe1, align 4
  %fi_a1 = call i32 @ip_kb_arg1_bucket(ptr %kb, i32 %pid, i32 %sym1)
  %p_a1n = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 18
  %a1_next_arr = load ptr, ptr %p_a1n, align 8
  br label %iter.loop

mode.scan:
  br label %iter.loop

iter.loop:
  ; mode: 0 = linear scan, 1 = chain via next_arr
  %mode = phi i32 [ 1, %mode.a0 ], [ 1, %mode.a1 ], [ 0, %mode.scan ], [ %mode, %iter.merge ]
  %next_arr = phi ptr [ %a0_next_arr, %mode.a0 ], [ %a1_next_arr, %mode.a1 ], [ null, %mode.scan ], [ %next_arr, %iter.merge ]
  %fi = phi i32 [ %fi_a0, %mode.a0 ], [ %fi_a1, %mode.a1 ], [ 0, %mode.scan ], [ %fi.next, %iter.merge ]
  %is_scan = icmp eq i32 %mode, 0
  %valid_scan = icmp slt i32 %fi, %fcnt
  %valid_chain = icmp sge i32 %fi, 0
  %valid = select i1 %is_scan, i1 %valid_scan, i1 %valid_chain
  br i1 %valid, label %match.fact, label %ret.false

match.fact:
  %fi64 = zext i32 %fi to i64
  %off = mul i64 %fi64, %ar64
  %fargs = getelementptr inbounds i32, ptr %facts, i64 %off
  ; Try unifying fargs[0..arity-1] with lit.vars[0..arity-1] in env
  br label %unify.loop

unify.loop:
  %uk = phi i32 [ 0, %match.fact ], [ %uk.next, %unify.step ]
  %cur_bmask = phi i32 [ %bound_mask, %match.fact ], [ %cur_bmask.next, %unify.step ]
  %uk_more = icmp slt i32 %uk, %arity
  br i1 %uk_more, label %unify.body, label %unify.ok

unify.body:
  %p_uv = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %uk
  %uv = load i32, ptr %p_uv, align 4
  %p_fa = getelementptr inbounds i32, ptr %fargs, i32 %uk
  %fa = load i32, ptr %p_fa, align 4
  %uvbit = shl i32 1, %uv
  %is_ub = and i32 %cur_bmask, %uvbit
  %already_b = icmp ne i32 %is_ub, 0
  %p_ue = getelementptr inbounds i32, ptr %env, i32 %uv
  br i1 %already_b, label %unify.check, label %unify.bind

unify.check:
  %ev = load i32, ptr %p_ue, align 4
  %ueq = icmp eq i32 %ev, %fa
  br i1 %ueq, label %unify.step.keep, label %iter.next

unify.step.keep:
  br label %unify.step

unify.bind:
  store i32 %fa, ptr %p_ue, align 4
  %nbm = or i32 %cur_bmask, %uvbit
  br label %unify.step

unify.step:
  %cur_bmask.next = phi i32 [ %cur_bmask, %unify.step.keep ], [ %nbm, %unify.bind ]
  %uk.next = add i32 %uk, 1
  br label %unify.loop

unify.ok:
  %ok_sub = call i1 @eval_body(ptr %kb, ptr %prog, ptr %clause, ptr %env, i32 %cur_bmask, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_sub, label %ret.true, label %iter.next

iter.next:
  %fi_scan_next = add i32 %fi, 1
  br i1 %is_scan, label %next.scan, label %next.chain

next.scan:
  br label %iter.merge

next.chain:
  %p_fn = getelementptr inbounds i32, ptr %next_arr, i32 %fi
  %fi_chain_next = load i32, ptr %p_fn, align 4
  br label %iter.merge

iter.merge:
  %fi.next = phi i32 [ %fi_scan_next, %next.scan ], [ %fi_chain_next, %next.chain ]
  br label %iter.loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Evaluate a PI / rule-defined body literal that has some unbound arguments by
; binding its head arguments from %env, running its rule body, and continuing
; the caller's %clause via @eval_body on each satisfying binding.
define internal i1 @eval_pi_lit(
    ptr %kb, ptr %prog, ptr %caller_clause, ptr %lit,
    ptr %caller_env, i32 %caller_bmask, i32 %caller_next_used,
    ptr %stack, i32 %depth, ptr %steps_left) {
entry:
  %too_deep = icmp sge i32 %depth, 12
  br i1 %too_deep, label %ret.false, label %setup

setup:
  %p_pid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_ar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %pid = load i32, ptr %p_pid, align 4
  %arity = load i32, ptr %p_ar, align 4
  %p_nr = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %nr = load i32, ptr %p_nr, align 4
  %p_cl = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %clauses = load ptr, ptr %p_cl, align 8
  %sub_env = alloca [16 x i32], align 4
  br label %rule.loop

rule.loop:
  %ri = phi i32 [ 0, %setup ], [ %ri.next, %rule.step ]
  %more = icmp slt i32 %ri, %nr
  br i1 %more, label %chk.rule, label %ret.false

chk.rule:
  %rc = getelementptr inbounds %IpClause, ptr %clauses, i32 %ri
  %p_hp = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 0, i32 0
  %hp = load i32, ptr %p_hp, align 4
  %match = icmp eq i32 %hp, %pid
  br i1 %match, label %bind.head, label %rule.step

bind.head:
  ; Bind sub_env from caller_env for all already-bound args of %lit
  br label %bh.loop

bh.loop:
  %k = phi i32 [ 0, %bind.head ], [ %k.next, %bh.step ]
  %sub_bm = phi i32 [ 0, %bind.head ], [ %sub_bm.next, %bh.step ]
  %kmore = icmp slt i32 %k, %arity
  br i1 %kmore, label %bh.body, label %bh.done

bh.body:
  %p_cv = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %k
  %cv = load i32, ptr %p_cv, align 4
  %cvb = shl i32 1, %cv
  %is_cb = and i32 %caller_bmask, %cvb
  %cb_flag = icmp ne i32 %is_cb, 0
  br i1 %cb_flag, label %bh.copy, label %bh.skip

bh.copy:
  %p_ce = getelementptr inbounds i32, ptr %caller_env, i32 %cv
  %cval = load i32, ptr %p_ce, align 4
  %p_hv = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 0, i32 2, i32 %k
  %hv = load i32, ptr %p_hv, align 4
  %hvb = shl i32 1, %hv
  %is_hb = and i32 %sub_bm, %hvb
  %hb_flag = icmp ne i32 %is_hb, 0
  %p_se = getelementptr inbounds [16 x i32], ptr %sub_env, i32 0, i32 %hv
  br i1 %hb_flag, label %bh.chk, label %bh.set

bh.chk:
  %sval = load i32, ptr %p_se, align 4
  %seq = icmp eq i32 %sval, %cval
  br i1 %seq, label %bh.skip, label %rule.step

bh.set:
  store i32 %cval, ptr %p_se, align 4
  %nbm = or i32 %sub_bm, %hvb
  br label %bh.step

bh.skip:
  br label %bh.step

bh.step:
  %sub_bm.next = phi i32 [ %nbm, %bh.set ], [ %sub_bm, %bh.skip ]
  %k.next = add i32 %k, 1
  br label %bh.loop

bh.done:
  ; Run sub-rule body with continuation back to caller_clause!
  %d1 = add i32 %depth, 1
  %ok = call i1 @eval_pi_body_cont(
      ptr %kb, ptr %prog, ptr %rc, ptr %sub_env, i32 %sub_bm, i32 0,
      ptr %caller_clause, ptr %lit, ptr %caller_env, i32 %caller_bmask, i32 %caller_next_used,
      ptr %stack, i32 %d1, ptr %steps_left)
  br i1 %ok, label %ret.true, label %rule.step

rule.step:
  %ri.next = add i32 %ri, 1
  br label %rule.loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Continuation helper for PI rule bodies (KB literals only inside PI sub-rule,
; then copies head vars back to caller_env and resumes @eval_body on caller_clause).
define internal i1 @eval_pi_body_cont(
    ptr %kb, ptr %prog, ptr %rc, ptr %sub_env, i32 %sub_bm, i32 %sub_used,
    ptr %caller_clause, ptr %caller_lit, ptr %caller_env, i32 %caller_bm, i32 %caller_next_used,
    ptr %stack, i32 %depth, ptr %steps_left) {
entry:
  %rem = load i32, ptr %steps_left, align 4
  %exhausted = icmp sle i32 %rem, 0
  br i1 %exhausted, label %ret.false, label %dec

dec:
  %rem1 = sub i32 %rem, 1
  store i32 %rem1, ptr %steps_left, align 4
  %lidx = call i32 @select_next_lit(ptr %kb, ptr %prog, ptr %rc, i32 %sub_used, i32 %sub_bm)
  %done_sub = icmp slt i32 %lidx, 0
  br i1 %done_sub, label %resume.caller, label %step.sub

resume.caller:
  ; Copy newly bound head vars from sub_env into caller_env
  %p_ar = getelementptr inbounds %IpLiteral, ptr %caller_lit, i32 0, i32 1
  %arity = load i32, ptr %p_ar, align 4
  br label %cp.loop

cp.loop:
  %k = phi i32 [ 0, %resume.caller ], [ %k.next, %cp.step ]
  %new_cbm = phi i32 [ %caller_bm, %resume.caller ], [ %new_cbm.next, %cp.step ]
  %kmore = icmp slt i32 %k, %arity
  br i1 %kmore, label %cp.body, label %cp.done

cp.body:
  %p_hv = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 0, i32 2, i32 %k
  %hv = load i32, ptr %p_hv, align 4
  %hvb = shl i32 1, %hv
  %hb = and i32 %sub_bm, %hvb
  %has_hv = icmp ne i32 %hb, 0
  br i1 %has_hv, label %cp.val, label %ret.false

cp.val:
  %p_se = getelementptr inbounds i32, ptr %sub_env, i32 %hv
  %val = load i32, ptr %p_se, align 4
  %p_cv = getelementptr inbounds %IpLiteral, ptr %caller_lit, i32 0, i32 2, i32 %k
  %cv = load i32, ptr %p_cv, align 4
  %cvb = shl i32 1, %cv
  %is_cb = and i32 %new_cbm, %cvb
  %cb_f = icmp ne i32 %is_cb, 0
  %p_ce = getelementptr inbounds i32, ptr %caller_env, i32 %cv
  br i1 %cb_f, label %cp.chk, label %cp.set

cp.chk:
  %cval = load i32, ptr %p_ce, align 4
  %ceq = icmp eq i32 %cval, %val
  br i1 %ceq, label %cp.keep, label %ret.false

cp.keep:
  br label %cp.step

cp.set:
  store i32 %val, ptr %p_ce, align 4
  %cbm1 = or i32 %new_cbm, %cvb
  br label %cp.step

cp.step:
  %new_cbm.next = phi i32 [ %new_cbm, %cp.keep ], [ %cbm1, %cp.set ]
  %k.next = add i32 %k, 1
  br label %cp.loop

cp.done:
  %ok_c = call i1 @eval_body(ptr %kb, ptr %prog, ptr %caller_clause, ptr %caller_env, i32 %new_cbm, i32 %caller_next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_c

step.sub:
  %lbit = shl i32 1, %lidx
  %next_used = or i32 %sub_used, %lbit
  %lit = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 3, i32 %lidx
  %p_pid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_lar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %pid = load i32, ptr %p_pid, align 4
  %larity = load i32, ptr %p_lar, align 4
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pid)
  %p_fc = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 8
  %fcnt = load i32, ptr %p_fc, align 4
  %no_f = icmp sle i32 %fcnt, 0
  br i1 %no_f, label %ret.false, label %sub.scan.init

sub.scan.init:
  %p_facts = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 10
  %facts = load ptr, ptr %p_facts, align 8
  %lar64 = zext i32 %larity to i64
  br label %sub.scan.loop

sub.scan.loop:
  %fi = phi i32 [ 0, %sub.scan.init ], [ %fi.next, %sub.scan.next ]
  %fmore = icmp slt i32 %fi, %fcnt
  br i1 %fmore, label %sub.match, label %ret.false

sub.match:
  %fi64 = zext i32 %fi to i64
  %off = mul i64 %fi64, %lar64
  %fargs = getelementptr inbounds i32, ptr %facts, i64 %off
  br label %su.loop

su.loop:
  %uk = phi i32 [ 0, %sub.match ], [ %uk.next, %su.step ]
  %bm = phi i32 [ %sub_bm, %sub.match ], [ %bm.next, %su.step ]
  %umore = icmp slt i32 %uk, %larity
  br i1 %umore, label %su.body, label %su.ok

su.body:
  %p_uv = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %uk
  %uv = load i32, ptr %p_uv, align 4
  %p_fa = getelementptr inbounds i32, ptr %fargs, i32 %uk
  %fa = load i32, ptr %p_fa, align 4
  %uvb = shl i32 1, %uv
  %is_ub = and i32 %bm, %uvb
  %ab = icmp ne i32 %is_ub, 0
  %p_ue = getelementptr inbounds i32, ptr %sub_env, i32 %uv
  br i1 %ab, label %su.chk, label %su.bind

su.chk:
  %ev = load i32, ptr %p_ue, align 4
  %eq = icmp eq i32 %ev, %fa
  br i1 %eq, label %su.keep, label %sub.scan.next

su.keep:
  br label %su.step

su.bind:
  store i32 %fa, ptr %p_ue, align 4
  %nbm2 = or i32 %bm, %uvb
  br label %su.step

su.step:
  %bm.next = phi i32 [ %bm, %su.keep ], [ %nbm2, %su.bind ]
  %uk.next = add i32 %uk, 1
  br label %su.loop

su.ok:
  %ok_rec = call i1 @eval_pi_body_cont(
      ptr %kb, ptr %prog, ptr %rc, ptr %sub_env, i32 %bm, i32 %next_used,
      ptr %caller_clause, ptr %caller_lit, ptr %caller_env, i32 %caller_bm, i32 %caller_next_used,
      ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_rec, label %ret.true, label %sub.scan.next

sub.scan.next:
  %fi.next = add i32 %fi, 1
  br label %sub.scan.loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Evaluate a ground goal `pred_id(args[0..arity-1])` against %prog + %kb.
define internal i1 @eval_ground_goal(
    ptr %kb, ptr %prog, i32 %pred_id, i32 %arity, ptr %args,
    ptr %stack, i32 %depth, ptr %steps_left) {
entry:
  %too_deep = icmp sge i32 %depth, 128
  br i1 %too_deep, label %ret.false, label %chk.cycle

chk.cycle:
  %cyc = call i1 @callstack_contains(ptr %stack, i32 %depth, i32 %pred_id, i32 %arity, ptr %args)
  br i1 %cyc, label %ret.false, label %push.frame

push.frame:
  %frame = getelementptr inbounds %IpCallFrame, ptr %stack, i32 %depth
  %f0 = getelementptr inbounds %IpCallFrame, ptr %frame, i32 0, i32 0
  %f1 = getelementptr inbounds %IpCallFrame, ptr %frame, i32 0, i32 1
  store i32 %pred_id, ptr %f0, align 4
  store i32 %arity, ptr %f1, align 4
  br label %cp.fargs

cp.fargs:
  %fk = phi i32 [ 0, %push.frame ], [ %fk.next, %cp.fargs.step ]
  %fmore = icmp slt i32 %fk, %arity
  br i1 %fmore, label %cp.fargs.step, label %try.rules

cp.fargs.step:
  %psrc = getelementptr inbounds i32, ptr %args, i32 %fk
  %pdst = getelementptr inbounds %IpCallFrame, ptr %frame, i32 0, i32 2, i32 %fk
  %fv = load i32, ptr %psrc, align 4
  store i32 %fv, ptr %pdst, align 4
  %fk.next = add i32 %fk, 1
  br label %cp.fargs

try.rules:
  %d1 = add i32 %depth, 1
  %p_nr = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %nr = load i32, ptr %p_nr, align 4
  %p_cl = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %clauses = load ptr, ptr %p_cl, align 8
  %env = alloca [16 x i32], align 4
  br label %rule.loop

rule.loop:
  %ri = phi i32 [ 0, %try.rules ], [ %ri.next, %rule.step ]
  %rmore = icmp slt i32 %ri, %nr
  br i1 %rmore, label %chk.head, label %ret.false

chk.head:
  %cl = getelementptr inbounds %IpClause, ptr %clauses, i32 %ri
  %p_hp = getelementptr inbounds %IpClause, ptr %cl, i32 0, i32 0, i32 0
  %hp = load i32, ptr %p_hp, align 4
  %peq = icmp eq i32 %hp, %pred_id
  br i1 %peq, label %bind.head, label %rule.step

bind.head:
  ; Unify head variables with ground %args
  br label %bh.loop

bh.loop:
  %k = phi i32 [ 0, %bind.head ], [ %k.next, %bh.step ]
  %bm = phi i32 [ 0, %bind.head ], [ %bm.next, %bh.step ]
  %kmore = icmp slt i32 %k, %arity
  br i1 %kmore, label %bh.body, label %eval.cl

bh.body:
  %p_hv = getelementptr inbounds %IpClause, ptr %cl, i32 0, i32 0, i32 2, i32 %k
  %hv = load i32, ptr %p_hv, align 4
  %p_ga = getelementptr inbounds i32, ptr %args, i32 %k
  %ga = load i32, ptr %p_ga, align 4
  %hv_const = icmp slt i32 %hv, 0
  br i1 %hv_const, label %bh.const, label %bh.var

bh.const:
  %hc0 = sub i32 0, %hv
  %hc = sub i32 %hc0, 1
  %hc_eq = icmp eq i32 %hc, %ga
  br i1 %hc_eq, label %bh.keep, label %rule.step

bh.var:
  %hvb = shl i32 1, %hv
  %is_b = and i32 %bm, %hvb
  %bf = icmp ne i32 %is_b, 0
  %p_e = getelementptr inbounds [16 x i32], ptr %env, i32 0, i32 %hv
  br i1 %bf, label %bh.chk, label %bh.set

bh.chk:
  %ev = load i32, ptr %p_e, align 4
  %eq = icmp eq i32 %ev, %ga
  br i1 %eq, label %bh.keep, label %rule.step

bh.keep:
  br label %bh.step

bh.set:
  store i32 %ga, ptr %p_e, align 4
  %nbm = or i32 %bm, %hvb
  br label %bh.step

bh.step:
  %bm.next = phi i32 [ %bm, %bh.keep ], [ %nbm, %bh.set ]
  %k.next = add i32 %k, 1
  br label %bh.loop

eval.cl:
  %p_cnb_g = getelementptr inbounds %IpClause, ptr %cl, i32 0, i32 1
  %cnb_g = load i32, ptr %p_cnb_g, align 4
  br label %cut.scan

cut.scan:
  %ci = phi i32 [ 0, %eval.cl ], [ %ci.next, %cut.step ]
  %cm = icmp slt i32 %ci, %cnb_g
  br i1 %cm, label %cut.chk, label %eval.cl.normal

cut.chk:
  %p_cp = getelementptr inbounds %IpClause, ptr %cl, i32 0, i32 3, i32 %ci, i32 0
  %cp = load i32, ptr %p_cp, align 4
  %is_ct = icmp eq i32 %cp, -1
  br i1 %is_ct, label %eval.cl.cut, label %cut.step

cut.step:
  %ci.next = add i32 %ci, 1
  br label %cut.scan

eval.cl.cut:
  %all_b_sh = shl i32 1, %cnb_g
  %all_b_m = sub i32 %all_b_sh, 1
  %pre_sh = shl i32 1, %ci
  %pre_m = sub i32 %pre_sh, 1
  %hide_suf = xor i32 %all_b_m, %pre_m
  %ok_pre = call i1 @eval_body(ptr %kb, ptr %prog, ptr %cl, ptr %env, i32 %bm, i32 %hide_suf, ptr %stack, i32 %d1, ptr %steps_left)
  br i1 %ok_pre, label %cut.commit, label %rule.step

cut.commit:
  %ok_full = call i1 @eval_body(ptr %kb, ptr %prog, ptr %cl, ptr %env, i32 %bm, i32 0, ptr %stack, i32 %d1, ptr %steps_left)
  ret i1 %ok_full

eval.cl.normal:
  %ok = call i1 @eval_body(ptr %kb, ptr %prog, ptr %cl, ptr %env, i32 %bm, i32 0, ptr %stack, i32 %d1, ptr %steps_left)
  br i1 %ok, label %ret.true, label %rule.step

rule.step:
  %ri.next = add i32 %ri, 1
  br label %rule.loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Functional/recursive output evaluator: evaluates %pid(%in_args) with %in_bmask
; (some args may be unbound outputs!) across rules in %prog, supporting builtins,
; recursive calls, and ground KB facts. Writes all bound args to %out_args and returns true.
define internal i1 @eval_func_body(
    ptr %kb, ptr %prog, ptr %rc, ptr %env, i32 %bm, i32 %used,
    ptr %stack, i32 %depth, ptr %steps_left) {
entry:
  %st = load i32, ptr %steps_left, align 4
  %no_st = icmp sle i32 %st, 0
  br i1 %no_st, label %ret.false, label %dec.st

dec.st:
  %st1 = sub i32 %st, 1
  store i32 %st1, ptr %steps_left, align 4
  %lidx = call i32 @select_next_lit(ptr %kb, ptr %prog, ptr %rc, i32 %used, i32 %bm)
  %done = icmp slt i32 %lidx, 0
  br i1 %done, label %chk.head.bound, label %step

chk.head.bound:
  %p_har = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 0, i32 1
  %har = load i32, ptr %p_har, align 4
  br label %chb.loop

chb.loop:
  %chk_i = phi i32 [ 0, %chk.head.bound ], [ %chk_i.next, %chb.step ]
  %chk_more = icmp slt i32 %chk_i, %har
  br i1 %chk_more, label %chb.body, label %ret.true

chb.body:
  %p_chb_v = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 0, i32 2, i32 %chk_i
  %chb_v = load i32, ptr %p_chb_v, align 4
  %chb_bit = shl i32 1, %chb_v
  %chb_isb = and i32 %bm, %chb_bit
  %chb_ok = icmp ne i32 %chb_isb, 0
  br i1 %chb_ok, label %chb.step, label %ret.false

chb.step:
  %chk_i.next = add i32 %chk_i, 1
  br label %chb.loop

step:
  %lbit = shl i32 1, %lidx
  %next_used = or i32 %used, %lbit
  %lit = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 3, i32 %lidx
  %p_pid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_ar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %pid = load i32, ptr %p_pid, align 4
  %ar = load i32, ptr %p_ar, align 4

  ; Gather bound args and lit_bmask
  %gargs = alloca [8 x i32], align 4
  br label %ga.loop

ga.loop:
  %gk = phi i32 [ 0, %step ], [ %gk.next, %ga.step ]
  %lbm = phi i32 [ 0, %step ], [ %lbm.next, %ga.step ]
  %all_b = phi i1 [ true, %step ], [ %all_b.next, %ga.step ]
  %gmore = icmp slt i32 %gk, %ar
  br i1 %gmore, label %ga.body, label %ga.done

ga.body:
  %p_gv = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %gk
  %gv = load i32, ptr %p_gv, align 4
  %gvb = shl i32 1, %gv
  %gisb = and i32 %bm, %gvb
  %gbf = icmp ne i32 %gisb, 0
  %all_b.next = and i1 %all_b, %gbf
  %gkb = shl i32 1, %gk
  %lbm1 = or i32 %lbm, %gkb
  %lbm.next = select i1 %gbf, i32 %lbm1, i32 %lbm
  br i1 %gbf, label %ga.ld, label %ga.step

ga.ld:
  %p_ge = getelementptr inbounds i32, ptr %env, i32 %gv
  %gval = load i32, ptr %p_ge, align 4
  %p_ga = getelementptr inbounds [8 x i32], ptr %gargs, i32 0, i32 %gk
  store i32 %gval, ptr %p_ga, align 4
  br label %ga.step

ga.step:
  %gk.next = add i32 %gk, 1
  br label %ga.loop

ga.done:
  %is_rule = call i1 @prog_defines_pred(ptr %prog, i32 %pid)
  br i1 %is_rule, label %do.rec, label %chk.bi

do.rec:
  %sub_out = alloca [8 x i32], align 4
  %ok_r = call i1 @eval_func_pred(ptr %kb, ptr %prog, i32 %pid, i32 %ar, ptr %gargs, i32 %lbm, ptr %sub_out, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_r, label %rec.bind.init, label %ret.false

rec.bind.init:
  br label %rec.bind.loop

rec.bind.loop:
  %rk = phi i32 [ 0, %rec.bind.init ], [ %rk.next, %rec.bind.step ]
  %rbm = phi i32 [ %bm, %rec.bind.init ], [ %rbm.next, %rec.bind.step ]
  %rmore = icmp slt i32 %rk, %ar
  br i1 %rmore, label %rec.bind.body, label %rec.cont

rec.bind.body:
  %p_rv = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %rk
  %rv = load i32, ptr %p_rv, align 4
  %rvb = shl i32 1, %rv
  %p_sv = getelementptr inbounds [8 x i32], ptr %sub_out, i32 0, i32 %rk
  %sv = load i32, ptr %p_sv, align 4
  %p_re = getelementptr inbounds i32, ptr %env, i32 %rv
  store i32 %sv, ptr %p_re, align 4
  %rbm.next = or i32 %rbm, %rvb
  br label %rec.bind.step

rec.bind.step:
  %rk.next = add i32 %rk, 1
  br label %rec.bind.loop

rec.cont:
  %ok_rc = call i1 @eval_func_body(ptr %kb, ptr %prog, ptr %rc, ptr %env, i32 %rbm, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_rc

chk.bi:
  %bkind = call i32 @ip_builtin_kind(ptr %kb, i32 %pid)
  %is_bi = icmp ne i32 %bkind, 0
  br i1 %is_bi, label %do.bi, label %do.kb

do.bi:
  %out_sym = alloca i32, align 4
  %bhit = call i32 @ip_builtin_eval(ptr %kb, i32 %bkind, ptr %gargs, i32 %lbm, i32 0, ptr %out_sym)
  %bok = icmp ne i32 %bhit, 0
  br i1 %bok, label %bi.bind, label %ret.false

bi.bind:
  %out_idx = sub i32 %ar, 1
  %p_ov = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %out_idx
  %ov = load i32, ptr %p_ov, align 4
  %ovb = shl i32 1, %ov
  %ov_isb = and i32 %bm, %ovb
  %ov_bound = icmp ne i32 %ov_isb, 0
  br i1 %ov_bound, label %bi.cont.same, label %bi.cont.set

bi.cont.set:
  %osv = load i32, ptr %out_sym, align 4
  %p_oe = getelementptr inbounds i32, ptr %env, i32 %ov
  store i32 %osv, ptr %p_oe, align 4
  %nbm_b = or i32 %bm, %ovb
  %ok_b1 = call i1 @eval_func_body(ptr %kb, ptr %prog, ptr %rc, ptr %env, i32 %nbm_b, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_b1

bi.cont.same:
  %ok_b0 = call i1 @eval_func_body(ptr %kb, ptr %prog, ptr %rc, ptr %env, i32 %bm, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_b0

do.kb:
  br i1 %all_b, label %kb.chk, label %kb.try.unary

kb.try.unary:
  ; Support unbound unary KB facts (e.g. empty([])) and binary arg0-bound KB facts (e.g. mother(a, V2) in nested PI!)
  %is_u_kb = icmp eq i32 %ar, 1
  br i1 %is_u_kb, label %kb.u.init, label %kb.try.bin

kb.try.bin:
  %is_b_kb = icmp eq i32 %ar, 2
  %b_a0_b = icmp eq i32 %lbm, 1
  %can_bin = and i1 %is_b_kb, %b_a0_b
  br i1 %can_bin, label %kb.b.init, label %ret.false

kb.b.init:
  %pinfo_b = call ptr @ip_kb_pred_info(ptr %kb, i32 %pid)
  %p_fa_b = getelementptr inbounds %IpPredInfo, ptr %pinfo_b, i32 0, i32 10
  %p_an_b = getelementptr inbounds %IpPredInfo, ptr %pinfo_b, i32 0, i32 16
  %fa_b = load ptr, ptr %p_fa_b, align 8
  %an_b = load ptr, ptr %p_an_b, align 8
  %ga0_b = load i32, ptr %gargs, align 4
  %fidx0_b = call i32 @ip_kb_arg0_bucket(ptr %kb, i32 %pid, i32 %ga0_b)
  %p_bv1_f = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 1
  %bv1_f = load i32, ptr %p_bv1_f, align 4
  %bv1_bit = shl i32 1, %bv1_f
  %nbm_b2 = or i32 %bm, %bv1_bit
  %p_be1 = getelementptr inbounds i32, ptr %env, i32 %bv1_f
  br label %kb.b.loop

kb.b.loop:
  %bfi = phi i32 [ %fidx0_b, %kb.b.init ], [ %bfi.next, %kb.b.step ]
  %bhas = icmp sge i32 %bfi, 0
  br i1 %bhas, label %kb.b.chk, label %ret.false

kb.b.chk:
  %boff = shl i32 %bfi, 1
  %p_bf0 = getelementptr inbounds i32, ptr %fa_b, i32 %boff
  %bf0 = load i32, ptr %p_bf0, align 4
  %bm0 = icmp eq i32 %bf0, %ga0_b
  br i1 %bm0, label %kb.b.try, label %kb.b.step

kb.b.try:
  %boff1 = or i32 %boff, 1
  %p_bf1 = getelementptr inbounds i32, ptr %fa_b, i32 %boff1
  %bf1 = load i32, ptr %p_bf1, align 4
  store i32 %bf1, ptr %p_be1, align 4
  %ok_b2 = call i1 @eval_func_body(ptr %kb, ptr %prog, ptr %rc, ptr %env, i32 %nbm_b2, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_b2, label %ret.true, label %kb.b.step

kb.b.step:
  %p_bn = getelementptr inbounds i32, ptr %an_b, i32 %bfi
  %bfi.next = load i32, ptr %p_bn, align 4
  br label %kb.b.loop

kb.u.init:
  %pinfo_u = call ptr @ip_kb_pred_info(ptr %kb, i32 %pid)
  %p_fc_u = getelementptr inbounds %IpPredInfo, ptr %pinfo_u, i32 0, i32 8
  %p_fa_u = getelementptr inbounds %IpPredInfo, ptr %pinfo_u, i32 0, i32 10
  %fc_u = load i32, ptr %p_fc_u, align 4
  %fa_u = load ptr, ptr %p_fa_u, align 8
  %p_uv0 = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 0
  %uv0 = load i32, ptr %p_uv0, align 4
  %uv0_b = shl i32 1, %uv0
  %nbm_u = or i32 %bm, %uv0_b
  %p_ue0 = getelementptr inbounds i32, ptr %env, i32 %uv0
  br label %kb.u.loop

kb.u.loop:
  %ui = phi i32 [ 0, %kb.u.init ], [ %ui.next, %kb.u.step ]
  %umore = icmp slt i32 %ui, %fc_u
  br i1 %umore, label %kb.u.try, label %ret.false

kb.u.try:
  %p_uf = getelementptr inbounds i32, ptr %fa_u, i32 %ui
  %uf_val = load i32, ptr %p_uf, align 4
  store i32 %uf_val, ptr %p_ue0, align 4
  %ok_u = call i1 @eval_func_body(ptr %kb, ptr %prog, ptr %rc, ptr %env, i32 %nbm_u, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  br i1 %ok_u, label %ret.true, label %kb.u.step

kb.u.step:
  %ui.next = add i32 %ui, 1
  br label %kb.u.loop

kb.chk:
  %hf = call i1 @ip_kb_has_fact(ptr %kb, i32 %pid, ptr %gargs)
  br i1 %hf, label %kb.cont, label %ret.false

kb.cont:
  %ok_k = call i1 @eval_func_body(ptr %kb, ptr %prog, ptr %rc, ptr %env, i32 %bm, i32 %next_used, ptr %stack, i32 %depth, ptr %steps_left)
  ret i1 %ok_k

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

define internal i1 @eval_func_pred(
    ptr %kb, ptr %prog, i32 %pred_id, i32 %arity,
    ptr %in_args, i32 %in_bmask, ptr %out_args,
    ptr %stack, i32 %depth, ptr %steps_left) {
entry:
  %too_deep = icmp sge i32 %depth, 64
  %no_in = icmp eq i32 %in_bmask, 0
  %stop_fn = or i1 %too_deep, %no_in
  br i1 %stop_fn, label %ret.false, label %chk.cyc

chk.cyc:
  ; Build normalized frame key: args[k] = in_args[k] if bound else -1, then check cycle against stack[0..depth-1]
  %ckey = alloca [8 x i32], align 4
  br label %ckey.loop

ckey.loop:
  %ck_i = phi i32 [ 0, %chk.cyc ], [ %ck_i.next, %ckey.step ]
  %ck_more = icmp slt i32 %ck_i, %arity
  br i1 %ck_more, label %ckey.body, label %cyc.loop

ckey.body:
  %ck_bit = shl i32 1, %ck_i
  %ck_isb = and i32 %in_bmask, %ck_bit
  %ck_has = icmp ne i32 %ck_isb, 0
  br i1 %ck_has, label %ckey.ld, label %ckey.neg

ckey.ld:
  %p_ck_ia = getelementptr inbounds i32, ptr %in_args, i32 %ck_i
  %ck_v = load i32, ptr %p_ck_ia, align 4
  br label %ckey.step

ckey.neg:
  br label %ckey.step

ckey.step:
  %ck_val = phi i32 [ %ck_v, %ckey.ld ], [ -1, %ckey.neg ]
  %p_ck_dst = getelementptr inbounds [8 x i32], ptr %ckey, i32 0, i32 %ck_i
  store i32 %ck_val, ptr %p_ck_dst, align 4
  %ck_i.next = add i32 %ck_i, 1
  br label %ckey.loop

cyc.loop:
  %ci = phi i32 [ 0, %ckey.loop ], [ %ci.next, %cyc.step ]
  %cyc_more = icmp slt i32 %ci, %depth
  br i1 %cyc_more, label %cyc.chk, label %cyc.push

cyc.chk:
  %cfr = getelementptr inbounds %IpCallFrame, ptr %stack, i32 %ci
  %cf_p = getelementptr inbounds %IpCallFrame, ptr %cfr, i32 0, i32 0
  %cf_ar = getelementptr inbounds %IpCallFrame, ptr %cfr, i32 0, i32 1
  %cfp_v = load i32, ptr %cf_p, align 4
  %cfar_v = load i32, ptr %cf_ar, align 4
  %mp_c = icmp eq i32 %cfp_v, %pred_id
  %mar_c = icmp eq i32 %cfar_v, %arity
  %mhdr = and i1 %mp_c, %mar_c
  br i1 %mhdr, label %cyc.args.loop, label %cyc.step

cyc.args.loop:
  %cak = phi i32 [ 0, %cyc.chk ], [ %cak.next, %cyc.args.step ]
  %cak_more = icmp slt i32 %cak, %arity
  br i1 %cak_more, label %cyc.args.cmp, label %ret.false

cyc.args.cmp:
  %p_ca_f = getelementptr inbounds %IpCallFrame, ptr %cfr, i32 0, i32 2, i32 %cak
  %p_ca_k = getelementptr inbounds [8 x i32], ptr %ckey, i32 0, i32 %cak
  %ca_fv = load i32, ptr %p_ca_f, align 4
  %ca_kv = load i32, ptr %p_ca_k, align 4
  %ca_eq = icmp eq i32 %ca_fv, %ca_kv
  br i1 %ca_eq, label %cyc.args.step, label %cyc.step

cyc.args.step:
  %cak.next = add i32 %cak, 1
  br label %cyc.args.loop

cyc.step:
  %ci.next = add i32 %ci, 1
  br label %cyc.loop

cyc.push:
  %nfr = getelementptr inbounds %IpCallFrame, ptr %stack, i32 %depth
  %nf0 = getelementptr inbounds %IpCallFrame, ptr %nfr, i32 0, i32 0
  %nf1 = getelementptr inbounds %IpCallFrame, ptr %nfr, i32 0, i32 1
  store i32 %pred_id, ptr %nf0, align 4
  store i32 %arity, ptr %nf1, align 4
  br label %cpush.loop

cpush.loop:
  %cpk = phi i32 [ 0, %cyc.push ], [ %cpk.next, %cpush.step ]
  %cpk_m = icmp slt i32 %cpk, %arity
  br i1 %cpk_m, label %cpush.step, label %init

cpush.step:
  %p_cp_s = getelementptr inbounds [8 x i32], ptr %ckey, i32 0, i32 %cpk
  %p_cp_d = getelementptr inbounds %IpCallFrame, ptr %nfr, i32 0, i32 2, i32 %cpk
  %cp_v = load i32, ptr %p_cp_s, align 4
  store i32 %cp_v, ptr %p_cp_d, align 4
  %cpk.next = add i32 %cpk, 1
  br label %cpush.loop

init:
  %next_depth = add i32 %depth, 1
  %p_nr = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %nr = load i32, ptr %p_nr, align 4
  %p_cls = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %clauses = load ptr, ptr %p_cls, align 8
  %sub_env = alloca [16 x i32], align 4
  br label %r.loop

r.loop:
  %ri = phi i32 [ 0, %init ], [ %ri.next, %r.step ]
  %more = icmp slt i32 %ri, %nr
  br i1 %more, label %r.body, label %ret.false

r.body:
  %rc = getelementptr inbounds %IpClause, ptr %clauses, i32 %ri
  %p_hpid = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 0, i32 0
  %hpid = load i32, ptr %p_hpid, align 4
  %match_p = icmp eq i32 %hpid, %pred_id
  br i1 %match_p, label %bind.head, label %r.step

bind.head:
  br label %bh.loop

bh.loop:
  %k = phi i32 [ 0, %bind.head ], [ %k.next, %bh.step ]
  %sbm = phi i32 [ 0, %bind.head ], [ %sbm.next, %bh.step ]
  %kmore = icmp slt i32 %k, %arity
  br i1 %kmore, label %bh.body, label %run.sub

bh.body:
  %kb_bit = shl i32 1, %k
  %k_isb = and i32 %in_bmask, %kb_bit
  %has_k = icmp ne i32 %k_isb, 0
  br i1 %has_k, label %bh.set, label %bh.skip

bh.set:
  %p_hv = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 0, i32 2, i32 %k
  %hv = load i32, ptr %p_hv, align 4
  %p_ia = getelementptr inbounds i32, ptr %in_args, i32 %k
  %iav = load i32, ptr %p_ia, align 4
  %p_se = getelementptr inbounds [16 x i32], ptr %sub_env, i32 0, i32 %hv
  store i32 %iav, ptr %p_se, align 4
  %hvb = shl i32 1, %hv
  %sbm1 = or i32 %sbm, %hvb
  br label %bh.step

bh.skip:
  br label %bh.step

bh.step:
  %sbm.next = phi i32 [ %sbm1, %bh.set ], [ %sbm, %bh.skip ]
  %k.next = add i32 %k, 1
  br label %bh.loop

run.sub:
  %ok = call i1 @eval_func_body(ptr %kb, ptr %prog, ptr %rc, ptr %sub_env, i32 %sbm, i32 0, ptr %stack, i32 %next_depth, ptr %steps_left)
  br i1 %ok, label %copy.out, label %r.step

copy.out:
  br label %co.loop

co.loop:
  %ck = phi i32 [ 0, %copy.out ], [ %ck.next, %co.step ]
  %cmore = icmp slt i32 %ck, %arity
  br i1 %cmore, label %co.step, label %ret.true

co.step:
  %p_chv = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 0, i32 2, i32 %ck
  %chv = load i32, ptr %p_chv, align 4
  %p_cse = getelementptr inbounds [16 x i32], ptr %sub_env, i32 0, i32 %chv
  %cval = load i32, ptr %p_cse, align 4
  %p_oa = getelementptr inbounds i32, ptr %out_args, i32 %ck
  store i32 %cval, ptr %p_oa, align 4
  %ck.next = add i32 %ck, 1
  br label %co.loop

r.step:
  %ri.next = add i32 %ri, 1
  br label %r.loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Public: Test a single ground example against %prog + %kb.
define i1 @ip_tester_entails(ptr %kb, ptr %prog, i32 %pred_id, i32 %arity, ptr %args) {
entry:
  %stack = alloca [128 x %IpCallFrame], align 4
  %steps = alloca i32, align 4
  store i32 4096, ptr %steps, align 4
  %res = call i1 @eval_ground_goal(ptr %kb, ptr %prog, i32 %pred_id, i32 %arity, ptr %args, ptr %stack, i32 0, ptr %steps)
  ret i1 %res
}

; Public: Test %prog against all positive and negative examples in %kb.
; If %stop_on_neg is true, early-exits on first fp and skips negs if tp == 0.
; If %require_all_pos is true, early-exits on the first uncovered positive example!
define void @ip_tester_test_prog_ex(ptr %kb, ptr %prog, ptr %out_res, i1 %stop_on_neg, i1 %require_all_pos, i1 %noisy_prune) {
entry:
  %p_hpid = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 7
  %p_har = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 8
  %hpid = load i32, ptr %p_hpid, align 4
  %har = load i32, ptr %p_har, align 4
  %har64 = zext i32 %har to i64

  %p_npos = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 10
  %p_nneg = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 13
  %npos = load i32, ptr %p_npos, align 4
  %nneg = load i32, ptr %p_nneg, align 4

  %p_pos_args = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 9
  %p_neg_args = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 12
  %pos_args = load ptr, ptr %p_pos_args, align 8
  %neg_args = load ptr, ptr %p_neg_args, align 8

  %p_pbs = getelementptr inbounds %IpTestResult, ptr %out_res, i32 0, i32 6
  %p_nbs = getelementptr inbounds %IpTestResult, ptr %out_res, i32 0, i32 7
  %pbs = load ptr, ptr %p_pbs, align 8
  %nbs = load ptr, ptr %p_nbs, align 8

  %has_pbs = icmp ne ptr %pbs, null
  br i1 %has_pbs, label %clr.pbs, label %chk.nbs

clr.pbs:
  %pnw = call i32 @ip_bitset_words(i32 %npos)
  call void @ip_bitset_clear(ptr %pbs, i32 %pnw)
  br label %chk.nbs

chk.nbs:
  %has_nbs = icmp ne ptr %nbs, null
  br i1 %has_nbs, label %clr.nbs, label %probe.check

clr.nbs:
  %nnw = call i32 @ip_bitset_words(i32 %nneg)
  call void @ip_bitset_clear(ptr %nbs, i32 %nnw)
  br label %probe.check

; Fast 3-point positive probe when require_all_pos == true (checks last and middle pos first!)
probe.check:
  %use_probe0 = icmp sge i32 %npos, 4
  %use_probe = and i1 %require_all_pos, %use_probe0
  br i1 %use_probe, label %probe.last, label %pos.loop.entry

probe.last:
  %last_i = sub i32 %npos, 1
  %last64 = zext i32 %last_i to i64
  %last_off = mul i64 %last64, %har64
  %last_args = getelementptr inbounds i32, ptr %pos_args, i64 %last_off
  %ok_last = call i1 @ip_tester_entails(ptr %kb, ptr %prog, i32 %hpid, i32 %har, ptr %last_args)
  br i1 %ok_last, label %probe.mid, label %finish.miss_pos

probe.mid:
  %mid_i = lshr i32 %npos, 1
  %mid64 = zext i32 %mid_i to i64
  %mid_off = mul i64 %mid64, %har64
  %mid_args = getelementptr inbounds i32, ptr %pos_args, i64 %mid_off
  %ok_mid = call i1 @ip_tester_entails(ptr %kb, ptr %prog, i32 %hpid, i32 %har, ptr %mid_args)
  br i1 %ok_mid, label %pos.loop.entry, label %finish.miss_pos

pos.loop.entry:
  br label %pos.loop

; Test positive examples
pos.loop:
  %pi = phi i32 [ 0, %pos.loop.entry ], [ %pi.next, %pos.step ]
  %tp = phi i32 [ 0, %pos.loop.entry ], [ %tp.next, %pos.step ]
  %pmore = icmp slt i32 %pi, %npos
  br i1 %pmore, label %pos.body, label %neg.loop.init

pos.body:
  %pi64 = zext i32 %pi to i64
  %poff = mul i64 %pi64, %har64
  %pargs = getelementptr inbounds i32, ptr %pos_args, i64 %poff
  %pok = call i1 @ip_tester_entails(ptr %kb, ptr %prog, i32 %hpid, i32 %har, ptr %pargs)
  br i1 %pok, label %pos.hit, label %pos.miss

pos.hit:
  %tp1 = add i32 %tp, 1
  br i1 %has_pbs, label %pos.setbit, label %pos.step

pos.setbit:
  call void @ip_bitset_set(ptr %pbs, i32 %pi)
  br label %pos.step

pos.miss:
  br i1 %require_all_pos, label %finish.miss_pos, label %pos.step

finish.miss_pos:
  br label %finish

pos.step:
  %tp.next = phi i32 [ %tp1, %pos.hit ], [ %tp1, %pos.setbit ], [ %tp, %pos.miss ]
  %pi.next = add i32 %pi, 1
  br label %pos.loop

; Test negative examples:
; - Skip completely if (stop_on_neg && tp == 0) OR (noisy_prune && tp <= prog_size)!
neg.loop.init:
  %p_sz0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 2
  %psz0 = load i32, ptr %p_sz0, align 4
  %tp_is_zero = icmp eq i32 %tp, 0
  %skip_nl = and i1 %stop_on_neg, %tp_is_zero
  %tp_le_sz = icmp sle i32 %tp, %psz0
  %skip_ny = and i1 %noisy_prune, %tp_le_sz
  %skip_negs = or i1 %skip_nl, %skip_ny
  %ny_fp_lim = sub i32 %tp, %psz0
  br i1 %skip_negs, label %finish.skip, label %neg.loop

finish.skip:
  br label %finish

neg.loop:
  %ni = phi i32 [ 0, %neg.loop.init ], [ %ni.next, %neg.step ]
  %fp = phi i32 [ 0, %neg.loop.init ], [ %fp.next, %neg.step ]
  %nmore = icmp slt i32 %ni, %nneg
  br i1 %nmore, label %neg.body, label %finish

neg.body:
  %ni64 = zext i32 %ni to i64
  %noff = mul i64 %ni64, %har64
  %nargs = getelementptr inbounds i32, ptr %neg_args, i64 %noff
  %nok = call i1 @ip_tester_entails(ptr %kb, ptr %prog, i32 %hpid, i32 %har, ptr %nargs)
  br i1 %nok, label %neg.hit, label %neg.miss

neg.hit:
  %fp1 = add i32 %fp, 1
  br i1 %has_nbs, label %neg.setbit, label %neg.chk.stop

neg.setbit:
  call void @ip_bitset_set(ptr %nbs, i32 %ni)
  br label %neg.chk.stop

neg.chk.stop:
  %ny_hit_lim = icmp sge i32 %fp1, %ny_fp_lim
  %ny_early = and i1 %noisy_prune, %ny_hit_lim
  %do_early = or i1 %stop_on_neg, %ny_early
  br i1 %do_early, label %finish.early, label %neg.step

neg.miss:
  br label %neg.step

neg.step:
  %fp.next = phi i32 [ %fp1, %neg.chk.stop ], [ %fp, %neg.miss ]
  %ni.next = add i32 %ni, 1
  br label %neg.loop

finish.early:
  br label %finish

finish:
  %final_tp = phi i32 [ %tp, %neg.loop ], [ %tp, %finish.early ], [ %tp, %finish.skip ], [ 0, %finish.miss_pos ]
  %final_fp = phi i32 [ %fp, %neg.loop ], [ %fp1, %finish.early ], [ 0, %finish.skip ], [ 0, %finish.miss_pos ]
  %fn = sub i32 %npos, %final_tp
  %tn = sub i32 %nneg, %final_fp
  %incons_b = icmp sgt i32 %final_fp, 0
  %incons = zext i1 %incons_b to i32
  %p_sz = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 2
  %psz = load i32, ptr %p_sz, align 4
  %fn_fp = add i32 %fn, %final_fp
  %mdl = add i32 %psz, %fn_fp

  %r0 = getelementptr inbounds %IpTestResult, ptr %out_res, i32 0, i32 0
  %r1 = getelementptr inbounds %IpTestResult, ptr %out_res, i32 0, i32 1
  %r2 = getelementptr inbounds %IpTestResult, ptr %out_res, i32 0, i32 2
  %r3 = getelementptr inbounds %IpTestResult, ptr %out_res, i32 0, i32 3
  %r4 = getelementptr inbounds %IpTestResult, ptr %out_res, i32 0, i32 4
  %r5 = getelementptr inbounds %IpTestResult, ptr %out_res, i32 0, i32 5
  store i32 %final_tp, ptr %r0, align 4
  store i32 %fn, ptr %r1, align 4
  store i32 %tn, ptr %r2, align 4
  store i32 %final_fp, ptr %r3, align 4
  store i32 %incons, ptr %r4, align 4
  store i32 %mdl, ptr %r5, align 4
  ret void
}

; Public wrapper preserving 4-arg ABI.
define void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %out_res, i1 %stop_on_neg) {
entry:
  call void @ip_tester_test_prog_ex(ptr %kb, ptr %prog, ptr %out_res, i1 %stop_on_neg, i1 false, i1 false)
  ret void
}

; Fast check: returns true iff %prog entails at least ONE positive example in %kb.
; Used by Unsat Core Minimization (stops on the very first covered positive!).
define i1 @ip_tester_has_any_pos(ptr %kb, ptr %prog) {
entry:
  %p_hpid = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 7
  %p_har = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 8
  %p_npos = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 10
  %p_pos_args = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 9
  %hpid = load i32, ptr %p_hpid, align 4
  %har = load i32, ptr %p_har, align 4
  %npos = load i32, ptr %p_npos, align 4
  %pos_args = load ptr, ptr %p_pos_args, align 8
  %har64 = zext i32 %har to i64
  br label %loop

loop:
  %pi = phi i32 [ 0, %entry ], [ %pi.next, %step ]
  %more = icmp slt i32 %pi, %npos
  br i1 %more, label %body, label %ret.false

body:
  %pi64 = zext i32 %pi to i64
  %off = mul i64 %pi64, %har64
  %pargs = getelementptr inbounds i32, ptr %pos_args, i64 %off
  %ok = call i1 @ip_tester_entails(ptr %kb, ptr %prog, i32 %hpid, i32 %har, ptr %pargs)
  br i1 %ok, label %ret.true, label %step

step:
  %pi.next = add i32 %pi, 1
  br label %loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Functional check (`functional.` bias directive):
; Returns true iff for every positive example (in_args, expected_out), %prog does NOT
; entail any other output symbol != expected_out for the same in_args.
define i1 @ip_tester_is_functional(ptr %kb, ptr %prog) {
entry:
  %p_hpid = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 7
  %p_har = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 8
  %p_npos = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 10
  %p_pos_args = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 9
  %hpid = load i32, ptr %p_hpid, align 4
  %har = load i32, ptr %p_har, align 4
  %npos = load i32, ptr %p_npos, align 4
  %pos_args = load ptr, ptr %p_pos_args, align 8
  %too_small = icmp slt i32 %har, 2
  br i1 %too_small, label %ret.true, label %find.out

find.out:
  %hinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %hpid)
  %p_hd = getelementptr inbounds %IpPredInfo, ptr %hinfo, i32 0, i32 5
  %hd = load i32, ptr %p_hd, align 4
  %has_d = icmp ne i32 %hd, 0
  %def_out = sub i32 %har, 1
  br i1 %has_d, label %dir.loop, label %run.init

dir.loop:
  %dk = phi i32 [ 0, %find.out ], [ %dk.next, %dir.step ]
  %dm = icmp slt i32 %dk, %har
  br i1 %dm, label %dir.body, label %run.init

dir.body:
  %p_da = getelementptr inbounds %IpPredInfo, ptr %hinfo, i32 0, i32 7, i32 %dk
  %da = load i32, ptr %p_da, align 4
  %is_out = icmp eq i32 %da, 2
  br i1 %is_out, label %run.init, label %dir.step

dir.step:
  %dk.next = add i32 %dk, 1
  br label %dir.loop

run.init:
  %out_idx = phi i32 [ %def_out, %find.out ], [ %def_out, %dir.loop ], [ %dk, %dir.body ]
  %p_nsyms = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1, i32 2
  %nsyms0 = load i32, ptr %p_nsyms, align 4
  %cap_lim = icmp sgt i32 %nsyms0, 256
  %nsyms = select i1 %cap_lim, i32 256, i32 %nsyms0
  %alt = alloca [8 x i32], align 4
  %har64 = zext i32 %har to i64
  %cp_bytes = shl i64 %har64, 2
  br label %ex.loop

ex.loop:
  %ei = phi i32 [ 0, %run.init ], [ %ei.next, %ex.step ]
  %em = icmp slt i32 %ei, %npos
  br i1 %em, label %ex.body, label %ret.true

ex.body:
  %ei64 = zext i32 %ei to i64
  %off = mul i64 %ei64, %har64
  %src = getelementptr inbounds i32, ptr %pos_args, i64 %off
  call void @llvm.memcpy.p0.p0.i64(ptr %alt, ptr %src, i64 %cp_bytes, i1 false)
  %p_exp = getelementptr inbounds [8 x i32], ptr %alt, i32 0, i32 %out_idx
  %exp_v = load i32, ptr %p_exp, align 4
  br label %sym.loop

sym.loop:
  %si = phi i32 [ 0, %ex.body ], [ %si.next, %sym.step ]
  %sm = icmp slt i32 %si, %nsyms
  br i1 %sm, label %sym.body, label %ex.step

sym.body:
  %same = icmp eq i32 %si, %exp_v
  br i1 %same, label %sym.step, label %sym.test

sym.test:
  store i32 %si, ptr %p_exp, align 4
  %bad = call i1 @ip_tester_entails(ptr %kb, ptr %prog, i32 %hpid, i32 %har, ptr %alt)
  br i1 %bad, label %ret.false, label %sym.step

sym.step:
  %si.next = add i32 %si, 1
  br label %sym.loop

ex.step:
  %ei.next = add i32 %ei, 1
  br label %ex.loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}
