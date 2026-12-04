; ============================================================================
; IronPopper — src/tester/builtins.ll
; Pure no_std built-in evaluator for Popper's Prolog list, arithmetic, and
; robot-world predicates (zero libc, zero SWI-Prolog).
;
; Builtin Kind IDs:
;   0  = none (regular KB predicate)
;   1  = head/2       2  = tail/2       3  = empty/1      4  = last/2
;   5  = element/2    6  = even/1       7  = odd/1        8  = zero/1
;   9  = one/1        10 = increment/2  11 = decrement/2  12 = geq/2
;   13 = gt/2         14 = length/2
;   15 = up/2         16 = down/2       17 = right/2      18 = left/2
;   19 = at_left/1    20 = at_bottom/1  21 = at_right/1   22 = at_top/1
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

declare ptr @ip_kb_pred_info(ptr, i32)
declare ptr @ip_interner_str_ptr(ptr, i32)
declare i64 @ip_interner_str_len(ptr, i32)
declare i32 @ip_interner_intern(ptr, ptr, i64)
declare i1  @ip_bytes_eq(ptr, i64, ptr, i64)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)

@.b.head      = private unnamed_addr constant [4 x i8] c"head"
@.b.tail      = private unnamed_addr constant [4 x i8] c"tail"
@.b.empty     = private unnamed_addr constant [5 x i8] c"empty"
@.b.last      = private unnamed_addr constant [4 x i8] c"last"
@.b.element   = private unnamed_addr constant [7 x i8] c"element"
@.b.even      = private unnamed_addr constant [4 x i8] c"even"
@.b.odd       = private unnamed_addr constant [3 x i8] c"odd"
@.b.zero      = private unnamed_addr constant [4 x i8] c"zero"
@.b.one       = private unnamed_addr constant [3 x i8] c"one"
@.b.increment = private unnamed_addr constant [9 x i8] c"increment"
@.b.decrement = private unnamed_addr constant [9 x i8] c"decrement"
@.b.geq       = private unnamed_addr constant [3 x i8] c"geq"
@.b.gt        = private unnamed_addr constant [2 x i8] c"gt"
@.b.length    = private unnamed_addr constant [6 x i8] c"length"
@.b.up        = private unnamed_addr constant [2 x i8] c"up"
@.b.down      = private unnamed_addr constant [4 x i8] c"down"
@.b.right     = private unnamed_addr constant [5 x i8] c"right"
@.b.left      = private unnamed_addr constant [4 x i8] c"left"
@.b.at_left   = private unnamed_addr constant [7 x i8] c"at_left"
@.b.at_bottom = private unnamed_addr constant [9 x i8] c"at_bottom"
@.b.at_right  = private unnamed_addr constant [8 x i8] c"at_right"
@.b.at_top    = private unnamed_addr constant [6 x i8] c"at_top"
@.b.succ      = private unnamed_addr constant [4 x i8] c"succ"
@.b.is_list   = private unnamed_addr constant [7 x i8] c"is_list"
@.b.prepend   = private unnamed_addr constant [7 x i8] c"prepend"
@.b.my_append = private unnamed_addr constant [9 x i8] c"my_append"
@.b.append_   = private unnamed_addr constant [7 x i8] c"append_"
@.b.add       = private unnamed_addr constant [3 x i8] c"add"
@.b.move_up   = private unnamed_addr constant [7 x i8] c"move_up"
@.b.move_down = private unnamed_addr constant [9 x i8] c"move_down"
@.b.move_right = private unnamed_addr constant [10 x i8] c"move_right"
@.b.move_left = private unnamed_addr constant [9 x i8] c"move_left"
@.b.lt        = private unnamed_addr constant [2 x i8] c"lt"
@.b.leq       = private unnamed_addr constant [3 x i8] c"leq"
@.b.sum       = private unnamed_addr constant [3 x i8] c"sum"
@.b.empty_lst = private unnamed_addr constant [2 x i8] c"[]"
@.b.zero_s    = private unnamed_addr constant [1 x i8] c"0"
@.b.one_s     = private unnamed_addr constant [1 x i8] c"1"

; Identify builtin kind for predicate %pred_id (only when fact_count == 0).
define i32 @ip_builtin_kind(ptr %kb, i32 %pred_id) {
entry:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pred_id)
  %p_fc = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 8
  %fc = load i32, ptr %p_fc, align 4
  %has_facts = icmp sgt i32 %fc, 0
  br i1 %has_facts, label %ret.none, label %chk.name

chk.name:
  %p_ar = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 1
  %ar = load i32, ptr %p_ar, align 4
  %p_pin = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 2
  %np = call ptr @ip_interner_str_ptr(ptr %p_pin, i32 %pred_id)
  %nl = call i64 @ip_interner_str_len(ptr %p_pin, i32 %pred_id)

  %is_ar1 = icmp eq i32 %ar, 1
  br i1 %is_ar1, label %ar1, label %chk.ar2

ar1:
  %m3 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.empty, i64 5)
  br i1 %m3, label %r3, label %a1.6
r3: ret i32 3
a1.6:
  %m6 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.even, i64 4)
  br i1 %m6, label %r6, label %a1.7
r6: ret i32 6
a1.7:
  %m7 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.odd, i64 3)
  br i1 %m7, label %r7, label %a1.8
r7: ret i32 7
a1.8:
  %m8 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.zero, i64 4)
  br i1 %m8, label %r8, label %a1.9
r8: ret i32 8
a1.9:
  %m9 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.one, i64 3)
  br i1 %m9, label %r9, label %a1.19
r9: ret i32 9
a1.19:
  %m19 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.at_left, i64 7)
  br i1 %m19, label %r19, label %a1.20
r19: ret i32 19
a1.20:
  %m20 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.at_bottom, i64 9)
  br i1 %m20, label %r20, label %a1.21
r20: ret i32 20
a1.21:
  %m21 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.at_right, i64 8)
  br i1 %m21, label %r21, label %a1.22
r21: ret i32 21
a1.22:
  %m22 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.at_top, i64 6)
  br i1 %m22, label %r22, label %a1.24
r22: ret i32 22
a1.24:
  %m24 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.is_list, i64 7)
  br i1 %m24, label %r24, label %ret.none
r24: ret i32 24

chk.ar2:
  %is_ar2 = icmp eq i32 %ar, 2
  br i1 %is_ar2, label %ar2, label %chk.ar3

ar2:
  %m1 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.head, i64 4)
  br i1 %m1, label %r1, label %a2.2
r1: ret i32 1
a2.2:
  %m2 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.tail, i64 4)
  br i1 %m2, label %r2, label %a2.4
r2: ret i32 2
a2.4:
  %m4 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.last, i64 4)
  br i1 %m4, label %r4, label %a2.5
r4: ret i32 4
a2.5:
  %m5 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.element, i64 7)
  br i1 %m5, label %r5, label %a2.10
r5: ret i32 5
a2.10:
  %m10 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.increment, i64 9)
  br i1 %m10, label %r10, label %a2.11
r10: ret i32 10
a2.11:
  %m11 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.decrement, i64 9)
  br i1 %m11, label %r11, label %a2.12
r11: ret i32 11
a2.12:
  %m12 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.geq, i64 3)
  br i1 %m12, label %r12, label %a2.13
r12: ret i32 12
a2.13:
  %m13 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.gt, i64 2)
  br i1 %m13, label %r13, label %a2.14
r13: ret i32 13
a2.14:
  %m14 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.length, i64 6)
  br i1 %m14, label %r14, label %a2.15
r14: ret i32 14
a2.15:
  %m15 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.up, i64 2)
  br i1 %m15, label %r15, label %a2.16
r15: ret i32 15
a2.16:
  %m16 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.down, i64 4)
  br i1 %m16, label %r16, label %a2.17
r16: ret i32 16
a2.17:
  %m17 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.right, i64 5)
  br i1 %m17, label %r17, label %a2.18
r17: ret i32 17
a2.18:
  %m18 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.left, i64 4)
  br i1 %m18, label %r18, label %a2.23
r18: ret i32 18
a2.23:
  %m23 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.succ, i64 4)
  br i1 %m23, label %r23, label %a2.mup
r23: ret i32 23
a2.mup:
  %mmup = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.move_up, i64 7)
  br i1 %mmup, label %r15, label %a2.mdn
a2.mdn:
  %mmdn = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.move_down, i64 9)
  br i1 %mmdn, label %r16, label %a2.mrt
a2.mrt:
  %mmrt = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.move_right, i64 10)
  br i1 %mmrt, label %r17, label %a2.mlf
a2.mlf:
  %mmlf = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.move_left, i64 9)
  br i1 %mmlf, label %r18, label %a2.29
a2.29:
  %m29 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.lt, i64 2)
  br i1 %m29, label %r29, label %a2.30
r29: ret i32 29
a2.30:
  %m30 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.leq, i64 3)
  br i1 %m30, label %r30, label %ret.none
r30: ret i32 30

chk.ar3:
  %is_ar3 = icmp eq i32 %ar, 3
  br i1 %is_ar3, label %ar3, label %ret.none

