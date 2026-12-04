; ============================================================================
; IronPopper — src/gen/gen.ll
; Pure no_std Iterative-Deepening Hypothesis Generator with BK Constraints,
; Type Checking, Canonical Variable Symmetry Breaking, Datalog Connectedness,
; and Incremental LFF Nogood Pruning.
; Replaces Clingo (`popper/gen_norec.py`, `popper/gen_rec.py`, `alan.pl`).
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

%IpGenState = type {
  ptr,              ; 0: pool (%IpLiteral*)
  i32,              ; 1: pool_size
  i32,              ; 2: head_pred_id
  i32,              ; 3: head_arity
  i32,              ; 4: max_vars
  i32,              ; 5: max_body
  i32,              ; 6: allow_rec (0/1)
  i32,              ; 7: target_len (1..max_body)
  i32,              ; 8: depth (0..12)
  i32,              ; 9: initialized (0/1)
  [12 x i32],       ; 10: next_idx[12] (next pool index to try at each depth)
  [13 x i32],       ; 11: max_var[13]
  [13 x i32],       ; 12: used_vars[13]
  [13 x i64],       ; 13: pred_mask[13]
  [13 x [16 x i32]], ; 14: var_types[13][16]
  %IpClause         ; 15: cur_clause
}

declare ptr @ip_arena_alloc(ptr, i64, i64)
declare ptr @ip_kb_pred_info(ptr, i32)
declare i32 @ip_bkcons_flags(ptr, i32)
declare i1  @ip_bkcons_unary_disjoint(ptr, i32, i32)
declare i1  @ip_bkcons_binary_forbid_same(ptr, i32, i32)
declare i1  @ip_prune_is_pruned(ptr, ptr, i64)
declare i1  @ip_prune_has_redundant_literal(ptr)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)

; Helper: recursively enumerate all valid variable tuples of length %arity for predicate %pid
; and append valid %IpLiteral entries to %pool (up to %pool_cap).
define internal i32 @enum_pred_lits(
    ptr %kb, ptr %bkcons,
    i32 %head_pid, i32 %head_ar, i32 %head_has_ty, ptr %head_types,
    i32 %pid, i32 %arity, i32 %p_has_ty, ptr %p_types, i32 %p_flags,
    i32 %max_vars, i32 %arg_idx, ptr %cur_vars,
    ptr %pool, i32 %pool_cnt, i32 %pool_cap) {
entry:
  %at_end = icmp sge i32 %arg_idx, %arity
  br i1 %at_end, label %check.lit, label %var.loop

check.lit:
  %full = icmp sge i32 %pool_cnt, %pool_cap
  br i1 %full, label %ret.same, label %chk.ar2

chk.ar2:
  %is_ar2 = icmp eq i32 %arity, 2
  br i1 %is_ar2, label %chk.bk2, label %chk.self

chk.bk2:
  %v0 = load i32, ptr %cur_vars, align 4
  %pv1 = getelementptr inbounds i32, ptr %cur_vars, i32 1
  %v1 = load i32, ptr %pv1, align 4
  ; Irreflexive (flag 2): reject v0 == v1
  %is_irref = and i32 %p_flags, 2
  %ir_f = icmp ne i32 %is_irref, 0
  %eq01 = icmp eq i32 %v0, %v1
  %bad_ir = and i1 %ir_f, %eq01
  br i1 %bad_ir, label %ret.same, label %chk.sym

chk.sym:
  ; Symmetric (flag 8): enforce v0 <= v1
  %is_sym = and i32 %p_flags, 8
  %sym_f = icmp ne i32 %is_sym, 0
  %gt01 = icmp sgt i32 %v0, %v1
  %bad_sym = and i1 %sym_f, %gt01
  br i1 %bad_sym, label %ret.same, label %chk.self

chk.self:
  ; If pid == head_pid, reject exact head copy (0, 1, ..., arity-1)
  %is_self = icmp eq i32 %pid, %head_pid
  br i1 %is_self, label %self.loop, label %emit.lit

self.loop:
  %sk = phi i32 [ 0, %chk.self ], [ %sk.next, %self.step ]
  %smore = icmp slt i32 %sk, %arity
  br i1 %smore, label %self.body, label %ret.same

self.body:
  %psv = getelementptr inbounds i32, ptr %cur_vars, i32 %sk
  %sv = load i32, ptr %psv, align 4
  %seq = icmp eq i32 %sv, %sk
  br i1 %seq, label %self.step, label %emit.lit

self.step:
  %sk.next = add i32 %sk, 1
  br label %self.loop

emit.lit:
  ; Check same-variable type compatibility within the literal itself
  %chk_ty = icmp ne i32 %p_has_ty, 0
  br i1 %chk_ty, label %ty.self.init, label %do.emit

ty.self.init:
  br label %ty.i

ty.i:
  %ti = phi i32 [ 0, %ty.self.init ], [ %ti.next, %ty.i.step ]
  %tim = icmp slt i32 %ti, %arity
  br i1 %tim, label %ty.j.init, label %do.emit

ty.j.init:
  %pti = getelementptr inbounds i32, ptr %cur_vars, i32 %ti
  %vti = load i32, ptr %pti, align 4
  %pt_ti = getelementptr inbounds i32, ptr %p_types, i32 %ti
  %tty_i = load i32, ptr %pt_ti, align 4
  %tj0 = add i32 %ti, 1
  br label %ty.j

ty.j:
  %tj = phi i32 [ %tj0, %ty.j.init ], [ %tj.next, %ty.j.step ]
  %tjm = icmp slt i32 %tj, %arity
  br i1 %tjm, label %ty.j.body, label %ty.i.step

ty.j.body:
  %ptj = getelementptr inbounds i32, ptr %cur_vars, i32 %tj
  %vtj = load i32, ptr %ptj, align 4
  %same_v = icmp eq i32 %vti, %vtj
  br i1 %same_v, label %ty.j.cmp, label %ty.j.step

ty.j.cmp:
  %pt_tj = getelementptr inbounds i32, ptr %p_types, i32 %tj
  %tty_j = load i32, ptr %pt_tj, align 4
  %diff_t = icmp ne i32 %tty_i, %tty_j
  br i1 %diff_t, label %ret.same, label %ty.j.step

ty.j.step:
  %tj.next = add i32 %tj, 1
  br label %ty.j

ty.i.step:
  %ti.next = add i32 %ti, 1
  br label %ty.i

do.emit:
  %dst = getelementptr inbounds %IpLiteral, ptr %pool, i32 %pool_cnt
  %d0 = getelementptr inbounds %IpLiteral, ptr %dst, i32 0, i32 0
  %d1 = getelementptr inbounds %IpLiteral, ptr %dst, i32 0, i32 1
  store i32 %pid, ptr %d0, align 4
  store i32 %arity, ptr %d1, align 4
  br label %cp.v

cp.v:
  %ck = phi i32 [ 0, %do.emit ], [ %ck.next, %cp.store ]
  %cmore = icmp slt i32 %ck, 8
  br i1 %cmore, label %cp.v.step, label %ret.inc

cp.v.step:
  %in_ar = icmp slt i32 %ck, %arity
  %p_cv = getelementptr inbounds i32, ptr %cur_vars, i32 %ck
  %val = select i1 %in_ar, i32 0, i32 0
  br i1 %in_ar, label %cp.load, label %cp.zero

cp.load:
  %lv = load i32, ptr %p_cv, align 4
  br label %cp.store

cp.zero:
  br label %cp.store

cp.store:
  %sv2 = phi i32 [ %lv, %cp.load ], [ 0, %cp.zero ]
  %p_dv = getelementptr inbounds %IpLiteral, ptr %dst, i32 0, i32 2, i32 %ck
  store i32 %sv2, ptr %p_dv, align 4
  %ck.next = add i32 %ck, 1
  br label %cp.v

ret.inc:
  %cnt1 = add i32 %pool_cnt, 1
  ret i32 %cnt1

ret.same:
  ret i32 %pool_cnt

var.loop:
  %v = phi i32 [ 0, %entry ], [ %v.next, %var.step ]
  %cur_cnt = phi i32 [ %pool_cnt, %entry ], [ %cur_cnt.next, %var.step ]
  %vmore = icmp slt i32 %v, %max_vars
  br i1 %vmore, label %var.chk.type, label %var.done

var.chk.type:
  ; If v < head_ar and both head and pred have types, require exact type match
  ; If v >= head_ar and pred has types, reject if pred arg type is in kb->unique_type_mask!
  %is_hv = icmp slt i32 %v, %head_ar
  %both_ty1 = icmp ne i32 %head_has_ty, 0
  %both_ty2 = icmp ne i32 %p_has_ty, 0
  %both_ty = and i1 %both_ty1, %both_ty2
  %do_ty_chk = and i1 %is_hv, %both_ty
  br i1 %do_ty_chk, label %do.ty, label %chk.ut

chk.ut:
  %not_hv = xor i1 %is_hv, true
  %do_ut_chk = and i1 %not_hv, %both_ty2
  br i1 %do_ut_chk, label %do.ut, label %var.recurse

do.ut:
  %p_ut_pt = getelementptr inbounds i32, ptr %p_types, i32 %arg_idx
  %ut_pt = load i32, ptr %p_ut_pt, align 4
  %ut_in_range = icmp ult i32 %ut_pt, 32
  br i1 %ut_in_range, label %do.ut.mask, label %var.recurse

do.ut.mask:
  %p_utm = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 20
  %utm = load i32, ptr %p_utm, align 4
  %ut_bit = shl i32 1, %ut_pt
  %ut_hit = and i32 %utm, %ut_bit
  %is_unique = icmp ne i32 %ut_hit, 0
  br i1 %is_unique, label %var.skip, label %var.recurse

do.ty:
  %p_ht = getelementptr inbounds i32, ptr %head_types, i32 %v
  %ht = load i32, ptr %p_ht, align 4
  %p_pt = getelementptr inbounds i32, ptr %p_types, i32 %arg_idx
  %pt = load i32, ptr %p_pt, align 4
  %teq = icmp eq i32 %ht, %pt
  br i1 %teq, label %var.recurse, label %var.skip

var.recurse:
  %p_slot = getelementptr inbounds i32, ptr %cur_vars, i32 %arg_idx
  store i32 %v, ptr %p_slot, align 4
  %a1 = add i32 %arg_idx, 1
  %ncnt = call i32 @enum_pred_lits(
      ptr %kb, ptr %bkcons,
      i32 %head_pid, i32 %head_ar, i32 %head_has_ty, ptr %head_types,
      i32 %pid, i32 %arity, i32 %p_has_ty, ptr %p_types, i32 %p_flags,
      i32 %max_vars, i32 %a1, ptr %cur_vars,
      ptr %pool, i32 %cur_cnt, i32 %pool_cap)
  br label %var.step

var.skip:
  br label %var.step

var.step:
  %cur_cnt.next = phi i32 [ %ncnt, %var.recurse ], [ %cur_cnt, %var.skip ]
  %v.next = add i32 %v, 1
  br label %var.loop

var.done:
  ret i32 %cur_cnt
}

