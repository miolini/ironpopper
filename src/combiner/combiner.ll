; ============================================================================
; IronPopper — src/combiner/combiner.ll
; Pure no_std Exact Branch-and-Bound Set-Cover (Noiseless) & MDL (Noisy)
; Combiner. Replaces OR-Tools CP-SAT / PySAT (`combiner_size.py`, `combiner_mdl.py`).
; ============================================================================

%IpLiteral = type { i32, i32, [8 x i32] }
%IpClause  = type { %IpLiteral, i32, i32, [12 x %IpLiteral] }

%IpCandRule = type {
  %IpClause,  ; 0: clause
  i32,        ; 1: size (1 + num_body)
  i32,        ; 2: tp
  i32,        ; 3: fp
  i32,        ; 4: is_recursive (0/1)
  ptr,        ; 5: pos_bs (bitset i64*)
  ptr         ; 6: neg_bs (bitset i64*)
}

%IpCombiner = type {
  ptr,   ; 0: arena
  ptr,   ; 1: rules (%IpCandRule*)
  i32,   ; 2: count
  i32,   ; 3: cap
  i32,   ; 4: num_pos
  i32,   ; 5: num_neg
  i32,   ; 6: pos_nwords
  i32,   ; 7: neg_nwords
  i32,   ; 8: best_size (or best_mdl in noisy mode)
  i32,   ; 9: best_tp
  i32,   ; 10: best_fp
  i32,   ; 11: best_num_rules
  [64 x i32] ; 12: best_indices[64]
}

declare ptr  @ip_arena_alloc(ptr, i64, i64)
declare ptr  @ip_bitset_alloc(ptr, i32)
declare i32  @ip_bitset_words(i32)
declare void @ip_bitset_clear(ptr, i32)
declare void @ip_bitset_fill(ptr, i32)
declare void @ip_bitset_copy(ptr, ptr, i32)
declare void @ip_bitset_or(ptr, ptr, ptr, i32)
declare void @ip_bitset_andnot(ptr, ptr, ptr, i32)
declare i1   @ip_bitset_get(ptr, i32)
declare i1   @ip_bitset_is_empty(ptr, i32)
declare i1   @ip_bitset_is_subset(ptr, ptr, i32)
declare i32  @ip_bitset_popcount(ptr, i32)
declare i32  @ip_bitset_popcount_andnot(ptr, ptr, i32)
declare i32  @ip_bitset_next_set(ptr, i32, i32)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)

; Initialize %IpCombiner. Returns IP_OK (0) or IP_ERR_OOM (1).
define i32 @ip_combiner_init(ptr %comb, ptr %arena, i32 %num_pos, i32 %num_neg, i32 %init_cap) {
entry:
  %lt64 = icmp slt i32 %init_cap, 64
  %cap = select i1 %lt64, i32 64, i32 %init_cap
  %sz_ptr = getelementptr %IpCandRule, ptr null, i32 1
  %sz = ptrtoint ptr %sz_ptr to i64
  %cap64 = zext i32 %cap to i64
  %bytes = mul i64 %sz, %cap64
  %arr = call ptr @ip_arena_alloc(ptr %arena, i64 %bytes, i64 8)
  %is_null = icmp eq ptr %arr, null
  br i1 %is_null, label %err.oom, label %init

init:
  %pnw = call i32 @ip_bitset_words(i32 %num_pos)
  %nnw = call i32 @ip_bitset_words(i32 %num_neg)
  %f0 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 0
  %f1 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 1
  %f2 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 2
  %f3 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 3
  %f4 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 4
  %f5 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 5
  %f6 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 6
  %f7 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 7
  %f8 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 8
  %f9 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 9
  %f10 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 10
  %f11 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 11
  store ptr %arena, ptr %f0, align 8
  store ptr %arr, ptr %f1, align 8
  store i32 0, ptr %f2, align 4
  store i32 %cap, ptr %f3, align 4
  store i32 %num_pos, ptr %f4, align 4
  store i32 %num_neg, ptr %f5, align 4
  store i32 %pnw, ptr %f6, align 4
  store i32 %nnw, ptr %f7, align 4
  store i32 2147483647, ptr %f8, align 4
  store i32 0, ptr %f9, align 4
  store i32 0, ptr %f10, align 4
  store i32 0, ptr %f11, align 4
  ret i32 0

err.oom:
  ret i32 1
}

; Add a candidate rule to %comb (with dominance pruning in noiseless mode).
; Returns 1 if added, 0 if dominated/skipped, -1 on OOM.
define i32 @ip_combiner_add_rule(
    ptr %comb, ptr %clause, i32 %size,
    i32 %tp, i32 %fp, i32 %is_rec,
    ptr %pos_bs, ptr %neg_bs, i1 %noisy) {
entry:
  %f_cnt = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 2
  %f_arr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 1
  %f_pnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 6
  %f_nnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 7
  %cnt = load i32, ptr %f_cnt, align 4
  %arr = load ptr, ptr %f_arr, align 8
  %pnw = load i32, ptr %f_pnw, align 4
  %nnw = load i32, ptr %f_nnw, align 4

  ; Dominance check: skip if an existing rule has size <= new.size,
  ; pos_bs is subset of old.pos_bs, and (if noisy) old.neg_bs is subset of neg_bs.
  br label %dom.loop

dom.loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %dom.step ]
  %more = icmp slt i32 %i, %cnt
  br i1 %more, label %dom.body, label %check.grow

