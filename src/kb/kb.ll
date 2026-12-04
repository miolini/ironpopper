; ============================================================================
; IronPopper — src/kb/kb.ll
; Pure no_std Indexed Knowledge Base (%IpKB).
; Stores interned symbols, predicates, types, directions, ground facts,
; positive/negative examples, and O(1) tuple / arg0 / arg1 hash indices.
; ============================================================================

%IpSlice = type { ptr, i64 }

%IpInterner = type {
  ptr,   ; 0: arena
  ptr,   ; 1: buckets
  i32,   ; 2: bucket_cap
  i32,   ; 3: count
  ptr,   ; 4: slices
  i32,   ; 5: slices_cap
  i32    ; 6: pad
}

; Max arity supported per predicate = 8.
%IpPredInfo = type {
  i32,        ; 0: pred_id (interner ID)
  i32,        ; 1: arity (0..8)
  i32,        ; 2: is_head (0/1)
  i32,        ; 3: is_body (0/1)
  i32,        ; 4: has_types (0/1)
  i32,        ; 5: has_dirs (0/1)
  [8 x i32],  ; 6: arg_types[8]
  [8 x i32],  ; 7: arg_dirs[8] (0=none, 1=in, 2=out)
  i32,        ; 8: fact_count
  i32,        ; 9: fact_cap
  ptr,        ; 10: facts (i32* of length fact_cap * arity)
  ptr,        ; 11: full_buckets (i32*, -1 = empty)
  ptr,        ; 12: full_next (i32*, -1 = end)
  i32,        ; 13: full_bcap (power of 2)
  i32,        ; 14: arg0_bcap (power of 2)
  ptr,        ; 15: arg0_buckets (i32*)
  ptr,        ; 16: arg0_next (i32*)
  ptr,        ; 17: arg1_buckets (i32*)
  ptr,        ; 18: arg1_next (i32*)
  i32,        ; 19: arg1_bcap (power of 2)
  i32         ; 20: only_once (0/1)
}

%IpLiteral = type { i32, i32, [8 x i32] }
%IpClause  = type { %IpLiteral, i32, i32, [12 x %IpLiteral] }

%IpKB = type {
  ptr,         ; 0: arena
  %IpInterner, ; 1: sym_interner (constants/atoms/ints/lists)
  %IpInterner, ; 2: pred_interner (predicate names)
  %IpInterner, ; 3: type_interner (type names)
  ptr,         ; 4: preds (%IpPredInfo* array, cap 256)
  i32,         ; 5: num_preds
  i32,         ; 6: preds_cap
  i32,         ; 7: head_pred_id (-1 if unset)
  i32,         ; 8: head_arity
  ptr,         ; 9: pos_args (i32* flat array: num_pos * head_arity)
  i32,         ; 10: num_pos
  i32,         ; 11: pos_cap
  ptr,         ; 12: neg_args (i32* flat array: num_neg * head_arity)
  i32,         ; 13: num_neg
  i32,         ; 14: neg_cap
  i32,         ; 15: max_vars (default 6)
  i32,         ; 16: max_body (default 6)
  i32,         ; 17: max_clauses (default 100)
  i32,         ; 18: enable_recursion (0/1)
  i32,         ; 19: enable_pi (0/1)
  i32,         ; 20: unique_type_mask (bit tid = 1 if unique_type(T))
  ptr,         ; 21: bk_rules (%IpClause* array for derived BK Horn clauses)
  i32,         ; 22: num_bk_rules
  i32,         ; 23: bk_rules_cap
  i32,         ; 24: bias_flags (bit0=non_datalog, bit1=allow_singletons, bit2=functional, bit3=magic_all)
  i32,         ; 25: max_literals (0 = unlimited)
  ptr,         ; 26: asp_cons (i64* packed ASP/magic constraints)
  i32,         ; 27: num_asp_cons
  i32,         ; 28: asp_cons_cap
  i32          ; 29: magic_type_mask
}

declare ptr @ip_arena_alloc(ptr, i64, i64)
declare ptr @ip_arena_calloc(ptr, i64, i64)
declare i32 @ip_interner_init(ptr, ptr, i32)
declare i32 @ip_interner_intern(ptr, ptr, i64)
declare i32 @ip_interner_lookup(ptr, ptr, i64)
declare ptr @ip_interner_str_ptr(ptr, i32)
declare i64 @ip_interner_str_len(ptr, i32)
declare i64 @ip_hash_u64(i64)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)
declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg)

; Helper: next power of 2 >= max(16, n * 2).
define internal i32 @next_pow2_2x(i32 %n) {
entry:
  %target0 = shl i32 %n, 1
  %lt16 = icmp slt i32 %target0, 16
  %target = select i1 %lt16, i32 16, i32 %target0
  br label %loop

loop:
  %p = phi i32 [ 16, %entry ], [ %p.next, %step ]
  %done = icmp sge i32 %p, %target
  br i1 %done, label %ret, label %step

step:
  %p.next = shl i32 %p, 1
  br label %loop

ret:
  ret i32 %p
}

; Helper: hash a tuple of %arity i32s.
define internal i64 @hash_tuple(ptr %args, i32 %arity) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.body ]
  %h = phi i64 [ -3750763034362895579, %entry ], [ %h.next, %loop.body ]
  %cmp = icmp slt i32 %i, %arity
  br i1 %cmp, label %loop.body, label %done

loop.body:
  %p = getelementptr inbounds i32, ptr %args, i32 %i
  %v = load i32, ptr %p, align 4
  %v64 = zext i32 %v to i64
  %x = xor i64 %h, %v64
  %h.next = mul i64 %x, 1099511628211
  %i.next = add i32 %i, 1
  br label %loop.cond

done:
  ret i64 %h
}