; Compute 64-bit bitmask of type IDs reachable from head_pred's argument types
; via active non-empty body predicates (fixpoint). Any type ID >= 64 is treated as reachable.
define internal i64 @compute_reachable_types(ptr %kb, ptr %bkcons, i32 %head_pid, i32 %head_ar) {
entry:
  %hinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %head_pid)
  %p_hht = getelementptr inbounds %IpPredInfo, ptr %hinfo, i32 0, i32 4
  %hht = load i32, ptr %p_hht, align 4
  %has_ht = icmp ne i32 %hht, 0
  br i1 %has_ht, label %seed.loop, label %ret.all

seed.loop:
  %hk = phi i32 [ 0, %entry ], [ %hk.next, %seed.step ]
  %rm0 = phi i64 [ 0, %entry ], [ %rm0.next, %seed.step ]
  %hkm = icmp slt i32 %hk, %head_ar
  br i1 %hkm, label %seed.step, label %fix.outer

seed.step:
  %p_ht = getelementptr inbounds %IpPredInfo, ptr %hinfo, i32 0, i32 6, i32 %hk
  %ht = load i32, ptr %p_ht, align 4
  %in64 = icmp ult i32 %ht, 64
  %ht64 = zext i32 %ht to i64
  %bit_h = shl i64 1, %ht64
  %rm0_1 = or i64 %rm0, %bit_h
  %rm0.next = select i1 %in64, i64 %rm0_1, i64 %rm0
  %hk.next = add i32 %hk, 1
  br label %seed.loop

fix.outer:
  %reach = phi i64 [ %rm0, %seed.loop ], [ %reach.after, %fix.check ]
  %p_np = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 5
  %np = load i32, ptr %p_np, align 4
  br label %fix.p

fix.p:
  %p = phi i32 [ 0, %fix.outer ], [ %p.next, %fix.p.step ]
  %rcur = phi i64 [ %reach, %fix.outer ], [ %rcur.next, %fix.p.step ]
  %pm = icmp slt i32 %p, %np
  br i1 %pm, label %fix.p.chk, label %fix.check

fix.p.chk:
  %pi = call ptr @ip_kb_pred_info(ptr %kb, i32 %p)
  %p_isb = getelementptr inbounds %IpPredInfo, ptr %pi, i32 0, i32 3
  %isb = load i32, ptr %p_isb, align 4
  %is_b = icmp ne i32 %isb, 0
  %fl = call i32 @ip_bkcons_flags(ptr %bkcons, i32 %p)
  %emp = and i32 %fl, 1
  %not_e = icmp eq i32 %emp, 0
  %p_htp = getelementptr inbounds %IpPredInfo, ptr %pi, i32 0, i32 4
  %htp = load i32, ptr %p_htp, align 4
  %has_pt = icmp ne i32 %htp, 0
  %u1 = and i1 %is_b, %not_e
  %u2 = and i1 %u1, %has_pt
  br i1 %u2, label %fix.scan.init, label %fix.p.keep

fix.scan.init:
  %p_ar = getelementptr inbounds %IpPredInfo, ptr %pi, i32 0, i32 1
  %ar = load i32, ptr %p_ar, align 4
  br label %fix.scan

