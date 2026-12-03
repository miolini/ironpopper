; ============================================================================
; IronPopper — src/core/bitset.ll
; Pure no_std dense 64-bit word bitset operations using LLVM bit intrinsics.
; Replaces Python's `bitarray` in upstream Popper.
; ============================================================================

declare ptr @ip_arena_calloc(ptr, i64, i64)
declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)
declare i64 @llvm.ctpop.i64(i64)
declare i64 @llvm.cttz.i64(i64, i1 immarg)

; Return number of 64-bit words needed for %num_bits bits.
define i32 @ip_bitset_words(i32 %num_bits) {
entry:
  %le0 = icmp sle i32 %num_bits, 0
  br i1 %le0, label %ret.zero, label %calc

calc:
  %plus63 = add i32 %num_bits, 63
  %words = lshr i32 %plus63, 6
  ret i32 %words

ret.zero:
  ret i32 0
}

; Allocate a zero-initialized bitset of %num_bits bits from %arena.
define ptr @ip_bitset_alloc(ptr %arena, i32 %num_bits) {
entry:
  %nw = call i32 @ip_bitset_words(i32 %num_bits)
  %is_zero = icmp eq i32 %nw, 0
  %eff_nw = select i1 %is_zero, i32 1, i32 %nw
  %nw64 = zext i32 %eff_nw to i64
  %bytes = shl i64 %nw64, 3
  %ptr = call ptr @ip_arena_calloc(ptr %arena, i64 %bytes, i64 8)
  ret ptr %ptr
}

; Clear all %nwords words to 0.
define void @ip_bitset_clear(ptr %bs, i32 %nwords) {
entry:
  %le0 = icmp sle i32 %nwords, 0
  br i1 %le0, label %done, label %do.clear

do.clear:
  %nw64 = zext i32 %nwords to i64
  %bytes = shl i64 %nw64, 3
  call void @llvm.memset.p0.i64(ptr %bs, i8 0, i64 %bytes, i1 false)
  br label %done

done:
  ret void
}

; Set bits [0, %num_bits) to 1 and clear any trailing bits in the last word.
define void @ip_bitset_fill(ptr %bs, i32 %num_bits) {
entry:
  %le0 = icmp sle i32 %num_bits, 0
  br i1 %le0, label %done, label %setup

setup:
  %full_words = lshr i32 %num_bits, 6
  %rem_bits = and i32 %num_bits, 63
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %setup ], [ %i.next, %loop.body ]
  %cmp = icmp ult i32 %i, %full_words
  br i1 %cmp, label %loop.body, label %tail

loop.body:
  %p = getelementptr inbounds i64, ptr %bs, i32 %i
  store i64 -1, ptr %p, align 8
  %i.next = add i32 %i, 1
  br label %loop.cond

tail:
  %has_rem = icmp ne i32 %rem_bits, 0
  br i1 %has_rem, label %set.tail, label %done

set.tail:
  %rem64 = zext i32 %rem_bits to i64
  %shifted = shl i64 1, %rem64
  %mask = sub i64 %shifted, 1
  %p_tail = getelementptr inbounds i64, ptr %bs, i32 %full_words
  store i64 %mask, ptr %p_tail, align 8
  br label %done

done:
  ret void
}

; Copy %nwords from %src to %dst.
define void @ip_bitset_copy(ptr %dst, ptr %src, i32 %nwords) {
entry:
  %le0 = icmp sle i32 %nwords, 0
  br i1 %le0, label %done, label %do.copy

do.copy:
  %nw64 = zext i32 %nwords to i64
  %bytes = shl i64 %nw64, 3
  call void @llvm.memcpy.p0.p0.i64(ptr %dst, ptr %src, i64 %bytes, i1 false)
  br label %done

done:
  ret void
}

; Set bit %bit.
define void @ip_bitset_set(ptr %bs, i32 %bit) {
entry:
  %word_idx = lshr i32 %bit, 6
  %bit_off = and i32 %bit, 63
  %bit_off64 = zext i32 %bit_off to i64
  %mask = shl i64 1, %bit_off64
  %p = getelementptr inbounds i64, ptr %bs, i32 %word_idx
  %old = load i64, ptr %p, align 8
  %new = or i64 %old, %mask
  store i64 %new, ptr %p, align 8
  ret void
}

; Reset (clear) bit %bit.
define void @ip_bitset_reset(ptr %bs, i32 %bit) {
entry:
  %word_idx = lshr i32 %bit, 6
  %bit_off = and i32 %bit, 63
  %bit_off64 = zext i32 %bit_off to i64
  %mask = shl i64 1, %bit_off64
  %inv = xor i64 %mask, -1
  %p = getelementptr inbounds i64, ptr %bs, i32 %word_idx
  %old = load i64, ptr %p, align 8
  %new = and i64 %old, %inv
  store i64 %new, ptr %p, align 8
  ret void
}

