; ============================================================================
; IronPopper — src/gen/rec_search.ll
; Pure no_std Joint Multi-Clause Recursive Program Search.
; Mirrors `popper/gen_rec.py` for joint (base_clauses + rec_clauses) synthesis
; when base clauses and recursive clauses must be evaluated together
; (e.g., synthesis-contains, synthesis-finddupl, synthesis-length, andersen).
; ============================================================================

%IpBitset     = type { ptr, i32, i32 }
%IpLiteral    = type { i32, i32, [8 x i32] }
%IpClause     = type { %IpLiteral, i32, i32, [12 x %IpLiteral] }
%IpProgram    = type { ptr, i32, i32 }
%IpTestResult = type { i32, i32, i32, i32, i32, i32, ptr, ptr }

%IpRecState = type {
  ptr,  ; 0: base_cands (%IpClause*, starts 32, auto-grows to 1024)
  i32,  ; 1: num_base
  i32,  ; 2: base_cap
  ptr,  ; 3: rec_cands (%IpClause*, starts 64, auto-grows to 8192)
  i32,  ; 4: num_rec
  i32,  ; 5: rec_cap
  ptr   ; 6: arena (%IpArena*)
}

declare ptr  @ip_arena_alloc(ptr, i64, i64)
declare void @ip_tester_test_prog(ptr, ptr, ptr, i1)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)

; Initialize %IpRecState from %arena. Returns IP_OK (0) or IP_ERR_OOM (1).
define i32 @ip_rec_init(ptr %rs, ptr %arena) {
entry:
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64
  %bbytes = mul i64 %cl_sz, 32
  %rbytes = mul i64 %cl_sz, 64
  %bases = call ptr @ip_arena_alloc(ptr %arena, i64 %bbytes, i64 8)
  %recs = call ptr @ip_arena_alloc(ptr %arena, i64 %rbytes, i64 8)
  %n1 = icmp eq ptr %bases, null
  %n2 = icmp eq ptr %recs, null
  %oom = or i1 %n1, %n2
  br i1 %oom, label %err.oom, label %init

init:
  %f0 = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 0
  %f1 = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 1
  %f2 = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 2
  %f3 = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 3
  %f4 = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 4
  %f5 = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 5
  %f6 = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 6
  store ptr %bases, ptr %f0, align 8
  store i32 0, ptr %f1, align 4
  store i32 32, ptr %f2, align 4
  store ptr %recs, ptr %f3, align 8
  store i32 0, ptr %f4, align 4
  store i32 64, ptr %f5, align 4
  store ptr %arena, ptr %f6, align 8
  ret i32 0

err.oom:
  ret i32 1
}

; Record a consistent non-recursive candidate base clause (nb <= 3), auto-growing up to 1024.
define void @ip_rec_add_base(ptr %rs, ptr %clause) {
entry:
  %f_cnt = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 1
  %f_cap = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 2
  %f_arr = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 0
  %cnt = load i32, ptr %f_cnt, align 4
  %cap = load i32, ptr %f_cap, align 4
  %arr = load ptr, ptr %f_arr, align 8
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64
  %ok = icmp slt i32 %cnt, %cap
  br i1 %ok, label %do.add, label %try.grow

try.grow:
  %can_g = icmp slt i32 %cap, 1024
  br i1 %can_g, label %do.grow, label %done

do.grow:
  %ncap = shl i32 %cap, 1
  %f_ar = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 6
  %ar = load ptr, ptr %f_ar, align 8
  %ncap64 = zext i32 %ncap to i64
  %nbytes = mul i64 %cl_sz, %ncap64
  %narr = call ptr @ip_arena_alloc(ptr %ar, i64 %nbytes, i64 8)
  %is_n = icmp eq ptr %narr, null
  br i1 %is_n, label %done, label %cp.grow

cp.grow:
  %cnt64 = zext i32 %cnt to i64
  %obytes = mul i64 %cl_sz, %cnt64
  call void @llvm.memcpy.p0.p0.i64(ptr %narr, ptr %arr, i64 %obytes, i1 false)
  store ptr %narr, ptr %f_arr, align 8
  store i32 %ncap, ptr %f_cap, align 4
  br label %do.add

do.add:
  %cur_arr = phi ptr [ %arr, %entry ], [ %narr, %cp.grow ]
  %dst = getelementptr inbounds %IpClause, ptr %cur_arr, i32 %cnt
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %clause, i64 %cl_sz, i1 false)
  %cnt1 = add i32 %cnt, 1
  store i32 %cnt1, ptr %f_cnt, align 4
  br label %done