fix.scan:
  %ak = phi i32 [ 0, %fix.scan.init ], [ %ak.next, %fix.scan.step ]
  %pmask = phi i64 [ 0, %fix.scan.init ], [ %pmask.next, %fix.scan.step ]
  %any_r = phi i1 [ false, %fix.scan.init ], [ %any_r.next, %fix.scan.step ]
  %akm = icmp slt i32 %ak, %ar
  br i1 %akm, label %fix.scan.step, label %fix.scan.done

fix.scan.step:
  %p_at = getelementptr inbounds %IpPredInfo, ptr %pi, i32 0, i32 6, i32 %ak
  %at = load i32, ptr %p_at, align 4
  %at_ok = icmp ult i32 %at, 64
  %at64 = zext i32 %at to i64
  %abit = shl i64 1, %at64
  %pm1 = or i64 %pmask, %abit
  %pmask.next = select i1 %at_ok, i64 %pm1, i64 %pmask
  %hit_i = and i64 %rcur, %abit
  %hit_b = icmp ne i64 %hit_i, 0
  %at_r = select i1 %at_ok, i1 %hit_b, i1 true
  %any_r.next = or i1 %any_r, %at_r
  %ak.next = add i32 %ak, 1
  br label %fix.scan

fix.scan.done:
  %rcur_or = or i64 %rcur, %pmask
  %rcur_new = select i1 %any_r, i64 %rcur_or, i64 %rcur
  br label %fix.p.step

fix.p.keep:
  br label %fix.p.step

fix.p.step:
  %rcur.next = phi i64 [ %rcur_new, %fix.scan.done ], [ %rcur, %fix.p.keep ]
  %p.next = add i32 %p, 1
  br label %fix.p

fix.check:
  %reach.after = phi i64 [ %rcur, %fix.p ]
  %changed = icmp ne i64 %reach.after, %reach
  br i1 %changed, label %fix.outer, label %ret.reach

ret.reach:
  ret i64 %reach.after

ret.all:
  ret i64 -1
}

; Initialize %IpGenState for a given target head predicate, max_vars, max_body, allow_rec.
; Returns IP_OK (0) or IP_ERR_OOM (1).
define i32 @ip_gen_init(
    ptr %gen, ptr %kb, ptr %bkcons,
    i32 %head_pid, i32 %head_ar,
    i32 %max_vars, i32 %max_body, i32 %allow_rec) {
entry:
  %p_arena = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 0
  %arena = load ptr, ptr %p_arena, align 8
  %p_np = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 5
  %np = load i32, ptr %p_np, align 4

  ; Compute exact upper bound on literal pool size: sum(max_vars^arity) over active preds, clamped to [64, 16384]
  br label %cap.loop

cap.loop:
  %cp = phi i32 [ 0, %entry ], [ %cp.next, %cap.step ]
  %cacc = phi i32 [ 0, %entry ], [ %cacc.next, %cap.step ]
  %cmore = icmp slt i32 %cp, %np
  br i1 %cmore, label %cap.body, label %cap.done

cap.body:
  %cpinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %cp)
  %cp_isb = getelementptr inbounds %IpPredInfo, ptr %cpinfo, i32 0, i32 3
  %cisb = load i32, ptr %cp_isb, align 4
  %c_body = icmp ne i32 %cisb, 0
  %c_head = icmp eq i32 %cp, %head_pid
  %c_rec = icmp ne i32 %allow_rec, 0
  %c_hr = and i1 %c_head, %c_rec
  %c_use = or i1 %c_body, %c_hr
  br i1 %c_use, label %cap.pow.init, label %cap.skip

cap.pow.init:
  %cp_ar = getelementptr inbounds %IpPredInfo, ptr %cpinfo, i32 0, i32 1
  %car = load i32, ptr %cp_ar, align 4
  br label %cap.pow

cap.pow:
  %ck = phi i32 [ 0, %cap.pow.init ], [ %ck.next, %cap.pow.step ]
  %cpow = phi i32 [ 1, %cap.pow.init ], [ %cpow.next, %cap.pow.step ]
  %ckm = icmp slt i32 %ck, %car
  br i1 %ckm, label %cap.pow.step, label %cap.add

cap.pow.step:
  %cpow.mul = mul i32 %cpow, %max_vars
  %cpow.cap = icmp sgt i32 %cpow.mul, 16384
  %cpow.next = select i1 %cpow.cap, i32 16384, i32 %cpow.mul
  %ck.next = add i32 %ck, 1
  br label %cap.pow

cap.add:
  %cacc.sum = add i32 %cacc, %cpow
  %cacc.ov = icmp sgt i32 %cacc.sum, 16384
  %cacc.cl = select i1 %cacc.ov, i32 16384, i32 %cacc.sum
  br label %cap.step

cap.skip:
  br label %cap.step

cap.step:
  %cacc.next = phi i32 [ %cacc.cl, %cap.add ], [ %cacc, %cap.skip ]
  %cp.next = add i32 %cp, 1
  br label %cap.loop

cap.done:
  %clt64 = icmp slt i32 %cacc, 64
  %pool_cap = select i1 %clt64, i32 64, i32 %cacc
  %lit_sz_ptr = getelementptr %IpLiteral, ptr null, i32 1
  %lit_sz = ptrtoint ptr %lit_sz_ptr to i64
  %pool_cap64 = zext i32 %pool_cap to i64
  %pool_bytes = mul i64 %lit_sz, %pool_cap64
  %pool = call ptr @ip_arena_alloc(ptr %arena, i64 %pool_bytes, i64 8)
  %is_null = icmp eq ptr %pool, null
  br i1 %is_null, label %err.oom, label %build.pool

build.pool:
  %hinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %head_pid)
  %p_hht = getelementptr inbounds %IpPredInfo, ptr %hinfo, i32 0, i32 4
  %h_has_ty = load i32, ptr %p_hht, align 4
  %h_types = getelementptr inbounds %IpPredInfo, ptr %hinfo, i32 0, i32 6, i32 0
  %h_ty0_ok0 = icmp ne i32 %h_has_ty, 0
  %h_ty0_ok1 = icmp sgt i32 %head_ar, 0
  %has_hty0 = and i1 %h_ty0_ok0, %h_ty0_ok1
  %hty0 = load i32, ptr %h_types, align 4
  %reach_ty = call i64 @compute_reachable_types(ptr %kb, ptr %bkcons, i32 %head_pid, i32 %head_ar)
  %cur_vars = alloca [8 x i32], align 4
  ; Three-pass pool ordering:
  ;   pass 0: rare head-arg0-typed predicates (fc <= 200, e.g. true_pilgrim)
  ;   pass 1: remaining head-arg0-typed predicates (e.g. true_phase, true_cell, in, piece)
  ;   pass 2: all remaining reachable predicates
  br label %pass.loop

pass.loop:
  %pass = phi i32 [ 0, %build.pool ], [ %pass.next, %pass.done ]
  %pcnt_pass = phi i32 [ 0, %build.pool ], [ %pcnt, %pass.done ]
  %pass_more = icmp slt i32 %pass, 3
  br i1 %pass_more, label %p.loop, label %init.state