; Initialize %IpKB. Returns IP_OK (0), IP_ERR_OOM (1), or IP_ERR_INVALID_ARG (3).
define i32 @ip_kb_init(ptr %kb, ptr %arena) {
entry:
  %bad1 = icmp eq ptr %kb, null
  %bad2 = icmp eq ptr %arena, null
  %bad = or i1 %bad1, %bad2
  br i1 %bad, label %err.arg, label %init

init:
  %p_arena = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 0
  store ptr %arena, ptr %p_arena, align 8

  %p_sym = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %rc1 = call i32 @ip_interner_init(ptr %p_sym, ptr %arena, i32 128)
  %ok1 = icmp eq i32 %rc1, 0
  br i1 %ok1, label %init.pred, label %ret.rc1

ret.rc1:
  ret i32 %rc1

init.pred:
  %p_pred = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 2
  %rc2 = call i32 @ip_interner_init(ptr %p_pred, ptr %arena, i32 32)
  %ok2 = icmp eq i32 %rc2, 0
  br i1 %ok2, label %init.type, label %ret.rc2

ret.rc2:
  ret i32 %rc2

init.type:
  %p_type = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 3
  %rc3 = call i32 @ip_interner_init(ptr %p_type, ptr %arena, i32 16)
  %ok3 = icmp eq i32 %rc3, 0
  br i1 %ok3, label %alloc.preds, label %ret.rc3

ret.rc3:
  ret i32 %rc3

alloc.preds:
  ; Start with 32 %IpPredInfo slots (~6.4 KB) and auto-grow 2x on demand in ip_kb_get_or_add_pred
  %sz_one_ptr = getelementptr %IpPredInfo, ptr null, i32 1
  %sz_one = ptrtoint ptr %sz_one_ptr to i64
  %preds_bytes = mul i64 %sz_one, 32
  %preds = call ptr @ip_arena_calloc(ptr %arena, i64 %preds_bytes, i64 8)
  %p_null = icmp eq ptr %preds, null
  br i1 %p_null, label %err.oom, label %store.defaults

store.defaults:
  %f4 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 4
  store ptr %preds, ptr %f4, align 8
  %f5 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 5
  store i32 0, ptr %f5, align 4
  %f6 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 6
  store i32 32, ptr %f6, align 4
  %f7 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 7
  store i32 -1, ptr %f7, align 4
  %f8 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 8
  store i32 0, ptr %f8, align 4
  %f9 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 9
  store ptr null, ptr %f9, align 8
  %f10 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 10
  store i32 0, ptr %f10, align 4
  %f11 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 11
  store i32 0, ptr %f11, align 4
  %f12 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 12
  store ptr null, ptr %f12, align 8
  %f13 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 13
  store i32 0, ptr %f13, align 4
  %f14 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 14
  store i32 0, ptr %f14, align 4
  %f15 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 15
  store i32 6, ptr %f15, align 4
  %f16 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 16
  store i32 6, ptr %f16, align 4
  %f17 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 17
  store i32 100, ptr %f17, align 4
  %f18 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 18
  store i32 0, ptr %f18, align 4
  %f19 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 19
  store i32 0, ptr %f19, align 4
  %f20 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 20
  store i32 0, ptr %f20, align 4
  %f21 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 21
  store ptr null, ptr %f21, align 8
  %f22 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 22
  store i32 0, ptr %f22, align 4
  %f23 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 23
  store i32 0, ptr %f23, align 4
  %f24 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 24
  store i32 0, ptr %f24, align 4
  %f25 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 25
  store i32 0, ptr %f25, align 4
  %f26 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 26
  store ptr null, ptr %f26, align 8
  %f27 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 27
  store i32 0, ptr %f27, align 4
  %f28 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 28
  store i32 0, ptr %f28, align 4
  %f29 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 29
  store i32 0, ptr %f29, align 4
  ret i32 0

err.oom:
  ret i32 1

err.arg:
  ret i32 3
}

; Get or register predicate (%name, %len) with %arity (0..8).
; Returns pred_id >= 0, or -1 on error/limit.
define i32 @ip_kb_get_or_add_pred(ptr %kb, ptr %name, i64 %len, i32 %arity) {
entry:
  %bad_arity1 = icmp slt i32 %arity, 0
  %bad_arity2 = icmp sgt i32 %arity, 8
  %bad_arity = or i1 %bad_arity1, %bad_arity2
  br i1 %bad_arity, label %ret.err, label %intern

intern:
  %p_pintern = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 2
  %pid = call i32 @ip_interner_intern(ptr %p_pintern, ptr %name, i64 %len)
  %failed = icmp slt i32 %pid, 0
  br i1 %failed, label %ret.err, label %check.cap

check.cap:
  %f_cap = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 6
  %cap = load i32, ptr %f_cap, align 4
  %oob = icmp sge i32 %pid, %cap
  br i1 %oob, label %grow.preds, label %check.new

grow.preds:
  %gp_arena_p = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 0
  %gp_arena = load ptr, ptr %gp_arena_p, align 8
  %gp_old_p = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 4
  %gp_old = load ptr, ptr %gp_old_p, align 8
  %new_cap0 = shl i32 %cap, 1
  %pid1 = add i32 %pid, 1
  %nc_lt = icmp slt i32 %new_cap0, %pid1
  %new_cap = select i1 %nc_lt, i32 %pid1, i32 %new_cap0
  %gp_sz_p = getelementptr %IpPredInfo, ptr null, i32 1
  %gp_sz = ptrtoint ptr %gp_sz_p to i64
  %gp_nc64 = zext i32 %new_cap to i64
  %gp_nbytes = mul i64 %gp_sz, %gp_nc64
  %gp_new = call ptr @ip_arena_calloc(ptr %gp_arena, i64 %gp_nbytes, i64 8)
  %gp_null = icmp eq ptr %gp_new, null
  br i1 %gp_null, label %ret.err, label %grow.preds.copy

grow.preds.copy:
  %gp_oc64 = zext i32 %cap to i64
  %gp_obytes = mul i64 %gp_sz, %gp_oc64
  call void @llvm.memcpy.p0.p0.i64(ptr %gp_new, ptr %gp_old, i64 %gp_obytes, i1 false)
  store ptr %gp_new, ptr %gp_old_p, align 8
  store i32 %new_cap, ptr %f_cap, align 4
  br label %check.new

check.new:
  %f_num = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 5
  %num = load i32, ptr %f_num, align 4
  %is_new = icmp sge i32 %pid, %num
  %f_preds = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 4
  %preds = load ptr, ptr %f_preds, align 8
  %pinfo = getelementptr inbounds %IpPredInfo, ptr %preds, i32 %pid
  br i1 %is_new, label %init.pred, label %check.existing

init.pred:
  %new_num = add i32 %pid, 1
  store i32 %new_num, ptr %f_num, align 4
  %p_id = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 0
  store i32 %pid, ptr %p_id, align 4
  %p_ar = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 1
  store i32 %arity, ptr %p_ar, align 4
  ret i32 %pid

check.existing:
  ; If arity was 0 (unknown) and now >0, update it.
  %p_ar2 = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 1
  %cur_ar = load i32, ptr %p_ar2, align 4
  %is_zero = icmp eq i32 %cur_ar, 0
  %gt_zero = icmp sgt i32 %arity, 0
  %upd = and i1 %is_zero, %gt_zero
  br i1 %upd, label %do.upd, label %ret.ok

do.upd:
  store i32 %arity, ptr %p_ar2, align 4
  br label %ret.ok

ret.ok:
  ret i32 %pid

ret.err:
  ret i32 -1
}

; Return pointer to %IpPredInfo for %pred_id.
define ptr @ip_kb_pred_info(ptr %kb, i32 %pred_id) {
entry:
  %f_preds = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 4
  %preds = load ptr, ptr %f_preds, align 8
  %pinfo = getelementptr inbounds %IpPredInfo, ptr %preds, i32 %pred_id
  ret ptr %pinfo
}