done:
  ret void
}

; Record a candidate recursive clause (nb in 2..5), auto-growing up to 8192.
define void @ip_rec_add_rec(ptr %rs, ptr %clause) {
entry:
  %f_cnt = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 4
  %f_cap = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 5
  %f_arr = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 3
  %cnt = load i32, ptr %f_cnt, align 4
  %cap = load i32, ptr %f_cap, align 4
  %arr = load ptr, ptr %f_arr, align 8
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64
  %ok = icmp slt i32 %cnt, %cap
  br i1 %ok, label %do.add, label %try.grow

try.grow:
  %can_g = icmp slt i32 %cap, 8192
  br i1 %can_g, label %do.grow, label %done

do.grow:
  %ncap = shl i32 %cap, 1
  %f_ar = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 6
  %ar = load ptr, ptr %f_ar, align 8
  %ncap64 = zext i32 %ncap to i64
  %nbytes = mul i64 %cl_sz, %ncap64
  %narr = call ptr @ip_arena_alloc(ptr %ar, i64 %nbytes, i64 8)
  %is_n = icmp eq ptr %narr, null
  br i1 %is_n, label %done, label %cp.grow

cp.grow:
  %cnt64 = zext i32 %cnt to i64
  %obytes = mul i64 %cl_sz, %cnt64
  call void @llvm.memcpy.p0.p0.i64(ptr %narr, ptr %arr, i64 %obytes, i1 false)
  store ptr %narr, ptr %f_arr, align 8
  store i32 %ncap, ptr %f_cap, align 4
  br label %do.add

do.add:
  %cur_arr = phi ptr [ %arr, %entry ], [ %narr, %cp.grow ]
  %dst = getelementptr inbounds %IpClause, ptr %cur_arr, i32 %cnt
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %clause, i64 %cl_sz, i1 false)
  %cnt1 = add i32 %cnt, 1
  store i32 %cnt1, ptr %f_cnt, align 4
  br label %done

done:
  ret void
}

; Helper: compute total literal size of %n clauses.
define internal i32 @calc_total_size(ptr %clauses, i32 %n) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %step ]
  %acc = phi i32 [ 0, %entry ], [ %acc.next, %step ]
  %more = icmp slt i32 %i, %n
  br i1 %more, label %step, label %done

step:
  %p_nb = getelementptr inbounds %IpClause, ptr %clauses, i32 %i, i32 1
  %nb = load i32, ptr %p_nb, align 4
  %sz1 = add i32 %nb, 1
  %acc.next = add i32 %acc, %sz1
  %i.next = add i32 %i, 1
  br label %loop

done:
  ret i32 %acc
}