dom.body:
  %r = getelementptr inbounds %IpCandRule, ptr %arr, i32 %i
  %p_rsz = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 1
  %rsz = load i32, ptr %p_rsz, align 4
  %keep_t_b = and i32 %is_rec, 2
  %keep_ties = icmp ne i32 %keep_t_b, 0
  %sz_le = icmp sle i32 %rsz, %size
  %sz_lt = icmp slt i32 %rsz, %size
  %sz_ok = select i1 %keep_ties, i1 %sz_lt, i1 %sz_le
  br i1 %sz_ok, label %dom.chk.pos, label %dom.step

dom.chk.pos:
  %p_rpos = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 5
  %rpos = load ptr, ptr %p_rpos, align 8
  %pos_sub = call i1 @ip_bitset_is_subset(ptr %pos_bs, ptr %rpos, i32 %pnw)
  br i1 %pos_sub, label %dom.chk.neg, label %dom.step

dom.chk.neg:
  br i1 %noisy, label %dom.chk.neg2, label %ret.skip

dom.chk.neg2:
  %p_rneg = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 6
  %rneg = load ptr, ptr %p_rneg, align 8
  %neg_sub = call i1 @ip_bitset_is_subset(ptr %rneg, ptr %neg_bs, i32 %nnw)
  br i1 %neg_sub, label %ret.skip, label %dom.step

dom.step:
  %i.next = add i32 %i, 1
  br label %dom.loop

ret.skip:
  ret i32 0

check.grow:
  %f_cap = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 3
  %cap = load i32, ptr %f_cap, align 4
  %need_grow = icmp sge i32 %cnt, %cap
  br i1 %need_grow, label %grow, label %insert

grow:
  %f_arena = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 0
  %arena_g = load ptr, ptr %f_arena, align 8
  %new_cap = shl i32 %cap, 1
  %sz_ptr = getelementptr %IpCandRule, ptr null, i32 1
  %sz = ptrtoint ptr %sz_ptr to i64
  %ncap64 = zext i32 %new_cap to i64
  %nbytes = mul i64 %sz, %ncap64
  %new_arr = call ptr @ip_arena_alloc(ptr %arena_g, i64 %nbytes, i64 8)
  %is_null = icmp eq ptr %new_arr, null
  br i1 %is_null, label %ret.oom, label %copy.old

copy.old:
  %cnt64 = zext i32 %cnt to i64
  %obytes = mul i64 %sz, %cnt64
  call void @llvm.memcpy.p0.p0.i64(ptr %new_arr, ptr %arr, i64 %obytes, i1 false)
  store ptr %new_arr, ptr %f_arr, align 8
  store i32 %new_cap, ptr %f_cap, align 4
  br label %insert

insert:
  %cur_arr = phi ptr [ %arr, %check.grow ], [ %new_arr, %copy.old ]
  %f_arena2 = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 0
  %arena = load ptr, ptr %f_arena2, align 8
  %f_npos = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 4
  %f_nneg = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 5
  %npos = load i32, ptr %f_npos, align 4
  %nneg = load i32, ptr %f_nneg, align 4

  %pbs_copy = call ptr @ip_bitset_alloc(ptr %arena, i32 %npos)
  %c1 = icmp eq ptr %pbs_copy, null
  br i1 %c1, label %ret.oom, label %chk.alloc.nbs

chk.alloc.nbs:
  ; In noiseless mode every rule has fp == 0; skip allocating neg_bits (saves 12.5 KB/rule on 100k-neg benchmarks!)
  br i1 %noisy, label %alloc.nbs, label %store.rule

alloc.nbs:
  %nbs_a = call ptr @ip_bitset_alloc(ptr %arena, i32 %nneg)
  %c2 = icmp eq ptr %nbs_a, null
  br i1 %c2, label %ret.oom, label %store.rule

store.rule:
  %nbs_copy = phi ptr [ null, %chk.alloc.nbs ], [ %nbs_a, %alloc.nbs ]
  call void @ip_bitset_copy(ptr %pbs_copy, ptr %pos_bs, i32 %pnw)
  %has_nbs0 = icmp ne ptr %neg_bs, null
  %has_nbs1 = icmp ne ptr %nbs_copy, null
  %has_nbs = and i1 %has_nbs0, %has_nbs1
  br i1 %has_nbs, label %cp.nbs, label %fill.slot

cp.nbs:
  call void @ip_bitset_copy(ptr %nbs_copy, ptr %neg_bs, i32 %nnw)
  br label %fill.slot

