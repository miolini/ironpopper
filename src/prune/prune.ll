; ============================================================================
; IronPopper — src/prune/prune.ll
; Pure no_std Theta-Subsumption & Failure Constraint (Nogood) Store.
; Replaces `popper/subsume.py` and specialization constraint propagation.
;
; A specialization nogood is a clause pattern P = (head, body[0..k-1]) along
; with a 64-bit predicate signature bitmask `pred_mask` for O(1) fast-reject.
; A candidate clause C is pruned if there exists a head-preserving variable
; substitution theta such that every literal in P maps to a literal in C.
; ============================================================================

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

; SoA layout inside %IpPruneStore.nogoods buffer:
;   [0 .. cap-1]: %IpNogoodHot (24 bytes each -> 1024 entries = 24 KB, 100% L1d cache resident!)
;   [cap * 24 ..]: %IpNogoodBody ([4 x %IpLiteral], 160 bytes each, cold!)
%IpNogoodHot = type {
  i64,              ; 0: pred_mask (bit (pred_id & 63) for each body lit)
  i64,              ; 1: hv_sig (64-bit head-variable-preserving literal signature)
  i32,              ; 2: head_arity
  i32               ; 3: num_body (<= 4)
}

%IpNogoodBody = type {
  [4 x %IpLiteral]  ; 0: body[4]
}

%IpPruneStore = type {
  ptr,   ; 0: arena
  ptr,   ; 1: nogoods (%IpNogood*)
  i32,   ; 2: count
  i32    ; 3: cap
}

declare ptr @ip_arena_alloc(ptr, i64, i64)
declare i1  @ip_tester_has_any_pos(ptr, ptr)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)

; Compute 64-bit predicate signature bitmask of a clause's body literals.
define i64 @ip_clause_pred_mask(ptr %clause) {
entry:
  %p_nb = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %mask = phi i64 [ 0, %entry ], [ %mask.next, %step ]
  %more = icmp slt i32 %i, %nb
  br i1 %more, label %body, label %done

body:
  %p_pid = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %i, i32 0
  %pid = load i32, ptr %p_pid, align 4
  %pid_m = and i32 %pid, 63
  %sh = zext i32 %pid_m to i64
  %bit = shl i64 1, %sh
  %mask.next = or i64 %mask, %bit
  br label %step

step:
  %i.next = add i32 %i, 1
  br label %loop

done:
  ret i64 %mask
}