; Joint Multi-Clause Recursive Search:
; Searches (1 rec + 1..k compatible bases) and (bases + multiple recs) for a
; consistent program covering all %npos positive examples.
; Writes best solution to %out_clauses, %out_nrules, %out_size.
; Returns true iff a complete consistent recursive solution was found.
define i1 @ip_rec_joint_search(
    ptr %kb, ptr %rs, i32 %npos, i32 %max_rules,
    ptr %out_clauses, ptr %out_nrules, ptr %out_size) {
entry:
  %f_nb = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 1
  %f_nr = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 4
  %nb_cnt = load i32, ptr %f_nb, align 4
  %nr_cnt = load i32, ptr %f_nr, align 4
  %ok1 = icmp sgt i32 %nb_cnt, 0
  %ok2 = icmp sgt i32 %nr_cnt, 0
  %ok = and i1 %ok1, %ok2
  br i1 %ok, label %init, label %ret.false

init:
  %f_bases = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 0
  %f_recs = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 3
  %bases = load ptr, ptr %f_bases, align 8
  %recs = load ptr, ptr %f_recs, align 8
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64

  %work = alloca [32 x %IpClause], align 8
  %pair = alloca [2 x %IpClause], align 8
  %tmp_work = alloca [32 x %IpClause], align 8
  %p3_compat = alloca [64 x i32], align 4
  %p3_covs = alloca [64 x i64], align 8
  %p3_bs_words = alloca [4 x i64], align 8
  %prog = alloca %IpProgram, align 8
  %tres = alloca %IpTestResult, align 8
  %p_tpbs = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 6
  %p_tnbs = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 7
  store ptr null, ptr %p_tpbs, align 8
  store ptr null, ptr %p_tnbs, align 8
  %pp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %pp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  store ptr %work, ptr %pp0, align 8

  ; Phase 1 & 2: For each recursive candidate r, find all compatible bases b where {b, r} has fp == 0 && tp > 0
  br label %r.loop

r.loop:
  %ri = phi i32 [ 0, %init ], [ %ri.next, %r.step ]
  %found_any = phi i1 [ false, %init ], [ %found_any.next, %r.step ]
  %best_sz = phi i32 [ 2147483647, %init ], [ %best_sz.next, %r.step ]
  %rmore = icmp slt i32 %ri, %nr_cnt
  br i1 %rmore, label %r.body, label %phase3.check

r.body:
  %rc = getelementptr inbounds %IpClause, ptr %recs, i32 %ri
  ; Put r at work[0], and collect compatible bases at work[1..wcnt-1]
  call void @llvm.memcpy.p0.p0.i64(ptr %work, ptr %rc, i64 %cl_sz, i1 false)
  br label %b.loop

b.loop:
  %bi = phi i32 [ 0, %r.body ], [ %bi.next, %b.step ]
  %wcnt = phi i32 [ 1, %r.body ], [ %wcnt.next, %b.step ]
  %b_found = phi i1 [ %found_any, %r.body ], [ %b_found.next, %b.step ]
  %b_bsz = phi i32 [ %best_sz, %r.body ], [ %b_bsz.next, %b.step ]
  %bmore = icmp slt i32 %bi, %nb_cnt
  br i1 %bmore, label %b.test, label %b.done

b.test:
  %bc = getelementptr inbounds %IpClause, ptr %bases, i32 %bi
  ; Fast size bound: if we already have a complete solution of size %b_bsz,
  ; skip any pair {r, bc} whose combined size >= %b_bsz!
  br i1 %b_found, label %b.chk.sz, label %b.run.test

b.chk.sz:
  %p_rnb = getelementptr inbounds %IpClause, ptr %rc, i32 0, i32 1
  %p_bnb = getelementptr inbounds %IpClause, ptr %bc, i32 0, i32 1
  %rnb = load i32, ptr %p_rnb, align 4
  %bnb = load i32, ptr %p_bnb, align 4
  %pair_sz0 = add i32 %rnb, %bnb
  %pair_sz = add i32 %pair_sz0, 2
  %can_beat = icmp slt i32 %pair_sz, %b_bsz
  br i1 %can_beat, label %b.run.test, label %b.skip

b.run.test:
  ; Test pair {r, bc} in %pair
  call void @llvm.memcpy.p0.p0.i64(ptr %pair, ptr %rc, i64 %cl_sz, i1 false)
  %pair1 = getelementptr inbounds [2 x %IpClause], ptr %pair, i32 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr %pair1, ptr %bc, i64 %cl_sz, i1 false)
  store ptr %pair, ptr %pp0, align 8
  store i32 2, ptr %pp1, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %ptp = load i32, ptr %tres, align 4
  %p_pinc = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %pinc = load i32, ptr %p_pinc, align 4
  %p_cons = icmp eq i32 %pinc, 0
  %p_pos = icmp sgt i32 %ptp, 0
  %p_compat = and i1 %p_cons, %p_pos
  br i1 %p_compat, label %b.compat, label %b.skip

b.compat:
  ; If this single pair already covers ALL npos positives, check if it beats best_sz!
  %p_full = icmp eq i32 %ptp, %npos
  br i1 %p_full, label %b.pair.win, label %b.add.work

b.pair.win:
  %psz = call i32 @calc_total_size(ptr %pair, i32 2)
  %p_better = icmp slt i32 %psz, %b_bsz
  br i1 %p_better, label %b.save.pair, label %b.skip

b.save.pair:
  %pbytes = mul i64 %cl_sz, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %out_clauses, ptr %pair, i64 %pbytes, i1 false)
  store i32 2, ptr %out_nrules, align 4
  store i32 %psz, ptr %out_size, align 4
  br label %b.step

b.add.work:
  %can_w = icmp slt i32 %wcnt, 16
  br i1 %can_w, label %b.do.add, label %b.skip

b.do.add:
  %wdst = getelementptr inbounds [32 x %IpClause], ptr %work, i32 0, i32 %wcnt
  call void @llvm.memcpy.p0.p0.i64(ptr %wdst, ptr %bc, i64 %cl_sz, i1 false)
  %wcnt1 = add i32 %wcnt, 1
  br label %b.step

b.skip:
  br label %b.step