fill.slot:
  %dst = getelementptr inbounds %IpCandRule, ptr %cur_arr, i32 %cnt
  %cl_sz_ptr = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_ptr to i64
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %clause, i64 %cl_sz, i1 false)
  %d1 = getelementptr inbounds %IpCandRule, ptr %dst, i32 0, i32 1
  %d2 = getelementptr inbounds %IpCandRule, ptr %dst, i32 0, i32 2
  %d3 = getelementptr inbounds %IpCandRule, ptr %dst, i32 0, i32 3
  %d4 = getelementptr inbounds %IpCandRule, ptr %dst, i32 0, i32 4
  %d5 = getelementptr inbounds %IpCandRule, ptr %dst, i32 0, i32 5
  %d6 = getelementptr inbounds %IpCandRule, ptr %dst, i32 0, i32 6
  store i32 %size, ptr %d1, align 4
  store i32 %tp, ptr %d2, align 4
  store i32 %fp, ptr %d3, align 4
  store i32 %is_rec, ptr %d4, align 4
  store ptr %pbs_copy, ptr %d5, align 8
  store ptr %nbs_copy, ptr %d6, align 8

  %cnt.next = add i32 %cnt, 1
  store i32 %cnt.next, ptr %f_cnt, align 4
  ret i32 1

ret.oom:
  ret i32 -1
}

; Internal recursive exact Branch-and-Bound set cover for noiseless mode.
; Covers all bits in %uncovered using rules in %comb->rules[0..cnt-1],
; minimizing total size, with at most %max_rules rules.
define internal void @setcover_bnb(
    ptr %comb, ptr %uncovered, i32 %cur_size, i32 %cur_nrules, i32 %max_rules,
    ptr %cur_sel, ptr %steps_left) {
entry:
  %rem = load i32, ptr %steps_left, align 4
  %stop = icmp sle i32 %rem, 0
  br i1 %stop, label %ret, label %dec

dec:
  %rem1 = sub i32 %rem, 1
  store i32 %rem1, ptr %steps_left, align 4

  %f_best_sz = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 8
  %best_sz = load i32, ptr %f_best_sz, align 4
  %prune_sz = icmp sge i32 %cur_size, %best_sz
  br i1 %prune_sz, label %ret, label %chk.done

chk.done:
  %f_pnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 6
  %pnw = load i32, ptr %f_pnw, align 4
  %is_cov = call i1 @ip_bitset_is_empty(ptr %uncovered, i32 %pnw)
  br i1 %is_cov, label %update.best, label %chk.maxr

update.best:
  store i32 %cur_size, ptr %f_best_sz, align 4
  %f_npos = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 4
  %npos = load i32, ptr %f_npos, align 4
  %f_btp = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 9
  %f_bfp = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 10
  %f_bnr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 11
  store i32 %npos, ptr %f_btp, align 4
  store i32 0, ptr %f_bfp, align 4
  store i32 %cur_nrules, ptr %f_bnr, align 4
  %best_arr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 12, i32 0
  %nr64 = zext i32 %cur_nrules to i64
  %cp_bytes = shl i64 %nr64, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %best_arr, ptr %cur_sel, i64 %cp_bytes, i1 false)
  ret void

chk.maxr:
  %too_many = icmp sge i32 %cur_nrules, %max_rules
  %cap64_hit = icmp sge i32 %cur_nrules, 64
  %cant_add = or i1 %too_many, %cap64_hit
  br i1 %cant_add, label %ret, label %mrv.init

; MRV heuristic: pick uncovered positive example covered by fewest rules
mrv.init:
  %f_cnt = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 2
  %f_arr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 1
  %cnt = load i32, ptr %f_cnt, align 4
  %arr = load ptr, ptr %f_arr, align 8
  %bit0 = call i32 @ip_bitset_next_set(ptr %uncovered, i32 %pnw, i32 0)
  br label %mrv.outer

mrv.outer:
  %ebit = phi i32 [ %bit0, %mrv.init ], [ %ebit.next, %mrv.outer.step ]
  %best_e = phi i32 [ -1, %mrv.init ], [ %best_e.next, %mrv.outer.step ]
  %best_deg = phi i32 [ 2147483647, %mrv.init ], [ %best_deg.next, %mrv.outer.step ]
  %has_e = icmp sge i32 %ebit, 0
  br i1 %has_e, label %mrv.inner, label %mrv.done

mrv.inner:
  %ri = phi i32 [ 0, %mrv.outer ], [ %ri.next, %mrv.inner.step ]
  %deg = phi i32 [ 0, %mrv.outer ], [ %deg.next, %mrv.inner.step ]
  %rmore = icmp slt i32 %ri, %cnt
  br i1 %rmore, label %mrv.chk.r, label %mrv.outer.cmp

mrv.chk.r:
  %rr = getelementptr inbounds %IpCandRule, ptr %arr, i32 %ri
  %p_rpos = getelementptr inbounds %IpCandRule, ptr %rr, i32 0, i32 5
  %rpos = load ptr, ptr %p_rpos, align 8
  %covs = call i1 @ip_bitset_get(ptr %rpos, i32 %ebit)
  %d_add = select i1 %covs, i32 1, i32 0
  %deg.next = add i32 %deg, %d_add
  br label %mrv.inner.step

mrv.inner.step:
  %ri.next = add i32 %ri, 1
  br label %mrv.inner