; Add a ground fact to predicate %pred_id with %args (i32[arity]).
; Returns IP_OK (0) or IP_ERR_OOM (1).
define i32 @ip_kb_add_fact(ptr %kb, i32 %pred_id, ptr %args) {
entry:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pred_id)
  %p_ar = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 1
  %arity = load i32, ptr %p_ar, align 4
  %p_cnt = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 8
  %cnt = load i32, ptr %p_cnt, align 4
  %p_cap = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 9
  %cap = load i32, ptr %p_cap, align 4
  %p_facts = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 10
  %facts = load ptr, ptr %p_facts, align 8
  %need_grow = icmp sge i32 %cnt, %cap
  br i1 %need_grow, label %grow, label %append

grow:
  %is_zero = icmp eq i32 %cap, 0
  %cap2 = shl i32 %cap, 1
  %new_cap = select i1 %is_zero, i32 32, i32 %cap2
  %eff_ar = select i1 %is_zero, i32 %arity, i32 %arity
  %ar_is0 = icmp eq i32 %eff_ar, 0
  %stride = select i1 %ar_is0, i32 1, i32 %eff_ar
  %ncap64 = zext i32 %new_cap to i64
  %stride64 = zext i32 %stride to i64
  %total_elems = mul i64 %ncap64, %stride64
  %bytes = shl i64 %total_elems, 2
  %p_arena = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 0
  %arena = load ptr, ptr %p_arena, align 8
  %new_facts = call ptr @ip_arena_alloc(ptr %arena, i64 %bytes, i64 4)
  %is_null = icmp eq ptr %new_facts, null
  br i1 %is_null, label %err.oom, label %maybe.copy

maybe.copy:
  %has_old = icmp sgt i32 %cnt, 0
  br i1 %has_old, label %do.copy, label %store.grown

do.copy:
  %cnt64 = zext i32 %cnt to i64
  %old_elems = mul i64 %cnt64, %stride64
  %old_bytes = shl i64 %old_elems, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %new_facts, ptr %facts, i64 %old_bytes, i1 false)
  br label %store.grown

store.grown:
  store ptr %new_facts, ptr %p_facts, align 8
  store i32 %new_cap, ptr %p_cap, align 4
  br label %append

append:
  %cur_facts = phi ptr [ %facts, %entry ], [ %new_facts, %store.grown ]
  %ar0 = icmp eq i32 %arity, 0
  br i1 %ar0, label %inc.cnt, label %copy.args

copy.args:
  %cnt64_a = zext i32 %cnt to i64
  %ar64 = zext i32 %arity to i64
  %off_elems = mul i64 %cnt64_a, %ar64
  %dst = getelementptr inbounds i32, ptr %cur_facts, i64 %off_elems
  %arg_bytes = shl i64 %ar64, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %args, i64 %arg_bytes, i1 false)
  br label %inc.cnt

inc.cnt:
  %cnt.next = add i32 %cnt, 1
  store i32 %cnt.next, ptr %p_cnt, align 4
  ret i32 0

err.oom:
  ret i32 1
}

; Add a positive (%is_pos = true) or negative (%is_pos = false) example.
; Returns IP_OK (0) or IP_ERR_OOM (1).
define i32 @ip_kb_add_example(ptr %kb, i1 %is_pos, i32 %pred_id, ptr %args) {
entry:
  ; If head_pred_id is unset, set it from the example
  %p_hpid = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 7
  %hpid = load i32, ptr %p_hpid, align 4
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pred_id)
  %p_ar = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 1
  %arity = load i32, ptr %p_ar, align 4
  %unset = icmp slt i32 %hpid, 0
  br i1 %unset, label %set.head, label %select.arr

set.head:
  store i32 %pred_id, ptr %p_hpid, align 4
  %p_har = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 8
  store i32 %arity, ptr %p_har, align 4
  %p_ish = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 2
  store i32 1, ptr %p_ish, align 4
  br label %select.arr

select.arr:
  br i1 %is_pos, label %use.pos, label %use.neg

use.pos:
  %p_arr_p = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 9
  %p_cnt_p = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 10
  %p_cap_p = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 11
  br label %append.ex

use.neg:
  %p_arr_n = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 12
  %p_cnt_n = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 13
  %p_cap_n = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 14
  br label %append.ex

append.ex:
  %p_arr = phi ptr [ %p_arr_p, %use.pos ], [ %p_arr_n, %use.neg ]
  %p_cnt = phi ptr [ %p_cnt_p, %use.pos ], [ %p_cnt_n, %use.neg ]
  %p_cap = phi ptr [ %p_cap_p, %use.pos ], [ %p_cap_n, %use.neg ]
  %arr = load ptr, ptr %p_arr, align 8
  %cnt = load i32, ptr %p_cnt, align 4
  %cap = load i32, ptr %p_cap, align 4
  %need_grow = icmp sge i32 %cnt, %cap
  br i1 %need_grow, label %grow, label %copy.in

grow:
  %is0 = icmp eq i32 %cap, 0
  %cap2 = shl i32 %cap, 1
  %new_cap = select i1 %is0, i32 32, i32 %cap2
  %ar0 = icmp eq i32 %arity, 0
  %stride = select i1 %ar0, i32 1, i32 %arity
  %ncap64 = zext i32 %new_cap to i64
  %stride64 = zext i32 %stride to i64
  %elems = mul i64 %ncap64, %stride64
  %bytes = shl i64 %elems, 2
  %p_arena = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 0
  %arena = load ptr, ptr %p_arena, align 8
  %new_arr = call ptr @ip_arena_alloc(ptr %arena, i64 %bytes, i64 4)
  %is_null = icmp eq ptr %new_arr, null
  br i1 %is_null, label %err.oom, label %maybe.copy

maybe.copy:
  %has_old = icmp sgt i32 %cnt, 0
  br i1 %has_old, label %do.copy, label %store.grown

do.copy:
  %cnt64 = zext i32 %cnt to i64
  %old_elems = mul i64 %cnt64, %stride64
  %old_bytes = shl i64 %old_elems, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %new_arr, ptr %arr, i64 %old_bytes, i1 false)
  br label %store.grown

store.grown:
  store ptr %new_arr, ptr %p_arr, align 8
  store i32 %new_cap, ptr %p_cap, align 4
  br label %copy.in

copy.in:
  %cur_arr = phi ptr [ %arr, %append.ex ], [ %new_arr, %store.grown ]
  %ar_is0 = icmp eq i32 %arity, 0
  br i1 %ar_is0, label %inc, label %do.copy.args