b.step:
  %wcnt.next = phi i32 [ %wcnt, %b.save.pair ], [ %wcnt1, %b.do.add ], [ %wcnt, %b.skip ]
  %b_found.next = phi i1 [ true, %b.save.pair ], [ %b_found, %b.do.add ], [ %b_found, %b.skip ]
  %b_bsz.next = phi i32 [ %psz, %b.save.pair ], [ %b_bsz, %b.do.add ], [ %b_bsz, %b.skip ]
  %bi.next = add i32 %bi, 1
  br label %b.loop

b.done:
  ; Test multi-base program {r, b_1, b_2, ...} if wcnt >= 3
  %try_multi = icmp sge i32 %wcnt, 3
  br i1 %try_multi, label %test.multi, label %r.step.keep

test.multi:
  store ptr %work, ptr %pp0, align 8
  store i32 %wcnt, ptr %pp1, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %mtp = load i32, ptr %tres, align 4
  %p_minc = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %minc = load i32, ptr %p_minc, align 4
  %m_ok1 = icmp eq i32 %mtp, %npos
  %m_ok2 = icmp eq i32 %minc, 0
  %m_ok = and i1 %m_ok1, %m_ok2
  br i1 %m_ok, label %save.multi, label %r.step.keep

save.multi:
  ; Greedily drop any redundant base clause work[1..wcnt-1] while keeping tp == npos && fp == 0!
  br label %sm.drop.loop

sm.drop.loop:
  %sdi = phi i32 [ 1, %save.multi ], [ %sdi.next, %sm.drop.step ]
  %scn = phi i32 [ %wcnt, %save.multi ], [ %scn.next, %sm.drop.step ]
  %sdm = icmp slt i32 %sdi, %scn
  br i1 %sdm, label %sm.build, label %sm.eval

sm.build:
  %snm1 = sub i32 %scn, 1
  br label %sm.cp.loop

sm.cp.loop:
  %sci = phi i32 [ 0, %sm.build ], [ %sci.next, %sm.cp.step ]
  %sco = phi i32 [ 0, %sm.build ], [ %sco.next, %sm.cp.step ]
  %scm = icmp slt i32 %sci, %scn
  br i1 %scm, label %sm.cp.body, label %sm.test

sm.cp.body:
  %sskip = icmp eq i32 %sci, %sdi
  br i1 %sskip, label %sm.cp.skip, label %sm.cp.copy

sm.cp.copy:
  %ssrc = getelementptr inbounds [32 x %IpClause], ptr %work, i32 0, i32 %sci
  %sdst = getelementptr inbounds [32 x %IpClause], ptr %tmp_work, i32 0, i32 %sco
  call void @llvm.memcpy.p0.p0.i64(ptr %sdst, ptr %ssrc, i64 %cl_sz, i1 false)
  %sco1 = add i32 %sco, 1
  br label %sm.cp.step

sm.cp.skip:
  br label %sm.cp.step

sm.cp.step:
  %sco.next = phi i32 [ %sco1, %sm.cp.copy ], [ %sco, %sm.cp.skip ]
  %sci.next = add i32 %sci, 1
  br label %sm.cp.loop

sm.test:
  store ptr %tmp_work, ptr %pp0, align 8
  store i32 %snm1, ptr %pp1, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %stp = load i32, ptr %tres, align 4
  %p_sinc = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %sinc = load i32, ptr %p_sinc, align 4
  %sok1 = icmp eq i32 %stp, %npos
  %sok2 = icmp eq i32 %sinc, 0
  %sok = and i1 %sok1, %sok2
  br i1 %sok, label %sm.commit, label %sm.keep

sm.commit:
  %snm1_64 = zext i32 %snm1 to i64
  %snm1_b = mul i64 %cl_sz, %snm1_64
  call void @llvm.memcpy.p0.p0.i64(ptr %work, ptr %tmp_work, i64 %snm1_b, i1 false)
  br label %sm.drop.step

sm.keep:
  %sdi_inc = add i32 %sdi, 1
  br label %sm.drop.step

sm.drop.step:
  %sdi.next = phi i32 [ %sdi, %sm.commit ], [ %sdi_inc, %sm.keep ]
  %scn.next = phi i32 [ %snm1, %sm.commit ], [ %scn, %sm.keep ]
  br label %sm.drop.loop

sm.eval:
  %msz = call i32 @calc_total_size(ptr %work, i32 %scn)
  %m_better = icmp slt i32 %msz, %b_bsz
  %m_fits = icmp sle i32 %scn, %max_rules
  %m_take = and i1 %m_better, %m_fits
  br i1 %m_take, label %do.save.multi, label %r.step.keep

