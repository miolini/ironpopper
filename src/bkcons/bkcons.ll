; ============================================================================
; IronPopper — src/bkcons/bkcons.ll
; Pure no_std Background Knowledge Constraint Discovery.
; Replaces `popper/bkcons.py` (which queried SWI-Prolog for BK properties).
;
; Discovers per-predicate and pairwise relational constraints directly from %IpKB:
;   - is_empty[p]       : predicate has 0 facts
;   - is_irreflexive[p] : arity 2, no fact p(x, x)
;   - is_asymmetric[p]  : arity 2, no facts p(x, y) & p(y, x)
;   - is_symmetric[p]   : arity 2, p(x, y) => p(y, x)
;   - is_functional[p]  : arity 2, p(x, y) & p(x, z) => y == z
;   - disjoint_unary    : bitmatrix of disjoint unary predicates (arity 1)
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

; Per-predicate flags bitmask:
;   bit 0 (1)  = empty
;   bit 1 (2)  = irreflexive
;   bit 2 (4)  = asymmetric
;   bit 3 (8)  = symmetric
;   bit 4 (16) = functional
%IpBkCons = type {
  i32,         ; 0: num_preds
  i32,         ; 1: pad
  ptr,         ; 2: pred_flags (i32[num_preds])
  ptr          ; 3: disjoint_unary (i8[num_preds * num_preds], 1 if disjoint)
}

declare ptr @ip_arena_calloc(ptr, i64, i64)
declare ptr @ip_kb_pred_info(ptr, i32)
declare i1  @ip_kb_has_fact(ptr, i32, ptr)
declare i32 @ip_kb_arg0_bucket(ptr, i32, i32)
declare i32 @ip_builtin_kind(ptr, i32)
declare i1  @ip_kb_has_bk_rules(ptr, i32)

; Analyze %kb and populate %bkcons (allocated from %kb->arena).
; Returns IP_OK (0) or IP_ERR_OOM (1).
define i32 @ip_bkcons_infer(ptr %kb, ptr %bkcons) {
entry:
  %p_arena = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 0
  %arena = load ptr, ptr %p_arena, align 8
  %p_np = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 5
  %np = load i32, ptr %p_np, align 4
  %np64 = zext i32 %np to i64
  %fbytes = shl i64 %np64, 2
  %flags = call ptr @ip_arena_calloc(ptr %arena, i64 %fbytes, i64 4)
  %dbytes = mul i64 %np64, %np64
  %disj = call ptr @ip_arena_calloc(ptr %arena, i64 %dbytes, i64 1)
  %n1 = icmp eq ptr %flags, null
  %n2 = icmp eq ptr %disj, null
  %oom = or i1 %n1, %n2
  br i1 %oom, label %err.oom, label %init

init:
  %b0 = getelementptr inbounds %IpBkCons, ptr %bkcons, i32 0, i32 0
  %b2 = getelementptr inbounds %IpBkCons, ptr %bkcons, i32 0, i32 2
  %b3 = getelementptr inbounds %IpBkCons, ptr %bkcons, i32 0, i32 3
  store i32 %np, ptr %b0, align 4
  store ptr %flags, ptr %b2, align 8
  store ptr %disj, ptr %b3, align 8
  %rev_args = alloca [2 x i32], align 4
  br label %pred.loop

pred.loop:
  %p = phi i32 [ 0, %init ], [ %p.next, %pred.step ]
  %pmore = icmp slt i32 %p, %np
  br i1 %pmore, label %pred.body, label %unary.init

pred.body:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %p)
  %p_isb = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 3
  %isb = load i32, ptr %p_isb, align 4
  %chk_p = icmp ne i32 %isb, 0
  br i1 %chk_p, label %pred.check.cnt, label %pred.step

pred.check.cnt:
  %p_fc = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 8
  %fc = load i32, ptr %p_fc, align 4
  %is_empty = icmp sle i32 %fc, 0
  br i1 %is_empty, label %mark.empty, label %pred.check.ar2

mark.empty:
  ; Check if this predicate is a built-in or has derived BK Horn rules before marking empty
  %bkind = call i32 @ip_builtin_kind(ptr %kb, i32 %p)
  %is_builtin = icmp ne i32 %bkind, 0
  br i1 %is_builtin, label %mark.builtin, label %chk.bkrule

chk.bkrule:
  %has_bkr = call i1 @ip_kb_has_bk_rules(ptr %kb, i32 %p)
  br i1 %has_bkr, label %pred.step, label %do.mark.empty