ar3:
  %m25 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.prepend, i64 7)
  br i1 %m25, label %r25, label %a3.26
r25: ret i32 25
a3.26:
  %m26 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.my_append, i64 9)
  br i1 %m26, label %r26, label %a3.27
r26: ret i32 26
a3.27:
  %m27 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.append_, i64 7)
  br i1 %m27, label %r27, label %a3.28
r27: ret i32 27
a3.28:
  %m28 = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.add, i64 3)
  br i1 %m28, label %r28, label %a3.sum
a3.sum:
  %msum = call i1 @ip_bytes_eq(ptr %np, i64 %nl, ptr @.b.sum, i64 3)
  br i1 %msum, label %r28, label %ret.none
r28: ret i32 28

ret.none:
  ret i32 0
}

; Parse signed integer from byte slice (trims spaces). Returns true on success.
define internal i1 @parse_i64(ptr %s, i64 %len, ptr %out) {
entry:
  br label %skip.ws

skip.ws:
  %i0 = phi i64 [ 0, %entry ], [ %i0.next, %ws.step ]
  %eof0 = icmp uge i64 %i0, %len
  br i1 %eof0, label %fail, label %ws.chk

ws.chk:
  %p0 = getelementptr inbounds i8, ptr %s, i64 %i0
  %c0 = load i8, ptr %p0, align 1
  %is_sp = icmp eq i8 %c0, 32
  br i1 %is_sp, label %ws.step, label %chk.sign

ws.step:
  %i0.next = add i64 %i0, 1
  br label %skip.ws

chk.sign:
  %is_neg = icmp eq i8 %c0, 45
  %i1 = add i64 %i0, 1
  %start = select i1 %is_neg, i64 %i1, i64 %i0
  %eof1 = icmp uge i64 %start, %len
  br i1 %eof1, label %fail, label %dig.loop

dig.loop:
  %i = phi i64 [ %start, %chk.sign ], [ %i.next, %dig.step ]
  %acc = phi i64 [ 0, %chk.sign ], [ %acc.next, %dig.step ]
  %ndig = phi i32 [ 0, %chk.sign ], [ %ndig.next, %dig.step ]
  %more = icmp ult i64 %i, %len
  br i1 %more, label %dig.chk, label %dig.done

dig.chk:
  %pi = getelementptr inbounds i8, ptr %s, i64 %i
  %ci = load i8, ptr %pi, align 1
  %lo = icmp uge i8 %ci, 48
  %hi = icmp ule i8 %ci, 57
  %is_d = and i1 %lo, %hi
  br i1 %is_d, label %dig.step, label %chk.trail

dig.step:
  %d = sub i8 %ci, 48
  %d64 = zext i8 %d to i64
  %a10 = mul i64 %acc, 10
  %acc.next = add i64 %a10, %d64
  %ndig.next = add i32 %ndig, 1
  %i.next = add i64 %i, 1
  br label %dig.loop

chk.trail:
  %is_sp2 = icmp eq i8 %ci, 32
  br i1 %is_sp2, label %dig.done, label %fail

dig.done:
  %has_d = icmp sgt i32 %ndig, 0
  br i1 %has_d, label %store, label %fail

store:
  %neg_acc = sub i64 0, %acc
  %val = select i1 %is_neg, i64 %neg_acc, i64 %acc
  store i64 %val, ptr %out, align 8
  ret i1 true

fail:
  ret i1 false
}

; Format signed i64 into %buf (at least 32 bytes), returning byte length.
define internal i64 @fmt_i64(i64 %val, ptr %buf) {
entry:
  %tmp = alloca [32 x i8], align 1
  %is_zero = icmp eq i64 %val, 0
  br i1 %is_zero, label %ret.zero, label %chk.neg

ret.zero:
  store i8 48, ptr %buf, align 1
  ret i64 1

chk.neg:
  %is_neg = icmp slt i64 %val, 0
  %neg_v = sub i64 0, %val
  %uv0 = select i1 %is_neg, i64 %neg_v, i64 %val
  br label %div.loop

div.loop:
  %uv = phi i64 [ %uv0, %chk.neg ], [ %q, %div.body ]
  %n = phi i64 [ 0, %chk.neg ], [ %n1, %div.body ]
  %gt0 = icmp ugt i64 %uv, 0
  br i1 %gt0, label %div.body, label %rev.init

div.body:
  %q = udiv i64 %uv, 10
  %r = urem i64 %uv, 10
  %r8 = trunc i64 %r to i8
  %ch = add i8 %r8, 48
  %pt = getelementptr inbounds [32 x i8], ptr %tmp, i64 0, i64 %n
  store i8 %ch, ptr %pt, align 1
  %n1 = add i64 %n, 1
  br label %div.loop

rev.init:
  br i1 %is_neg, label %put.minus, label %rev.loop.init

put.minus:
  store i8 45, ptr %buf, align 1
  br label %rev.loop.init

rev.loop.init:
  %out0 = phi i64 [ 1, %put.minus ], [ 0, %rev.init ]
  br label %rev.loop

rev.loop:
  %k = phi i64 [ 0, %rev.loop.init ], [ %k1, %rev.body ]
  %out = phi i64 [ %out0, %rev.loop.init ], [ %out1, %rev.body ]
  %more = icmp ult i64 %k, %n
  br i1 %more, label %rev.body, label %done

rev.body:
  %n_m1 = sub i64 %n, 1
  %src_i = sub i64 %n_m1, %k
  %ps = getelementptr inbounds [32 x i8], ptr %tmp, i64 0, i64 %src_i
  %c = load i8, ptr %ps, align 1
  %pd = getelementptr inbounds i8, ptr %buf, i64 %out
  store i8 %c, ptr %pd, align 1
  %k1 = add i64 %k, 1
  %out1 = add i64 %out, 1
  br label %rev.loop

done:
  ret i64 %out
}

; Check if interned symbol %sym is an empty list "[]".
define internal i1 @sym_is_empty_list(ptr %kb, i32 %sym) {
entry:
  %p_si = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp = call ptr @ip_interner_str_ptr(ptr %p_si, i32 %sym)
  %sl = call i64 @ip_interner_str_len(ptr %p_si, i32 %sym)
  %eq = call i1 @ip_bytes_eq(ptr %sp, i64 %sl, ptr @.b.empty_lst, i64 2)
  ret i1 %eq
}