do.save.multi:
  %wcnt64 = zext i32 %scn to i64
  %mbytes = mul i64 %cl_sz, %wcnt64
  call void @llvm.memcpy.p0.p0.i64(ptr %out_clauses, ptr %work, i64 %mbytes, i1 false)
  store i32 %scn, ptr %out_nrules, align 4
  store i32 %msz, ptr %out_size, align 4
  br label %r.step

r.step.keep:
  br label %r.step

r.step:
  %found_any.next = phi i1 [ true, %do.save.multi ], [ %b_found, %r.step.keep ]
  %best_sz.next = phi i32 [ %msz, %do.save.multi ], [ %b_bsz, %r.step.keep ]
  %ri.next = add i32 %ri, 1
  br label %r.loop

phase3.check:
  br i1 %found_any, label %ret.true, label %phase3.init

; Phase 3: Multi-recursive greedy build (e.g. andersen, synthesis-filter: base + rec1 + rec2 + ...)
phase3.init:
  ; Try each consistent base clause bases[p3_bi] (up to 32) as the seed,
  ; greedily adding recs that keep fp==0 & strictly increase tp until tp == npos!
  %p3_blim0 = icmp slt i32 %nb_cnt, 32
  %p3_blim = select i1 %p3_blim0, i32 %nb_cnt, i32 32
  br label %p3.base.loop

p3.base.loop:
  %p3_bi = phi i32 [ 0, %phase3.init ], [ %p3_bi.next, %p3.base.next ]
  %p3_bmore = icmp slt i32 %p3_bi, %p3_blim
  br i1 %p3_bmore, label %p3.base.seed, label %ret.false

p3.base.seed:
  %seed_b = getelementptr inbounds %IpClause, ptr %bases, i32 %p3_bi
  call void @llvm.memcpy.p0.p0.i64(ptr %work, ptr %seed_b, i64 %cl_sz, i1 false)
  store ptr %work, ptr %pp0, align 8
  store i32 1, ptr %pp1, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %tp0 = load i32, ptr %tres, align 4
  ; First collect up to 32 compatible recursive clauses where {seed_b, r} has fp==0 && tp > tp0
  %p3_c_can = icmp sge i32 %max_rules, 3
  br i1 %p3_c_can, label %p3.collect, label %p3.outer

p3.collect:
  %ci_p3 = phi i32 [ 0, %p3.base.seed ], [ %ci_p3.next, %p3.col.step ]
  %ccnt = phi i32 [ 0, %p3.base.seed ], [ %ccnt.next, %p3.col.step ]
  %c_more1 = icmp slt i32 %ci_p3, %nr_cnt
  %c_more2 = icmp slt i32 %ccnt, 64
  %c_more = and i1 %c_more1, %c_more2
  br i1 %c_more, label %p3.col.try, label %p3.pairs.init

p3.col.try:
  %cr_src = getelementptr inbounds %IpClause, ptr %recs, i32 %ci_p3
  %cr_dst = getelementptr inbounds [32 x %IpClause], ptr %work, i32 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr %cr_dst, ptr %cr_src, i64 %cl_sz, i1 false)
  store ptr %work, ptr %pp0, align 8
  store i32 2, ptr %pp1, align 4
  %can_bs = icmp sle i32 %npos, 256
  %bs_arg = select i1 %can_bs, ptr %p3_bs_words, ptr null
  store ptr %bs_arg, ptr %p_tpbs, align 8
  store i64 0, ptr %p3_bs_words, align 8
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  store ptr null, ptr %p_tpbs, align 8
  %ctp = load i32, ptr %tres, align 4
  %p_cinc = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %cinc = load i32, ptr %p_cinc, align 4
  %c_ok1 = icmp eq i32 %cinc, 0
  %c_ok2 = icmp sgt i32 %ctp, %tp0
  %c_ok = and i1 %c_ok1, %c_ok2
  br i1 %c_ok, label %p3.col.dedup, label %p3.col.skip

p3.col.dedup:
  ; Keep at most 2 clauses per distinct positive coverage bitmask (word 0)
  %cov0 = load i64, ptr %p3_bs_words, align 8
  br label %p3.dd.loop

p3.dd.loop:
  %ddi = phi i32 [ 0, %p3.col.dedup ], [ %ddi.next, %p3.dd.step ]
  %dd_hits = phi i32 [ 0, %p3.col.dedup ], [ %dd_hits.next, %p3.dd.step ]
  %ddm = icmp slt i32 %ddi, %ccnt
  br i1 %ddm, label %p3.dd.step, label %p3.dd.done