p.loop:
  %pid = phi i32 [ 0, %pass.loop ], [ %pid.next, %p.step ]
  %pcnt = phi i32 [ %pcnt_pass, %pass.loop ], [ %pcnt.next, %p.step ]
  %pmore = icmp slt i32 %pid, %np
  br i1 %pmore, label %p.chk, label %pass.done

pass.done:
  %pass.next = add i32 %pass, 1
  br label %pass.loop

p.chk:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pid)
  %p_isb = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 3
  %isb = load i32, ptr %p_isb, align 4
  %is_body = icmp ne i32 %isb, 0
  %is_rec_head = icmp eq i32 %pid, %head_pid
  %rec_on = icmp ne i32 %allow_rec, 0
  %use_rec = and i1 %is_rec_head, %rec_on
  %include = or i1 %is_body, %use_rec
  br i1 %include, label %p.chk.empty, label %p.skip

p.chk.empty:
  %flags = call i32 @ip_bkcons_flags(ptr %bkcons, i32 %pid)
  %is_empty = and i32 %flags, 1
  %empty_b = icmp ne i32 %is_empty, 0
  %skip_empty = and i1 %empty_b, %is_body
  br i1 %skip_empty, label %p.skip, label %p.enum

p.enum:
  %p_ar = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 1
  %ar = load i32, ptr %p_ar, align 4
  %p_ht = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 4
  %p_has_ty = load i32, ptr %p_ht, align 4
  %p_types = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 6, i32 0
  %p_fc_ord = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 8
  %fc_ord = load i32, ptr %p_fc_ord, align 4
  ; Assign predicate bucket: 0 = rare ex-pred (fc <= 200), 1 = other ex-pred, 2 = non-ex pred
  %pt0 = load i32, ptr %p_types, align 4
  %p_has_t0a = icmp ne i32 %p_has_ty, 0
  %p_has_t0b = icmp sgt i32 %ar, 0
  %p_has_t0 = and i1 %p_has_t0a, %p_has_t0b
  %t0_eq_h0 = icmp eq i32 %pt0, %hty0
  %is_ex_pred0 = and i1 %has_hty0, %p_has_t0
  %is_ex_pred = and i1 %is_ex_pred0, %t0_eq_h0
  %is_rare = icmp sle i32 %fc_ord, 200
  %ex_bucket = select i1 %is_rare, i32 0, i32 1
  %pred_bucket = select i1 %is_ex_pred, i32 %ex_bucket, i32 2
  %want_pass = icmp eq i32 %pred_bucket, %pass
  br i1 %want_pass, label %p.chk.r0, label %p.skip

p.chk.r0:
  ; Skip body predicates whose argument types are unreachable from head_pred!
  %chk_r1 = icmp ne i32 %h_has_ty, 0
  %chk_r2 = icmp ne i32 %p_has_ty, 0
  %chk_r3 = icmp sgt i32 %ar, 0
  %chk_r12 = and i1 %chk_r1, %chk_r2
  %chk_r = and i1 %chk_r12, %chk_r3
  br i1 %chk_r, label %p.chk.reach, label %p.do.enum

p.chk.reach:
  %t0_r = load i32, ptr %p_types, align 4
  %t0_in64 = icmp ult i32 %t0_r, 64
  %t0_64 = zext i32 %t0_r to i64
  %t0_bit = shl i64 1, %t0_64
  %t0_hit = and i64 %reach_ty, %t0_bit
  %t0_ok = icmp ne i64 %t0_hit, 0
  %pred_reach = select i1 %t0_in64, i1 %t0_ok, i1 true
  br i1 %pred_reach, label %p.do.enum, label %p.skip

p.do.enum:
  %ncnt = call i32 @enum_pred_lits(
      ptr %kb, ptr %bkcons,
      i32 %head_pid, i32 %head_ar, i32 %h_has_ty, ptr %h_types,
      i32 %pid, i32 %ar, i32 %p_has_ty, ptr %p_types, i32 %flags,
      i32 %max_vars, i32 0, ptr %cur_vars,
      ptr %pool, i32 %pcnt, i32 %pool_cap)
  br label %p.step

p.skip:
  br label %p.step

p.step:
  %pcnt.next = phi i32 [ %ncnt, %p.do.enum ], [ %pcnt, %p.skip ]
  %pid.next = add i32 %pid, 1
  br label %p.loop

init.state:
  %clamped_mb = icmp sgt i32 %max_body, 12
  %eff_mb = select i1 %clamped_mb, i32 12, i32 %max_body
  %clamped_mv = icmp sgt i32 %max_vars, 16
  %eff_mv = select i1 %clamped_mv, i32 16, i32 %max_vars

  %g0 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 0
  %g1 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 1
  %g2 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 2
  %g3 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 3
  %g4 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 4
  %g5 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 5
  %g6 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 6
  %g7 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 7
  %g8 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 8
  %g9 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 9
  store ptr %pool, ptr %g0, align 8
  store i32 %pcnt_pass, ptr %g1, align 4
  store i32 %head_pid, ptr %g2, align 4
  store i32 %head_ar, ptr %g3, align 4
  store i32 %eff_mv, ptr %g4, align 4
  store i32 %eff_mb, ptr %g5, align 4
  store i32 %allow_rec, ptr %g6, align 4
  store i32 1, ptr %g7, align 4
  store i32 0, ptr %g8, align 4
  store i32 1, ptr %g9, align 4

  ; Initialize depth 0 stack state
  %ni0 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 10, i32 0
  store i32 0, ptr %ni0, align 4
  %mv0 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 11, i32 0
  %hm1 = sub i32 %head_ar, 1
  store i32 %hm1, ptr %mv0, align 4
  %uv0 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 12, i32 0
  store i32 0, ptr %uv0, align 4
  %pm0 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 13, i32 0
  store i64 0, ptr %pm0, align 8

  ; Initialize var_types[0][0..15] from head_types or -1
  br label %vt.loop

vt.loop:
  %vi = phi i32 [ 0, %init.state ], [ %vi.next, %vt.step ]
  %vmore = icmp slt i32 %vi, 16
  br i1 %vmore, label %vt.body, label %init.head

vt.body:
  %is_h = icmp slt i32 %vi, %head_ar
  %hht_b = icmp ne i32 %h_has_ty, 0
  %use_ht = and i1 %is_h, %hht_b
  br i1 %use_ht, label %vt.load, label %vt.neg

vt.load:
  %pht = getelementptr inbounds i32, ptr %h_types, i32 %vi
  %htv = load i32, ptr %pht, align 4
  br label %vt.step

vt.neg:
  br label %vt.step

vt.step:
  %vtv = phi i32 [ %htv, %vt.load ], [ -1, %vt.neg ]
  %p_vt = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 14, i32 0, i32 %vi
  store i32 %vtv, ptr %p_vt, align 4
  %vi.next = add i32 %vi, 1
  br label %vt.loop

init.head:
  ; Initialize cur_clause.head = head_pid(0, 1, ..., head_ar-1)
  %ch_pid = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 15, i32 0, i32 0
  %ch_ar = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 15, i32 0, i32 1
  store i32 %head_pid, ptr %ch_pid, align 4
  store i32 %head_ar, ptr %ch_ar, align 4
  br label %hv.loop