mark.builtin:
  ; Functional, irreflexive, asymmetric binary builtins:
  ; head(1), tail(2), last(4), inc(10), dec(11), len(14), up(15), down(16), right(17), left(18)
  %pf_b = getelementptr inbounds i32, ptr %flags, i32 %p
  %is_fn = icmp eq i32 %bkind, 1
  %is_fn2 = icmp eq i32 %bkind, 2
  %is_fn4 = icmp eq i32 %bkind, 4
  %is_fn10 = icmp eq i32 %bkind, 10
  %is_fn11 = icmp eq i32 %bkind, 11
  %is_fn14 = icmp eq i32 %bkind, 14
  %is_fn15 = icmp sge i32 %bkind, 15
  %is_fn18 = icmp sle i32 %bkind, 18
  %is_rob = and i1 %is_fn15, %is_fn18
  %f_a = or i1 %is_fn, %is_fn2
  %f_b = or i1 %is_fn4, %is_fn10
  %f_c = or i1 %is_fn11, %is_fn14
  %f_ab = or i1 %f_a, %f_b
  %f_cr = or i1 %f_c, %is_rob
  %f_all = or i1 %f_ab, %f_cr
  %bflags = select i1 %f_all, i32 22, i32 0
  store i32 %bflags, ptr %pf_b, align 4
  br label %pred.step

do.mark.empty:
  %pf_e = getelementptr inbounds i32, ptr %flags, i32 %p
  store i32 1, ptr %pf_e, align 4
  br label %pred.step

pred.check.ar2:
  %p_ar = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 1
  %ar = load i32, ptr %p_ar, align 4
  %is_ar2 = icmp eq i32 %ar, 2
  br i1 %is_ar2, label %ar2.init, label %pred.step

ar2.init:
  %p_facts = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 10
  %facts = load ptr, ptr %p_facts, align 8
  %p_a0n = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 16
  %a0n = load ptr, ptr %p_a0n, align 8
  br label %ar2.loop

ar2.loop:
  %fi = phi i32 [ 0, %ar2.init ], [ %fi.next, %ar2.step ]
  %irref = phi i1 [ true, %ar2.init ], [ %irref.next, %ar2.step ]
  %asym = phi i1 [ true, %ar2.init ], [ %asym.next, %ar2.step ]
  %sym = phi i1 [ true, %ar2.init ], [ %sym.next, %ar2.step ]
  %func = phi i1 [ true, %ar2.init ], [ %func.next, %ar2.step ]
  %fmore = icmp slt i32 %fi, %fc
  br i1 %fmore, label %ar2.body, label %ar2.done

ar2.body:
  %off = shl i32 %fi, 1
  %px = getelementptr inbounds i32, ptr %facts, i32 %off
  %off1 = add i32 %off, 1
  %py = getelementptr inbounds i32, ptr %facts, i32 %off1
  %x = load i32, ptr %px, align 4
  %y = load i32, ptr %py, align 4

  ; Irreflexivity: x == y falsifies irref
  %xy_eq = icmp eq i32 %x, %y
  %not_eq = xor i1 %xy_eq, true
  %irref.next = and i1 %irref, %not_eq

  ; Check reverse fact p(y, x)
  %r0 = getelementptr inbounds [2 x i32], ptr %rev_args, i32 0, i32 0
  %r1 = getelementptr inbounds [2 x i32], ptr %rev_args, i32 0, i32 1
  store i32 %y, ptr %r0, align 4
  store i32 %x, ptr %r1, align 4
  %has_rev = call i1 @ip_kb_has_fact(ptr %kb, i32 %p, ptr %rev_args)
  %not_rev = xor i1 %has_rev, true
  %asym.next = and i1 %asym, %not_rev
  %sym.next = and i1 %sym, %has_rev

  ; Check functionality: if still functional, check if another fact has same x and different y
  br i1 %func, label %chk.func, label %ar2.step.nofunc

chk.func:
  %fi0 = call i32 @ip_kb_arg0_bucket(ptr %kb, i32 %p, i32 %x)
  br label %func.loop

func.loop:
  %fj = phi i32 [ %fi0, %chk.func ], [ %fj.next, %fn.chain.next ]
  %fj_valid = icmp sge i32 %fj, 0
  br i1 %fj_valid, label %func.body, label %func.ok