p3.dd.step:
  %p_dc = getelementptr inbounds [64 x i64], ptr %p3_covs, i32 0, i32 %ddi
  %dc = load i64, ptr %p_dc, align 8
  %deq = icmp eq i64 %dc, %cov0
  %dinc = select i1 %deq, i32 1, i32 0
  %dd_hits.next = add i32 %dd_hits, %dinc
  %ddi.next = add i32 %ddi, 1
  br label %p3.dd.loop

p3.dd.done:
  %dd_keep = icmp slt i32 %dd_hits, 12
  br i1 %dd_keep, label %p3.col.save, label %p3.col.skip

p3.col.save:
  %p_cs = getelementptr inbounds [64 x i32], ptr %p3_compat, i32 0, i32 %ccnt
  store i32 %ci_p3, ptr %p_cs, align 4
  %p_cv = getelementptr inbounds [64 x i64], ptr %p3_covs, i32 0, i32 %ccnt
  store i64 %cov0, ptr %p_cv, align 8
  %ccnt1 = add i32 %ccnt, 1
  br label %p3.col.step

p3.col.skip:
  br label %p3.col.step

p3.col.step:
  %ccnt.next = phi i32 [ %ccnt1, %p3.col.save ], [ %ccnt, %p3.col.skip ]
  %ci_p3.next = add i32 %ci_p3, 1
  br label %p3.collect

p3.pairs.init:
  %has_pair = icmp sge i32 %ccnt, 2
  br i1 %has_pair, label %p3.pair.i, label %p3.outer

p3.pair.i:
  %pi_3 = phi i32 [ 0, %p3.pairs.init ], [ %pi_3.next, %p3.pair.i.step ]
  %pi_m = icmp slt i32 %pi_3, %ccnt
  br i1 %pi_m, label %p3.pair.i.body, label %p3.outer

p3.pair.i.body:
  %p_ra_idx = getelementptr inbounds [64 x i32], ptr %p3_compat, i32 0, i32 %pi_3
  %ra_idx = load i32, ptr %p_ra_idx, align 4
  %ra_src = getelementptr inbounds %IpClause, ptr %recs, i32 %ra_idx
  %ra_dst = getelementptr inbounds [32 x %IpClause], ptr %work, i32 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr %ra_dst, ptr %ra_src, i64 %cl_sz, i1 false)
  %pj_init = add i32 %pi_3, 1
  br label %p3.pair.j

p3.pair.j:
  %pj_3 = phi i32 [ %pj_init, %p3.pair.i.body ], [ %pj_3.next, %p3.pair.j.step ]
  %pj_m = icmp slt i32 %pj_3, %ccnt
  br i1 %pj_m, label %p3.pair.j.body, label %p3.pair.i.step

p3.pair.j.body:
  %p_rb_idx = getelementptr inbounds [64 x i32], ptr %p3_compat, i32 0, i32 %pj_3
  %rb_idx = load i32, ptr %p_rb_idx, align 4
  %rb_src = getelementptr inbounds %IpClause, ptr %recs, i32 %rb_idx
  %rb_dst = getelementptr inbounds [32 x %IpClause], ptr %work, i32 0, i32 2
  call void @llvm.memcpy.p0.p0.i64(ptr %rb_dst, ptr %rb_src, i64 %cl_sz, i1 false)
  store ptr %work, ptr %pp0, align 8
  store i32 3, ptr %pp1, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %p3p_tp = load i32, ptr %tres, align 4
  %p_p3p_inc = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %p3p_inc = load i32, ptr %p_p3p_inc, align 4
  %p3p_ok1 = icmp eq i32 %p3p_tp, %npos
  %p3p_ok2 = icmp eq i32 %p3p_inc, 0
  %p3p_ok = and i1 %p3p_ok1, %p3p_ok2
  br i1 %p3p_ok, label %p3.pair.win, label %p3.pair.j.step

p3.pair.win:
  %p3p_sz = call i32 @calc_total_size(ptr %work, i32 3)
  %p3p_bytes = mul i64 %cl_sz, 3
  call void @llvm.memcpy.p0.p0.i64(ptr %out_clauses, ptr %work, i64 %p3p_bytes, i1 false)
  store i32 3, ptr %out_nrules, align 4
  store i32 %p3p_sz, ptr %out_size, align 4
  br label %ret.true

p3.pair.j.step:
  %pj_3.next = add i32 %pj_3, 1
  br label %p3.pair.j

p3.pair.i.step:
  %pi_3.next = add i32 %pi_3, 1
  br label %p3.pair.i