hv.loop:
  %hi = phi i32 [ 0, %init.head ], [ %hi.next, %hv.step ]
  %hmore = icmp slt i32 %hi, 8
  br i1 %hmore, label %hv.step, label %done

hv.step:
  %in_h = icmp slt i32 %hi, %head_ar
  %hv_val = select i1 %in_h, i32 %hi, i32 0
  %p_hv = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 15, i32 0, i32 2, i32 %hi
  store i32 %hv_val, ptr %p_hv, align 4
  %hi.next = add i32 %hi, 1
  br label %hv.loop

done:
  ret i32 0

err.oom:
  ret i32 1
}

; Check if every body literal in %clause is connected to the head variables (0..head_ar-1),
; AND every head variable appears in the body (%used_vars).
; bias_flags: bit0 = non_datalog (skip all-head-vars-in-body check), bit1 = allow_singletons (skip connectedness).
define internal i1 @clause_is_connected(ptr %clause, i32 %head_ar, i32 %used_vars, i32 %bias_flags) {
entry:
  %one_sh = shl i32 1, %head_ar
  %hmask = sub i32 %one_sh, 1
  %nd_b = and i32 %bias_flags, 1
  %is_nd = icmp ne i32 %nd_b, 0
  %h_inter = and i32 %used_vars, %hmask
  %all_h_used = icmp eq i32 %h_inter, %hmask
  %h_ok = or i1 %is_nd, %all_h_used
  br i1 %h_ok, label %chk.as, label %ret.false

chk.as:
  %as_b = and i32 %bias_flags, 2
  %is_as = icmp ne i32 %as_b, 0
  br i1 %is_as, label %ret.true.as, label %fix.init

ret.true.as:
  ret i1 true

fix.init:
  %p_nb = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4
  br label %fix.outer

fix.outer:
  %reach = phi i32 [ %hmask, %fix.init ], [ %reach.after, %fix.check ]
  %lit_reach = phi i32 [ 0, %fix.init ], [ %lit_reach.after, %fix.check ]
  br label %fix.inner

fix.inner:
  %i = phi i32 [ 0, %fix.outer ], [ %i.next, %fix.inner.step ]
  %r = phi i32 [ %reach, %fix.outer ], [ %r.next, %fix.inner.step ]
  %lr = phi i32 [ %lit_reach, %fix.outer ], [ %lr.next, %fix.inner.step ]
  %more = icmp slt i32 %i, %nb
  br i1 %more, label %fix.lit, label %fix.check

fix.lit:
  %lbit = shl i32 1, %i
  %already = and i32 %lr, %lbit
  %skip = icmp ne i32 %already, 0
  br i1 %skip, label %fix.keep, label %lit.vmask

lit.vmask:
  %lit = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %i
  %p_ar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %ar = load i32, ptr %p_ar, align 4
  br label %vm.loop

vm.loop:
  %k = phi i32 [ 0, %lit.vmask ], [ %k.next, %vm.step ]
  %vm = phi i32 [ 0, %lit.vmask ], [ %vm.next, %vm.step ]
  %kmore = icmp slt i32 %k, %ar
  br i1 %kmore, label %vm.step, label %vm.done

vm.step:
  %pv = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %k
  %v = load i32, ptr %pv, align 4
  %vb = shl i32 1, %v
  %vm.next = or i32 %vm, %vb
  %k.next = add i32 %k, 1
  br label %vm.loop

vm.done:
  %touches = and i32 %vm, %r
  %is_t = icmp ne i32 %touches, 0
  br i1 %is_t, label %fix.add, label %fix.keep

fix.add:
  %r1 = or i32 %r, %vm
  %lr1 = or i32 %lr, %lbit
  br label %fix.inner.step

fix.keep:
  br label %fix.inner.step

fix.inner.step:
  %r.next = phi i32 [ %r1, %fix.add ], [ %r, %fix.keep ]
  %lr.next = phi i32 [ %lr1, %fix.add ], [ %lr, %fix.keep ]
  %i.next = add i32 %i, 1
  br label %fix.inner

fix.check:
  %reach.after = phi i32 [ %r, %fix.inner ]
  %lit_reach.after = phi i32 [ %lr, %fix.inner ]
  %changed = icmp ne i32 %lit_reach.after, %lit_reach
  br i1 %changed, label %fix.outer, label %fix.done

fix.done:
  %all_lits_sh = shl i32 1, %nb
  %all_lits_m = sub i32 %all_lits_sh, 1
  %ok = icmp eq i32 %lit_reach.after, %all_lits_m
  ret i1 %ok

ret.false:
  ret i1 false
}

; Check if %clause respects direction(pred, (in/out,...)) annotations in %kb.
; Returns true if head has no direction annotations, or if there exists a valid
; grounding order starting from head `in` vars that grounds all body `in` args
; and all head `out` vars.
define internal i1 @clause_respects_directions(ptr %kb, ptr %clause) {
entry:
  %p_hpid = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 0, i32 0
  %p_har = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 0, i32 1
  %hpid = load i32, ptr %p_hpid, align 4
  %har = load i32, ptr %p_har, align 4
  %hinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %hpid)
  %p_hhd = getelementptr inbounds %IpPredInfo, ptr %hinfo, i32 0, i32 5
  %hhd = load i32, ptr %p_hhd, align 4
  %has_hd = icmp ne i32 %hhd, 0
  br i1 %has_hd, label %init.head, label %ret.true

init.head:
  br label %hd.loop

hd.loop:
  %k = phi i32 [ 0, %init.head ], [ %k.next, %hd.step ]
  %bm = phi i32 [ 0, %init.head ], [ %bm.next, %hd.step ]
  %outm = phi i32 [ 0, %init.head ], [ %outm.next, %hd.step ]
  %kmore = icmp slt i32 %k, %har
  br i1 %kmore, label %hd.body, label %fix.init

hd.body:
  %p_d = getelementptr inbounds %IpPredInfo, ptr %hinfo, i32 0, i32 7, i32 %k
  %dv = load i32, ptr %p_d, align 4
  %bit = shl i32 1, %k
  %is_in = icmp eq i32 %dv, 1
  %is_out = icmp eq i32 %dv, 2
  %bm1 = or i32 %bm, %bit
  %outm1 = or i32 %outm, %bit
  %bm.next = select i1 %is_in, i32 %bm1, i32 %bm
  %outm.next = select i1 %is_out, i32 %outm1, i32 %outm
  br label %hd.step

hd.step:
  %k.next = add i32 %k, 1
  br label %hd.loop

fix.init:
  %p_nb = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4
  br label %fix.outer

fix.outer:
  %bound = phi i32 [ %bm, %fix.init ], [ %bound.after, %fix.check ]
  %fired = phi i32 [ 0, %fix.init ], [ %fired.after, %fix.check ]
  br label %fix.inner

fix.inner:
  %i = phi i32 [ 0, %fix.outer ], [ %i.next, %fix.inner.step ]
  %b_cur = phi i32 [ %bound, %fix.outer ], [ %b_cur.next, %fix.inner.step ]
  %f_cur = phi i32 [ %fired, %fix.outer ], [ %f_cur.next, %fix.inner.step ]
  %imore = icmp slt i32 %i, %nb
  br i1 %imore, label %chk.lit, label %fix.check