; Split non-empty list symbol %list_sym into head symbol and tail symbol (interned in %kb).
; Returns true if %list_sym is a non-empty list `[h, ...]`.
define internal i1 @list_head_tail(ptr %kb, i32 %list_sym, ptr %out_head, ptr %out_tail) {
entry:
  %neg_s = icmp slt i32 %list_sym, 0
  br i1 %neg_s, label %fail, label %do.lookup

do.lookup:
  %p_si = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp = call ptr @ip_interner_str_ptr(ptr %p_si, i32 %list_sym)
  %is_np = icmp eq ptr %sp, null
  br i1 %is_np, label %fail, label %chk.len

chk.len:
  %sl = call i64 @ip_interner_str_len(ptr %p_si, i32 %list_sym)
  %ok_len = icmp uge i64 %sl, 3
  br i1 %ok_len, label %chk.br, label %fail

chk.br:
  %c0 = load i8, ptr %sp, align 1
  %sl_m1 = sub i64 %sl, 1
  %pe = getelementptr inbounds i8, ptr %sp, i64 %sl_m1
  %ce = load i8, ptr %pe, align 1
  %is_lb = icmp eq i8 %c0, 91 ; '['
  %is_rb = icmp eq i8 %ce, 93 ; ']'
  %is_lst = and i1 %is_lb, %is_rb
  br i1 %is_lst, label %skip.lead, label %fail

skip.lead:
  %i0 = phi i64 [ 1, %chk.br ], [ %i0.next, %lead.step ]
  %in_l = icmp ult i64 %i0, %sl_m1
  br i1 %in_l, label %lead.chk, label %fail

lead.chk:
  %pl = getelementptr inbounds i8, ptr %sp, i64 %i0
  %cl = load i8, ptr %pl, align 1
  %is_sp = icmp eq i8 %cl, 32
  br i1 %is_sp, label %lead.step, label %scan.elem

lead.step:
  %i0.next = add i64 %i0, 1
  br label %skip.lead

scan.elem:
  %i = phi i64 [ %i0, %lead.chk ], [ %i.next, %scan.step ]
  %depth = phi i32 [ 0, %lead.chk ], [ %depth.next, %scan.step ]
  %at_end = icmp uge i64 %i, %sl_m1
  br i1 %at_end, label %found.single, label %scan.chk

scan.chk:
  %pi = getelementptr inbounds i8, ptr %sp, i64 %i
  %ci = load i8, ptr %pi, align 1
  %is_comma = icmp eq i8 %ci, 44
  %d0 = icmp eq i32 %depth, 0
  %hit_comma = and i1 %is_comma, %d0
  br i1 %hit_comma, label %found.comma, label %scan.step

scan.step:
  %inc1 = icmp eq i8 %ci, 91
  %inc2 = icmp eq i8 %ci, 40
  %inc = or i1 %inc1, %inc2
  %dec1 = icmp eq i8 %ci, 93
  %dec2 = icmp eq i8 %ci, 41
  %dec = or i1 %dec1, %dec2
  %d_p1 = add i32 %depth, 1
  %d_m1 = sub i32 %depth, 1
  %dt = select i1 %inc, i32 %d_p1, i32 %depth
  %depth.next = select i1 %dec, i32 %d_m1, i32 %dt
  %i.next = add i64 %i, 1
  br label %scan.elem

found.single:
  ; Trim trailing spaces from head
  %hptr_s = getelementptr inbounds i8, ptr %sp, i64 %i0
  %hlen_s = sub i64 %sl_m1, %i0
  %hsid_s = call i32 @ip_interner_intern(ptr %p_si, ptr %hptr_s, i64 %hlen_s)
  %tsid_s = call i32 @ip_interner_intern(ptr %p_si, ptr @.b.empty_lst, i64 2)
  store i32 %hsid_s, ptr %out_head, align 4
  store i32 %tsid_s, ptr %out_tail, align 4
  ret i1 true

found.comma:
  ; Head is sp[i0..i) (trimming trailing spaces)
  %hptr_c = getelementptr inbounds i8, ptr %sp, i64 %i0
  %hlen_c = sub i64 %i, %i0
  %hsid_c = call i32 @ip_interner_intern(ptr %p_si, ptr %hptr_c, i64 %hlen_c)
  ; Skip spaces after comma
  %t0_init = add i64 %i, 1
  br label %t.skip

t.skip:
  %t0 = phi i64 [ %t0_init, %found.comma ], [ %t0.next, %t.step ]
  %tm = icmp ult i64 %t0, %sl_m1
  br i1 %tm, label %t.chk, label %t.build

t.chk:
  %pt = getelementptr inbounds i8, ptr %sp, i64 %t0
  %ct = load i8, ptr %pt, align 1
  %tsp = icmp eq i8 %ct, 32
  br i1 %tsp, label %t.step, label %t.build

t.step:
  %t0.next = add i64 %t0, 1
  br label %t.skip

t.build:
  ; Build "[" + sp[t0..sl) into stack buffer (up to 4096 bytes)
  %tbuf = alloca [4096 x i8], align 1
  %rem_len = sub i64 %sl, %t0
  %tot_len = add i64 %rem_len, 1
  %fits = icmp ule i64 %tot_len, 4096
  br i1 %fits, label %t.copy, label %fail

t.copy:
  store i8 91, ptr %tbuf, align 1 ; '['
  %tdst = getelementptr inbounds [4096 x i8], ptr %tbuf, i64 0, i64 1
  %tsrc = getelementptr inbounds i8, ptr %sp, i64 %t0
  call void @llvm.memcpy.p0.p0.i64(ptr %tdst, ptr %tsrc, i64 %rem_len, i1 false)
  %tsid_c = call i32 @ip_interner_intern(ptr %p_si, ptr %tbuf, i64 %tot_len)
  store i32 %hsid_c, ptr %out_head, align 4
  store i32 %tsid_c, ptr %out_tail, align 4
  ret i1 true

fail:
  ret i1 false
}

; Parse robot state `w(X,Y)` from interned symbol %sym.
define internal i1 @parse_robot_w(ptr %kb, i32 %sym, ptr %out_x, ptr %out_y) {
entry:
  %p_si = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp = call ptr @ip_interner_str_ptr(ptr %p_si, i32 %sym)
  %sl = call i64 @ip_interner_str_len(ptr %p_si, i32 %sym)
  %ok_len = icmp uge i64 %sl, 6
  br i1 %ok_len, label %chk.w, label %fail

chk.w:
  %c0 = load i8, ptr %sp, align 1
  %p1 = getelementptr inbounds i8, ptr %sp, i64 1
  %c1 = load i8, ptr %p1, align 1
  %sl_m1 = sub i64 %sl, 1
  %pe = getelementptr inbounds i8, ptr %sp, i64 %sl_m1
  %ce = load i8, ptr %pe, align 1
  %ok0 = icmp eq i8 %c0, 119 ; 'w'
  %ok1 = icmp eq i8 %c1, 40  ; '('
  %ok2 = icmp eq i8 %ce, 41  ; ')'
  %ok01 = and i1 %ok0, %ok1
  %ok = and i1 %ok01, %ok2
  br i1 %ok, label %find.comma, label %fail

find.comma:
  %i = phi i64 [ 2, %chk.w ], [ %i.next, %fc.step ]
  %more = icmp ult i64 %i, %sl_m1
  br i1 %more, label %fc.chk, label %fail

fc.chk:
  %pi = getelementptr inbounds i8, ptr %sp, i64 %i
  %ci = load i8, ptr %pi, align 1
  %is_c = icmp eq i8 %ci, 44
  br i1 %is_c, label %parse.xy, label %fc.step

fc.step:
  %i.next = add i64 %i, 1
  br label %find.comma

parse.xy:
  %xp = getelementptr inbounds i8, ptr %sp, i64 2
  %xl = sub i64 %i, 2
  %okx = call i1 @parse_i64(ptr %xp, i64 %xl, ptr %out_x)
  %y0 = add i64 %i, 1
  %yp = getelementptr inbounds i8, ptr %sp, i64 %y0
  %yl = sub i64 %sl_m1, %y0
  %oky = call i1 @parse_i64(ptr %yp, i64 %yl, ptr %out_y)
  %both = and i1 %okx, %oky
  ret i1 %both

fail:
  ret i1 false
}

; Format and intern `w(X,Y)`.
define internal i32 @intern_robot_w(ptr %kb, i64 %x, i64 %y) {
entry:
  %buf = alloca [64 x i8], align 1
  store i8 119, ptr %buf, align 1 ; 'w'
  %p1 = getelementptr inbounds [64 x i8], ptr %buf, i64 0, i64 1
  store i8 40, ptr %p1, align 1   ; '('
  %p2 = getelementptr inbounds [64 x i8], ptr %buf, i64 0, i64 2
  %lx = call i64 @fmt_i64(i64 %x, ptr %p2)
  %c_off = add i64 %lx, 2
  %pc = getelementptr inbounds [64 x i8], ptr %buf, i64 0, i64 %c_off
  store i8 44, ptr %pc, align 1   ; ','
  %y_off = add i64 %c_off, 1
  %py = getelementptr inbounds [64 x i8], ptr %buf, i64 0, i64 %y_off
  %ly = call i64 @fmt_i64(i64 %y, ptr %py)
  %rp_off = add i64 %y_off, %ly
  %prp = getelementptr inbounds [64 x i8], ptr %buf, i64 0, i64 %rp_off
  store i8 41, ptr %prp, align 1  ; ')'
  %tot = add i64 %rp_off, 1
  %p_si = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sid = call i32 @ip_interner_intern(ptr %p_si, ptr %buf, i64 %tot)
  ret i32 %sid
}

; Public: Check if builtin %kind is ready to run given literal-local %lit_bmask
; (bit 0 = arg0 bound, bit 1 = arg1 bound, bit 2 = arg2 bound).
define i1 @ip_builtin_ready(i32 %kind, i32 %lit_bmask) {
entry:
  %b0 = and i32 %lit_bmask, 1
  %has0 = icmp ne i32 %b0, 0
  %b1 = and i32 %lit_bmask, 2
  %has1 = icmp ne i32 %b1, 0
  ; Unary constant generators empty(3), zero(8), one(9) can run even when arg0 is unbound (out)
  %is_u3 = icmp eq i32 %kind, 3
  %is_u8 = icmp eq i32 %kind, 8
  %is_u9 = icmp eq i32 %kind, 9
  %is_u38 = or i1 %is_u3, %is_u8
  %is_ugen = or i1 %is_u38, %is_u9
  ; geq (12), gt (13), lt (29), and arity-3 builtins (25..28) require BOTH arg0 and arg1 bound
  %is_cmp1 = icmp eq i32 %kind, 12
  %is_cmp2 = icmp eq i32 %kind, 13
  %is_ar3 = icmp sge i32 %kind, 25
  %is_cmp0 = or i1 %is_cmp1, %is_cmp2
  %need_both = or i1 %is_cmp0, %is_ar3
  %both = and i1 %has0, %has1
  %res0 = select i1 %need_both, i1 %both, i1 %has0
  %res = select i1 %is_ugen, i1 true, i1 %res0
  ret i1 %res
}