do.copy.args:
  %cnt64_c = zext i32 %cnt to i64
  %ar64 = zext i32 %arity to i64
  %off = mul i64 %cnt64_c, %ar64
  %dst = getelementptr inbounds i32, ptr %cur_arr, i64 %off
  %abytes = shl i64 %ar64, 2
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %args, i64 %abytes, i1 false)
  br label %inc

inc:
  %cnt.next = add i32 %cnt, 1
  store i32 %cnt.next, ptr %p_cnt, align 4
  ret i32 0

err.oom:
  ret i32 1
}

; Build full-tuple, arg0, and arg1 chained hash indices for all predicates.
; Returns IP_OK (0) or IP_ERR_OOM (1).
define i32 @ip_kb_build_indices(ptr %kb) {
entry:
  %p_arena = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 0
  %arena = load ptr, ptr %p_arena, align 8
  %f_num = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 5
  %num_preds = load i32, ptr %f_num, align 4
  br label %pred.cond

pred.cond:
  %pid = phi i32 [ 0, %entry ], [ %pid.next, %pred.next ]
  %more = icmp slt i32 %pid, %num_preds
  br i1 %more, label %pred.body, label %done

pred.body:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pid)
  %p_cnt = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 8
  %fcnt = load i32, ptr %p_cnt, align 4
  %has_facts = icmp sgt i32 %fcnt, 0
  br i1 %has_facts, label %build.full, label %pred.next

build.full:
  %p_ar = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 1
  %arity = load i32, ptr %p_ar, align 4
  %p_facts = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 10
  %facts = load ptr, ptr %p_facts, align 8
  %bcap = call i32 @next_pow2_2x(i32 %fcnt)
  %bcap64 = zext i32 %bcap to i64
  %bbytes = shl i64 %bcap64, 2
  %fcnt64 = zext i32 %fcnt to i64
  %nbytes = shl i64 %fcnt64, 2

  %fbuckets = call ptr @ip_arena_alloc(ptr %arena, i64 %bbytes, i64 4)
  %fnext = call ptr @ip_arena_alloc(ptr %arena, i64 %nbytes, i64 4)
  %n1 = icmp eq ptr %fbuckets, null
  %n2 = icmp eq ptr %fnext, null
  %oom1 = or i1 %n1, %n2
  br i1 %oom1, label %err.oom, label %init.full

init.full:
  call void @llvm.memset.p0.i64(ptr %fbuckets, i8 -1, i64 %bbytes, i1 false)
  call void @llvm.memset.p0.i64(ptr %fnext, i8 -1, i64 %nbytes, i1 false)
  %p_fb = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 11
  store ptr %fbuckets, ptr %p_fb, align 8
  %p_fn = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 12
  store ptr %fnext, ptr %p_fn, align 8
  %p_fc = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 13
  store i32 %bcap, ptr %p_fc, align 4

  ; Also allocate arg0 index if arity >= 1
  %has_a0 = icmp sge i32 %arity, 1
  br i1 %has_a0, label %alloc.a0, label %skip.a0

alloc.a0:
  %a0b = call ptr @ip_arena_alloc(ptr %arena, i64 %bbytes, i64 4)
  %a0n = call ptr @ip_arena_alloc(ptr %arena, i64 %nbytes, i64 4)
  %na0 = icmp eq ptr %a0b, null
  %na1 = icmp eq ptr %a0n, null
  %oom2 = or i1 %na0, %na1
  br i1 %oom2, label %err.oom, label %init.a0

init.a0:
  call void @llvm.memset.p0.i64(ptr %a0b, i8 -1, i64 %bbytes, i1 false)
  call void @llvm.memset.p0.i64(ptr %a0n, i8 -1, i64 %nbytes, i1 false)
  %p_a0c = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 14
  store i32 %bcap, ptr %p_a0c, align 4
  %p_a0b = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 15
  store ptr %a0b, ptr %p_a0b, align 8
  %p_a0n = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 16
  store ptr %a0n, ptr %p_a0n, align 8
  br label %check.a1

skip.a0:
  br label %check.a1

check.a1:
  %a0b_phi = phi ptr [ %a0b, %init.a0 ], [ null, %skip.a0 ]
  %a0n_phi = phi ptr [ %a0n, %init.a0 ], [ null, %skip.a0 ]
  %has_a1 = icmp sge i32 %arity, 2
  br i1 %has_a1, label %alloc.a1, label %skip.a1

alloc.a1:
  %a1b = call ptr @ip_arena_alloc(ptr %arena, i64 %bbytes, i64 4)
  %a1n = call ptr @ip_arena_alloc(ptr %arena, i64 %nbytes, i64 4)
  %nb0 = icmp eq ptr %a1b, null
  %nb1 = icmp eq ptr %a1n, null
  %oom3 = or i1 %nb0, %nb1
  br i1 %oom3, label %err.oom, label %init.a1

init.a1:
  call void @llvm.memset.p0.i64(ptr %a1b, i8 -1, i64 %bbytes, i1 false)
  call void @llvm.memset.p0.i64(ptr %a1n, i8 -1, i64 %nbytes, i1 false)
  %p_a1b = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 17
  store ptr %a1b, ptr %p_a1b, align 8
  %p_a1n = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 18
  store ptr %a1n, ptr %p_a1n, align 8
  %p_a1c = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 19
  store i32 %bcap, ptr %p_a1c, align 4
  br label %insert.setup

skip.a1:
  br label %insert.setup

insert.setup:
  %a1b_phi = phi ptr [ %a1b, %init.a1 ], [ null, %skip.a1 ]
  %a1n_phi = phi ptr [ %a1n, %init.a1 ], [ null, %skip.a1 ]
  %mask = sub i32 %bcap, 1
  %ar64 = zext i32 %arity to i64
  br label %fact.cond

fact.cond:
  %fi = phi i32 [ 0, %insert.setup ], [ %fi.next, %fact.next ]
  %fmore = icmp slt i32 %fi, %fcnt
  br i1 %fmore, label %fact.body, label %pred.next

fact.body:
  %fi64 = zext i32 %fi to i64
  %off = mul i64 %fi64, %ar64
  %fargs = getelementptr inbounds i32, ptr %facts, i64 %off
  ; Insert into full-tuple hash
  %hf = call i64 @hash_tuple(ptr %fargs, i32 %arity)
  %hf32 = trunc i64 %hf to i32
  %slotf = and i32 %hf32, %mask
  %p_bf = getelementptr inbounds i32, ptr %fbuckets, i32 %slotf
  %oldf = load i32, ptr %p_bf, align 4
  %p_nf = getelementptr inbounds i32, ptr %fnext, i32 %fi
  store i32 %oldf, ptr %p_nf, align 4
  store i32 %fi, ptr %p_bf, align 4

  br i1 %has_a0, label %ins.a0, label %fact.next