p3.outer:
  %p3_n = phi i32 [ 1, %p3.base.seed ], [ 1, %p3.pairs.init ], [ 1, %p3.pair.i ], [ %p3_n1, %p3.add ]
  %p3_tp = phi i32 [ %tp0, %p3.base.seed ], [ %tp0, %p3.pairs.init ], [ %tp0, %p3.pair.i ], [ %best_r_tp, %p3.add ]
  %p3_done = icmp eq i32 %p3_tp, %npos
  br i1 %p3_done, label %p3.win, label %p3.can

p3.can:
  %p3_fit1 = icmp slt i32 %p3_n, %max_rules
  %p3_fit2 = icmp slt i32 %p3_n, 16
  %p3_fit = and i1 %p3_fit1, %p3_fit2
  br i1 %p3_fit, label %p3.scan, label %p3.base.next

p3.scan:
  %si = phi i32 [ 0, %p3.can ], [ %si.next, %p3.scan.step ]
  %best_ri = phi i32 [ -1, %p3.can ], [ %best_ri.next, %p3.scan.step ]
  %best_r_tp = phi i32 [ %p3_tp, %p3.can ], [ %best_r_tp.next, %p3.scan.step ]
  %best_r_nb = phi i32 [ 999, %p3.can ], [ %best_r_nb.next, %p3.scan.step ]
  %sm = icmp slt i32 %si, %nr_cnt
  br i1 %sm, label %p3.try, label %p3.pick

p3.try:
  %src_r = getelementptr inbounds %IpClause, ptr %recs, i32 %si
  %dst_w = getelementptr inbounds [32 x %IpClause], ptr %work, i32 0, i32 %p3_n
  call void @llvm.memcpy.p0.p0.i64(ptr %dst_w, ptr %src_r, i64 %cl_sz, i1 false)
  %try_n = add i32 %p3_n, 1
  store ptr %work, ptr %pp0, align 8
  store i32 %try_n, ptr %pp1, align 4
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 true)
  %t_tp = load i32, ptr %tres, align 4
  %p_tinc = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 4
  %t_inc = load i32, ptr %p_tinc, align 4
  %p_rnb_p3 = getelementptr inbounds %IpClause, ptr %src_r, i32 0, i32 1
  %rnb_p3 = load i32, ptr %p_rnb_p3, align 4
  %t_cons = icmp eq i32 %t_inc, 0
  %t_gt = icmp sgt i32 %t_tp, %best_r_tp
  %t_eq = icmp eq i32 %t_tp, %best_r_tp
  %t_has_imp = icmp sgt i32 %t_tp, %p3_tp
  %t_smaller = icmp slt i32 %rnb_p3, %best_r_nb
  %t_tie0 = and i1 %t_eq, %t_has_imp
  %t_tie = and i1 %t_tie0, %t_smaller
  %t_imp = or i1 %t_gt, %t_tie
  %t_ok = and i1 %t_cons, %t_imp
  %best_ri.next = select i1 %t_ok, i32 %si, i32 %best_ri
  %best_r_tp.next = select i1 %t_ok, i32 %t_tp, i32 %best_r_tp
  %best_r_nb.next = select i1 %t_ok, i32 %rnb_p3, i32 %best_r_nb
  br label %p3.scan.step

p3.scan.step:
  %si.next = add i32 %si, 1
  br label %p3.scan

p3.pick:
  %got_r = icmp sge i32 %best_ri, 0
  br i1 %got_r, label %p3.add, label %p3.base.next

p3.base.next:
  %p3_bi.next = add i32 %p3_bi, 1
  br label %p3.base.loop

p3.add:
  %add_src = getelementptr inbounds %IpClause, ptr %recs, i32 %best_ri
  %add_dst = getelementptr inbounds [32 x %IpClause], ptr %work, i32 0, i32 %p3_n
  call void @llvm.memcpy.p0.p0.i64(ptr %add_dst, ptr %add_src, i64 %cl_sz, i1 false)
  %p3_n1 = add i32 %p3_n, 1
  br label %p3.outer