; Public: Evaluate builtin %kind at iteration %iter_idx.
; %args[0..1] holds bound arg symbols; %lit_bmask bit k = 1 if arg k is bound.
; If arg1 (or unary arg0 for empty/zero/one) is unbound and a solution is found, writes produced sym ID into %out_arg1.
; Returns 1 if solution found, 0 if no more solutions.
define i32 @ip_builtin_eval(ptr %kb, i32 %kind, ptr %args, i32 %lit_bmask, i32 %iter_idx, ptr %out_arg1) {
entry:
  %b0 = and i32 %lit_bmask, 1
  %has0 = icmp ne i32 %b0, 0
  %is_u3 = icmp eq i32 %kind, 3
  %is_u8 = icmp eq i32 %kind, 8
  %is_u9 = icmp eq i32 %kind, 9
  %is_u38 = or i1 %is_u3, %is_u8
  %is_ugen = or i1 %is_u38, %is_u9
  %can_run = or i1 %has0, %is_ugen
  br i1 %can_run, label %dispatch, label %ret.fail

dispatch:
  %a0 = load i32, ptr %args, align 4
  %b1 = and i32 %lit_bmask, 2
  %has1 = icmp ne i32 %b1, 0
  %pa1 = getelementptr inbounds i32, ptr %args, i32 1
  %a1 = load i32, ptr %pa1, align 4
  %b2 = and i32 %lit_bmask, 4
  %has2 = icmp ne i32 %b2, 0
  %pa2 = getelementptr inbounds i32, ptr %args, i32 2
  %a2 = load i32, ptr %pa2, align 4

  ; For all deterministic builtins (everything except element/2 with unbound arg1), iter_idx > 0 -> fail
  %is_elem = icmp eq i32 %kind, 5
  %is_nondet = and i1 %is_elem, %has0
  %iter_gt0 = icmp sgt i32 %iter_idx, 0
  %det_stop = and i1 %iter_gt0, %is_nondet
  %not_elem = xor i1 %is_elem, true
  %stop_now = and i1 %iter_gt0, %not_elem
  br i1 %stop_now, label %ret.fail, label %sw

sw:
  %h_tmp = alloca i32, align 4
  %t_tmp = alloca i32, align 4
  %v0_tmp = alloca i64, align 8
  %v1_tmp = alloca i64, align 8
  %num_buf = alloca [32 x i8], align 1
  switch i32 %kind, label %ret.fail [
    i32 1,  label %do.head
    i32 2,  label %do.tail
    i32 3,  label %do.empty
    i32 4,  label %do.last
    i32 5,  label %do.element
    i32 6,  label %do.even
    i32 7,  label %do.odd
    i32 8,  label %do.zero
    i32 9,  label %do.one
    i32 10, label %do.inc
    i32 11, label %do.dec
    i32 12, label %do.geq
    i32 13, label %do.gt
    i32 14, label %do.length
    i32 15, label %do.up
    i32 16, label %do.down
    i32 17, label %do.right
    i32 18, label %do.left
    i32 19, label %do.at_left
    i32 20, label %do.at_bottom
    i32 21, label %do.at_right
    i32 22, label %do.at_top
    i32 23, label %do.inc
    i32 24, label %do.is_list
    i32 25, label %do.prepend
    i32 26, label %do.append_
    i32 27, label %do.prepend
    i32 28, label %do.add
    i32 29, label %do.lt
    i32 30, label %do.leq
  ]

do.head:
  %ok_h = call i1 @list_head_tail(ptr %kb, i32 %a0, ptr %h_tmp, ptr %t_tmp)
  br i1 %ok_h, label %chk.head, label %ret.fail
chk.head:
  %hv = load i32, ptr %h_tmp, align 4
  br label %emit.arg1

do.tail:
  %ok_t = call i1 @list_head_tail(ptr %kb, i32 %a0, ptr %h_tmp, ptr %t_tmp)
  br i1 %ok_t, label %chk.tail, label %ret.fail
chk.tail:
  %tv = load i32, ptr %t_tmp, align 4
  br label %emit.arg1

do.empty:
  br i1 %has0, label %empty.chk, label %empty.gen
empty.chk:
  %is_e = call i1 @sym_is_empty_list(ptr %kb, i32 %a0)
  %re = zext i1 %is_e to i32
  ret i32 %re
empty.gen:
  %p_si_eg = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %esid = call i32 @ip_interner_intern(ptr %p_si_eg, ptr @.b.empty_lst, i64 2)
  store i32 %esid, ptr %out_arg1, align 4
  ret i32 1

do.last:
  ; Walk list_head_tail until tail is "[]"
  br label %last.loop
last.loop:
  %cur_l = phi i32 [ %a0, %do.last ], [ %next_l, %last.step ]
  %ok_l = call i1 @list_head_tail(ptr %kb, i32 %cur_l, ptr %h_tmp, ptr %t_tmp)
  br i1 %ok_l, label %last.chk, label %ret.fail
last.chk:
  %lh = load i32, ptr %h_tmp, align 4
  %lt = load i32, ptr %t_tmp, align 4
  %lt_empty = call i1 @sym_is_empty_list(ptr %kb, i32 %lt)
  br i1 %lt_empty, label %last.found, label %last.step
last.step:
  %next_l = phi i32 [ %lt, %last.chk ]
  br label %last.loop
last.found:
  br label %emit.arg1

do.element:
  ; If arg1 is bound, check membership once (iter_idx == 0); else yield iter_idx-th element
  br i1 %has1, label %elem.bound, label %elem.nth
elem.bound:
  br i1 %iter_gt0, label %ret.fail, label %eb.loop
eb.loop:
  %eb_cur = phi i32 [ %a0, %elem.bound ], [ %eb_next, %eb.step ]
  %eb_ok = call i1 @list_head_tail(ptr %kb, i32 %eb_cur, ptr %h_tmp, ptr %t_tmp)
  br i1 %eb_ok, label %eb.chk, label %ret.fail
eb.chk:
  %eb_h = load i32, ptr %h_tmp, align 4
  %eb_eq = icmp eq i32 %eb_h, %a1
  br i1 %eb_eq, label %ret.ok, label %eb.step
eb.step:
  %eb_next = load i32, ptr %t_tmp, align 4
  br label %eb.loop

elem.nth:
  br label %en.loop
en.loop:
  %en_cur = phi i32 [ %a0, %elem.nth ], [ %en_next, %en.step ]
  %en_i = phi i32 [ 0, %elem.nth ], [ %en_i1, %en.step ]
  %en_ok = call i1 @list_head_tail(ptr %kb, i32 %en_cur, ptr %h_tmp, ptr %t_tmp)
  br i1 %en_ok, label %en.chk, label %ret.fail
en.chk:
  %en_hit = icmp eq i32 %en_i, %iter_idx
  br i1 %en_hit, label %en.found, label %en.step
en.step:
  %en_next = load i32, ptr %t_tmp, align 4
  %en_i1 = add i32 %en_i, 1
  br label %en.loop
en.found:
  %en_h = load i32, ptr %h_tmp, align 4
  store i32 %en_h, ptr %out_arg1, align 4
  ret i32 1

do.even:
  %p_si_e = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp_e = call ptr @ip_interner_str_ptr(ptr %p_si_e, i32 %a0)
  %sl_e = call i64 @ip_interner_str_len(ptr %p_si_e, i32 %a0)
  %ok_ev = call i1 @parse_i64(ptr %sp_e, i64 %sl_e, ptr %v0_tmp)
  br i1 %ok_ev, label %ev.chk, label %ret.fail
ev.chk:
  %ev_v = load i64, ptr %v0_tmp, align 8
  %ev_bit = and i64 %ev_v, 1
  %ev_ok = icmp eq i64 %ev_bit, 0
  %ev_r = zext i1 %ev_ok to i32
  ret i32 %ev_r

do.odd:
  %p_si_o = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp_o = call ptr @ip_interner_str_ptr(ptr %p_si_o, i32 %a0)
  %sl_o = call i64 @ip_interner_str_len(ptr %p_si_o, i32 %a0)
  %ok_od = call i1 @parse_i64(ptr %sp_o, i64 %sl_o, ptr %v0_tmp)
  br i1 %ok_od, label %od.chk, label %ret.fail
od.chk:
  %od_v = load i64, ptr %v0_tmp, align 8
  %od_bit = and i64 %od_v, 1
  %od_ok = icmp ne i64 %od_bit, 0
  %od_r = zext i1 %od_ok to i32
  ret i32 %od_r

do.zero:
  br i1 %has0, label %zero.chk, label %zero.gen
zero.chk:
  %p_si_z = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp_z = call ptr @ip_interner_str_ptr(ptr %p_si_z, i32 %a0)
  %sl_z = call i64 @ip_interner_str_len(ptr %p_si_z, i32 %a0)
  %ok_z = call i1 @parse_i64(ptr %sp_z, i64 %sl_z, ptr %v0_tmp)
  br i1 %ok_z, label %z.chk, label %ret.fail
z.chk:
  %zv = load i64, ptr %v0_tmp, align 8
  %zok = icmp eq i64 %zv, 0
  %zr = zext i1 %zok to i32
  ret i32 %zr
zero.gen:
  %p_si_zg = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %zsid = call i32 @ip_interner_intern(ptr %p_si_zg, ptr @.b.zero_s, i64 1)
  store i32 %zsid, ptr %out_arg1, align 4
  ret i32 1

do.one:
  br i1 %has0, label %one.chk, label %one.gen
one.chk:
  %p_si_1 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp_1 = call ptr @ip_interner_str_ptr(ptr %p_si_1, i32 %a0)
  %sl_1 = call i64 @ip_interner_str_len(ptr %p_si_1, i32 %a0)
  %ok_1 = call i1 @parse_i64(ptr %sp_1, i64 %sl_1, ptr %v0_tmp)
  br i1 %ok_1, label %o1.chk, label %ret.fail
o1.chk:
  %o1v = load i64, ptr %v0_tmp, align 8
  %o1ok = icmp eq i64 %o1v, 1
  %o1r = zext i1 %o1ok to i32
  ret i32 %o1r
one.gen:
  %p_si_1g = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %osid = call i32 @ip_interner_intern(ptr %p_si_1g, ptr @.b.one_s, i64 1)
  store i32 %osid, ptr %out_arg1, align 4
  ret i32 1

do.inc:
  %p_si_i = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp_i = call ptr @ip_interner_str_ptr(ptr %p_si_i, i32 %a0)
  %sl_i = call i64 @ip_interner_str_len(ptr %p_si_i, i32 %a0)
  %ok_i = call i1 @parse_i64(ptr %sp_i, i64 %sl_i, ptr %v0_tmp)
  br i1 %ok_i, label %inc.calc, label %ret.fail
inc.calc:
  %iv = load i64, ptr %v0_tmp, align 8
  %iv_ge0 = icmp sge i64 %iv, 0
  br i1 %iv_ge0, label %inc.fmt, label %ret.fail
inc.fmt:
  %iv1 = add i64 %iv, 1
  %il = call i64 @fmt_i64(i64 %iv1, ptr %num_buf)
  %isid = call i32 @ip_interner_intern(ptr %p_si_i, ptr %num_buf, i64 %il)
  br label %emit.arg1

do.dec:
  %p_si_d = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp_d = call ptr @ip_interner_str_ptr(ptr %p_si_d, i32 %a0)
  %sl_d = call i64 @ip_interner_str_len(ptr %p_si_d, i32 %a0)
  %ok_d = call i1 @parse_i64(ptr %sp_d, i64 %sl_d, ptr %v0_tmp)
  br i1 %ok_d, label %dec.calc, label %ret.fail
dec.calc:
  %dv = load i64, ptr %v0_tmp, align 8
  %dv_gt0 = icmp sgt i64 %dv, 0
  br i1 %dv_gt0, label %dec.fmt, label %ret.fail
dec.fmt:
  %dv1 = sub i64 %dv, 1
  %dl = call i64 @fmt_i64(i64 %dv1, ptr %num_buf)
  %dsid = call i32 @ip_interner_intern(ptr %p_si_d, ptr %num_buf, i64 %dl)
  br label %emit.arg1

do.geq:
  br i1 %has1, label %cmp.load, label %ret.fail
do.gt:
  br i1 %has1, label %cmp.load, label %ret.fail
do.lt:
  br i1 %has1, label %cmp.load, label %ret.fail
do.leq:
  br i1 %has1, label %cmp.load, label %ret.fail
cmp.load:
  %cmp_mode = phi i32 [ 0, %do.geq ], [ 1, %do.gt ], [ 2, %do.lt ], [ 3, %do.leq ]
  %p_si_c = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp_c0 = call ptr @ip_interner_str_ptr(ptr %p_si_c, i32 %a0)
  %sl_c0 = call i64 @ip_interner_str_len(ptr %p_si_c, i32 %a0)
  %sp_c1 = call ptr @ip_interner_str_ptr(ptr %p_si_c, i32 %a1)
  %sl_c1 = call i64 @ip_interner_str_len(ptr %p_si_c, i32 %a1)
  %ok_c0 = call i1 @parse_i64(ptr %sp_c0, i64 %sl_c0, ptr %v0_tmp)
  %ok_c1 = call i1 @parse_i64(ptr %sp_c1, i64 %sl_c1, ptr %v1_tmp)
  %ok_c = and i1 %ok_c0, %ok_c1
  br i1 %ok_c, label %cmp.eval, label %cmp.try.f64

cmp.try.f64:
  %f0_tmp = alloca double, align 8
  %f1_tmp = alloca double, align 8
  %ok_f0 = call i1 @parse_f64(ptr %sp_c0, i64 %sl_c0, ptr %f0_tmp)
  %ok_f1 = call i1 @parse_f64(ptr %sp_c1, i64 %sl_c1, ptr %f1_tmp)
  %ok_fc = and i1 %ok_f0, %ok_f1
  br i1 %ok_fc, label %cmp.eval.f64, label %ret.fail

cmp.eval.f64:
  %fv0 = load double, ptr %f0_tmp, align 8
  %fv1 = load double, ptr %f1_tmp, align 8
  %fge = fcmp oge double %fv0, %fv1
  %fgt = fcmp ogt double %fv0, %fv1
  %flt = fcmp olt double %fv0, %fv1
  %fle = fcmp ole double %fv0, %fv1
  %fm1 = icmp eq i32 %cmp_mode, 1
  %fm2 = icmp eq i32 %cmp_mode, 2
  %fm3 = icmp eq i32 %cmp_mode, 3
  %fr0 = select i1 %fm1, i1 %fgt, i1 %fge
  %fr1 = select i1 %fm2, i1 %flt, i1 %fr0
  %fr = select i1 %fm3, i1 %fle, i1 %fr1
  %fri = zext i1 %fr to i32
  ret i32 %fri
cmp.eval:
  %cv0 = load i64, ptr %v0_tmp, align 8
  %cv1 = load i64, ptr %v1_tmp, align 8
  %ge_res = icmp sge i64 %cv0, %cv1
  %gt_res = icmp sgt i64 %cv0, %cv1
  %lt_res = icmp slt i64 %cv0, %cv1
  %le_res = icmp sle i64 %cv0, %cv1
  %is_m1 = icmp eq i32 %cmp_mode, 1
  %is_m2 = icmp eq i32 %cmp_mode, 2
  %is_m3 = icmp eq i32 %cmp_mode, 3
  %c_res0 = select i1 %is_m1, i1 %gt_res, i1 %ge_res
  %c_res1 = select i1 %is_m2, i1 %lt_res, i1 %c_res0
  %c_res = select i1 %is_m3, i1 %le_res, i1 %c_res1
  %c_r = zext i1 %c_res to i32
  ret i32 %c_r

do.length:
  br label %len.loop
len.loop:
  %lc = phi i32 [ %a0, %do.length ], [ %lc_next, %len.inc ]
  %lcnt = phi i64 [ 0, %do.length ], [ %lcnt1, %len.inc ]
  %is_le = call i1 @sym_is_empty_list(ptr %kb, i32 %lc)
  br i1 %is_le, label %len.done, label %len.step
len.step:
  %lok = call i1 @list_head_tail(ptr %kb, i32 %lc, ptr %h_tmp, ptr %t_tmp)
  br i1 %lok, label %len.inc, label %ret.fail
len.inc:
  %lc_next = load i32, ptr %t_tmp, align 4
  %lcnt1 = add i64 %lcnt, 1
  br label %len.loop
len.done:
  %p_si_l = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %ll = call i64 @fmt_i64(i64 %lcnt, ptr %num_buf)
  %lsid = call i32 @ip_interner_intern(ptr %p_si_l, ptr %num_buf, i64 %ll)
  br label %emit.arg1

do.up:
  %ok_u = call i1 @parse_robot_w(ptr %kb, i32 %a0, ptr %v0_tmp, ptr %v1_tmp)
  br i1 %ok_u, label %up.calc, label %ret.fail
up.calc:
  %ux = load i64, ptr %v0_tmp, align 8
  %uy = load i64, ptr %v1_tmp, align 8
  %u_ok = icmp slt i64 %uy, 100
  br i1 %u_ok, label %up.emit, label %ret.fail
up.emit:
  %uy1 = add i64 %uy, 1
  %usid = call i32 @intern_robot_w(ptr %kb, i64 %ux, i64 %uy1)
  br label %emit.arg1

do.down:
  %ok_dn = call i1 @parse_robot_w(ptr %kb, i32 %a0, ptr %v0_tmp, ptr %v1_tmp)
  br i1 %ok_dn, label %dn.calc, label %ret.fail
dn.calc:
  %dx = load i64, ptr %v0_tmp, align 8
  %dy = load i64, ptr %v1_tmp, align 8
  %d_ok = icmp sgt i64 %dy, 0
  br i1 %d_ok, label %dn.emit, label %ret.fail
dn.emit:
  %dy1 = sub i64 %dy, 1
  %dnsid = call i32 @intern_robot_w(ptr %kb, i64 %dx, i64 %dy1)
  br label %emit.arg1

do.right:
  %ok_rg = call i1 @parse_robot_w(ptr %kb, i32 %a0, ptr %v0_tmp, ptr %v1_tmp)
  br i1 %ok_rg, label %rg.calc, label %ret.fail
rg.calc:
  %rx = load i64, ptr %v0_tmp, align 8
  %ry = load i64, ptr %v1_tmp, align 8
  %r_ok = icmp slt i64 %rx, 100
  br i1 %r_ok, label %rg.emit, label %ret.fail
rg.emit:
  %rx1 = add i64 %rx, 1
  %rgsid = call i32 @intern_robot_w(ptr %kb, i64 %rx1, i64 %ry)
  br label %emit.arg1

do.left:
  %ok_lf = call i1 @parse_robot_w(ptr %kb, i32 %a0, ptr %v0_tmp, ptr %v1_tmp)
  br i1 %ok_lf, label %lf.calc, label %ret.fail
lf.calc:
  %lx = load i64, ptr %v0_tmp, align 8
  %ly = load i64, ptr %v1_tmp, align 8
  %lf_ok = icmp sgt i64 %lx, 0
  br i1 %lf_ok, label %lf.emit, label %ret.fail
lf.emit:
  %lx1 = sub i64 %lx, 1
  %lfsid = call i32 @intern_robot_w(ptr %kb, i64 %lx1, i64 %ly)
  br label %emit.arg1

do.at_left:
  %ok_al = call i1 @parse_robot_w(ptr %kb, i32 %a0, ptr %v0_tmp, ptr %v1_tmp)
  br i1 %ok_al, label %al.chk, label %ret.fail
al.chk:
  %alx = load i64, ptr %v0_tmp, align 8
  %alr0 = icmp eq i64 %alx, 0
  %alr1 = icmp eq i64 %alx, 1
  %alr = or i1 %alr0, %alr1
  %alri = zext i1 %alr to i32
  ret i32 %alri

do.at_bottom:
  %ok_ab = call i1 @parse_robot_w(ptr %kb, i32 %a0, ptr %v0_tmp, ptr %v1_tmp)
  br i1 %ok_ab, label %ab.chk, label %ret.fail
ab.chk:
  %aby = load i64, ptr %v1_tmp, align 8
  %abr0 = icmp eq i64 %aby, 0
  %abr1 = icmp eq i64 %aby, 1
  %abr = or i1 %abr0, %abr1
  %abri = zext i1 %abr to i32
  ret i32 %abri

do.at_right:
  %ok_ar = call i1 @parse_robot_w(ptr %kb, i32 %a0, ptr %v0_tmp, ptr %v1_tmp)
  br i1 %ok_ar, label %ar.chk, label %ret.fail
ar.chk:
  %arx = load i64, ptr %v0_tmp, align 8
  %arr0 = icmp eq i64 %arx, 10
  %arr1 = icmp eq i64 %arx, 100
  %arr = or i1 %arr0, %arr1
  %arri = zext i1 %arr to i32
  ret i32 %arri

do.at_top:
  %ok_at = call i1 @parse_robot_w(ptr %kb, i32 %a0, ptr %v0_tmp, ptr %v1_tmp)
  br i1 %ok_at, label %at.chk, label %ret.fail
at.chk:
  %aty = load i64, ptr %v1_tmp, align 8
  %atr0 = icmp eq i64 %aty, 10
  %atr1 = icmp eq i64 %aty, 100
  %atr = or i1 %atr0, %atr1
  %atri = zext i1 %atr to i32
  ret i32 %atri

do.is_list:
  %p_si_il = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp_il = call ptr @ip_interner_str_ptr(ptr %p_si_il, i32 %a0)
  %sl_il = call i64 @ip_interner_str_len(ptr %p_si_il, i32 %a0)
  %il_ge2 = icmp uge i64 %sl_il, 2
  br i1 %il_ge2, label %il.chk, label %ret.fail
il.chk:
  %il_c0 = load i8, ptr %sp_il, align 1
  %il_m1 = sub i64 %sl_il, 1
  %il_pe = getelementptr inbounds i8, ptr %sp_il, i64 %il_m1
  %il_ce = load i8, ptr %il_pe, align 1
  %il_ok1 = icmp eq i8 %il_c0, 91
  %il_ok2 = icmp eq i8 %il_ce, 93
  %il_ok = and i1 %il_ok1, %il_ok2
  %il_r = zext i1 %il_ok to i32
  ret i32 %il_r

; prepend(Elem, List, OutList) -> "[" + Elem + ("," + inner(List) if non-empty) + "]"
do.prepend:
  br i1 %has1, label %prep.go, label %ret.fail
prep.go:
  %p_si_pr = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %ep = call ptr @ip_interner_str_ptr(ptr %p_si_pr, i32 %a0)
  %el = call i64 @ip_interner_str_len(ptr %p_si_pr, i32 %a0)
  %lp = call ptr @ip_interner_str_ptr(ptr %p_si_pr, i32 %a1)
  %ll_p = call i64 @ip_interner_str_len(ptr %p_si_pr, i32 %a1)
  %lp_ge2 = icmp uge i64 %ll_p, 2
  br i1 %lp_ge2, label %prep.chk, label %ret.fail
prep.chk:
  %lp_c0 = load i8, ptr %lp, align 1
  %lp_is_l = icmp eq i8 %lp_c0, 91
  br i1 %lp_is_l, label %prep.build, label %ret.fail
prep.build:
  %lbuf = alloca [4096 x i8], align 1
  %tot_p = add i64 %el, %ll_p
  %tot_p2 = add i64 %tot_p, 2
  %fits_p = icmp ule i64 %tot_p2, 4096
  br i1 %fits_p, label %prep.copy, label %ret.fail
prep.copy:
  store i8 91, ptr %lbuf, align 1 ; '['
  %pd1 = getelementptr inbounds [4096 x i8], ptr %lbuf, i64 0, i64 1
  call void @llvm.memcpy.p0.p0.i64(ptr %pd1, ptr %ep, i64 %el, i1 false)
  %off_p = add i64 %el, 1
  %is_emp_p = icmp eq i64 %ll_p, 2
  br i1 %is_emp_p, label %prep.close, label %prep.tail
prep.tail:
  %p_cm = getelementptr inbounds [4096 x i8], ptr %lbuf, i64 0, i64 %off_p
  store i8 44, ptr %p_cm, align 1 ; ','
  %off_p2 = add i64 %off_p, 1
  %pd2 = getelementptr inbounds [4096 x i8], ptr %lbuf, i64 0, i64 %off_p2
  %ls_p = getelementptr inbounds i8, ptr %lp, i64 1
  %rem_p = sub i64 %ll_p, 1
  call void @llvm.memcpy.p0.p0.i64(ptr %pd2, ptr %ls_p, i64 %rem_p, i1 false)
  %fin_p = add i64 %off_p2, %rem_p
  br label %prep.done
prep.close:
  %p_rb = getelementptr inbounds [4096 x i8], ptr %lbuf, i64 0, i64 %off_p
  store i8 93, ptr %p_rb, align 1 ; ']'
  %fin_p0 = add i64 %off_p, 1
  br label %prep.done
prep.done:
  %plen_fin = phi i64 [ %fin_p, %prep.tail ], [ %fin_p0, %prep.close ]
  %pr_sid = call i32 @ip_interner_intern(ptr %p_si_pr, ptr %lbuf, i64 %plen_fin)
  br label %emit.arg2

; my_append(L1, L2, L3) -> list concatenation
do.my_append:
  br i1 %has1, label %ma.go, label %ret.fail
ma.go:
  %p_si_ma = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %l1p = call ptr @ip_interner_str_ptr(ptr %p_si_ma, i32 %a0)
  %l1l = call i64 @ip_interner_str_len(ptr %p_si_ma, i32 %a0)
  %l2p = call ptr @ip_interner_str_ptr(ptr %p_si_ma, i32 %a1)
  %l2l = call i64 @ip_interner_str_len(ptr %p_si_ma, i32 %a1)
  %ma_ok1 = icmp uge i64 %l1l, 2
  %ma_ok2 = icmp uge i64 %l2l, 2
  %ma_ok = and i1 %ma_ok1, %ma_ok2
  br i1 %ma_ok, label %ma.chk, label %ret.fail
ma.chk:
  %ma_c1 = load i8, ptr %l1p, align 1
  %ma_c2 = load i8, ptr %l2p, align 1
  %ma_l1 = icmp eq i8 %ma_c1, 91
  %ma_l2 = icmp eq i8 %ma_c2, 91
  %ma_both = and i1 %ma_l1, %ma_l2
  br i1 %ma_both, label %ma.empty1, label %ret.fail
ma.empty1:
  %e1 = icmp eq i64 %l1l, 2
  br i1 %e1, label %ma.ret2, label %ma.empty2
ma.ret2:
  br label %emit.arg2
ma.empty2:
  %e2 = icmp eq i64 %l2l, 2
  br i1 %e2, label %ma.ret1, label %ma.concat
ma.ret1:
  br label %emit.arg2
ma.concat:
  %mabuf = alloca [4096 x i8], align 1
  %ma_tot = add i64 %l1l, %l2l
  %ma_fits = icmp ule i64 %ma_tot, 4096
  br i1 %ma_fits, label %ma.copy, label %ret.fail
ma.copy:
  %l1_m1 = sub i64 %l1l, 1
  call void @llvm.memcpy.p0.p0.i64(ptr %mabuf, ptr %l1p, i64 %l1_m1, i1 false)
  %p_mac = getelementptr inbounds [4096 x i8], ptr %mabuf, i64 0, i64 %l1_m1
  store i8 44, ptr %p_mac, align 1 ; ','
  %ma_d2 = getelementptr inbounds [4096 x i8], ptr %mabuf, i64 0, i64 %l1l
  %ma_s2 = getelementptr inbounds i8, ptr %l2p, i64 1
  %l2_m1 = sub i64 %l2l, 1
  call void @llvm.memcpy.p0.p0.i64(ptr %ma_d2, ptr %ma_s2, i64 %l2_m1, i1 false)
  %ma_len = add i64 %l1l, %l2_m1
  %ma_sid = call i32 @ip_interner_intern(ptr %p_si_ma, ptr %mabuf, i64 %ma_len)
  br label %emit.arg2

; append_(List, Elem, OutList) -> append single element to end of list
do.append_:
  br i1 %has1, label %ap.go, label %ret.fail
ap.go:
  %p_si_ap = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %alp = call ptr @ip_interner_str_ptr(ptr %p_si_ap, i32 %a0)
  %all_l = call i64 @ip_interner_str_len(ptr %p_si_ap, i32 %a0)
  %aep = call ptr @ip_interner_str_ptr(ptr %p_si_ap, i32 %a1)
  %ael = call i64 @ip_interner_str_len(ptr %p_si_ap, i32 %a1)
  %ap_ge2 = icmp uge i64 %all_l, 2
  br i1 %ap_ge2, label %ap.chk, label %ret.fail
ap.chk:
  %ap_c0 = load i8, ptr %alp, align 1
  %ap_is_l = icmp eq i8 %ap_c0, 91
  br i1 %ap_is_l, label %ap.build, label %ret.fail
ap.build:
  %apbuf = alloca [4096 x i8], align 1
  %ap_tot = add i64 %all_l, %ael
  %ap_tot2 = add i64 %ap_tot, 2
  %ap_fits = icmp ule i64 %ap_tot2, 4096
  br i1 %ap_fits, label %ap.copy, label %ret.fail
ap.copy:
  %ap_m1 = sub i64 %all_l, 1
  call void @llvm.memcpy.p0.p0.i64(ptr %apbuf, ptr %alp, i64 %ap_m1, i1 false)
  %ap_emp = icmp eq i64 %all_l, 2
  br i1 %ap_emp, label %ap.elem, label %ap.comma
ap.comma:
  %p_apc = getelementptr inbounds [4096 x i8], ptr %apbuf, i64 0, i64 %ap_m1
  store i8 44, ptr %p_apc, align 1
  br label %ap.elem
ap.elem:
  %ap_off = phi i64 [ %ap_m1, %ap.copy ], [ %all_l, %ap.comma ]
  %ap_de = getelementptr inbounds [4096 x i8], ptr %apbuf, i64 0, i64 %ap_off
  call void @llvm.memcpy.p0.p0.i64(ptr %ap_de, ptr %aep, i64 %ael, i1 false)
  %ap_rb_o = add i64 %ap_off, %ael
  %p_aprb = getelementptr inbounds [4096 x i8], ptr %apbuf, i64 0, i64 %ap_rb_o
  store i8 93, ptr %p_aprb, align 1
  %ap_len = add i64 %ap_rb_o, 1
  %ap_sid = call i32 @ip_interner_intern(ptr %p_si_ap, ptr %apbuf, i64 %ap_len)
  br label %emit.arg2

; add(A, B, C) -> C = A + B
do.add:
  br i1 %has1, label %add.go, label %ret.fail
add.go:
  %p_si_ad = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp_ad0 = call ptr @ip_interner_str_ptr(ptr %p_si_ad, i32 %a0)
  %sl_ad0 = call i64 @ip_interner_str_len(ptr %p_si_ad, i32 %a0)
  %sp_ad1 = call ptr @ip_interner_str_ptr(ptr %p_si_ad, i32 %a1)
  %sl_ad1 = call i64 @ip_interner_str_len(ptr %p_si_ad, i32 %a1)
  %ok_ad0 = call i1 @parse_i64(ptr %sp_ad0, i64 %sl_ad0, ptr %v0_tmp)
  %ok_ad1 = call i1 @parse_i64(ptr %sp_ad1, i64 %sl_ad1, ptr %v1_tmp)
  %ok_ad = and i1 %ok_ad0, %ok_ad1
  br i1 %ok_ad, label %add.calc, label %ret.fail
add.calc:
  %adv0 = load i64, ptr %v0_tmp, align 8
  %adv1 = load i64, ptr %v1_tmp, align 8
  %ad_sum = add i64 %adv0, %adv1
  %ad_len = call i64 @fmt_i64(i64 %ad_sum, ptr %num_buf)
  %ad_sid = call i32 @ip_interner_intern(ptr %p_si_ad, ptr %num_buf, i64 %ad_len)
  br label %emit.arg2

emit.arg2:
  %res_sid2 = phi i32 [ %pr_sid, %prep.done ], [ %a1, %ma.ret2 ], [ %a0, %ma.ret1 ], [ %ma_sid, %ma.copy ], [ %ap_sid, %ap.elem ], [ %ad_sid, %add.calc ]
  %bad_s2 = icmp slt i32 %res_sid2, 0
  br i1 %bad_s2, label %ret.fail, label %emit.arg2.ok
emit.arg2.ok:
  br i1 %has2, label %cmp.arg2, label %bind.arg2

cmp.arg2:
  %eq2 = icmp eq i32 %res_sid2, %a2
  %eq2i = zext i1 %eq2 to i32
  ret i32 %eq2i

bind.arg2:
  store i32 %res_sid2, ptr %out_arg1, align 4
  ret i32 1

emit.arg1:
  %res_sid = phi i32 [ %hv, %chk.head ], [ %tv, %chk.tail ], [ %lh, %last.found ], [ %isid, %inc.fmt ], [ %dsid, %dec.fmt ], [ %lsid, %len.done ], [ %usid, %up.emit ], [ %dnsid, %dn.emit ], [ %rgsid, %rg.emit ], [ %lfsid, %lf.emit ]
  %bad_s1 = icmp slt i32 %res_sid, 0
  br i1 %bad_s1, label %ret.fail, label %emit.arg1.ok
emit.arg1.ok:
  br i1 %has1, label %cmp.arg1, label %bind.arg1

cmp.arg1:
  %eq1 = icmp eq i32 %res_sid, %a1
  %eq1i = zext i1 %eq1 to i32
  ret i32 %eq1i

bind.arg1:
  store i32 %res_sid, ptr %out_arg1, align 4
  ret i32 1

ret.ok:
  ret i32 1

ret.fail:
  ret i32 0
}