ins.a0:
  %v0 = load i32, ptr %fargs, align 4
  %v0_64 = zext i32 %v0 to i64
  %h0 = call i64 @ip_hash_u64(i64 %v0_64)
  %h0_32 = trunc i64 %h0 to i32
  %slot0 = and i32 %h0_32, %mask
  %p_b0 = getelementptr inbounds i32, ptr %a0b_phi, i32 %slot0
  %old0 = load i32, ptr %p_b0, align 4
  %p_n0 = getelementptr inbounds i32, ptr %a0n_phi, i32 %fi
  store i32 %old0, ptr %p_n0, align 4
  store i32 %fi, ptr %p_b0, align 4

  br i1 %has_a1, label %ins.a1, label %fact.next

ins.a1:
  %p_v1 = getelementptr inbounds i32, ptr %fargs, i32 1
  %v1 = load i32, ptr %p_v1, align 4
  %v1_64 = zext i32 %v1 to i64
  %h1 = call i64 @ip_hash_u64(i64 %v1_64)
  %h1_32 = trunc i64 %h1 to i32
  %slot1 = and i32 %h1_32, %mask
  %p_b1 = getelementptr inbounds i32, ptr %a1b_phi, i32 %slot1
  %old1 = load i32, ptr %p_b1, align 4
  %p_n1 = getelementptr inbounds i32, ptr %a1n_phi, i32 %fi
  store i32 %old1, ptr %p_n1, align 4
  store i32 %fi, ptr %p_b1, align 4
  br label %fact.next

fact.next:
  %fi.next = add i32 %fi, 1
  br label %fact.cond

pred.next:
  %pid.next = add i32 %pid, 1
  br label %pred.cond

done:
  ret i32 0

err.oom:
  ret i32 1
}

; O(1) ground fact membership check.
define i1 @ip_kb_has_fact(ptr %kb, i32 %pred_id, ptr %args) {
entry:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pred_id)
  %p_cnt = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 8
  %fcnt = load i32, ptr %p_cnt, align 4
  %empty = icmp sle i32 %fcnt, 0
  br i1 %empty, label %ret.false, label %lookup

lookup:
  %p_ar = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 1
  %arity = load i32, ptr %p_ar, align 4
  %p_facts = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 10
  %facts = load ptr, ptr %p_facts, align 8
  %p_fb = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 11
  %fbuckets = load ptr, ptr %p_fb, align 8
  %p_fn = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 12
  %fnext = load ptr, ptr %p_fn, align 8
  %p_fc = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 13
  %bcap = load i32, ptr %p_fc, align 4
  %mask = sub i32 %bcap, 1
  %h = call i64 @hash_tuple(ptr %args, i32 %arity)
  %h32 = trunc i64 %h to i32
  %slot = and i32 %h32, %mask
  %p_head = getelementptr inbounds i32, ptr %fbuckets, i32 %slot
  %fi0 = load i32, ptr %p_head, align 4
  %ar64 = zext i32 %arity to i64
  br label %chain.cond

chain.cond:
  %fi = phi i32 [ %fi0, %lookup ], [ %fi.next, %chain.step ]
  %valid = icmp sge i32 %fi, 0
  br i1 %valid, label %cmp.init, label %ret.false

cmp.init:
  %fi64 = zext i32 %fi to i64
  %off = mul i64 %fi64, %ar64
  %fargs = getelementptr inbounds i32, ptr %facts, i64 %off
  br label %cmp.loop

cmp.loop:
  %k = phi i32 [ 0, %cmp.init ], [ %k.next, %cmp.next ]
  %kmore = icmp slt i32 %k, %arity
  br i1 %kmore, label %cmp.body, label %ret.true

cmp.body:
  %pa = getelementptr inbounds i32, ptr %args, i32 %k
  %pb = getelementptr inbounds i32, ptr %fargs, i32 %k
  %va = load i32, ptr %pa, align 4
  %vb = load i32, ptr %pb, align 4
  %eq = icmp eq i32 %va, %vb
  br i1 %eq, label %cmp.next, label %chain.step

cmp.next:
  %k.next = add i32 %k, 1
  br label %cmp.loop

chain.step:
  %p_nxt = getelementptr inbounds i32, ptr %fnext, i32 %fi
  %fi.next = load i32, ptr %p_nxt, align 4
  br label %chain.cond

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Fast arg0 bucket lookup: returns head fact_idx of hash chain (caller verifies arg0 == sym).
define i32 @ip_kb_arg0_bucket(ptr %kb, i32 %pred_id, i32 %arg0_sym) {
entry:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pred_id)
  %p_bcap = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 14
  %bcap = load i32, ptr %p_bcap, align 4
  %empty = icmp sle i32 %bcap, 0
  br i1 %empty, label %ret.none, label %lookup

lookup:
  %p_b = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 15
  %buckets = load ptr, ptr %p_b, align 8
  %mask = sub i32 %bcap, 1
  %v64 = zext i32 %arg0_sym to i64
  %h = call i64 @ip_hash_u64(i64 %v64)
  %h32 = trunc i64 %h to i32
  %slot = and i32 %h32, %mask
  %pb = getelementptr inbounds i32, ptr %buckets, i32 %slot
  %fi = load i32, ptr %pb, align 4
  ret i32 %fi

ret.none:
  ret i32 -1
}

; Fast arg1 bucket lookup: returns head fact_idx of hash chain (caller verifies arg1 == sym).
define i32 @ip_kb_arg1_bucket(ptr %kb, i32 %pred_id, i32 %arg1_sym) {
entry:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pred_id)
  %p_bcap = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 19
  %bcap = load i32, ptr %p_bcap, align 4
  %empty = icmp sle i32 %bcap, 0
  br i1 %empty, label %ret.none, label %lookup

lookup:
  %p_b = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 17
  %buckets = load ptr, ptr %p_b, align 8
  %mask = sub i32 %bcap, 1
  %v64 = zext i32 %arg1_sym to i64
  %h = call i64 @ip_hash_u64(i64 %v64)
  %h32 = trunc i64 %h to i32
  %slot = and i32 %h32, %mask
  %pb = getelementptr inbounds i32, ptr %buckets, i32 %slot
  %fi = load i32, ptr %pb, align 4
  ret i32 %fi

ret.none:
  ret i32 -1
}

