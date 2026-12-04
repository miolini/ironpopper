; ============================================================================
; IronPopper — src/combiner/joiner.ll
; Pure no_std Greedy Joiner (replaces `popper/joiner.py`, `-j` flag).
; Combines pairs of inconsistent partial clauses whose negative-coverage
; bitsets are disjoint (neg_a & neg_b == 0) and positive-coverage bitsets
; intersect (pos_a & pos_b != 0) into consistent composite clauses.
; ============================================================================

%IpLiteral    = type { i32, i32, [8 x i32] }
%IpClause     = type { %IpLiteral, i32, i32, [12 x %IpLiteral] }
%IpProgram    = type { ptr, i32, i32 }
%IpTestResult = type { i32, i32, i32, i32, i32, i32, ptr, ptr }

%IpJoinEntry = type {
  %IpClause,  ; 0: clause
  ptr,        ; 1: pos_bs
  ptr         ; 2: neg_bs
}

%IpJoiner = type {
  ptr,  ; 0: arena
  ptr,  ; 1: entries (%IpJoinEntry*, cap 64)
  i32,  ; 2: count
  i32,  ; 3: cap
  i32,  ; 4: num_pos
  i32,  ; 5: num_neg
  i32,  ; 6: pnw
  i32   ; 7: nnw
}

declare ptr  @ip_arena_alloc(ptr, i64, i64)
declare ptr  @ip_bitset_alloc(ptr, i32)
declare i32  @ip_bitset_words(i32)
declare void @ip_bitset_copy(ptr, ptr, i32)
declare i1   @ip_bitset_intersects(ptr, ptr, i32)
declare void @ip_tester_test_prog(ptr, ptr, ptr, i1)
declare i32  @ip_combiner_add_rule(ptr, ptr, i32, i32, i32, i32, ptr, ptr, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)

; Exact equality of two dense i64 bitsets of length %nw words.
define internal i1 @bitset_eq(ptr %a, ptr %b, i32 %nw) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %m = icmp slt i32 %i, %nw
  br i1 %m, label %cmp, label %ret.t
cmp:
  %pa = getelementptr inbounds i64, ptr %a, i32 %i
  %pb = getelementptr inbounds i64, ptr %b, i32 %i
  %va = load i64, ptr %pa, align 8
  %vb = load i64, ptr %pb, align 8
  %eq = icmp eq i64 %va, %vb
  br i1 %eq, label %step, label %ret.f
step:
  %i.next = add i32 %i, 1
  br label %loop
ret.t:
  ret i1 true
ret.f:
  ret i1 false
}

; Initialize %IpJoiner with capacity 256 entries.
define i32 @ip_joiner_init(ptr %joiner, ptr %arena, i32 %num_pos, i32 %num_neg) {
entry:
  %sz_p = getelementptr %IpJoinEntry, ptr null, i32 1
  %sz = ptrtoint ptr %sz_p to i64
  %bytes = mul i64 %sz, 256
  %arr = call ptr @ip_arena_alloc(ptr %arena, i64 %bytes, i64 8)
  %is_null = icmp eq ptr %arr, null
  br i1 %is_null, label %err.oom, label %init

init:
  %pnw = call i32 @ip_bitset_words(i32 %num_pos)
  %nnw = call i32 @ip_bitset_words(i32 %num_neg)
  %f0 = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 0
  %f1 = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 1
  %f2 = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 2
  %f3 = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 3
  %f4 = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 4
  %f5 = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 5
  %f6 = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 6
  %f7 = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 7
  store ptr %arena, ptr %f0, align 8
  store ptr %arr, ptr %f1, align 8
  store i32 0, ptr %f2, align 4
  store i32 256, ptr %f3, align 4
  store i32 %num_pos, ptr %f4, align 4
  store i32 %num_neg, ptr %f5, align 4
  store i32 %pnw, ptr %f6, align 4
  store i32 %nnw, ptr %f7, align 4
  ret i32 0

err.oom:
  ret i32 1
}