; Test bit %bit (returns i1).
define i1 @ip_bitset_get(ptr %bs, i32 %bit) {
entry:
  %word_idx = lshr i32 %bit, 6
  %bit_off = and i32 %bit, 63
  %bit_off64 = zext i32 %bit_off to i64
  %p = getelementptr inbounds i64, ptr %bs, i32 %word_idx
  %w = load i64, ptr %p, align 8
  %shifted = lshr i64 %w, %bit_off64
  %lsb = and i64 %shifted, 1
  %res = icmp ne i64 %lsb, 0
  ret i1 %res
}

; dst = a | b
define void @ip_bitset_or(ptr %dst, ptr %a, ptr %b, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.body ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %done

loop.body:
  %pa = getelementptr inbounds i64, ptr %a, i32 %i
  %pb = getelementptr inbounds i64, ptr %b, i32 %i
  %pd = getelementptr inbounds i64, ptr %dst, i32 %i
  %va = load i64, ptr %pa, align 8
  %vb = load i64, ptr %pb, align 8
  %vd = or i64 %va, %vb
  store i64 %vd, ptr %pd, align 8
  %i.next = add i32 %i, 1
  br label %loop.cond

done:
  ret void
}

; dst = a & b
define void @ip_bitset_and(ptr %dst, ptr %a, ptr %b, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.body ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %done

loop.body:
  %pa = getelementptr inbounds i64, ptr %a, i32 %i
  %pb = getelementptr inbounds i64, ptr %b, i32 %i
  %pd = getelementptr inbounds i64, ptr %dst, i32 %i
  %va = load i64, ptr %pa, align 8
  %vb = load i64, ptr %pb, align 8
  %vd = and i64 %va, %vb
  store i64 %vd, ptr %pd, align 8
  %i.next = add i32 %i, 1
  br label %loop.cond

done:
  ret void
}

; dst = a & ~b
define void @ip_bitset_andnot(ptr %dst, ptr %a, ptr %b, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.body ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %done

loop.body:
  %pa = getelementptr inbounds i64, ptr %a, i32 %i
  %pb = getelementptr inbounds i64, ptr %b, i32 %i
  %pd = getelementptr inbounds i64, ptr %dst, i32 %i
  %va = load i64, ptr %pa, align 8
  %vb = load i64, ptr %pb, align 8
  %nb = xor i64 %vb, -1
  %vd = and i64 %va, %nb
  store i64 %vd, ptr %pd, align 8
  %i.next = add i32 %i, 1
  br label %loop.cond

done:
  ret void
}

; Population count of %bs.
define i32 @ip_bitset_popcount(ptr %bs, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.body ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %loop.body ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %done

loop.body:
  %p = getelementptr inbounds i64, ptr %bs, i32 %i
  %w = load i64, ptr %p, align 8
  %c = call i64 @llvm.ctpop.i64(i64 %w)
  %acc.next = add i64 %acc, %c
  %i.next = add i32 %i, 1
  br label %loop.cond

done:
  %res = trunc i64 %acc to i32
  ret i32 %res
}

; Population count of (a & b).
define i32 @ip_bitset_popcount_and(ptr %a, ptr %b, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.body ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %loop.body ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %done

loop.body:
  %pa = getelementptr inbounds i64, ptr %a, i32 %i
  %pb = getelementptr inbounds i64, ptr %b, i32 %i
  %va = load i64, ptr %pa, align 8
  %vb = load i64, ptr %pb, align 8
  %w = and i64 %va, %vb
  %c = call i64 @llvm.ctpop.i64(i64 %w)
  %acc.next = add i64 %acc, %c
  %i.next = add i32 %i, 1
  br label %loop.cond

done:
  %res = trunc i64 %acc to i32
  ret i32 %res
}

; Population count of (a & ~b).
define i32 @ip_bitset_popcount_andnot(ptr %a, ptr %b, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.body ]
  %acc = phi i64 [ 0, %entry ], [ %acc.next, %loop.body ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %done

loop.body:
  %pa = getelementptr inbounds i64, ptr %a, i32 %i
  %pb = getelementptr inbounds i64, ptr %b, i32 %i
  %va = load i64, ptr %pa, align 8
  %vb = load i64, ptr %pb, align 8
  %nb = xor i64 %vb, -1
  %w = and i64 %va, %nb
  %c = call i64 @llvm.ctpop.i64(i64 %w)
  %acc.next = add i64 %acc, %c
  %i.next = add i32 %i, 1
  br label %loop.cond

done:
  %res = trunc i64 %acc to i32
  ret i32 %res
}