; Evaluate binary integer arithmetic `out = x op y` for BK `is` expressions.
; op: 0 = +, 1 = -, 2 = *, 3 = // (sdiv), 4 = mod (srem).
; Returns true on success and stores interned result symbol ID into %out_sym.
define i1 @ip_builtin_arith_eval(ptr %kb, i32 %op, i32 %x_sym, i32 %y_sym, ptr %out_sym) {
entry:
  %v0 = alloca i64, align 8
  %v1 = alloca i64, align 8
  %buf = alloca [32 x i8], align 1
  %p_si = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %px = call ptr @ip_interner_str_ptr(ptr %p_si, i32 %x_sym)
  %lx = call i64 @ip_interner_str_len(ptr %p_si, i32 %x_sym)
  %py = call ptr @ip_interner_str_ptr(ptr %p_si, i32 %y_sym)
  %ly = call i64 @ip_interner_str_len(ptr %p_si, i32 %y_sym)
  %okx = call i1 @parse_i64(ptr %px, i64 %lx, ptr %v0)
  %oky = call i1 @parse_i64(ptr %py, i64 %ly, ptr %v1)
  %ok = and i1 %okx, %oky
  br i1 %ok, label %calc, label %try.f64

try.f64:
  %fx_p = alloca double, align 8
  %fy_p = alloca double, align 8
  %okfx = call i1 @parse_f64(ptr %px, i64 %lx, ptr %fx_p)
  %okfy = call i1 @parse_f64(ptr %py, i64 %ly, ptr %fy_p)
  %okf = and i1 %okfx, %okfy
  br i1 %okf, label %calc.f64, label %fail

calc.f64:
  %fx = load double, ptr %fx_p, align 8
  %fy = load double, ptr %fy_p, align 8
  switch i32 %op, label %fail [
    i32 0, label %f.add
    i32 1, label %f.sub
    i32 2, label %f.mul
    i32 3, label %f.div
  ]

f.add:
  %fr0 = fadd double %fx, %fy
  br label %emit.f64
f.sub:
  %fr1 = fsub double %fx, %fy
  br label %emit.f64
f.mul:
  %fr2 = fmul double %fx, %fy
  br label %emit.f64
f.div:
  %fzero = fcmp oeq double %fy, 0.0
  br i1 %fzero, label %fail, label %f.div2
f.div2:
  %fr3 = fdiv double %fx, %fy
  br label %emit.f64

emit.f64:
  %fres = phi double [ %fr0, %f.add ], [ %fr1, %f.sub ], [ %fr2, %f.mul ], [ %fr3, %f.div2 ]
  %flen = call i64 @fmt_f64(double %fres, ptr %buf)
  %fsid = call i32 @ip_interner_intern(ptr %p_si, ptr %buf, i64 %flen)
  %fbad = icmp slt i32 %fsid, 0
  br i1 %fbad, label %fail, label %ok.f.ret

ok.f.ret:
  store i32 %fsid, ptr %out_sym, align 4
  ret i1 true

calc:
  %x = load i64, ptr %v0, align 8
  %y = load i64, ptr %v1, align 8
  switch i32 %op, label %fail [
    i32 0, label %do.add
    i32 1, label %do.sub
    i32 2, label %do.mul
    i32 3, label %do.div
    i32 4, label %do.mod
  ]

do.add:
  %r0 = add i64 %x, %y
  br label %emit

do.sub:
  %r1 = sub i64 %x, %y
  br label %emit

do.mul:
  %r2 = mul i64 %x, %y
  br label %emit

do.div:
  %dz = icmp eq i64 %y, 0
  br i1 %dz, label %fail, label %do.div2
do.div2:
  %r3 = sdiv i64 %x, %y
  br label %emit

do.mod:
  %mz = icmp eq i64 %y, 0
  br i1 %mz, label %fail, label %do.mod2
do.mod2:
  %r4 = srem i64 %x, %y
  br label %emit

emit:
  %res = phi i64 [ %r0, %do.add ], [ %r1, %do.sub ], [ %r2, %do.mul ], [ %r3, %do.div2 ], [ %r4, %do.mod2 ]
  %len = call i64 @fmt_i64(i64 %res, ptr %buf)
  %sid = call i32 @ip_interner_intern(ptr %p_si, ptr %buf, i64 %len)
  %bad = icmp slt i32 %sid, 0
  br i1 %bad, label %fail, label %ok.ret

ok.ret:
  store i32 %sid, ptr %out_sym, align 4
  ret i1 true

fail:
  ret i1 false
}