; Helper: check literal equality.
define internal i1 @lit_eq(ptr %a, ptr %b) {
entry:
  %pa = load i32, ptr %a, align 4
  %pb = load i32, ptr %b, align 4
  %peq = icmp eq i32 %pa, %pb
  br i1 %peq, label %chk.ar, label %ret.false

chk.ar:
  %aa_p = getelementptr inbounds %IpLiteral, ptr %a, i32 0, i32 1
  %ab_p = getelementptr inbounds %IpLiteral, ptr %b, i32 0, i32 1
  %aa = load i32, ptr %aa_p, align 4
  %ab = load i32, ptr %ab_p, align 4
  %aeq = icmp eq i32 %aa, %ab
  br i1 %aeq, label %loop, label %ret.false

loop:
  %k = phi i32 [ 0, %chk.ar ], [ %k.next, %step ]
  %more = icmp slt i32 %k, %aa
  br i1 %more, label %body, label %ret.true

body:
  %va_p = getelementptr inbounds %IpLiteral, ptr %a, i32 0, i32 2, i32 %k
  %vb_p = getelementptr inbounds %IpLiteral, ptr %b, i32 0, i32 2, i32 %k
  %va = load i32, ptr %va_p, align 4
  %vb = load i32, ptr %vb_p, align 4
  %veq = icmp eq i32 %va, %vb
  br i1 %veq, label %step, label %ret.false

step:
  %k.next = add i32 %k, 1
  br label %loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Merge clause %a and clause %b into %out (renaming existential vars of %b to avoid collisions).
; Returns merged num_body, or -1 if > %max_body or > 12.
define internal i32 @merge_clauses(ptr %a, ptr %b, i32 %max_body, ptr %out) {
entry:
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64
  %lit_sz_p = getelementptr %IpLiteral, ptr null, i32 1
  %lit_sz = ptrtoint ptr %lit_sz_p to i64
  call void @llvm.memcpy.p0.p0.i64(ptr %out, ptr %a, i64 %cl_sz, i1 false)

  %p_har = getelementptr inbounds %IpClause, ptr %a, i32 0, i32 0, i32 1
  %har = load i32, ptr %p_har, align 4
  %p_anb = getelementptr inbounds %IpClause, ptr %a, i32 0, i32 1
  %p_anv = getelementptr inbounds %IpClause, ptr %a, i32 0, i32 2
  %anb = load i32, ptr %p_anb, align 4
  %anv = load i32, ptr %p_anv, align 4
  %p_bnb = getelementptr inbounds %IpClause, ptr %b, i32 0, i32 1
  %bnb = load i32, ptr %p_bnb, align 4

  ; Shift existential vars of b by (anv - har)
  %shift = sub i32 %anv, %har
  %tmp_lit = alloca %IpLiteral, align 4
  br label %b.loop

b.loop:
  %bi = phi i32 [ 0, %entry ], [ %bi.next, %b.step ]
  %cur_nb = phi i32 [ %anb, %entry ], [ %cur_nb.next, %b.step ]
  %cur_nv = phi i32 [ %anv, %entry ], [ %cur_nv.next, %b.step ]
  %bmore = icmp slt i32 %bi, %bnb
  br i1 %bmore, label %b.copy, label %done

b.copy:
  %src = getelementptr inbounds %IpClause, ptr %b, i32 0, i32 3, i32 %bi
  call void @llvm.memcpy.p0.p0.i64(ptr %tmp_lit, ptr %src, i64 %lit_sz, i1 false)
  %p_ar = getelementptr inbounds %IpLiteral, ptr %tmp_lit, i32 0, i32 1
  %ar = load i32, ptr %p_ar, align 4
  br label %ren.loop

ren.loop:
  %k = phi i32 [ 0, %b.copy ], [ %k.next, %ren.step ]
  %nv_run = phi i32 [ %cur_nv, %b.copy ], [ %nv_run.next, %ren.step ]
  %kmore = icmp slt i32 %k, %ar
  br i1 %kmore, label %ren.body, label %dedup.init

ren.body:
  %pv = getelementptr inbounds %IpLiteral, ptr %tmp_lit, i32 0, i32 2, i32 %k
  %v = load i32, ptr %pv, align 4
  %is_ex = icmp sge i32 %v, %har
  %v_sh = add i32 %v, %shift
  %v_new = select i1 %is_ex, i32 %v_sh, i32 %v
  %too_high = icmp sge i32 %v_new, 16
  br i1 %too_high, label %ret.fail, label %ren.store

ren.store:
  store i32 %v_new, ptr %pv, align 4
  %v_p1 = add i32 %v_new, 1
  %gt_nv = icmp sgt i32 %v_p1, %nv_run
  %nv_run.next = select i1 %gt_nv, i32 %v_p1, i32 %nv_run
  br label %ren.step

ren.step:
  %k.next = add i32 %k, 1
  br label %ren.loop

dedup.init:
  br label %dedup.loop

dedup.loop:
  %di = phi i32 [ 0, %dedup.init ], [ %di.next, %dedup.step ]
  %dmore = icmp slt i32 %di, %cur_nb
  br i1 %dmore, label %dedup.chk, label %append.lit

dedup.chk:
  %ex_lit = getelementptr inbounds %IpClause, ptr %out, i32 0, i32 3, i32 %di
  %is_dup = call i1 @lit_eq(ptr %ex_lit, ptr %tmp_lit)
  br i1 %is_dup, label %b.skip, label %dedup.step

dedup.step:
  %di.next = add i32 %di, 1
  br label %dedup.loop

append.lit:
  %ok1 = icmp slt i32 %cur_nb, %max_body
  %ok2 = icmp slt i32 %cur_nb, 12
  %ok = and i1 %ok1, %ok2
  br i1 %ok, label %do.append, label %ret.fail

do.append:
  %dst = getelementptr inbounds %IpClause, ptr %out, i32 0, i32 3, i32 %cur_nb
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %tmp_lit, i64 %lit_sz, i1 false)
  %nb1 = add i32 %cur_nb, 1
  br label %b.step

b.skip:
  br label %b.step

b.step:
  %cur_nb.next = phi i32 [ %nb1, %do.append ], [ %cur_nb, %b.skip ]
  %cur_nv.next = phi i32 [ %nv_run, %do.append ], [ %cur_nv, %b.skip ]
  %bi.next = add i32 %bi, 1
  br label %b.loop

done:
  %p_onb = getelementptr inbounds %IpClause, ptr %out, i32 0, i32 1
  %p_onv = getelementptr inbounds %IpClause, ptr %out, i32 0, i32 2
  store i32 %cur_nb, ptr %p_onb, align 4
  store i32 %cur_nv, ptr %p_onv, align 4
  ret i32 %cur_nb

ret.fail:
  ret i32 -1
}