; Returns true iff all words are 0.
define i1 @ip_bitset_is_empty(ptr %bs, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.next ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %ret.true

loop.body:
  %p = getelementptr inbounds i64, ptr %bs, i32 %i
  %w = load i64, ptr %p, align 8
  %nz = icmp ne i64 %w, 0
  br i1 %nz, label %ret.false, label %loop.next

loop.next:
  %i.next = add i32 %i, 1
  br label %loop.cond

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Returns true iff a == b.
define i1 @ip_bitset_equals(ptr %a, ptr %b, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.next ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %ret.true

loop.body:
  %pa = getelementptr inbounds i64, ptr %a, i32 %i
  %pb = getelementptr inbounds i64, ptr %b, i32 %i
  %va = load i64, ptr %pa, align 8
  %vb = load i64, ptr %pb, align 8
  %neq = icmp ne i64 %va, %vb
  br i1 %neq, label %ret.false, label %loop.next

loop.next:
  %i.next = add i32 %i, 1
  br label %loop.cond

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Returns true iff sub is a subset of sup: (sub & ~sup) == 0.
define i1 @ip_bitset_is_subset(ptr %sub, ptr %sup, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.next ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %ret.true

loop.body:
  %pa = getelementptr inbounds i64, ptr %sub, i32 %i
  %pb = getelementptr inbounds i64, ptr %sup, i32 %i
  %va = load i64, ptr %pa, align 8
  %vb = load i64, ptr %pb, align 8
  %nb = xor i64 %vb, -1
  %diff = and i64 %va, %nb
  %nz = icmp ne i64 %diff, 0
  br i1 %nz, label %ret.false, label %loop.next

loop.next:
  %i.next = add i32 %i, 1
  br label %loop.cond

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Returns true iff (a & b) != 0.
define i1 @ip_bitset_intersects(ptr %a, ptr %b, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.next ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %ret.false

loop.body:
  %pa = getelementptr inbounds i64, ptr %a, i32 %i
  %pb = getelementptr inbounds i64, ptr %b, i32 %i
  %va = load i64, ptr %pa, align 8
  %vb = load i64, ptr %pb, align 8
  %inter = and i64 %va, %vb
  %nz = icmp ne i64 %inter, 0
  br i1 %nz, label %ret.true, label %loop.next

loop.next:
  %i.next = add i32 %i, 1
  br label %loop.cond

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Returns smallest set bit >= %from_bit, or -1 if none.
define i32 @ip_bitset_next_set(ptr %bs, i32 %nwords, i32 %from_bit) {
entry:
  %neg = icmp slt i32 %from_bit, 0
  %start = select i1 %neg, i32 0, i32 %from_bit
  %widx = lshr i32 %start, 6
  %oob = icmp sge i32 %widx, %nwords
  br i1 %oob, label %ret.none, label %first.word

first.word:
  %boff = and i32 %start, 63
  %boff64 = zext i32 %boff to i64
  %mask = shl i64 -1, %boff64
  %p0 = getelementptr inbounds i64, ptr %bs, i32 %widx
  %w0 = load i64, ptr %p0, align 8
  %masked = and i64 %w0, %mask
  %nz0 = icmp ne i64 %masked, 0
  br i1 %nz0, label %found0, label %loop.init

found0:
  %tz0 = call i64 @llvm.cttz.i64(i64 %masked, i1 true)
  %tz0_32 = trunc i64 %tz0 to i32
  %base0 = shl i32 %widx, 6
  %res0 = add i32 %base0, %tz0_32
  ret i32 %res0

loop.init:
  %w1 = add i32 %widx, 1
  br label %loop.cond

loop.cond:
  %i = phi i32 [ %w1, %loop.init ], [ %i.next, %loop.next ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %ret.none

loop.body:
  %p = getelementptr inbounds i64, ptr %bs, i32 %i
  %w = load i64, ptr %p, align 8
  %nz = icmp ne i64 %w, 0
  br i1 %nz, label %found, label %loop.next

found:
  %tz = call i64 @llvm.cttz.i64(i64 %w, i1 true)
  %tz32 = trunc i64 %tz to i32
  %base = shl i32 %i, 6
  %res = add i32 %base, %tz32
  ret i32 %res

loop.next:
  %i.next = add i32 %i, 1
  br label %loop.cond

ret.none:
  ret i32 -1
}

; 64-bit FNV-1a hash of the bitset words.
define i64 @ip_bitset_hash(ptr %bs, i32 %nwords) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop.body ]
  %h = phi i64 [ -3750763034362895579, %entry ], [ %h.next, %loop.body ]
  %cmp = icmp slt i32 %i, %nwords
  br i1 %cmp, label %loop.body, label %done

loop.body:
  %p = getelementptr inbounds i64, ptr %bs, i32 %i
  %w = load i64, ptr %p, align 8
  %x = xor i64 %h, %w
  %h.next = mul i64 %x, 1099511628211
  %i.next = add i32 %i, 1
  br label %loop.cond

done:
  ret i64 %h
}