chk.lit:
  %lbit = shl i32 1, %i
  %is_f = and i32 %f_cur, %lbit
  %skip = icmp ne i32 %is_f, 0
  br i1 %skip, label %inner.keep, label %lit.chk.dirs

lit.chk.dirs:
  %lit = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %i
  %p_lpid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_lar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %lpid = load i32, ptr %p_lpid, align 4
  %lar = load i32, ptr %p_lar, align 4
  %linfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %lpid)
  %p_lhd = getelementptr inbounds %IpPredInfo, ptr %linfo, i32 0, i32 5
  %lhd = load i32, ptr %p_lhd, align 4
  %has_ld = icmp ne i32 %lhd, 0
  br label %la.loop

la.loop:
  %ak = phi i32 [ 0, %lit.chk.dirs ], [ %ak.next, %la.step ]
  %ok_in = phi i1 [ true, %lit.chk.dirs ], [ %ok_in.next, %la.step ]
  %all_vm = phi i32 [ 0, %lit.chk.dirs ], [ %all_vm.next, %la.step ]
  %akm = icmp slt i32 %ak, %lar
  br i1 %akm, label %la.body, label %la.done

la.body:
  %p_av = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %ak
  %av = load i32, ptr %p_av, align 4
  %avb = shl i32 1, %av
  %all_vm.next = or i32 %all_vm, %avb
  br i1 %has_ld, label %la.chk.dir, label %la.keep

la.chk.dir:
  %p_ad = getelementptr inbounds %IpPredInfo, ptr %linfo, i32 0, i32 7, i32 %ak
  %ad = load i32, ptr %p_ad, align 4
  %need_in = icmp eq i32 %ad, 1
  %is_b_i = and i32 %b_cur, %avb
  %is_b = icmp ne i32 %is_b_i, 0
  %ok_a = select i1 %need_in, i1 %is_b, i1 true
  %ok_in1 = and i1 %ok_in, %ok_a
  br label %la.step

la.keep:
  br label %la.step

la.step:
  %ok_in.next = phi i1 [ %ok_in1, %la.chk.dir ], [ %ok_in, %la.keep ]
  %ak.next = add i32 %ak, 1
  br label %la.loop

la.done:
  br i1 %ok_in, label %inner.fire, label %inner.keep

inner.fire:
  %b_new = or i32 %b_cur, %all_vm
  %f_new = or i32 %f_cur, %lbit
  br label %fix.inner.step

inner.keep:
  br label %fix.inner.step

fix.inner.step:
  %b_cur.next = phi i32 [ %b_new, %inner.fire ], [ %b_cur, %inner.keep ]
  %f_cur.next = phi i32 [ %f_new, %inner.fire ], [ %f_cur, %inner.keep ]
  %i.next = add i32 %i, 1
  br label %fix.inner

fix.check:
  %bound.after = phi i32 [ %b_cur, %fix.inner ]
  %fired.after = phi i32 [ %f_cur, %fix.inner ]
  %changed = icmp ne i32 %fired.after, %fired
  br i1 %changed, label %fix.outer, label %fix.done

fix.done:
  %all_sh = shl i32 1, %nb
  %all_m = sub i32 %all_sh, 1
  %all_fired = icmp eq i32 %fired.after, %all_m
  %out_inter = and i32 %bound.after, %outm
  %all_out = icmp eq i32 %out_inter, %outm
  %res = and i1 %all_fired, %all_out
  ret i1 %res

ret.true:
  ret i1 true
}

; Check pairwise BK constraints between candidate %lit and existing body[0..depth-1].
; Returns true if valid (no violation).
define internal i1 @check_pairwise_bk(ptr %kb, ptr %bkcons, ptr %clause, i32 %depth, ptr %lit) {
entry:
  %p_pid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_ar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %pid = load i32, ptr %p_pid, align 4
  %ar = load i32, ptr %p_ar, align 4
  %flags = call i32 @ip_bkcons_flags(ptr %bkcons, i32 %pid)
  %linfo_oo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pid)
  %p_oo = getelementptr inbounds %IpPredInfo, ptr %linfo_oo, i32 0, i32 20
  %oo_val = load i32, ptr %p_oo, align 4
  %is_oo = icmp sgt i32 %oo_val, 0
  ; Check global ASP constraints (kind 1 = forbid pred, kind 2 = pairwise mutual exclusion)
  %p_nasp = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 27
  %nasp = load i32, ptr %p_nasp, align 4
  %has_asp = icmp sgt i32 %nasp, 0
  br i1 %has_asp, label %asp.chk.init, label %loop.pre

asp.chk.init:
  %p_aarr = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 26
  %aarr = load ptr, ptr %p_aarr, align 8
  br label %asp.chk.loop

asp.chk.loop:
  %ai = phi i32 [ 0, %asp.chk.init ], [ %ai.next, %asp.chk.step ]
  %am = icmp slt i32 %ai, %nasp
  br i1 %am, label %asp.chk.body, label %loop.pre

asp.chk.body:
  %p_ae = getelementptr inbounds i64, ptr %aarr, i32 %ai
  %ae = load i64, ptr %p_ae, align 8
  %akind64 = lshr i64 %ae, 48
  %akind = trunc i64 %akind64 to i32
  %ap1_64 = lshr i64 %ae, 24
  %ap1_m = and i64 %ap1_64, 16777215
  %ap1 = trunc i64 %ap1_m to i32
  %is_k1 = icmp eq i32 %akind, 1
  br i1 %is_k1, label %asp.k1, label %asp.chk.k2

asp.k1:
  %hit_k1 = icmp eq i32 %pid, %ap1
  br i1 %hit_k1, label %ret.false, label %asp.chk.step

asp.chk.k2:
  %is_k2 = icmp eq i32 %akind, 2
  br i1 %is_k2, label %asp.k2, label %asp.chk.step

asp.k2:
  %ap2_64 = lshr i64 %ae, 8
  %ap2_m = and i64 %ap2_64, 65535
  %ap2 = trunc i64 %ap2_m to i32
  %m_p1 = icmp eq i32 %pid, %ap1
  %m_p2 = icmp eq i32 %pid, %ap2
  %m_any = or i1 %m_p1, %m_p2
  br i1 %m_any, label %asp.k2.scan, label %asp.chk.step

asp.k2.scan:
  %other_p = select i1 %m_p1, i32 %ap2, i32 %ap1
  br label %asp.k2.loop

asp.k2.loop:
  %ki = phi i32 [ 0, %asp.k2.scan ], [ %ki.next, %asp.k2.step ]
  %km = icmp slt i32 %ki, %depth
  br i1 %km, label %asp.k2.chk, label %asp.chk.step

asp.k2.chk:
  %kp_ptr = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %ki, i32 0
  %kp_val = load i32, ptr %kp_ptr, align 4
  %kp_hit = icmp eq i32 %kp_val, %other_p
  br i1 %kp_hit, label %ret.false, label %asp.k2.step

asp.k2.step:
  %ki.next = add i32 %ki, 1
  br label %asp.k2.loop