; Recursive backtracking theta-subsumption check:
; Can pattern literals pat_body[pi..pat_nb-1] be mapped into cand_body[0..cand_nb-1]
; extending partial variable substitution theta[16] (with mapped_mask)?
define internal i1 @subsume_dfs(
    ptr %pat_body, i32 %pat_nb, i32 %pi,
    ptr %cand_body, i32 %cand_nb,
    ptr %theta, i32 %mapped_mask) {
entry:
  %done = icmp sge i32 %pi, %pat_nb
  br i1 %done, label %ret.true, label %lit.init

lit.init:
  %plit = getelementptr inbounds %IpLiteral, ptr %pat_body, i32 %pi
  %p_ppid = getelementptr inbounds %IpLiteral, ptr %plit, i32 0, i32 0
  %p_par = getelementptr inbounds %IpLiteral, ptr %plit, i32 0, i32 1
  %ppid = load i32, ptr %p_ppid, align 4
  %par = load i32, ptr %p_par, align 4
  %saved_theta = alloca [16 x i32], align 4
  br label %cand.loop

cand.loop:
  %ci = phi i32 [ 0, %lit.init ], [ %ci.next, %cand.step ]
  %more = icmp slt i32 %ci, %cand_nb
  br i1 %more, label %chk.pred, label %ret.false

chk.pred:
  %clit = getelementptr inbounds %IpLiteral, ptr %cand_body, i32 %ci
  %p_cpid = getelementptr inbounds %IpLiteral, ptr %clit, i32 0, i32 0
  %cpid = load i32, ptr %p_cpid, align 4
  %peq = icmp eq i32 %cpid, %ppid
  br i1 %peq, label %try.match, label %cand.step

try.match:
  ; Copy theta to saved_theta (64 bytes) so we can extend cleanly
  call void @llvm.memcpy.p0.p0.i64(ptr %saved_theta, ptr %theta, i64 64, i1 false)
  br label %arg.loop

arg.loop:
  %k = phi i32 [ 0, %try.match ], [ %k.next, %arg.step ]
  %mm = phi i32 [ %mapped_mask, %try.match ], [ %mm.next, %arg.step ]
  %kmore = icmp slt i32 %k, %par
  br i1 %kmore, label %arg.body, label %match.ok

arg.body:
  %p_pv = getelementptr inbounds %IpLiteral, ptr %plit, i32 0, i32 2, i32 %k
  %p_cv = getelementptr inbounds %IpLiteral, ptr %clit, i32 0, i32 2, i32 %k
  %pv = load i32, ptr %p_pv, align 4
  %cv = load i32, ptr %p_cv, align 4
  %bit = shl i32 1, %pv
  %is_m = and i32 %mm, %bit
  %mflag = icmp ne i32 %is_m, 0
  %p_th = getelementptr inbounds [16 x i32], ptr %saved_theta, i32 0, i32 %pv
  br i1 %mflag, label %arg.chk, label %arg.bind

arg.chk:
  %cur_v = load i32, ptr %p_th, align 4
  %veq = icmp eq i32 %cur_v, %cv
  br i1 %veq, label %arg.keep, label %cand.step

arg.keep:
  br label %arg.step

arg.bind:
  store i32 %cv, ptr %p_th, align 4
  %mm1 = or i32 %mm, %bit
  br label %arg.step

arg.step:
  %mm.next = phi i32 [ %mm, %arg.keep ], [ %mm1, %arg.bind ]
  %k.next = add i32 %k, 1
  br label %arg.loop

match.ok:
  %pi1 = add i32 %pi, 1
  %ok = call i1 @subsume_dfs(ptr %pat_body, i32 %pat_nb, i32 %pi1, ptr %cand_body, i32 %cand_nb, ptr %saved_theta, i32 %mm)
  br i1 %ok, label %ret.true, label %cand.step

cand.step:
  %ci.next = add i32 %ci, 1
  br label %cand.loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Compute 64-bit head-variable-preserving literal signature of a clause's body.
; Sound under head-preserving theta-subsumption: only hashes (pred_id, pos, var)
; for arguments that are head variables (var < head_arity), which theta must fix.
define internal i64 @clause_hv_sig(ptr %clause) {
entry:
  %p_har = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 0, i32 1
  %har = load i32, ptr %p_har, align 4
  %p_nb = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %sig = phi i64 [ 0, %entry ], [ %sig2, %step ]
  %more = icmp slt i32 %i, %nb
  br i1 %more, label %body, label %done

body:
  %lit = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %i
  %p_pid = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 0
  %p_ar = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 1
  %pid = load i32, ptr %p_pid, align 4
  %ar = load i32, ptr %p_ar, align 4
  %has0 = icmp sge i32 %ar, 1
  br i1 %has0, label %chk0, label %step.no0

chk0:
  %p_v0 = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 0
  %v0 = load i32, ptr %p_v0, align 4
  %is_h0 = icmp slt i32 %v0, %har
  br i1 %is_h0, label %set0, label %chk1.entry

set0:
  %t0a = mul i32 %pid, 13
  %t0b = mul i32 %v0, 7
  %t0c = add i32 %t0a, %t0b
  %t0d = add i32 %t0c, 1
  %b0 = and i32 %t0d, 63
  %sh0 = zext i32 %b0 to i64
  %bit0 = shl i64 1, %sh0
  %sig0 = or i64 %sig, %bit0
  br label %chk1.entry

chk1.entry:
  %sig1 = phi i64 [ %sig, %chk0 ], [ %sig0, %set0 ]
  %has1 = icmp sge i32 %ar, 2
  br i1 %has1, label %chk1, label %step.no1

chk1:
  %p_v1 = getelementptr inbounds %IpLiteral, ptr %lit, i32 0, i32 2, i32 1
  %v1 = load i32, ptr %p_v1, align 4
  %is_h1 = icmp slt i32 %v1, %har
  br i1 %is_h1, label %set1, label %step.no1

set1:
  %t1a = mul i32 %pid, 19
  %t1b = mul i32 %v1, 11
  %t1c = add i32 %t1a, %t1b
  %t1d = add i32 %t1c, 3
  %b1 = and i32 %t1d, 63
  %sh1 = zext i32 %b1 to i64
  %bit1 = shl i64 1, %sh1
  %sig1b = or i64 %sig1, %bit1
  br label %step

step.no0:
  br label %step

step.no1:
  br label %step

step:
  %sig2 = phi i64 [ %sig, %step.no0 ], [ %sig1, %step.no1 ], [ %sig1b, %set1 ]
  %i.next = add i32 %i, 1
  br label %loop

done:
  ret i64 %sig
}

; Public: Check if head-preserving theta-subsumption holds: %pat_body <=_theta %cand_clause.
define i1 @ip_prune_subsumes(ptr %pat_body, i32 %pat_nb, i32 %head_arity, ptr %cand_clause) {
entry:
  %p_cnb = getelementptr inbounds %IpClause, ptr %cand_clause, i32 0, i32 1
  %cnb = load i32, ptr %p_cnb, align 4
  %too_small = icmp slt i32 %cnb, %pat_nb
  br i1 %too_small, label %ret.false, label %init.theta

init.theta:
  %theta = alloca [16 x i32], align 4
  ; Identity map on head variables 0..head_arity-1
  br label %h.loop

h.loop:
  %i = phi i32 [ 0, %init.theta ], [ %i.next, %h.step ]
  %hm = phi i32 [ 0, %init.theta ], [ %hm.next, %h.step ]
  %more = icmp slt i32 %i, %head_arity
  br i1 %more, label %h.step, label %run.dfs

h.step:
  %pt = getelementptr inbounds [16 x i32], ptr %theta, i32 0, i32 %i
  store i32 %i, ptr %pt, align 4
  %bit = shl i32 1, %i
  %hm.next = or i32 %hm, %bit
  %i.next = add i32 %i, 1
  br label %h.loop

run.dfs:
  %cand_body = getelementptr inbounds %IpClause, ptr %cand_clause, i32 0, i32 3, i32 0
  %res = call i1 @subsume_dfs(ptr %pat_body, i32 %pat_nb, i32 0, ptr %cand_body, i32 %cnb, ptr %theta, i32 %hm)
  ret i1 %res

ret.false:
  ret i1 false
}

; Initialize %IpPruneStore with initial capacity.
define i32 @ip_prune_init(ptr %store, ptr %arena, i32 %init_cap) {
entry:
  %cap0 = icmp slt i32 %init_cap, 64
  %cap = select i1 %cap0, i32 64, i32 %init_cap
  %hsz_p = getelementptr %IpNogoodHot, ptr null, i32 1
  %hsz = ptrtoint ptr %hsz_p to i64
  %bsz_p = getelementptr %IpNogoodBody, ptr null, i32 1
  %bsz = ptrtoint ptr %bsz_p to i64
  %tot_one = add i64 %hsz, %bsz
  %cap64 = zext i32 %cap to i64
  %bytes = mul i64 %tot_one, %cap64
  %arr = call ptr @ip_arena_alloc(ptr %arena, i64 %bytes, i64 8)
  %is_null = icmp eq ptr %arr, null
  br i1 %is_null, label %err.oom, label %init

init:
  %f0 = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 0
  %f1 = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 1
  %f2 = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 2
  %f3 = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 3
  store ptr %arena, ptr %f0, align 8
  store ptr %arr, ptr %f1, align 8
  store i32 0, ptr %f2, align 4
  store i32 %cap, ptr %f3, align 4
  ret i32 0

err.oom:
  ret i32 1
}

; Add a specialization nogood from %clause (auto-grows in arena).
; Keeps small nogoods (num_body <= 3, up to 1024 entries) to avoid O(N^2) scan blowup.
define i32 @ip_prune_add_nogood(ptr %store, ptr %clause) {
entry:
  %p_cnb = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 1
  %cnb = load i32, ptr %p_cnb, align 4
  %too_big = icmp sgt i32 %cnb, 4
  br i1 %too_big, label %ret.skip, label %chk.limit

chk.limit:
  %f_cnt = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 2
  %cnt = load i32, ptr %f_cnt, align 4
  %at_lim = icmp sge i32 %cnt, 1024
  br i1 %at_lim, label %ret.skip, label %chk.grow

ret.skip:
  ret i32 0

chk.grow:
  %f_cap = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 3
  %f_arr = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 1
  %cap = load i32, ptr %f_cap, align 4
  %arr = load ptr, ptr %f_arr, align 8
  %need_grow = icmp sge i32 %cnt, %cap
  br i1 %need_grow, label %grow, label %insert

grow:
  %f_arena = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 0
  %arena = load ptr, ptr %f_arena, align 8
  %new_cap = shl i32 %cap, 1
  %hsz_p = getelementptr %IpNogoodHot, ptr null, i32 1
  %hsz = ptrtoint ptr %hsz_p to i64
  %bsz_p = getelementptr %IpNogoodBody, ptr null, i32 1
  %bsz = ptrtoint ptr %bsz_p to i64
  %tot_one = add i64 %hsz, %bsz
  %ncap64 = zext i32 %new_cap to i64
  %nbytes = mul i64 %tot_one, %ncap64
  %new_arr = call ptr @ip_arena_alloc(ptr %arena, i64 %nbytes, i64 8)
  %is_null = icmp eq ptr %new_arr, null
  br i1 %is_null, label %err.oom, label %copy.old

copy.old:
  %cnt64 = zext i32 %cnt to i64
  %ocap64 = zext i32 %cap to i64
  ; Copy hot array [0..cnt-1]
  %ohbytes = mul i64 %hsz, %cnt64
  call void @llvm.memcpy.p0.p0.i64(ptr %new_arr, ptr %arr, i64 %ohbytes, i1 false)
  ; Copy cold body array [0..cnt-1] from old offset (cap * hsz) to new offset (new_cap * hsz)
  %old_body_off = mul i64 %hsz, %ocap64
  %new_body_off = mul i64 %hsz, %ncap64
  %old_bodies = getelementptr inbounds i8, ptr %arr, i64 %old_body_off
  %new_bodies = getelementptr inbounds i8, ptr %new_arr, i64 %new_body_off
  %obbytes = mul i64 %bsz, %cnt64
  call void @llvm.memcpy.p0.p0.i64(ptr %new_bodies, ptr %old_bodies, i64 %obbytes, i1 false)
  store ptr %new_arr, ptr %f_arr, align 8
  store i32 %new_cap, ptr %f_cap, align 4
  br label %insert

insert:
  %cur_arr = phi ptr [ %arr, %chk.grow ], [ %new_arr, %copy.old ]
  %cur_cap = phi i32 [ %cap, %chk.grow ], [ %new_cap, %copy.old ]
  %ng_hot = getelementptr inbounds %IpNogoodHot, ptr %cur_arr, i32 %cnt
  %pmask = call i64 @ip_clause_pred_mask(ptr %clause)
  %hvsig = call i64 @clause_hv_sig(ptr %clause)
  %p_har = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 0, i32 1
  %har = load i32, ptr %p_har, align 4
  %p_nb = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4

  %n0 = getelementptr inbounds %IpNogoodHot, ptr %ng_hot, i32 0, i32 0
  %n1 = getelementptr inbounds %IpNogoodHot, ptr %ng_hot, i32 0, i32 1
  %n2 = getelementptr inbounds %IpNogoodHot, ptr %ng_hot, i32 0, i32 2
  %n3 = getelementptr inbounds %IpNogoodHot, ptr %ng_hot, i32 0, i32 3
  store i64 %pmask, ptr %n0, align 8
  store i64 %hvsig, ptr %n1, align 8
  store i32 %har, ptr %n2, align 4
  store i32 %nb, ptr %n3, align 4

  %body_base = getelementptr inbounds %IpNogoodHot, ptr %cur_arr, i32 %cur_cap
  %dst_body = getelementptr inbounds %IpNogoodBody, ptr %body_base, i32 %cnt, i32 0, i32 0
  %src_body = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 0
  %lit_sz_ptr = getelementptr %IpLiteral, ptr null, i32 1
  %lit_sz = ptrtoint ptr %lit_sz_ptr to i64
  %nb64 = zext i32 %nb to i64
  %bbytes = mul i64 %lit_sz, %nb64
  call void @llvm.memcpy.p0.p0.i64(ptr %dst_body, ptr %src_body, i64 %bbytes, i1 false)

  %cnt.next = add i32 %cnt, 1
  store i32 %cnt.next, ptr %f_cnt, align 4
  ret i32 0

err.oom:
  ret i32 1
}

; Check if %cand_clause is pruned (subsumed) by any nogood in %store.
define i1 @ip_prune_is_pruned(ptr %store, ptr %cand_clause, i64 %cand_mask) {
entry:
  %f_cnt = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 2
  %cnt = load i32, ptr %f_cnt, align 4
  %is_empty = icmp sle i32 %cnt, 0
  br i1 %is_empty, label %ret.false, label %setup

setup:
  %f_arr = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 1
  %f_cap = getelementptr inbounds %IpPruneStore, ptr %store, i32 0, i32 3
  %arr = load ptr, ptr %f_arr, align 8
  %cap = load i32, ptr %f_cap, align 4
  %body_base = getelementptr inbounds %IpNogoodHot, ptr %arr, i32 %cap
  %p_cnb = getelementptr inbounds %IpClause, ptr %cand_clause, i32 0, i32 1
  %cnb = load i32, ptr %p_cnb, align 4
  %not_cmask = xor i64 %cand_mask, -1
  %cand_hv = call i64 @clause_hv_sig(ptr %cand_clause)
  %not_chv = xor i64 %cand_hv, -1
  br label %loop

loop:
  %i = phi i32 [ 0, %setup ], [ %i.next, %step ]
  %more = icmp slt i32 %i, %cnt
  br i1 %more, label %body, label %ret.false

body:
  %ng = getelementptr inbounds %IpNogoodHot, ptr %arr, i32 %i
  %p_nb = getelementptr inbounds %IpNogoodHot, ptr %ng, i32 0, i32 3
  %nb = load i32, ptr %p_nb, align 4
  %size_ok = icmp sle i32 %nb, %cnb
  br i1 %size_ok, label %chk.mask, label %step

chk.mask:
  %p_pm = getelementptr inbounds %IpNogoodHot, ptr %ng, i32 0, i32 0
  %pm = load i64, ptr %p_pm, align 8
  %diff = and i64 %pm, %not_cmask
  %mask_ok = icmp eq i64 %diff, 0
  br i1 %mask_ok, label %chk.hv, label %step

chk.hv:
  %p_hv = getelementptr inbounds %IpNogoodHot, ptr %ng, i32 0, i32 1
  %hv = load i64, ptr %p_hv, align 8
  %hdiff = and i64 %hv, %not_chv
  %hv_ok = icmp eq i64 %hdiff, 0
  br i1 %hv_ok, label %chk.sub, label %step

chk.sub:
  %p_har = getelementptr inbounds %IpNogoodHot, ptr %ng, i32 0, i32 2
  %har = load i32, ptr %p_har, align 4
  %pat_body = getelementptr inbounds %IpNogoodBody, ptr %body_base, i32 %i, i32 0, i32 0
  %sub = call i1 @ip_prune_subsumes(ptr %pat_body, i32 %nb, i32 %har, ptr %cand_clause)
  br i1 %sub, label %ret.true, label %step

step:
  %i.next = add i32 %i, 1
  br label %loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Public: Check if %clause contains a logically redundant literal (i.e. there exists
; a proper subclause C \ {i} such that C <=_theta (C \ {i})).
; Mirrors Popper's `tester.has_redundant_literal`.
define i1 @ip_prune_has_redundant_literal(ptr %clause) {
entry:
  %p_nb = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 1
  %nb = load i32, ptr %p_nb, align 4
  %lt2 = icmp slt i32 %nb, 2
  br i1 %lt2, label %ret.false, label %init

init:
  %p_har = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 0, i32 1
  %har = load i32, ptr %p_har, align 4
  %sub_cl = alloca %IpClause, align 8
  %lit_sz_p = getelementptr %IpLiteral, ptr null, i32 1
  %lit_sz = ptrtoint ptr %lit_sz_p to i64
  %orig_body = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 0
  %nb_m1 = sub i32 %nb, 1
  br label %drop.loop

drop.loop:
  %di = phi i32 [ 0, %init ], [ %di.next, %drop.step ]
  %more = icmp slt i32 %di, %nb
  br i1 %more, label %build.sub, label %ret.false

build.sub:
  %p_snb = getelementptr inbounds %IpClause, ptr %sub_cl, i32 0, i32 1
  store i32 %nb_m1, ptr %p_snb, align 4
  br label %cp.loop

cp.loop:
  %ci = phi i32 [ 0, %build.sub ], [ %ci.next, %cp.step ]
  %co = phi i32 [ 0, %build.sub ], [ %co.next, %cp.step ]
  %cm = icmp slt i32 %ci, %nb
  br i1 %cm, label %cp.body, label %chk.red

cp.body:
  %skip = icmp eq i32 %ci, %di
  br i1 %skip, label %cp.skip, label %cp.copy

cp.copy:
  %src = getelementptr inbounds %IpClause, ptr %clause, i32 0, i32 3, i32 %ci
  %dst = getelementptr inbounds %IpClause, ptr %sub_cl, i32 0, i32 3, i32 %co
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 %lit_sz, i1 false)
  %co1 = add i32 %co, 1
  br label %cp.step

cp.skip:
  br label %cp.step

cp.step:
  %co.next = phi i32 [ %co1, %cp.copy ], [ %co, %cp.skip ]
  %ci.next = add i32 %ci, 1
  br label %cp.loop

chk.red:
  %theta = alloca [16 x i32], align 4
  br label %th.loop

th.loop:
  %ti = phi i32 [ 0, %chk.red ], [ %ti.next, %th.step ]
  %hm = phi i32 [ 0, %chk.red ], [ %hm.next, %th.step ]
  %tm = icmp slt i32 %ti, %har
  br i1 %tm, label %th.step, label %th.run

th.step:
  %pt = getelementptr inbounds [16 x i32], ptr %theta, i32 0, i32 %ti
  store i32 %ti, ptr %pt, align 4
  %tb = shl i32 1, %ti
  %hm.next = or i32 %hm, %tb
  %ti.next = add i32 %ti, 1
  br label %th.loop

th.run:
  %sub_body = getelementptr inbounds %IpClause, ptr %sub_cl, i32 0, i32 3, i32 0
  %is_red = call i1 @subsume_dfs(ptr %orig_body, i32 %nb, i32 0, ptr %sub_body, i32 %nb_m1, ptr %theta, i32 %hm)
  br i1 %is_red, label %ret.true, label %drop.step

drop.step:
  %di.next = add i32 %di, 1
  br label %drop.loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Public: Unsat Core Minimization (mirrors `popper/unsat.py`).
%IpProgram = type { ptr, i32, i32 }

define void @ip_prune_minimize_unsat(ptr %kb, ptr %in_clause, ptr %out_core) {
entry:
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64
  %lit_sz_p = getelementptr %IpLiteral, ptr null, i32 1
  %lit_sz = ptrtoint ptr %lit_sz_p to i64
  call void @llvm.memcpy.p0.p0.i64(ptr %out_core, ptr %in_clause, i64 %cl_sz, i1 false)
  %p_nb = getelementptr inbounds %IpClause, ptr %out_core, i32 0, i32 1
  %nb0 = load i32, ptr %p_nb, align 4
  %lt2 = icmp slt i32 %nb0, 2
  br i1 %lt2, label %done, label %shrink.init

shrink.init:
  %tmp_cl = alloca %IpClause, align 8
  %prog = alloca %IpProgram, align 8
  %pp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %pp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %pp2 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 2
  store ptr %tmp_cl, ptr %pp0, align 8
  store i32 1, ptr %pp1, align 4
  br label %drop.loop

drop.loop:
  %di = phi i32 [ 0, %shrink.init ], [ %di.next, %drop.step ]
  %cur_nb = load i32, ptr %p_nb, align 4
  %can_drop1 = icmp sgt i32 %cur_nb, 1
  %can_drop2 = icmp slt i32 %di, %cur_nb
  %can_drop = and i1 %can_drop1, %can_drop2
  br i1 %can_drop, label %build.tmp, label %done

build.tmp:
  call void @llvm.memcpy.p0.p0.i64(ptr %tmp_cl, ptr %out_core, i64 %cl_sz, i1 false)
  %nb_m1 = sub i32 %cur_nb, 1
  %p_tnb = getelementptr inbounds %IpClause, ptr %tmp_cl, i32 0, i32 1
  store i32 %nb_m1, ptr %p_tnb, align 4
  br label %cp.loop

cp.loop:
  %ci = phi i32 [ 0, %build.tmp ], [ %ci.next, %cp.step ]
  %co = phi i32 [ 0, %build.tmp ], [ %co.next, %cp.step ]
  %cm = icmp slt i32 %ci, %cur_nb
  br i1 %cm, label %cp.body, label %test.tmp

cp.body:
  %skip = icmp eq i32 %ci, %di
  br i1 %skip, label %cp.skip, label %cp.copy

cp.copy:
  %src = getelementptr inbounds %IpClause, ptr %out_core, i32 0, i32 3, i32 %ci
  %dst = getelementptr inbounds %IpClause, ptr %tmp_cl, i32 0, i32 3, i32 %co
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 %lit_sz, i1 false)
  %co1 = add i32 %co, 1
  br label %cp.step

cp.skip:
  br label %cp.step

cp.step:
  %co.next = phi i32 [ %co1, %cp.copy ], [ %co, %cp.skip ]
  %ci.next = add i32 %ci, 1
  br label %cp.loop

test.tmp:
  %tsz = add i32 %nb_m1, 1
  store i32 %tsz, ptr %pp2, align 4
  %has_pos = call i1 @ip_tester_has_any_pos(ptr %kb, ptr %prog)
  br i1 %has_pos, label %keep.lit, label %commit.drop

commit.drop:
  call void @llvm.memcpy.p0.p0.i64(ptr %out_core, ptr %tmp_cl, i64 %cl_sz, i1 false)
  br label %drop.step

keep.lit:
  %di_inc = add i32 %di, 1
  br label %drop.step

drop.step:
  %di.next = phi i32 [ %di, %commit.drop ], [ %di_inc, %keep.lit ]
  br label %drop.loop

done:
  ret void
}