func.body:
  %joff = shl i32 %fj, 1
  %pjx = getelementptr inbounds i32, ptr %facts, i32 %joff
  %joff1 = add i32 %joff, 1
  %pjy = getelementptr inbounds i32, ptr %facts, i32 %joff1
  %jx = load i32, ptr %pjx, align 4
  %jy = load i32, ptr %pjy, align 4
  %same_x = icmp eq i32 %jx, %x
  %diff_y = icmp ne i32 %jy, %y
  %conflict = and i1 %same_x, %diff_y
  br i1 %conflict, label %func.fail, label %fn.chain.next

fn.chain.next:
  %p_nj = getelementptr inbounds i32, ptr %a0n, i32 %fj
  %fj.next = load i32, ptr %p_nj, align 4
  br label %func.loop

func.ok:
  br label %ar2.step

func.fail:
  br label %ar2.step

ar2.step.nofunc:
  br label %ar2.step

ar2.step:
  %func.next = phi i1 [ true, %func.ok ], [ false, %func.fail ], [ false, %ar2.step.nofunc ]
  %fi.next = add i32 %fi, 1
  br label %ar2.loop

ar2.done:
  %m1 = select i1 %irref, i32 2, i32 0
  %m2 = select i1 %asym, i32 4, i32 0
  %m3 = select i1 %sym, i32 8, i32 0
  %m4 = select i1 %func, i32 16, i32 0
  %m12 = or i32 %m1, %m2
  %m34 = or i32 %m3, %m4
  %mask = or i32 %m12, %m34
  %pf = getelementptr inbounds i32, ptr %flags, i32 %p
  store i32 %mask, ptr %pf, align 4
  br label %pred.step

pred.step:
  %p.next = add i32 %p, 1
  br label %pred.loop

; Pairwise disjointness for unary body predicates (arity == 1)
unary.init:
  %q_arg = alloca [1 x i32], align 4
  br label %u1.loop

u1.loop:
  %p1 = phi i32 [ 0, %unary.init ], [ %p1.next, %u1.step ]
  %u1m = icmp slt i32 %p1, %np
  br i1 %u1m, label %u1.chk, label %bin.init

u1.chk:
  %pi1 = call ptr @ip_kb_pred_info(ptr %kb, i32 %p1)
  %b1 = getelementptr inbounds %IpPredInfo, ptr %pi1, i32 0, i32 3
  %ar1p = getelementptr inbounds %IpPredInfo, ptr %pi1, i32 0, i32 1
  %fc1p = getelementptr inbounds %IpPredInfo, ptr %pi1, i32 0, i32 8
  %isb1 = load i32, ptr %b1, align 4
  %ar1 = load i32, ptr %ar1p, align 4
  %fc1 = load i32, ptr %fc1p, align 4
  %ok1a = icmp ne i32 %isb1, 0
  %ok1b = icmp eq i32 %ar1, 1
  %ok1c = icmp sgt i32 %fc1, 0
  %ok1ab = and i1 %ok1a, %ok1b
  %ok1 = and i1 %ok1ab, %ok1c
  br i1 %ok1, label %u2.init, label %u1.step

u2.init:
  %f1p = getelementptr inbounds %IpPredInfo, ptr %pi1, i32 0, i32 10
  %facts1 = load ptr, ptr %f1p, align 8
  %p2_0 = add i32 %p1, 1
  br label %u2.loop

u2.loop:
  %p2 = phi i32 [ %p2_0, %u2.init ], [ %p2.next, %u2.step ]
  %u2m = icmp slt i32 %p2, %np
  br i1 %u2m, label %u2.chk, label %u1.step

u2.chk:
  %pi2 = call ptr @ip_kb_pred_info(ptr %kb, i32 %p2)
  %b2p = getelementptr inbounds %IpPredInfo, ptr %pi2, i32 0, i32 3
  %ar2p = getelementptr inbounds %IpPredInfo, ptr %pi2, i32 0, i32 1
  %fc2p = getelementptr inbounds %IpPredInfo, ptr %pi2, i32 0, i32 8
  %isb2 = load i32, ptr %b2p, align 4
  %ar2 = load i32, ptr %ar2p, align 4
  %fc2 = load i32, ptr %fc2p, align 4
  %ok2a = icmp ne i32 %isb2, 0
  %ok2b = icmp eq i32 %ar2, 1
  %ok2c = icmp sgt i32 %fc2, 0
  %ok2ab = and i1 %ok2a, %ok2b
  %ok2 = and i1 %ok2ab, %ok2c
  br i1 %ok2, label %u.cmp.loop, label %u2.step

u.cmp.loop:
  %k = phi i32 [ 0, %u2.chk ], [ %k.next, %u.cmp.step ]
  %kmore = icmp slt i32 %k, %fc1
  br i1 %kmore, label %u.cmp.body, label %u.mark.disj