; Add a derived BK Horn clause to %kb->bk_rules. Returns IP_OK (0) or IP_ERR_OOM (1).
define i32 @ip_kb_add_bk_rule(ptr %kb, ptr %clause) {
entry:
  %p_arr = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 21
  %p_cnt = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 22
  %p_cap = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 23
  %arr = load ptr, ptr %p_arr, align 8
  %cnt = load i32, ptr %p_cnt, align 4
  %cap = load i32, ptr %p_cap, align 4
  %cl_sz_p = getelementptr %IpClause, ptr null, i32 1
  %cl_sz = ptrtoint ptr %cl_sz_p to i64
  %need_grow = icmp sge i32 %cnt, %cap
  br i1 %need_grow, label %grow, label %append

grow:
  %is0 = icmp eq i32 %cap, 0
  %cap2 = shl i32 %cap, 1
  %new_cap = select i1 %is0, i32 16, i32 %cap2
  %ncap64 = zext i32 %new_cap to i64
  %bytes = mul i64 %cl_sz, %ncap64
  %p_arena = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 0
  %arena = load ptr, ptr %p_arena, align 8
  %new_arr = call ptr @ip_arena_alloc(ptr %arena, i64 %bytes, i64 8)
  %is_null = icmp eq ptr %new_arr, null
  br i1 %is_null, label %err.oom, label %maybe.copy

maybe.copy:
  %has_old = icmp sgt i32 %cnt, 0
  br i1 %has_old, label %do.copy, label %store.grown

do.copy:
  %cnt64 = zext i32 %cnt to i64
  %obytes = mul i64 %cl_sz, %cnt64
  call void @llvm.memcpy.p0.p0.i64(ptr %new_arr, ptr %arr, i64 %obytes, i1 false)
  br label %store.grown

store.grown:
  store ptr %new_arr, ptr %p_arr, align 8
  store i32 %new_cap, ptr %p_cap, align 4
  br label %append

append:
  %cur_arr = phi ptr [ %arr, %entry ], [ %new_arr, %store.grown ]
  %dst = getelementptr inbounds %IpClause, ptr %cur_arr, i32 %cnt
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %clause, i64 %cl_sz, i1 false)
  %cnt1 = add i32 %cnt, 1
  store i32 %cnt1, ptr %p_cnt, align 4
  ret i32 0

err.oom:
  ret i32 1
}

; Check if %pred_id has any derived BK Horn rules in %kb.
define i1 @ip_kb_has_bk_rules(ptr %kb, i32 %pred_id) {
entry:
  %p_cnt = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 22
  %cnt = load i32, ptr %p_cnt, align 4
  %empty = icmp sle i32 %cnt, 0
  br i1 %empty, label %ret.false, label %scan.init

scan.init:
  %p_arr = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 21
  %arr = load ptr, ptr %p_arr, align 8
  br label %loop

loop:
  %i = phi i32 [ 0, %scan.init ], [ %i.next, %step ]
  %more = icmp slt i32 %i, %cnt
  br i1 %more, label %body, label %ret.false

body:
  %p_hp = getelementptr inbounds %IpClause, ptr %arr, i32 %i, i32 0, i32 0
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

; Append a packed 64-bit ASP/magic constraint to %kb->asp_cons (auto-growing).
; Encoding: (kind << 48) | (p1 << 24) | (p2 << 8) | k
define i32 @ip_kb_add_asp_con(ptr %kb, i64 %packed) {
entry:
  %p_cnt = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 27
  %p_cap = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 28
  %p_arr = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 26
  %cnt = load i32, ptr %p_cnt, align 4
  %cap = load i32, ptr %p_cap, align 4
  %need = icmp sge i32 %cnt, %cap
  br i1 %need, label %grow, label %store

grow:
  %is0 = icmp eq i32 %cap, 0
  %cap2 = shl i32 %cap, 1
  %ncap = select i1 %is0, i32 32, i32 %cap2
  %p_ar = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 0
  %ar = load ptr, ptr %p_ar, align 8
  %nc64 = sext i32 %ncap to i64
  %nbytes = shl i64 %nc64, 3
  %narr = call ptr @ip_arena_alloc(ptr %ar, i64 %nbytes, i64 8)
  %null = icmp eq ptr %narr, null
  br i1 %null, label %oom, label %copy

copy:
  %has_old = icmp sgt i32 %cnt, 0
  br i1 %has_old, label %do.copy, label %finish.grow

do.copy:
  %oarr = load ptr, ptr %p_arr, align 8
  %oc64 = sext i32 %cnt to i64
  %obytes = shl i64 %oc64, 3
  call void @llvm.memcpy.p0.p0.i64(ptr %narr, ptr %oarr, i64 %obytes, i1 false)
  br label %finish.grow

finish.grow:
  store ptr %narr, ptr %p_arr, align 8
  store i32 %ncap, ptr %p_cap, align 4
  br label %store

store:
  %arr = load ptr, ptr %p_arr, align 8
  %dst = getelementptr inbounds i64, ptr %arr, i32 %cnt
  store i64 %packed, ptr %dst, align 8
  %cnt1 = add i32 %cnt, 1
  store i32 %cnt1, ptr %p_cnt, align 4
  ret i32 0

oom:
  ret i32 1
}

; Helper: synthesize a unary magic-value constant predicate `c_<sym>(sym)` if not already seen.
define internal void @add_magic_const(ptr %kb, i32 %sym_id, i32 %tid, ptr %seen, ptr %p_nseen) {
entry:
  %nseen = load i32, ptr %p_nseen, align 4
  %full = icmp sge i32 %nseen, 32
  br i1 %full, label %ret, label %dedup.loop

dedup.loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %dedup.step ]
  %m = icmp slt i32 %i, %nseen
  br i1 %m, label %dedup.chk, label %do.add

dedup.chk:
  %ps = getelementptr inbounds i32, ptr %seen, i32 %i
  %sv = load i32, ptr %ps, align 4
  %eq = icmp eq i32 %sv, %sym_id
  br i1 %eq, label %ret, label %dedup.step

dedup.step:
  %i.next = add i32 %i, 1
  br label %dedup.loop

do.add:
  %pdst = getelementptr inbounds i32, ptr %seen, i32 %nseen
  store i32 %sym_id, ptr %pdst, align 4
  %n1 = add i32 %nseen, 1
  store i32 %n1, ptr %p_nseen, align 4

  %p_si = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp = call ptr @ip_interner_str_ptr(ptr %p_si, i32 %sym_id)
  %sl = call i64 @ip_interner_str_len(ptr %p_si, i32 %sym_id)
  %too_l = icmp ugt i64 %sl, 120
  %zlen = icmp eq i64 %sl, 0
  %bad_l = or i1 %too_l, %zlen
  br i1 %bad_l, label %ret, label %mk.name

mk.name:
  %nbuf = alloca [128 x i8], align 1
  %n0 = getelementptr inbounds [128 x i8], ptr %nbuf, i64 0, i64 0
  %n1p = getelementptr inbounds [128 x i8], ptr %nbuf, i64 0, i64 1
  %n2p = getelementptr inbounds [128 x i8], ptr %nbuf, i64 0, i64 2
  store i8 99, ptr %n0, align 1   ; 'c'
  store i8 95, ptr %n1p, align 1  ; '_'
  call void @llvm.memcpy.p0.p0.i64(ptr %n2p, ptr %sp, i64 %sl, i1 false)
  %nlen = add i64 %sl, 2
  %mpid = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr %nbuf, i64 %nlen, i32 1)
  %bad_p = icmp slt i32 %mpid, 0
  br i1 %bad_p, label %ret, label %cfg.pred