; Pure no_std decimal double parser (supports optional '-', integer part, optional '.frac').
define internal i1 @parse_f64(ptr %s, i64 %len, ptr %out) {
entry:
  %empty = icmp eq i64 %len, 0
  br i1 %empty, label %ret.false, label %chk.sign

chk.sign:
  %c0 = load i8, ptr %s, align 1
  %is_neg = icmp eq i8 %c0, 45
  %i0 = select i1 %is_neg, i64 1, i64 0
  %only_sign = icmp uge i64 %i0, %len
  br i1 %only_sign, label %ret.false, label %int.loop

int.loop:
  %i = phi i64 [ %i0, %chk.sign ], [ %i.next, %int.step ]
  %acc = phi double [ 0.0, %chk.sign ], [ %acc.next, %int.step ]
  %has_dig = phi i1 [ false, %chk.sign ], [ true, %int.step ]
  %more = icmp ult i64 %i, %len
  br i1 %more, label %int.chk, label %finish

int.chk:
  %p = getelementptr inbounds i8, ptr %s, i64 %i
  %c = load i8, ptr %p, align 1
  %is_dot = icmp eq i8 %c, 46 ; '.'
  br i1 %is_dot, label %frac.init, label %int.dig

int.dig:
  %d1 = icmp uge i8 %c, 48
  %d2 = icmp ule i8 %c, 57
  %is_d = and i1 %d1, %d2
  br i1 %is_d, label %int.step, label %ret.false

int.step:
  %dv = sub i8 %c, 48
  %dvi = zext i8 %dv to i32
  %dvf = sitofp i32 %dvi to double
  %a10 = fmul double %acc, 10.0
  %acc.next = fadd double %a10, %dvf
  %i.next = add i64 %i, 1
  br label %int.loop

frac.init:
  %fi0 = add i64 %i, 1
  br label %frac.loop

frac.loop:
  %fi = phi i64 [ %fi0, %frac.init ], [ %fi.next, %frac.step ]
  %facc = phi double [ %acc, %frac.init ], [ %facc.next, %frac.step ]
  %scale = phi double [ 0.1, %frac.init ], [ %scale.next, %frac.step ]
  %fhas = phi i1 [ %has_dig, %frac.init ], [ true, %frac.step ]
  %fmore = icmp ult i64 %fi, %len
  br i1 %fmore, label %frac.chk, label %finish

frac.chk:
  %fp = getelementptr inbounds i8, ptr %s, i64 %fi
  %fc = load i8, ptr %fp, align 1
  %fd1 = icmp uge i8 %fc, 48
  %fd2 = icmp ule i8 %fc, 57
  %fis_d = and i1 %fd1, %fd2
  br i1 %fis_d, label %frac.step, label %ret.false

frac.step:
  %fdv = sub i8 %fc, 48
  %fdvi = zext i8 %fdv to i32
  %fdvf = sitofp i32 %fdvi to double
  %fadd_v = fmul double %fdvf, %scale
  %facc.next = fadd double %facc, %fadd_v
  %scale.next = fmul double %scale, 0.1
  %fi.next = add i64 %fi, 1
  br label %frac.loop

finish:
  %val0 = phi double [ %acc, %int.loop ], [ %facc, %frac.loop ]
  %ok_d = phi i1 [ %has_dig, %int.loop ], [ %fhas, %frac.loop ]
  br i1 %ok_d, label %emit, label %ret.false

emit:
  %nval = fneg double %val0
  %val = select i1 %is_neg, double %nval, double %val0
  store double %val, ptr %out, align 8
  ret i1 true

ret.false:
  ret i1 false
}