u.cmp.body:
  %pk = getelementptr inbounds i32, ptr %facts1, i32 %k
  %usym = load i32, ptr %pk, align 4
  store i32 %usym, ptr %q_arg, align 4
  %ov = call i1 @ip_kb_has_fact(ptr %kb, i32 %p2, ptr %q_arg)
  br i1 %ov, label %u2.step, label %u.cmp.step

u.cmp.step:
  %k.next = add i32 %k, 1
  br label %u.cmp.loop

u.mark.disj:
  %p1_np = mul i32 %p1, %np
  %idx12 = add i32 %p1_np, %p2
  %pd12 = getelementptr inbounds i8, ptr %disj, i32 %idx12
  store i8 1, ptr %pd12, align 1
  %p2_np = mul i32 %p2, %np
  %idx21 = add i32 %p2_np, %p1
  %pd21 = getelementptr inbounds i8, ptr %disj, i32 %idx21
  store i8 1, ptr %pd21, align 1
  br label %u2.step

u2.step:
  %p2.next = add i32 %p2, 1
  br label %u2.loop

u1.step:
  %p1.next = add i32 %p1, 1
  br label %u1.loop

; Pairwise binary disjointness (bit 1 = 2) and implication (bit 2 = 4) for arity-2 body preds
bin.init:
  br label %b1.loop

b1.loop:
  %bp1 = phi i32 [ 0, %bin.init ], [ %bp1.next, %b1.step ]
  %b1m = icmp slt i32 %bp1, %np
  br i1 %b1m, label %b1.chk, label %done

b1.chk:
  %bpi1 = call ptr @ip_kb_pred_info(ptr %kb, i32 %bp1)
  %bb1p = getelementptr inbounds %IpPredInfo, ptr %bpi1, i32 0, i32 3
  %ba1p = getelementptr inbounds %IpPredInfo, ptr %bpi1, i32 0, i32 1
  %bfc1p = getelementptr inbounds %IpPredInfo, ptr %bpi1, i32 0, i32 8
  %bisb1 = load i32, ptr %bb1p, align 4
  %bar1 = load i32, ptr %ba1p, align 4
  %bfc1 = load i32, ptr %bfc1p, align 4
  %bok1a = icmp ne i32 %bisb1, 0
  %bok1b = icmp eq i32 %bar1, 2
  %bok1c = icmp sgt i32 %bfc1, 0
  %bok1d = icmp sle i32 %bfc1, 2000
  %bok1ab = and i1 %bok1a, %bok1b
  %bok1cd = and i1 %bok1c, %bok1d
  %bok1 = and i1 %bok1ab, %bok1cd
  br i1 %bok1, label %b2.init, label %b1.step

b2.init:
  %bf1p = getelementptr inbounds %IpPredInfo, ptr %bpi1, i32 0, i32 10
  %bfacts1 = load ptr, ptr %bf1p, align 8
  br label %b2.loop

b2.loop:
  %bp2 = phi i32 [ 0, %b2.init ], [ %bp2.next, %b2.step ]
  %b2m = icmp slt i32 %bp2, %np
  br i1 %b2m, label %b2.chk, label %b1.step

b2.chk:
  %same_bp = icmp eq i32 %bp1, %bp2
  br i1 %same_bp, label %b2.step, label %b2.chk2

b2.chk2:
  %bpi2 = call ptr @ip_kb_pred_info(ptr %kb, i32 %bp2)
  %bb2p = getelementptr inbounds %IpPredInfo, ptr %bpi2, i32 0, i32 3
  %ba2p = getelementptr inbounds %IpPredInfo, ptr %bpi2, i32 0, i32 1
  %bfc2p = getelementptr inbounds %IpPredInfo, ptr %bpi2, i32 0, i32 8
  %bisb2 = load i32, ptr %bb2p, align 4
  %bar2 = load i32, ptr %ba2p, align 4
  %bfc2 = load i32, ptr %bfc2p, align 4
  %bok2a = icmp ne i32 %bisb2, 0
  %bok2b = icmp eq i32 %bar2, 2
  %bok2c = icmp sgt i32 %bfc2, 0
  %bok2ab = and i1 %bok2a, %bok2b
  %bok2 = and i1 %bok2ab, %bok2c
  br i1 %bok2, label %b.cmp.loop, label %b2.step