asp.chk.step:
  %ai.next = add i32 %ai, 1
  br label %asp.chk.loop

loop.pre:
  br label %loop

loop:
  %i = phi i32 [ 0, %loop.pre ], [ %i.next, %step ]
  %occ = phi i32 [ 0, %loop.pre ], [ %occ.next, %step ]
  %more = icmp slt i32 %i, %depth
  br i1 %more, label %body, label %ret.true

body:
  %prev = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %i
  %p_ppid = getelementptr inbounds %IpLiteral, ptr %prev, i32 0, i32 0
  %p_par = getelementptr inbounds %IpLiteral, ptr %prev, i32 0, i32 1
  %ppid = load i32, ptr %p_ppid, align 4
  %par = load i32, ptr %p_par, align 4

  ; only_once(P) / #count{... : body_literal(C, P, ...)} > K check
  %same_p_oo = icmp eq i32 %pid, %ppid
  %occ_add = select i1 %same_p_oo, i32 1, i32 0
  %occ.next = add i32 %occ, %occ_add
  %hit_oo = icmp sge i32 %occ.next, %oo_val
  %bad_oo = and i1 %is_oo, %hit_oo
  br i1 %bad_oo, label %ret.false, label %chk.u.pair

chk.u.pair:
  ; Unary disjoint check
  %both_u1 = icmp eq i32 %ar, 1
  %both_u2 = icmp eq i32 %par, 1
  %both_u = and i1 %both_u1, %both_u2
  br i1 %both_u, label %chk.unary, label %chk.bin

chk.unary:
  %v0_a = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 0
  %v0_b = getelementptr inbounds %IpLiteral, ptr %prev, i32 0, i32 2, i32 0
  %va = load i32, ptr %v0_a, align 4
  %vb = load i32, ptr %v0_b, align 4
  %same_v = icmp eq i32 %va, %vb
  br i1 %same_v, label %chk.disj, label %step

chk.disj:
  %disj = call i1 @ip_bkcons_unary_disjoint(ptr %bkcons, i32 %pid, i32 %ppid)
  br i1 %disj, label %ret.false, label %step

chk.bin:
  %is_ar2 = icmp eq i32 %ar, 2
  %is_par2 = icmp eq i32 %par, 2
  %both_ar2 = and i1 %is_ar2, %is_par2
  br i1 %both_ar2, label %chk.bin.any, label %step

chk.bin.any:
  %same_p = icmp eq i32 %pid, %ppid
  br i1 %same_p, label %chk.bin.props, label %chk.bin.diff

chk.bin.diff:
  ; Different binary predicates on identical (v0, v1): forbid if disjoint or implied!
  %da0p = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 0
  %da1p = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 1
  %dpa0p = getelementptr inbounds %IpLiteral, ptr %prev, i32 0, i32 2, i32 0
  %dpa1p = getelementptr inbounds %IpLiteral, ptr %prev, i32 0, i32 2, i32 1
  %da0 = load i32, ptr %da0p, align 4
  %da1 = load i32, ptr %da1p, align 4
  %dpa0 = load i32, ptr %dpa0p, align 4
  %dpa1 = load i32, ptr %dpa1p, align 4
  %deq0 = icmp eq i32 %da0, %dpa0
  %deq1 = icmp eq i32 %da1, %dpa1
  %same_args = and i1 %deq0, %deq1
  br i1 %same_args, label %chk.bin.forbid, label %step

chk.bin.forbid:
  %forb = call i1 @ip_bkcons_binary_forbid_same(ptr %bkcons, i32 %pid, i32 %ppid)
  br i1 %forb, label %ret.false, label %step

chk.bin.props:
  %la0p = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 0
  %la1p = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 1
  %pa0p = getelementptr inbounds %IpLiteral, ptr %prev, i32 0, i32 2, i32 0
  %pa1p = getelementptr inbounds %IpLiteral, ptr %prev, i32 0, i32 2, i32 1
  %la0 = load i32, ptr %la0p, align 4
  %la1 = load i32, ptr %la1p, align 4
  %pa0 = load i32, ptr %pa0p, align 4
  %pa1 = load i32, ptr %pa1p, align 4

  ; Asymmetric (flag 4): forbid p(A,B), p(B,A)
  %asym_m = and i32 %flags, 4
  %is_asym = icmp ne i32 %asym_m, 0
  %sw1 = icmp eq i32 %la0, %pa1
  %sw2 = icmp eq i32 %la1, %pa0
  %swapped = and i1 %sw1, %sw2
  %bad_asym = and i1 %is_asym, %swapped
  br i1 %bad_asym, label %ret.false, label %chk.func

chk.func:
  ; Functional (flag 16): forbid p(A,B), p(A,C) with B != C
  %func_m = and i32 %flags, 16
  %is_func = icmp ne i32 %func_m, 0
  %eq_a0 = icmp eq i32 %la0, %pa0
  %neq_a1 = icmp ne i32 %la1, %pa1
  %fn_conf = and i1 %eq_a0, %neq_a1
  %bad_func = and i1 %is_func, %fn_conf
  br i1 %bad_func, label %ret.false, label %step

step:
  %i.next = add i32 %i, 1
  br label %loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Public: Advance generator to next valid, unpruned clause and write to %out_clause.
; Returns true if a clause was produced, false if search space exhausted.
define i1 @ip_gen_next_clause(ptr %gen, ptr %kb, ptr %bkcons, ptr %prune, ptr %out_clause) {
entry:
  %p_pool = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 0
  %p_psz = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 1
  %p_har = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 3
  %p_mb = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 5
  %p_tlen = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 7
  %p_depth = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 8
  %pool = load ptr, ptr %p_pool, align 8
  %psz = load i32, ptr %p_psz, align 4
  %har = load i32, ptr %p_har, align 4
  %mb = load i32, ptr %p_mb, align 4
  %cur_clause = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 15
  %cl_sz_ptr = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_ptr to i64
  %lit_sz_ptr = getelementptr %IpLiteral, ptr null, i32 1
  %lit_sz = ptrtoint ptr %lit_sz_ptr to i64
  br label %dfs.loop

dfs.loop:
  %tlen = load i32, ptr %p_tlen, align 4
  %done_all = icmp sgt i32 %tlen, %mb
  br i1 %done_all, label %ret.false, label %dfs.step

dfs.step:
  %d = load i32, ptr %p_depth, align 4
  %p_ni = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 10, i32 %d
  %idx = load i32, ptr %p_ni, align 4
  ; Remaining literals needed = tlen - d; need psz - idx >= tlen - d
  %rem_need = sub i32 %tlen, %d
  %rem_avail = sub i32 %psz, %idx
  %enough = icmp sge i32 %rem_avail, %rem_need
  br i1 %enough, label %try.lit, label %backtrack

backtrack:
  %at_root = icmp eq i32 %d, 0
  br i1 %at_root, label %next.len, label %pop.depth

pop.depth:
  %d_prev = sub i32 %d, 1
  store i32 %d_prev, ptr %p_depth, align 4
  br label %dfs.loop

next.len:
  %tlen1 = add i32 %tlen, 1
  store i32 %tlen1, ptr %p_tlen, align 4
  store i32 0, ptr %p_depth, align 4
  %p_ni0 = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 10, i32 0
  store i32 0, ptr %p_ni0, align 4
  br label %dfs.loop

try.lit:
  ; Advance next_idx[d] immediately so backtracking/resuming moves to idx+1
  %idx1 = add i32 %idx, 1
  store i32 %idx1, ptr %p_ni, align 4
  %lit = getelementptr inbounds %IpLiteral, ptr %pool, i32 %idx

  ; 1. Canonical variable ordering + type consistency check
  %p_mv_d = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 11, i32 %d
  %p_uv_d = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 12, i32 %d
  %p_pm_d = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 13, i32 %d
  %mv_cur = load i32, ptr %p_mv_d, align 4
  %uv_cur = load i32, ptr %p_uv_d, align 4
  %pm_cur = load i64, ptr %p_pm_d, align 8

  %d1 = add i32 %d, 1
  %vt_src = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 14, i32 %d, i32 0
  %vt_dst = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 14, i32 %d1, i32 0
  call void @llvm.memcpy.p0.p0.i64(ptr %vt_dst, ptr %vt_src, i64 64, i1 false)

  %p_lpid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_lar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %lpid = load i32, ptr %p_lpid, align 4
  %lar = load i32, ptr %p_lar, align 4
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %lpid)
  %p_pht = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 4
  %p_has_ty = load i32, ptr %p_pht, align 4
  %chk_ty = icmp ne i32 %p_has_ty, 0
  br label %arg.chk.loop