; Pure no_std double formatter (up to 4 decimal places, strips trailing zeros).
define internal i64 @fmt_f64(double %v, ptr %buf) {
entry:
  %is_neg = fcmp olt double %v, 0.0
  %neg_v = fneg double %v
  %abs_v = select i1 %is_neg, double %neg_v, double %v
  %scaled = fmul double %abs_v, 10000.0
  %rounded = fadd double %scaled, 0.5
  %tot = fptosi double %rounded to i64
  %ipart = sdiv i64 %tot, 10000
  %fpart = srem i64 %tot, 10000
  br i1 %is_neg, label %w.sign, label %w.int

w.sign:
  store i8 45, ptr %buf, align 1
  br label %w.int

w.int:
  %off0 = phi i64 [ 0, %entry ], [ 1, %w.sign ]
  %p_int = getelementptr inbounds i8, ptr %buf, i64 %off0
  %ilen = call i64 @fmt_i64(i64 %ipart, ptr %p_int)
  %off1 = add i64 %off0, %ilen
  %no_frac = icmp eq i64 %fpart, 0
  br i1 %no_frac, label %ret.int, label %w.dot

ret.int:
  ret i64 %off1

w.dot:
  %p_dot = getelementptr inbounds i8, ptr %buf, i64 %off1
  store i8 46, ptr %p_dot, align 1
  %off2 = add i64 %off1, 1
  %d0 = sdiv i64 %fpart, 1000
  %r0 = srem i64 %fpart, 1000
  %d1 = sdiv i64 %r0, 100
  %r1 = srem i64 %r0, 100
  %d2 = sdiv i64 %r1, 10
  %d3 = srem i64 %r1, 10
  %c0 = add i64 %d0, 48
  %c1 = add i64 %d1, 48
  %c2 = add i64 %d2, 48
  %c3 = add i64 %d3, 48
  %b0 = trunc i64 %c0 to i8
  %b1 = trunc i64 %c1 to i8
  %b2 = trunc i64 %c2 to i8
  %b3 = trunc i64 %c3 to i8
  %p0 = getelementptr inbounds i8, ptr %buf, i64 %off2
  %o2_1 = add i64 %off2, 1
  %p1 = getelementptr inbounds i8, ptr %buf, i64 %o2_1
  %o2_2 = add i64 %off2, 2
  %p2 = getelementptr inbounds i8, ptr %buf, i64 %o2_2
  %o2_3 = add i64 %off2, 3
  %p3 = getelementptr inbounds i8, ptr %buf, i64 %o2_3
  store i8 %b0, ptr %p0, align 1
  store i8 %b1, ptr %p1, align 1
  store i8 %b2, ptr %p2, align 1
  store i8 %b3, ptr %p3, align 1
  %end0 = add i64 %off2, 4
  br label %trim.loop

trim.loop:
  %end = phi i64 [ %end0, %w.dot ], [ %end.m1, %trim.step ]
  %can_trim = icmp ugt i64 %end, %off2
  br i1 %can_trim, label %trim.chk, label %ret.frac

trim.chk:
  %end.m1 = sub i64 %end, 1
  %pl = getelementptr inbounds i8, ptr %buf, i64 %end.m1
  %cl = load i8, ptr %pl, align 1
  %is_z = icmp eq i8 %cl, 48
  br i1 %is_z, label %trim.step, label %ret.frac

trim.step:
  br label %trim.loop

ret.frac:
  ret i64 %end
}