p3.win:
  %p3_sz = call i32 @calc_total_size(ptr %work, i32 %p3_n)
  %p3_n64 = zext i32 %p3_n to i64
  %p3_bytes = mul i64 %cl_sz, %p3_n64
  call void @llvm.memcpy.p0.p0.i64(ptr %out_clauses, ptr %work, i64 %p3_bytes, i1 false)
  store i32 %p3_n, ptr %out_nrules, align 4
  store i32 %p3_sz, ptr %out_size, align 4
  br label %ret.true

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Noisy MDL Joint Recursive Search (supports --noisy + enable_recursion, e.g. noisy-dropk-20):
; Searches pairs {r, b} minimizing MDL = fn + fp + calc_total_size(pair, 2).
; Adopts best pair strictly beating %best_mdl_in.
; Returns true iff a strictly better MDL recursive solution was found.
define i1 @ip_rec_joint_search_noisy(
    ptr %kb, ptr %rs, i32 %npos, i32 %best_mdl_in,
    ptr %out_clauses, ptr %out_nrules, ptr %out_size) {
entry:
  %f_nb = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 1
  %f_nr = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 4
  %nb_cnt = load i32, ptr %f_nb, align 4
  %nr_cnt = load i32, ptr %f_nr, align 4
  %ok1 = icmp sgt i32 %nb_cnt, 0
  %ok2 = icmp sgt i32 %nr_cnt, 0
  %ok = and i1 %ok1, %ok2
  br i1 %ok, label %init, label %ret.false

init:
  %f_bases = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 0
  %f_recs = getelementptr inbounds %IpRecState, ptr %rs, i32 0, i32 3
  %bases = load ptr, ptr %f_bases, align 8
  %recs = load ptr, ptr %f_recs, align 8
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64
  %pair = alloca [2 x %IpClause], align 8
  %prog = alloca %IpProgram, align 8
  %tres = alloca %IpTestResult, align 8
  %p_tpbs = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 6
  %p_tnbs = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 7
  store ptr null, ptr %p_tpbs, align 8
  store ptr null, ptr %p_tnbs, align 8
  %pp0 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 0
  %pp1 = getelementptr inbounds %IpProgram, ptr %prog, i32 0, i32 1
  store ptr %pair, ptr %pp0, align 8
  store i32 2, ptr %pp1, align 4
  br label %r.loop

r.loop:
  %ri = phi i32 [ 0, %init ], [ %ri.next, %r.step ]
  %found = phi i1 [ false, %init ], [ %b_found, %r.step ]
  %best_mdl = phi i32 [ %best_mdl_in, %init ], [ %b_mdl, %r.step ]
  %rmore = icmp slt i32 %ri, %nr_cnt
  br i1 %rmore, label %r.body, label %done

r.body:
  %rc = getelementptr inbounds %IpClause, ptr %recs, i32 %ri
  call void @llvm.memcpy.p0.p0.i64(ptr %pair, ptr %rc, i64 %cl_sz, i1 false)
  br label %b.loop

b.loop:
  %bi = phi i32 [ 0, %r.body ], [ %bi.next, %b.step ]
  %b_found = phi i1 [ %found, %r.body ], [ %b_found.next, %b.step ]
  %b_mdl = phi i32 [ %best_mdl, %r.body ], [ %b_mdl.next, %b.step ]
  %bmore = icmp slt i32 %bi, %nb_cnt
  br i1 %bmore, label %b.test, label %r.step

b.test:
  %bc = getelementptr inbounds %IpClause, ptr %bases, i32 %bi
  %pair1 = getelementptr inbounds [2 x %IpClause], ptr %pair, i32 0, i32 1
  call void @llvm.memcpy.p0.p0.i64(ptr %pair1, ptr %bc, i64 %cl_sz, i1 false)
  call void @ip_tester_test_prog(ptr %kb, ptr %prog, ptr %tres, i1 false)
  %ptp = load i32, ptr %tres, align 4
  %p_pfp = getelementptr inbounds %IpTestResult, ptr %tres, i32 0, i32 3
  %pfp = load i32, ptr %p_pfp, align 4
  %pfn = sub i32 %npos, %ptp
  %psz = call i32 @calc_total_size(ptr %pair, i32 2)
  %err = add i32 %pfn, %pfp
  %mdl = add i32 %err, %psz
  %better = icmp slt i32 %mdl, %b_mdl
  br i1 %better, label %b.save, label %b.skip

b.save:
  %pbytes = mul i64 %cl_sz, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %out_clauses, ptr %pair, i64 %pbytes, i1 false)
  store i32 2, ptr %out_nrules, align 4
  store i32 %psz, ptr %out_size, align 4
  br label %b.step

b.skip:
  br label %b.step

b.step:
  %b_found.next = phi i1 [ true, %b.save ], [ %b_found, %b.skip ]
  %b_mdl.next = phi i32 [ %mdl, %b.save ], [ %b_mdl, %b.skip ]
  %bi.next = add i32 %bi, 1
  br label %b.loop

r.step:
  %ri.next = add i32 %ri, 1
  br label %r.loop

done:
  ret i1 %found

ret.false:
  ret i1 false
}