cfg.pred:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %mpid)
  %p_isb = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 3
  %p_oo = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 20
  store i32 1, ptr %p_isb, align 4
  store i32 1, ptr %p_oo, align 4
  %has_t = icmp sge i32 %tid, 0
  br i1 %has_t, label %set.t, label %add.f

set.t:
  %p_ht = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 4
  %p_at0 = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 6, i32 0
  store i32 1, ptr %p_ht, align 4
  store i32 %tid, ptr %p_at0, align 4
  br label %add.f

add.f:
  %farg = alloca [1 x i32], align 4
  store i32 %sym_id, ptr %farg, align 4
  %rc = call i32 @ip_kb_add_fact(ptr %kb, i32 %mpid, ptr %farg)
  br label %ret

ret:
  ret void
}

; Materialize magic-value constant predicates (`magic_value`, `magic_value_type`, `magic_value_all`)
; before index building. Fast-path no-op when no magic directives are present.
define i32 @ip_kb_materialize_magic(ptr %kb) {
entry:
  %p_bf = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 24
  %bf = load i32, ptr %p_bf, align 4
  %mall_b = and i32 %bf, 8
  %is_mall = icmp ne i32 %mall_b, 0
  %p_mtm = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 29
  %mtm = load i32, ptr %p_mtm, align 4
  %has_mtm = icmp ne i32 %mtm, 0
  %p_nasp = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 27
  %nasp = load i32, ptr %p_nasp, align 4
  %has_asp = icmp sgt i32 %nasp, 0
  %any1 = or i1 %is_mall, %has_mtm
  %any = or i1 %any1, %has_asp
  br i1 %any, label %run, label %ret.ok

run:
  %seen = alloca [32 x i32], align 4
  %nseen = alloca i32, align 4
  store i32 0, ptr %nseen, align 4
  %p_hpid = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 7
  %p_har = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 8
  %p_npos = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 10
  %p_pargs = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 9
  %hpid = load i32, ptr %p_hpid, align 4
  %har = load i32, ptr %p_har, align 4
  %npos = load i32, ptr %p_npos, align 4
  %pargs = load ptr, ptr %p_pargs, align 8
  %p_np = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 5
  %orig_np = load i32, ptr %p_np, align 4
  br i1 %is_mall, label %do.mall, label %chk.mtm

do.mall:
  %hinfo_m = call ptr @ip_kb_pred_info(ptr %kb, i32 %hpid)
  %p_hht_m = getelementptr inbounds %IpPredInfo, ptr %hinfo_m, i32 0, i32 4
  %hht_m = load i32, ptr %p_hht_m, align 4
  %h_has_t = icmp ne i32 %hht_m, 0
  br label %mall.ex.loop

mall.ex.loop:
  %mei = phi i32 [ 0, %do.mall ], [ %mei.next, %mall.ex.step ]
  %mem = icmp slt i32 %mei, %npos
  br i1 %mem, label %mall.col.init, label %mall.sym.init

mall.col.init:
  br label %mall.col.loop

mall.col.loop:
  %mc = phi i32 [ 0, %mall.col.init ], [ %mc.next, %mall.col.step ]
  %mcm = icmp slt i32 %mc, %har
  br i1 %mcm, label %mall.col.body, label %mall.ex.step

mall.col.body:
  %m_idx0 = mul i32 %mei, %har
  %m_idx = add i32 %m_idx0, %mc
  %p_msym = getelementptr inbounds i32, ptr %pargs, i32 %m_idx
  %msym = load i32, ptr %p_msym, align 4
  %p_htc = getelementptr inbounds %IpPredInfo, ptr %hinfo_m, i32 0, i32 6, i32 %mc
  %htc = load i32, ptr %p_htc, align 4
  %mtid_c = select i1 %h_has_t, i32 %htc, i32 -1
  call void @add_magic_const(ptr %kb, i32 %msym, i32 %mtid_c, ptr %seen, ptr %nseen)
  br label %mall.col.step

mall.col.step:
  %mc.next = add i32 %mc, 1
  br label %mall.col.loop

mall.ex.step:
  %mei.next = add i32 %mei, 1
  br label %mall.ex.loop

mall.sym.init:
  %p_nsyms = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1, i32 2
  %nsyms = load i32, ptr %p_nsyms, align 4
  br label %mall.sym.loop

mall.sym.loop:
  %msi = phi i32 [ 0, %mall.sym.init ], [ %msi.next, %mall.sym.step ]
  %msm = icmp slt i32 %msi, %nsyms
  br i1 %msm, label %mall.sym.body, label %chk.mtm

mall.sym.body:
  call void @add_magic_const(ptr %kb, i32 %msi, i32 -1, ptr %seen, ptr %nseen)
  br label %mall.sym.step

mall.sym.step:
  %msi.next = add i32 %msi, 1
  br label %mall.sym.loop

chk.mtm:
  br i1 %has_mtm, label %mtm.pred.loop, label %chk.asp.m

mtm.pred.loop:
  %tp = phi i32 [ 0, %chk.mtm ], [ %tp.next, %mtm.pred.step ]
  %tpm = icmp slt i32 %tp, %orig_np
  br i1 %tpm, label %mtm.pred.body, label %chk.asp.m

mtm.pred.body:
  %tpi = call ptr @ip_kb_pred_info(ptr %kb, i32 %tp)
  %p_tht = getelementptr inbounds %IpPredInfo, ptr %tpi, i32 0, i32 4
  %tht = load i32, ptr %p_tht, align 4
  %t_has_t = icmp ne i32 %tht, 0
  br i1 %t_has_t, label %mtm.col.init, label %mtm.pred.step

mtm.col.init:
  %p_tar = getelementptr inbounds %IpPredInfo, ptr %tpi, i32 0, i32 1
  %tar = load i32, ptr %p_tar, align 4
  %p_tfc = getelementptr inbounds %IpPredInfo, ptr %tpi, i32 0, i32 8
  %tfc = load i32, ptr %p_tfc, align 4
  %p_tf = getelementptr inbounds %IpPredInfo, ptr %tpi, i32 0, i32 10
  %tfa = load ptr, ptr %p_tf, align 8
  br label %mtm.col.loop

mtm.col.loop:
  %tc = phi i32 [ 0, %mtm.col.init ], [ %tc.next, %mtm.col.step ]
  %tcm = icmp slt i32 %tc, %tar
  br i1 %tcm, label %mtm.col.chk, label %mtm.pred.step

mtm.col.chk:
  %p_tid = getelementptr inbounds %IpPredInfo, ptr %tpi, i32 0, i32 6, i32 %tc
  %tid_v = load i32, ptr %p_tid, align 4
  %t_ok1 = icmp sge i32 %tid_v, 0
  %t_ok2 = icmp slt i32 %tid_v, 32
  %t_ok = and i1 %t_ok1, %t_ok2
  br i1 %t_ok, label %mtm.col.bit, label %mtm.col.step

mtm.col.bit:
  %tbit = shl i32 1, %tid_v
  %thit_i = and i32 %mtm, %tbit
  %thit = icmp ne i32 %thit_i, 0
  br i1 %thit, label %mtm.scan.f, label %mtm.col.step

mtm.scan.f:
  br label %mtm.f.loop

mtm.f.loop:
  %tfi = phi i32 [ 0, %mtm.scan.f ], [ %tfi.next, %mtm.f.step ]
  %tfm = icmp slt i32 %tfi, %tfc
  br i1 %tfm, label %mtm.f.body, label %mtm.col.step

mtm.f.body:
  %tf_o0 = mul i32 %tfi, %tar
  %tf_o = add i32 %tf_o0, %tc
  %p_tsym = getelementptr inbounds i32, ptr %tfa, i32 %tf_o
  %tsym = load i32, ptr %p_tsym, align 4
  call void @add_magic_const(ptr %kb, i32 %tsym, i32 %tid_v, ptr %seen, ptr %nseen)
  br label %mtm.f.step

mtm.f.step:
  %tfi.next = add i32 %tfi, 1
  br label %mtm.f.loop

mtm.col.step:
  %tc.next = add i32 %tc, 1
  br label %mtm.col.loop

mtm.pred.step:
  %tp.next = add i32 %tp, 1
  br label %mtm.pred.loop

chk.asp.m:
  br i1 %has_asp, label %asp.m.init, label %ret.ok

asp.m.init:
  %p_aarr = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 26
  %aarr = load ptr, ptr %p_aarr, align 8
  br label %asp.m.loop

asp.m.loop:
  %ai = phi i32 [ 0, %asp.m.init ], [ %ai.next, %asp.m.step ]
  %am = icmp slt i32 %ai, %nasp
  br i1 %am, label %asp.m.body, label %ret.ok

asp.m.body:
  %p_ae = getelementptr inbounds i64, ptr %aarr, i32 %ai
  %ae = load i64, ptr %p_ae, align 8
  %ak64 = lshr i64 %ae, 48
  %ak = trunc i64 %ak64 to i32
  %is_k4 = icmp eq i32 %ak, 4
  br i1 %is_k4, label %asp.k4, label %asp.m.step

asp.k4:
  %ap1_64 = lshr i64 %ae, 24
  %ap1_m = and i64 %ap1_64, 16777215
  %mp = trunc i64 %ap1_m to i32
  %ap2_64 = lshr i64 %ae, 8
  %ap2_m = and i64 %ap2_64, 65535
  %marg0 = trunc i64 %ap2_m to i32
  %mpi = call ptr @ip_kb_pred_info(ptr %kb, i32 %mp)
  %p_mar = getelementptr inbounds %IpPredInfo, ptr %mpi, i32 0, i32 1
  %mar = load i32, ptr %p_mar, align 4
  %m_bad_ar = icmp sle i32 %mar, 0
  br i1 %m_bad_ar, label %asp.m.step, label %asp.k4.col

asp.k4.col:
  %over = icmp sge i32 %marg0, %mar
  %gt0 = icmp sgt i32 %marg0, 0
  %adj = and i1 %over, %gt0
  %marg_m1 = sub i32 %marg0, 1
  %col = select i1 %adj, i32 %marg_m1, i32 %marg0
  %col_ok1 = icmp sge i32 %col, 0
  %col_ok2 = icmp slt i32 %col, %mar
  %col_ok = and i1 %col_ok1, %col_ok2
  br i1 %col_ok, label %asp.k4.tid, label %asp.m.step

asp.k4.tid:
  %p_mht = getelementptr inbounds %IpPredInfo, ptr %mpi, i32 0, i32 4
  %mht = load i32, ptr %p_mht, align 4
  %m_has_t = icmp ne i32 %mht, 0
  %p_mtc = getelementptr inbounds %IpPredInfo, ptr %mpi, i32 0, i32 6, i32 %col
  %mtc = load i32, ptr %p_mtc, align 4
  %mtid = select i1 %m_has_t, i32 %mtc, i32 -1
  %is_hp_m = icmp eq i32 %mp, %hpid
  br i1 %is_hp_m, label %asp.k4.pos, label %asp.k4.facts

asp.k4.pos:
  br label %k4.p.loop
k4.p.loop:
  %kpi = phi i32 [ 0, %asp.k4.pos ], [ %kpi.next, %k4.p.step ]
  %kpm = icmp slt i32 %kpi, %npos
  br i1 %kpm, label %k4.p.body, label %asp.m.step
k4.p.body:
  %kp_o0 = mul i32 %kpi, %har
  %kp_o = add i32 %kp_o0, %col
  %p_kps = getelementptr inbounds i32, ptr %pargs, i32 %kp_o
  %kps = load i32, ptr %p_kps, align 4
  call void @add_magic_const(ptr %kb, i32 %kps, i32 %mtid, ptr %seen, ptr %nseen)
  br label %k4.p.step
k4.p.step:
  %kpi.next = add i32 %kpi, 1
  br label %k4.p.loop

asp.k4.facts:
  %p_mfc = getelementptr inbounds %IpPredInfo, ptr %mpi, i32 0, i32 8
  %mfc = load i32, ptr %p_mfc, align 4
  %p_mf = getelementptr inbounds %IpPredInfo, ptr %mpi, i32 0, i32 10
  %mfa = load ptr, ptr %p_mf, align 8
  br label %k4.f.loop
k4.f.loop:
  %kfi = phi i32 [ 0, %asp.k4.facts ], [ %kfi.next, %k4.f.step ]
  %kfm = icmp slt i32 %kfi, %mfc
  br i1 %kfm, label %k4.f.body, label %asp.m.step
k4.f.body:
  %kf_o0 = mul i32 %kfi, %mar
  %kf_o = add i32 %kf_o0, %col
  %p_kfs = getelementptr inbounds i32, ptr %mfa, i32 %kf_o
  %kfs = load i32, ptr %p_kfs, align 4
  call void @add_magic_const(ptr %kb, i32 %kfs, i32 %mtid, ptr %seen, ptr %nseen)
  br label %k4.f.step
k4.f.step:
  %kfi.next = add i32 %kfi, 1
  br label %k4.f.loop

asp.m.step:
  %ai.next = add i32 %ai, 1
  br label %asp.m.loop

ret.ok:
  ret i32 0
}