mrv.outer.cmp:
  %zero_deg = icmp eq i32 %deg, 0
  br i1 %zero_deg, label %ret, label %mrv.upd

mrv.upd:
  %better = icmp slt i32 %deg, %best_deg
  %best_e.next = select i1 %better, i32 %ebit, i32 %best_e
  %best_deg.next = select i1 %better, i32 %deg, i32 %best_deg
  br label %mrv.outer.step

mrv.outer.step:
  %eb1 = add i32 %ebit, 1
  %ebit.next = call i32 @ip_bitset_next_set(ptr %uncovered, i32 %pnw, i32 %eb1)
  br label %mrv.outer

mrv.done:
  %no_e = icmp slt i32 %best_e, 0
  br i1 %no_e, label %ret, label %branch.init

branch.init:
  ; Allocate temporary bitset on stack (up to 256 words = 16,384 examples)
  %next_uncov = alloca [256 x i64], align 8
  br label %br.loop

br.loop:
  %bi = phi i32 [ 0, %branch.init ], [ %bi.next, %br.step ]
  %bmore = icmp slt i32 %bi, %cnt
  br i1 %bmore, label %br.chk, label %ret

br.chk:
  %br_r = getelementptr inbounds %IpCandRule, ptr %arr, i32 %bi
  %p_bpos = getelementptr inbounds %IpCandRule, ptr %br_r, i32 0, i32 5
  %bpos = load ptr, ptr %p_bpos, align 8
  %hits = call i1 @ip_bitset_get(ptr %bpos, i32 %best_e)
  br i1 %hits, label %br.try, label %br.step

br.try:
  %p_bsz = getelementptr inbounds %IpCandRule, ptr %br_r, i32 0, i32 1
  %bsz = load i32, ptr %p_bsz, align 4
  %new_sz = add i32 %cur_size, %bsz
  %cur_best = load i32, ptr %f_best_sz, align 4
  %ok_sz = icmp slt i32 %new_sz, %cur_best
  br i1 %ok_sz, label %br.recurse, label %br.step

br.recurse:
  %p_sel = getelementptr inbounds i32, ptr %cur_sel, i32 %cur_nrules
  store i32 %bi, ptr %p_sel, align 4
  call void @ip_bitset_andnot(ptr %next_uncov, ptr %uncovered, ptr %bpos, i32 %pnw)
  %nr1 = add i32 %cur_nrules, 1
  call void @setcover_bnb(ptr %comb, ptr %next_uncov, i32 %new_sz, i32 %nr1, i32 %max_rules, ptr %cur_sel, ptr %steps_left)
  br label %br.step

br.step:
  %bi.next = add i32 %bi, 1
  br label %br.loop

ret:
  ret void
}

; Public: Solve noiseless minimum-size set cover.
; Returns true if a complete cover of all positive examples was found.
define i1 @ip_combiner_solve_noiseless(ptr %comb, i32 %max_rules) {
entry:
  %f_npos = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 4
  %f_pnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 6
  %npos = load i32, ptr %f_npos, align 4
  %pnw = load i32, ptr %f_pnw, align 4
  %uncov = alloca [256 x i64], align 8
  call void @ip_bitset_clear(ptr %uncov, i32 %pnw)
  call void @ip_bitset_fill(ptr %uncov, i32 %npos)
  %cur_sel = alloca [64 x i32], align 4
  %steps = alloca i32, align 4
  store i32 200000, ptr %steps, align 4
  call void @setcover_bnb(ptr %comb, ptr %uncov, i32 0, i32 0, i32 %max_rules, ptr %cur_sel, ptr %steps)
  %f_btp = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 9
  %btp = load i32, ptr %f_btp, align 4
  %complete = icmp eq i32 %btp, %npos
  ret i1 %complete
}

; Internal recursive Exact Branch-and-Bound for Noisy MDL minimization.
; Minimizes MDL = cur_size + (npos - popcount(cov_pos)) + popcount(cov_neg).
; Lower bound: cur_size + popcount(cov_neg) >= best_mdl => prune (both monotonic!).
define internal void @mdl_bnb(
    ptr %comb, i32 %idx, ptr %cov_pos, ptr %cov_neg,
    i32 %cur_sz, i32 %cur_nrules, i32 %max_rules,
    ptr %cur_sel, ptr %steps_left) {
entry:
  %rem = load i32, ptr %steps_left, align 4
  %stop = icmp sle i32 %rem, 0
  br i1 %stop, label %ret, label %dec

dec:
  %rem1 = sub i32 %rem, 1
  store i32 %rem1, ptr %steps_left, align 4

  %f_bmdl = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 8
  %best_mdl = load i32, ptr %f_bmdl, align 4
  %f_pnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 6
  %f_nnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 7
  %pnw = load i32, ptr %f_pnw, align 4
  %nnw = load i32, ptr %f_nnw, align 4

  %fp = call i32 @ip_bitset_popcount(ptr %cov_neg, i32 %nnw)
  %lb = add i32 %cur_sz, %fp
  %prune = icmp sge i32 %lb, %best_mdl
  br i1 %prune, label %ret, label %eval.cur

eval.cur:
  %f_npos = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 4
  %npos = load i32, ptr %f_npos, align 4
  %tp = call i32 @ip_bitset_popcount(ptr %cov_pos, i32 %pnw)
  %fn = sub i32 %npos, %tp
  %mdl = add i32 %lb, %fn
  %better = icmp slt i32 %mdl, %best_mdl
  br i1 %better, label %upd.best, label %chk.branch

upd.best:
  store i32 %mdl, ptr %f_bmdl, align 4
  %f_btp = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 9
  %f_bfp = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 10
  %f_bnr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 11
  store i32 %tp, ptr %f_btp, align 4
  store i32 %fp, ptr %f_bfp, align 4
  store i32 %cur_nrules, ptr %f_bnr, align 4
  %best_arr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 12, i32 0
  %nr64 = zext i32 %cur_nrules to i64
  %cp_bytes = shl i64 %nr64, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %best_arr, ptr %cur_sel, i64 %cp_bytes, i1 false)
  br label %chk.branch