b.cmp.loop:
  %bk = phi i32 [ 0, %b2.chk2 ], [ %bk.next, %b.cmp.step ]
  %any_hit = phi i1 [ false, %b2.chk2 ], [ %any_hit.next, %b.cmp.step ]
  %all_hit = phi i1 [ true, %b2.chk2 ], [ %all_hit.next, %b.cmp.step ]
  %bkm = icmp slt i32 %bk, %bfc1
  br i1 %bkm, label %b.cmp.body, label %b.cmp.done

b.cmp.body:
  %boff = shl i32 %bk, 1
  %bfargs = getelementptr inbounds i32, ptr %bfacts1, i32 %boff
  %bhit = call i1 @ip_kb_has_fact(ptr %kb, i32 %bp2, ptr %bfargs)
  %any_hit.next = or i1 %any_hit, %bhit
  %all_hit.next = and i1 %all_hit, %bhit
  ; Early exit if both any_hit == true and all_hit == false (neither disjoint nor implies)
  %not_all = xor i1 %all_hit.next, true
  %neither = and i1 %any_hit.next, %not_all
  br i1 %neither, label %b2.step, label %b.cmp.step

b.cmp.step:
  %bk.next = add i32 %bk, 1
  br label %b.cmp.loop

b.cmp.done:
  %is_disj = xor i1 %any_hit, true
  %m_disj = select i1 %is_disj, i8 2, i8 0
  %m_imp = select i1 %all_hit, i8 4, i8 0
  %bmask = or i8 %m_disj, %m_imp
  %bp1_np = mul i32 %bp1, %np
  %bidx = add i32 %bp1_np, %bp2
  %pbd = getelementptr inbounds i8, ptr %disj, i32 %bidx
  %old_bd = load i8, ptr %pbd, align 1
  %new_bd = or i8 %old_bd, %bmask
  store i8 %new_bd, ptr %pbd, align 1
  br label %b2.step

b2.step:
  %bp2.next = add i32 %bp2, 1
  br label %b2.loop

b1.step:
  %bp1.next = add i32 %bp1, 1
  br label %b1.loop

done:
  ret i32 0

err.oom:
  ret i32 1
}

; Accessor: get flags bitmask for %pred_id.
define i32 @ip_bkcons_flags(ptr %bkcons, i32 %pred_id) {
entry:
  %p_fl = getelementptr inbounds %IpBkCons, ptr %bkcons, i32 0, i32 2
  %fl = load ptr, ptr %p_fl, align 8
  %p = getelementptr inbounds i32, ptr %fl, i32 %pred_id
  %v = load i32, ptr %p, align 4
  ret i32 %v
}

; Accessor: check if two unary predicates are disjoint (bit 0).
define i1 @ip_bkcons_unary_disjoint(ptr %bkcons, i32 %p1, i32 %p2) {
entry:
  %p_np = getelementptr inbounds %IpBkCons, ptr %bkcons, i32 0, i32 0
  %np = load i32, ptr %p_np, align 4
  %p_d = getelementptr inbounds %IpBkCons, ptr %bkcons, i32 0, i32 3
  %disj = load ptr, ptr %p_d, align 8
  %row = mul i32 %p1, %np
  %idx = add i32 %row, %p2
  %pd = getelementptr inbounds i8, ptr %disj, i32 %idx
  %v = load i8, ptr %pd, align 1
  %b0 = and i8 %v, 1
  %res = icmp ne i8 %b0, 0
  ret i1 %res
}

; Accessor: check if two binary predicates are disjoint (bit 1) or one implies the other (bit 2).
define i1 @ip_bkcons_binary_forbid_same(ptr %bkcons, i32 %p1, i32 %p2) {
entry:
  %p_np = getelementptr inbounds %IpBkCons, ptr %bkcons, i32 0, i32 0
  %np = load i32, ptr %p_np, align 4
  %p_d = getelementptr inbounds %IpBkCons, ptr %bkcons, i32 0, i32 3
  %disj = load ptr, ptr %p_d, align 8
  %row1 = mul i32 %p1, %np
  %idx1 = add i32 %row1, %p2
  %pd1 = getelementptr inbounds i8, ptr %disj, i32 %idx1
  %v1 = load i8, ptr %pd1, align 1
  %row2 = mul i32 %p2, %np
  %idx2 = add i32 %row2, %p1
  %pd2 = getelementptr inbounds i8, ptr %disj, i32 %idx2
  %v2 = load i8, ptr %pd2, align 1
  %both = or i8 %v1, %v2
  %b12 = and i8 %both, 6
  %res = icmp ne i8 %b12, 0
  ret i1 %res
}