; Public: Add an inconsistent partial clause to %joiner and attempt greedy joins
; against existing entries. Any resulting consistent clause is added to %comb.
; Returns number of consistent joined clauses added to %comb.
define i32 @ip_joiner_add_and_join(
    ptr %joiner, ptr %kb, ptr %comb,
    ptr %clause, ptr %pos_bs, ptr %neg_bs,
    i32 %max_body, ptr %tmp_pbs, ptr %tmp_nbs) {
entry:
  %f_cnt = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 2
  %f_arr = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 1
  %f_pnw = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 6
  %f_nnw = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 7
  %cnt = load i32, ptr %f_cnt, align 4
  %arr = load ptr, ptr %f_arr, align 8
  %pnw = load i32, ptr %f_pnw, align 4
  %nnw = load i32, ptr %f_nnw, align 4

  %joined = alloca %IpClause, align 8
  %prog = alloca %IpProgram, align 8
  %tres = alloca %IpTestResult, align 8
  %p_trp = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 6
  %p_trn = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 7
  store ptr %tmp_pbs, ptr %p_trp, align 8
  store ptr %tmp_nbs, ptr %p_trn, align 8
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %added_cnt = phi i32 [ 0, %entry ], [ %added_cnt.next, %step ]
  %seen_dup = phi i1 [ false, %entry ], [ %seen_dup.next, %step ]
  %more = icmp slt i32 %i, %cnt
  br i1 %more, label %chk.pair, label %store.self

chk.pair:
  %e = getelementptr inbounds %IpJoinEntry, ptr %arr, i32 %i
  %p_epos = getelementptr inbounds %IpJoinEntry, ptr %e, i32 0, i32 1
  %p_eneg = getelementptr inbounds %IpJoinEntry, ptr %e, i32 0, i32 2
  %epos = load ptr, ptr %p_epos, align 8
  %eneg = load ptr, ptr %p_eneg, align 8
  ; Check for duplicate (pos_bs, neg_bs) coverage so identical partial rules never crowd out joiner slots
  %peq = call i1 @bitset_eq(ptr %pos_bs, ptr %epos, i32 %pnw)
  %neq = call i1 @bitset_eq(ptr %neg_bs, ptr %eneg, i32 %nnw)
  %is_d = and i1 %peq, %neq
  %sd1 = or i1 %seen_dup, %is_d
  ; Disjoint negative coverage guarantees joined clause has fp == 0!
  %neg_ov = call i1 @ip_bitset_intersects(ptr %neg_bs, ptr %eneg, i32 %nnw)
  br i1 %neg_ov, label %step.keep, label %chk.pos

chk.pos:
  %pos_ov = call i1 @ip_bitset_intersects(ptr %pos_bs, ptr %epos, i32 %pnw)
  br i1 %pos_ov, label %try.merge, label %step.keep

try.merge:
  %mnb = call i32 @merge_clauses(ptr %clause, ptr %e, i32 %max_body, ptr %joined)
  %mok = icmp sgt i32 %mnb, 0
  br i1 %mok, label %test.joined, label %step.keep

test.joined:
  %msz = add i32 %mnb, 1
  %pp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %pp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  %pp2 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 2
  store ptr %joined, ptr %pp0, align 8
  store i32 1, ptr %pp1, align 4
  store i32 %msz, ptr %pp2, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %jtp = load i32, ptr %tres, align 4
  %p_jinc = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %jinc = load i32, ptr %p_jinc, align 4
  %ok1 = icmp sgt i32 %jtp, 0
  %ok2 = icmp eq i32 %jinc, 0
  %jok = and i1 %ok1, %ok2
  br i1 %jok, label %add.joined, label %step.keep

add.joined:
  %rc_add = call i32 @ip_combiner_add_rule(ptr %comb, ptr %joined, i32 %msz, i32 %jtp, i32 0, i32 0, ptr %tmp_pbs, ptr %tmp_nbs, i1 false)
  %did = icmp sgt i32 %rc_add, 0
  %inc_a = select i1 %did, i32 1, i32 0
  %ac1 = add i32 %added_cnt, %inc_a
  br label %step

step.keep:
  br label %step

step:
  %added_cnt.next = phi i32 [ %ac1, %add.joined ], [ %added_cnt, %step.keep ]
  %seen_dup.next = phi i1 [ %sd1, %add.joined ], [ %sd1, %step.keep ]
  %i.next = add i32 %i, 1
  br label %loop

store.self:
  %not_dup = xor i1 %seen_dup, true
  %f_cap = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 3
  %cap = load i32, ptr %f_cap, align 4
  %has_sp0 = icmp slt i32 %cnt, %cap
  %has_sp = and i1 %has_sp0, %not_dup
  br i1 %has_sp, label %do.store, label %done

do.store:
  %f_arena = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 0
  %arena = load ptr, ptr %f_arena, align 8
  %f_npos = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 4
  %f_nneg = getelementptr inbounds %IpJoiner, ptr %joiner, i32 0, i32 5
  %npos = load i32, ptr %f_npos, align 4
  %nneg = load i32, ptr %f_nneg, align 4
  %pcp = call ptr @ip_bitset_alloc(ptr %arena, i32 %npos)
  %ncp = call ptr @ip_bitset_alloc(ptr %arena, i32 %nneg)
  %n1 = icmp eq ptr %pcp, null
  %n2 = icmp eq ptr %ncp, null
  %oom = or i1 %n1, %n2
  br i1 %oom, label %done, label %fill.entry

fill.entry:
  call void @ip_bitset_copy(ptr %pcp, ptr %pos_bs, i32 %pnw)
  call void @ip_bitset_copy(ptr %ncp, ptr %neg_bs, i32 %nnw)
  %dst_e = getelementptr inbounds %IpJoinEntry, ptr %arr, i32 %cnt
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64
  call void @llvm.memcpy.p0.p0.i64(ptr %dst_e, ptr %clause, i64 %cl_sz, i1 false)
  %d1 = getelementptr inbounds %IpJoinEntry, ptr %dst_e, i32 0, i32 1
  %d2 = getelementptr inbounds %IpJoinEntry, ptr %dst_e, i32 0, i32 2
  store ptr %pcp, ptr %d1, align 8
  store ptr %ncp, ptr %d2, align 8
  %cnt1 = add i32 %cnt, 1
  store i32 %cnt1, ptr %f_cnt, align 4
  br label %done

done:
  ret i32 %added_cnt
}