chk.branch:
  %f_cnt = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 2
  %cnt = load i32, ptr %f_cnt, align 4
  %more_i = icmp slt i32 %idx, %cnt
  %can_r1 = icmp slt i32 %cur_nrules, %max_rules
  %can_r2 = icmp slt i32 %cur_nrules, 64
  %can_r = and i1 %can_r1, %can_r2
  %go = and i1 %more_i, %can_r
  br i1 %go, label %do.branch, label %ret

do.branch:
  %f_arr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 1
  %arr = load ptr, ptr %f_arr, align 8
  %r = getelementptr inbounds %IpCandRule, ptr %arr, i32 %idx
  %p_rsz = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 1
  %p_rpos = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 5
  %p_rneg = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 6
  %rsz = load i32, ptr %p_rsz, align 4
  %rpos = load ptr, ptr %p_rpos, align 8
  %rneg = load ptr, ptr %p_rneg, align 8
  %idx1 = add i32 %idx, 1

  ; Branch 1: include rule %idx (only if it covers at least 1 new positive!)
  %dtp = call i32 @ip_bitset_popcount_andnot(ptr %rpos, ptr %cov_pos, i32 %pnw)
  %has_new = icmp sgt i32 %dtp, 0
  br i1 %has_new, label %try.incl, label %try.excl

try.incl:
  %next_pos = alloca [256 x i64], align 8
  %next_neg = alloca [256 x i64], align 8
  call void @ip_bitset_or(ptr %next_pos, ptr %cov_pos, ptr %rpos, i32 %pnw)
  call void @ip_bitset_or(ptr %next_neg, ptr %cov_neg, ptr %rneg, i32 %nnw)
  %p_sel = getelementptr inbounds i32, ptr %cur_sel, i32 %cur_nrules
  store i32 %idx, ptr %p_sel, align 4
  %nsz = add i32 %cur_sz, %rsz
  %nnr = add i32 %cur_nrules, 1
  call void @mdl_bnb(ptr %comb, i32 %idx1, ptr %next_pos, ptr %next_neg, i32 %nsz, i32 %nnr, i32 %max_rules, ptr %cur_sel, ptr %steps_left)
  br label %try.excl

try.excl:
  ; Branch 2: exclude rule %idx
  call void @mdl_bnb(ptr %comb, i32 %idx1, ptr %cov_pos, ptr %cov_neg, i32 %cur_sz, i32 %cur_nrules, i32 %max_rules, ptr %cur_sel, ptr %steps_left)
  ret void

ret:
  ret void
}