arg.chk.loop:
  %ak = phi i32 [ 0, %try.lit ], [ %ak.next, %arg.chk.step ]
  %mv_run = phi i32 [ %mv_cur, %try.lit ], [ %mv_run.next, %arg.chk.step ]
  %uv_run = phi i32 [ %uv_cur, %try.lit ], [ %uv_run.next, %arg.chk.step ]
  %ak_more = icmp slt i32 %ak, %lar
  br i1 %ak_more, label %arg.chk.body, label %arg.chk.ok

arg.chk.body:
  %p_av = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 %ak
  %av = load i32, ptr %p_av, align 4
  ; Canonical order: av <= mv_run + 1
  %mv_lim = add i32 %mv_run, 1
  %too_high = icmp sgt i32 %av, %mv_lim
  br i1 %too_high, label %dfs.loop, label %arg.upd.mv

arg.upd.mv:
  %is_new_max = icmp sgt i32 %av, %mv_run
  %mv_run.next = select i1 %is_new_max, i32 %av, i32 %mv_run
  %vbit = shl i32 1, %av
  %uv_run.next = or i32 %uv_run, %vbit
  br i1 %chk_ty, label %arg.ty, label %arg.chk.step

arg.ty:
  %p_pt = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 6, i32 %ak
  %pt = load i32, ptr %p_pt, align 4
  %p_vt = getelementptr inbounds i32, ptr %vt_dst, i32 %av
  %cur_vt = load i32, ptr %p_vt, align 4
  %vt_unset = icmp slt i32 %cur_vt, 0
  br i1 %vt_unset, label %arg.ty.set, label %arg.ty.cmp

arg.ty.set:
  store i32 %pt, ptr %p_vt, align 4
  br label %arg.chk.step

arg.ty.cmp:
  %teq = icmp eq i32 %cur_vt, %pt
  br i1 %teq, label %arg.chk.step, label %dfs.loop

arg.chk.step:
  %ak.next = add i32 %ak, 1
  br label %arg.chk.loop

arg.chk.ok:
  ; 2. Pairwise BK constraints & only_once check
  %bk_ok = call i1 @check_pairwise_bk(ptr %kb, ptr %bkcons, ptr %cur_clause, i32 %d, ptr %lit)
  br i1 %bk_ok, label %place.lit, label %dfs.loop

place.lit:
  ; Copy literal into cur_clause.body[d] and update num_body = d + 1
  %dst_lit = getelementptr inbounds %IpClause, ptr %cur_clause, i32 0, i32 3, i32 %d
  call void @llvm.memcpy.p0.p0.i64(ptr %dst_lit, ptr %lit, i64 %lit_sz, i1 false)
  %p_cnb = getelementptr inbounds %IpClause, ptr %cur_clause, i32 0, i32 1
  store i32 %d1, ptr %p_cnb, align 4
  %nvars = add i32 %mv_run, 1
  %p_cnv = getelementptr inbounds %IpClause, ptr %cur_clause, i32 0, i32 2
  store i32 %nvars, ptr %p_cnv, align 4

  ; Update pred_mask
  %pm_bit_i = and i32 %lpid, 63
  %pm_sh = zext i32 %pm_bit_i to i64
  %pm_bit = shl i64 1, %pm_sh
  %pm_new = or i64 %pm_cur, %pm_bit

  ; 3. At leaves (95%+ of DFS nodes), run cheap 2-instruction head-var/connectedness
  ;    and direction checks BEFORE the heavier nogood scan. At internal nodes, prune
  ;    whole subtrees early with incremental LFF nogood checking.
  %is_leaf = icmp eq i32 %d1, %tlen
  br i1 %is_leaf, label %leaf.check, label %int.prune

int.prune:
  %pruned_int = call i1 @ip_prune_is_pruned(ptr %prune, ptr %cur_clause, i64 %pm_new)
  br i1 %pruned_int, label %dfs.loop, label %push.depth

push.depth:
  %p_mv_n = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 11, i32 %d1
  %p_uv_n = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 12, i32 %d1
  %p_pm_n = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 13, i32 %d1
  %p_ni_n = getelementptr inbounds %IpGenState, ptr %gen, i32 0, i32 10, i32 %d1
  store i32 %mv_run, ptr %p_mv_n, align 4
  store i32 %uv_run, ptr %p_uv_n, align 4
  store i64 %pm_new, ptr %p_pm_n, align 8
  store i32 %idx1, ptr %p_ni_n, align 4
  store i32 %d1, ptr %p_depth, align 4
  br label %dfs.loop

leaf.check:
  %p_kbf = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 24
  %kbf = load i32, ptr %p_kbf, align 4
  %conn = call i1 @clause_is_connected(ptr %cur_clause, i32 %har, i32 %uv_run, i32 %kbf)
  br i1 %conn, label %leaf.dir.check, label %dfs.loop

leaf.dir.check:
  %dir_ok = call i1 @clause_respects_directions(ptr %kb, ptr %cur_clause)
  br i1 %dir_ok, label %leaf.prune.check, label %dfs.loop

leaf.prune.check:
  %pruned_leaf = call i1 @ip_prune_is_pruned(ptr %prune, ptr %cur_clause, i64 %pm_new)
  br i1 %pruned_leaf, label %dfs.loop, label %leaf.red.check

leaf.red.check:
  %is_red = call i1 @ip_prune_has_redundant_literal(ptr %cur_clause)
  br i1 %is_red, label %dfs.loop, label %emit.clause

emit.clause:
  call void @llvm.memcpy.p0.p0.i64(ptr %out_clause, ptr %cur_clause, i64 %cl_sz, i1 false)
  ret i1 true

ret.false:
  ret i1 false
}