; Public: Solve noisy MDL combiner (greedy warm-start + exact Branch-and-Bound refinement).
; Minimizes MDL = total_size + (num_pos - tp) + fp.
; Returns best MDL score.
define i32 @ip_combiner_solve_noisy(ptr %comb, i32 %max_rules) {
entry:
  %f_cnt = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 2
  %f_arr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 1
  %f_npos = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 4
  %f_pnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 6
  %f_nnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 7
  %cnt = load i32, ptr %f_cnt, align 4
  %arr = load ptr, ptr %f_arr, align 8
  %npos = load i32, ptr %f_npos, align 4
  %pnw = load i32, ptr %f_pnw, align 4
  %nnw = load i32, ptr %f_nnw, align 4

  %cov_pos = alloca [256 x i64], align 8
  %cov_neg = alloca [256 x i64], align 8
  %sel = alloca [64 x i32], align 4
  call void @ip_bitset_clear(ptr %cov_pos, i32 %pnw)
  call void @ip_bitset_clear(ptr %cov_neg, i32 %nnw)

  ; Baseline: empty hypothesis has MDL = num_pos (all FN, 0 FP, 0 size)
  br label %greedy.outer

greedy.outer:
  %nrules = phi i32 [ 0, %entry ], [ %nrules.next, %greedy.add ]
  %cur_sz = phi i32 [ 0, %entry ], [ %cur_sz.next, %greedy.add ]
  %cur_tp = phi i32 [ 0, %entry ], [ %cur_tp.next, %greedy.add ]
  %cur_fp = phi i32 [ 0, %entry ], [ %cur_fp.next, %greedy.add ]
  %cur_mdl = phi i32 [ %npos, %entry ], [ %cur_mdl.next, %greedy.add ]
  %can_more = icmp slt i32 %nrules, %max_rules
  %cap_ok = icmp slt i32 %nrules, 64
  %go = and i1 %can_more, %cap_ok
  br i1 %go, label %greedy.scan, label %finish

greedy.scan:
  %i = phi i32 [ 0, %greedy.outer ], [ %i.next, %greedy.scan.step ]
  %best_i = phi i32 [ -1, %greedy.outer ], [ %best_i.next, %greedy.scan.step ]
  %best_gain = phi i32 [ 0, %greedy.outer ], [ %best_gain.next, %greedy.scan.step ]
  %best_dtp = phi i32 [ 0, %greedy.outer ], [ %best_dtp.next, %greedy.scan.step ]
  %best_dfp = phi i32 [ 0, %greedy.outer ], [ %best_dfp.next, %greedy.scan.step ]
  %best_rsz = phi i32 [ 0, %greedy.outer ], [ %best_rsz.next, %greedy.scan.step ]
  %more = icmp slt i32 %i, %cnt
  br i1 %more, label %greedy.eval, label %greedy.pick

greedy.eval:
  %r = getelementptr inbounds %IpCandRule, ptr %arr, i32 %i
  %p_rsz = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 1
  %p_rpos = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 5
  %p_rneg = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 6
  %rsz = load i32, ptr %p_rsz, align 4
  %rpos = load ptr, ptr %p_rpos, align 8
  %rneg = load ptr, ptr %p_rneg, align 8
  %dtp = call i32 @ip_bitset_popcount_andnot(ptr %rpos, ptr %cov_pos, i32 %pnw)
  %dfp = call i32 @ip_bitset_popcount_andnot(ptr %rneg, ptr %cov_neg, i32 %nnw)
  ; MDL reduction = dtp - dfp - rsz
  %g0 = sub i32 %dtp, %dfp
  %gain = sub i32 %g0, %rsz
  %better = icmp sgt i32 %gain, %best_gain
  %best_i.next = select i1 %better, i32 %i, i32 %best_i
  %best_gain.next = select i1 %better, i32 %gain, i32 %best_gain
  %best_dtp.next = select i1 %better, i32 %dtp, i32 %best_dtp
  %best_dfp.next = select i1 %better, i32 %dfp, i32 %best_dfp
  %best_rsz.next = select i1 %better, i32 %rsz, i32 %best_rsz
  br label %greedy.scan.step

greedy.scan.step:
  %i.next = add i32 %i, 1
  br label %greedy.scan

greedy.pick:
  %found = icmp sge i32 %best_i, 0
  br i1 %found, label %greedy.add, label %finish

greedy.add:
  %br = getelementptr inbounds %IpCandRule, ptr %arr, i32 %best_i
  %p_bp = getelementptr inbounds %IpCandRule, ptr %br, i32 0, i32 5
  %p_bn = getelementptr inbounds %IpCandRule, ptr %br, i32 0, i32 6
  %bp = load ptr, ptr %p_bp, align 8
  %bn = load ptr, ptr %p_bn, align 8
  call void @ip_bitset_or(ptr %cov_pos, ptr %cov_pos, ptr %bp, i32 %pnw)
  call void @ip_bitset_or(ptr %cov_neg, ptr %cov_neg, ptr %bn, i32 %nnw)
  %ps = getelementptr inbounds [64 x i32], ptr %sel, i32 0, i32 %nrules
  store i32 %best_i, ptr %ps, align 4
  %nrules.next = add i32 %nrules, 1
  %cur_sz.next = add i32 %cur_sz, %best_rsz
  %cur_tp.next = add i32 %cur_tp, %best_dtp
  %cur_fp.next = add i32 %cur_fp, %best_dfp
  %cur_mdl.next = sub i32 %cur_mdl, %best_gain
  br label %greedy.outer

finish:
  %f_bmdl = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 8
  %old_mdl = load i32, ptr %f_bmdl, align 4
  %improved = icmp slt i32 %cur_mdl, %old_mdl
  br i1 %improved, label %save.best, label %ret.old

save.best:
  store i32 %cur_mdl, ptr %f_bmdl, align 4
  %f_btp = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 9
  %f_bfp = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 10
  %f_bnr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 11
  store i32 %cur_tp, ptr %f_btp, align 4
  store i32 %cur_fp, ptr %f_bfp, align 4
  store i32 %nrules, ptr %f_bnr, align 4
  %best_arr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 12, i32 0
  %nr64 = zext i32 %nrules to i64
  %cp_bytes = shl i64 %nr64, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %best_arr, ptr %sel, i64 %cp_bytes, i1 false)
  br label %run.bnb

ret.old:
  br label %run.bnb

run.bnb:
  ; Exact Branch-and-Bound refinement seeded with greedy upper bound
  call void @ip_bitset_clear(ptr %cov_pos, i32 %pnw)
  call void @ip_bitset_clear(ptr %cov_neg, i32 %nnw)
  %bnb_steps = alloca i32, align 4
  store i32 25000, ptr %bnb_steps, align 4
  call void @mdl_bnb(ptr %comb, i32 0, ptr %cov_pos, ptr %cov_neg, i32 0, i32 0, i32 %max_rules, ptr %sel, ptr %bnb_steps)
  %final_mdl = load i32, ptr %f_bmdl, align 4
  ret i32 %final_mdl
}

; Public: Coverage-based subsumption check (mirrors `popper/subsume.py`).
; Returns true iff there exists a consistent rule in %comb with size <= %cand_size
; whose pos_covered bitset is a superset of %pos_bs.
define i1 @ip_combiner_is_subsumed(ptr %comb, ptr %pos_bs, i32 %cand_size) {
entry:
  %f_cnt = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 2
  %f_arr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 1
  %f_pnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 6
  %cnt = load i32, ptr %f_cnt, align 4
  %arr = load ptr, ptr %f_arr, align 8
  %pnw = load i32, ptr %f_pnw, align 4
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %more = icmp slt i32 %i, %cnt
  br i1 %more, label %body, label %ret.false

body:
  %r = getelementptr inbounds %IpCandRule, ptr %arr, i32 %i
  %p_rsz = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 1
  %rsz = load i32, ptr %p_rsz, align 4
  %sz_ok = icmp sle i32 %rsz, %cand_size
  br i1 %sz_ok, label %chk.sub, label %step

chk.sub:
  %p_rpos = getelementptr inbounds %IpCandRule, ptr %r, i32 0, i32 5
  %rpos = load ptr, ptr %p_rpos, align 8
  %sub = call i1 @ip_bitset_is_subset(ptr %pos_bs, ptr %rpos, i32 %pnw)
  br i1 %sub, label %ret.true, label %step

step:
  %i.next = add i32 %i, 1
  br label %loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Helper: check if candidate rule-index set %a[0..n-1] equals %b[0..n-1] as unordered sets.
define internal i1 @rule_set_eq(ptr %a, ptr %b, i32 %n) {
entry:
  br label %outer

outer:
  %i = phi i32 [ 0, %entry ], [ %i.next, %outer.step ]
  %m = icmp slt i32 %i, %n
  br i1 %m, label %inner.init, label %ret.true

inner.init:
  %pa = getelementptr inbounds i32, ptr %a, i32 %i
  %va = load i32, ptr %pa, align 4
  br label %inner

inner:
  %j = phi i32 [ 0, %inner.init ], [ %j.next, %inner.step ]
  %jm = icmp slt i32 %j, %n
  br i1 %jm, label %inner.chk, label %ret.false

inner.chk:
  %pb = getelementptr inbounds i32, ptr %b, i32 %j
  %vb = load i32, ptr %pb, align 4
  %eq = icmp eq i32 %va, %vb
  br i1 %eq, label %outer.step, label %inner.step

inner.step:
  %j.next = add i32 %j, 1
  br label %inner

outer.step:
  %i.next = add i32 %i, 1
  br label %outer

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Internal recursive search collecting all distinct exact optimal covers of size == %opt_sz.
define internal void @setcover_all_opt_rec(
    ptr %comb, ptr %uncovered, i32 %cur_size, i32 %cur_nrules,
    i32 %max_rules, i32 %opt_sz, ptr %cur_sel, ptr %steps_left,
    ptr %out_sets, ptr %out_lens, ptr %p_num_found, i32 %max_sets) {
entry:
  %rem = load i32, ptr %steps_left, align 4
  %nf0 = load i32, ptr %p_num_found, align 4
  %stop1 = icmp sle i32 %rem, 0
  %stop2 = icmp sge i32 %nf0, %max_sets
  %stop = or i1 %stop1, %stop2
  br i1 %stop, label %ret, label %dec

dec:
  %rem1 = sub i32 %rem, 1
  store i32 %rem1, ptr %steps_left, align 4
  %too_big = icmp sgt i32 %cur_size, %opt_sz
  br i1 %too_big, label %ret, label %chk.done

chk.done:
  %f_pnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 6
  %pnw = load i32, ptr %f_pnw, align 4
  %done = call i1 @ip_bitset_is_empty(ptr %uncovered, i32 %pnw)
  br i1 %done, label %chk.opt, label %chk.maxr

chk.opt:
  %is_opt = icmp eq i32 %cur_size, %opt_sz
  br i1 %is_opt, label %dedup.init, label %ret

dedup.init:
  %nf = load i32, ptr %p_num_found, align 4
  br label %dedup.loop

dedup.loop:
  %di = phi i32 [ 0, %dedup.init ], [ %di.next, %dedup.step ]
  %dm = icmp slt i32 %di, %nf
  br i1 %dm, label %dedup.body, label %record

dedup.body:
  %p_dl = getelementptr inbounds i32, ptr %out_lens, i32 %di
  %dl = load i32, ptr %p_dl, align 4
  %same_l = icmp eq i32 %dl, %cur_nrules
  br i1 %same_l, label %dedup.eq, label %dedup.step

dedup.eq:
  %off_d = shl i32 %di, 6
  %set_d = getelementptr inbounds i32, ptr %out_sets, i32 %off_d
  %is_dup = call i1 @rule_set_eq(ptr %cur_sel, ptr %set_d, i32 %cur_nrules)
  br i1 %is_dup, label %ret, label %dedup.step

dedup.step:
  %di.next = add i32 %di, 1
  br label %dedup.loop

record:
  %off_w = shl i32 %nf, 6
  %dst_w = getelementptr inbounds i32, ptr %out_sets, i32 %off_w
  %nr64 = zext i32 %cur_nrules to i64
  %cp_b = shl i64 %nr64, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %dst_w, ptr %cur_sel, i64 %cp_b, i1 false)
  %p_wl = getelementptr inbounds i32, ptr %out_lens, i32 %nf
  store i32 %cur_nrules, ptr %p_wl, align 4
  %nf1 = add i32 %nf, 1
  store i32 %nf1, ptr %p_num_found, align 4
  ret void

chk.maxr:
  %too_many = icmp sge i32 %cur_nrules, %max_rules
  %cap64_hit = icmp sge i32 %cur_nrules, 64
  %cant_add = or i1 %too_many, %cap64_hit
  br i1 %cant_add, label %ret, label %pick.e

pick.e:
  %ebit = call i32 @ip_bitset_next_set(ptr %uncovered, i32 %pnw, i32 0)
  %no_e = icmp slt i32 %ebit, 0
  br i1 %no_e, label %ret, label %br.init

br.init:
  %f_cnt = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 2
  %f_arr = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 1
  %cnt = load i32, ptr %f_cnt, align 4
  %arr = load ptr, ptr %f_arr, align 8
  %next_uncov = alloca [256 x i64], align 8
  br label %br.loop

br.loop:
  %bi = phi i32 [ 0, %br.init ], [ %bi.next, %br.step ]
  %bm = icmp slt i32 %bi, %cnt
  br i1 %bm, label %br.chk, label %ret

br.chk:
  %br_r = getelementptr inbounds %IpCandRule, ptr %arr, i32 %bi
  %p_bpos = getelementptr inbounds %IpCandRule, ptr %br_r, i32 0, i32 5
  %bpos = load ptr, ptr %p_bpos, align 8
  %hits = call i1 @ip_bitset_get(ptr %bpos, i32 %ebit)
  br i1 %hits, label %br.try, label %br.step

br.try:
  %p_bsz = getelementptr inbounds %IpCandRule, ptr %br_r, i32 0, i32 1
  %bsz = load i32, ptr %p_bsz, align 4
  %new_sz = add i32 %cur_size, %bsz
  %ok_sz = icmp sle i32 %new_sz, %opt_sz
  br i1 %ok_sz, label %br.rec, label %br.step

br.rec:
  %p_sel = getelementptr inbounds i32, ptr %cur_sel, i32 %cur_nrules
  store i32 %bi, ptr %p_sel, align 4
  call void @ip_bitset_andnot(ptr %next_uncov, ptr %uncovered, ptr %bpos, i32 %pnw)
  %nr1 = add i32 %cur_nrules, 1
  call void @setcover_all_opt_rec(ptr %comb, ptr %next_uncov, i32 %new_sz, i32 %nr1, i32 %max_rules, i32 %opt_sz, ptr %cur_sel, ptr %steps_left, ptr %out_sets, ptr %out_lens, ptr %p_num_found, i32 %max_sets)
  br label %br.step

br.step:
  %bi.next = add i32 %bi, 1
  br label %br.loop

ret:
  ret void
}

; Public: Enumerate all tied optimal noiseless covers of size == %opt_sz (up to %max_sets).
; Returns count of distinct optimal solutions written to %out_sets (stride 64 i32s) & %out_lens.
define i32 @ip_combiner_solve_all_opt(ptr %comb, i32 %max_rules, i32 %opt_sz, ptr %out_sets, ptr %out_lens, i32 %max_sets) {
entry:
  %f_npos = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 4
  %f_pnw = getelementptr inbounds %IpCombiner, ptr %comb, i32 0, i32 6
  %npos = load i32, ptr %f_npos, align 4
  %pnw = load i32, ptr %f_pnw, align 4
  %uncov = alloca [256 x i64], align 8
  call void @ip_bitset_clear(ptr %uncov, i32 %pnw)
  call void @ip_bitset_fill(ptr %uncov, i32 %npos)
  %cur_sel = alloca [64 x i32], align 4
  %steps = alloca i32, align 4
  store i32 200000, ptr %steps, align 4
  %nfound = alloca i32, align 4
  store i32 0, ptr %nfound, align 4
  call void @setcover_all_opt_rec(ptr %comb, ptr %uncov, i32 0, i32 0, i32 %max_rules, i32 %opt_sz, ptr %cur_sel, ptr %steps, ptr %out_sets, ptr %out_lens, ptr %nfound, i32 %max_sets)
  %res = load i32, ptr %nfound, align 4
  ret i32 %res
}
