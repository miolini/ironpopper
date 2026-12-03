; ============================================================================
; IronPopper — src/core/hash.ll
; Pure no_std FNV-1a / SplitMix64 hashing, byte-slice comparison, and an
; auto-growing arena-backed string interner (byte slice <-> dense i32 ID).
; Replaces Python's string interning and `cykhash` in upstream Popper.
; ============================================================================

%IpSlice = type {
  ptr,   ; 0: data
  i64    ; 1: len
}

%IpInterner = type {
  ptr,   ; 0: arena (%IpArena*)
  ptr,   ; 1: buckets (i32*, -1 = empty, else string ID)
  i32,   ; 2: bucket_cap (power of 2)
  i32,   ; 3: count (number of interned strings)
  ptr,   ; 4: slices (%IpSlice* array indexed by string ID)
  i32,   ; 5: slices_cap
  i32    ; 6: pad
}

declare ptr @ip_arena_alloc(ptr, i64, i64)
declare ptr @ip_arena_calloc(ptr, i64, i64)
declare void @llvm.memcpy.p0.p0.i64(ptr nocapture writeonly, ptr nocapture readonly, i64, i1 immarg)
declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg)

; 64-bit FNV-1a hash of byte slice.
define i64 @ip_hash_bytes(ptr %data, i64 %len) {
entry:
  br label %loop.cond

loop.cond:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop.body ]
  %h = phi i64 [ -3750763034362895579, %entry ], [ %h.next, %loop.body ]
  %cmp = icmp ult i64 %i, %len
  br i1 %cmp, label %loop.body, label %done

loop.body:
  %p = getelementptr inbounds i8, ptr %data, i64 %i
  %b = load i8, ptr %p, align 1
  %b64 = zext i8 %b to i64
  %x = xor i64 %h, %b64
  %h.next = mul i64 %x, 1099511628211
  %i.next = add i64 %i, 1
  br label %loop.cond

done:
  ret i64 %h
}

; SplitMix64 integer hash mixer.
define i64 @ip_hash_u64(i64 %x) {
entry:
  %z0 = add i64 %x, -7046029254386353131
  %s1 = lshr i64 %z0, 30
  %x1 = xor i64 %z0, %s1
  %z1 = mul i64 %x1, -4658895280553007687
  %s2 = lshr i64 %z1, 27
  %x2 = xor i64 %z1, %s2
  %z2 = mul i64 %x2, -7723592293110705685
  %s3 = lshr i64 %z2, 31
  %z3 = xor i64 %z2, %s3
  ret i64 %z3
}

; Compare two byte slices for equality.
define i1 @ip_bytes_eq(ptr %a, i64 %alen, ptr %b, i64 %blen) {
entry:
  %len_eq = icmp eq i64 %alen, %blen
  br i1 %len_eq, label %loop.cond, label %ret.false

loop.cond:
  %i = phi i64 [ 0, %entry ], [ %i.next, %loop.next ]
  %cmp = icmp ult i64 %i, %alen
  br i1 %cmp, label %loop.body, label %ret.true

loop.body:
  %pa = getelementptr inbounds i8, ptr %a, i64 %i
  %pb = getelementptr inbounds i8, ptr %b, i64 %i
  %ba = load i8, ptr %pa, align 1
  %bb = load i8, ptr %pb, align 1
  %neq = icmp ne i8 %ba, %bb
  br i1 %neq, label %ret.false, label %loop.next

loop.next:
  %i.next = add i64 %i, 1
  br label %loop.cond

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Initialize an %IpInterner with initial power-of-two capacity (min 16).
; Returns IP_OK (0), IP_ERR_OOM (1), or IP_ERR_INVALID_ARG (3).
define i32 @ip_interner_init(ptr %interner, ptr %arena, i32 %init_cap) {
entry:
  %bad1 = icmp eq ptr %interner, null
  %bad2 = icmp eq ptr %arena, null
  %bad = or i1 %bad1, %bad2
  br i1 %bad, label %err.arg, label %setup

setup:
  %lt16 = icmp slt i32 %init_cap, 16
  %cap0 = select i1 %lt16, i32 16, i32 %init_cap
  ; Round up to power of 2
  br label %pow2.loop

pow2.loop:
  %p2 = phi i32 [ 16, %setup ], [ %p2.next, %pow2.step ]
  %ge = icmp sge i32 %p2, %cap0
  br i1 %ge, label %alloc, label %pow2.step

pow2.step:
  %p2.next = shl i32 %p2, 1
  br label %pow2.loop

alloc:
  %bcap64 = zext i32 %p2 to i64
  %bbytes = shl i64 %bcap64, 2
  %buckets = call ptr @ip_arena_alloc(ptr %arena, i64 %bbytes, i64 4)
  %b_null = icmp eq ptr %buckets, null
  br i1 %b_null, label %err.oom, label %init.buckets

init.buckets:
  ; Fill buckets with 0xFF (-1i32)
  call void @llvm.memset.p0.i64(ptr %buckets, i8 -1, i64 %bbytes, i1 false)
  %scap = lshr i32 %p2, 1
  %scap64 = zext i32 %scap to i64
  ; sizeof(%IpSlice) = 16 bytes
  %sbytes = shl i64 %scap64, 4
  %slices = call ptr @ip_arena_calloc(ptr %arena, i64 %sbytes, i64 8)
  %s_null = icmp eq ptr %slices, null
  br i1 %s_null, label %err.oom, label %store.fields

store.fields:
  %f0 = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 0
  store ptr %arena, ptr %f0, align 8
  %f1 = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 1
  store ptr %buckets, ptr %f1, align 8
  %f2 = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 2
  store i32 %p2, ptr %f2, align 4
  %f3 = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 3
  store i32 0, ptr %f3, align 4
  %f4 = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 4
  store ptr %slices, ptr %f4, align 8
  %f5 = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 5
  store i32 %scap, ptr %f5, align 4
  ret i32 0

err.oom:
  ret i32 1

err.arg:
  ret i32 3
}

; Internal helper: double bucket table & slices table when load >= 50%.
; Returns 0 on success, 1 on OOM.
define internal i32 @interner_grow(ptr %interner) {
entry:
  %f_arena = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 0
  %arena = load ptr, ptr %f_arena, align 8
  %f_bcap = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 2
  %old_bcap = load i32, ptr %f_bcap, align 4
  %new_bcap = shl i32 %old_bcap, 1
  %new_bcap64 = zext i32 %new_bcap to i64
  %bbytes = shl i64 %new_bcap64, 2
  %new_buckets = call ptr @ip_arena_alloc(ptr %arena, i64 %bbytes, i64 4)
  %b_null = icmp eq ptr %new_buckets, null
  br i1 %b_null, label %err.oom, label %alloc.slices

alloc.slices:
  call void @llvm.memset.p0.i64(ptr %new_buckets, i8 -1, i64 %bbytes, i1 false)
  %f_slices = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 4
  %old_slices = load ptr, ptr %f_slices, align 8
  %f_scap = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 5
  %old_scap = load i32, ptr %f_scap, align 4
  %new_scap = shl i32 %old_scap, 1
  %new_scap64 = zext i32 %new_scap to i64
  %sbytes = shl i64 %new_scap64, 4
  %new_slices = call ptr @ip_arena_calloc(ptr %arena, i64 %sbytes, i64 8)
  %s_null = icmp eq ptr %new_slices, null
  br i1 %s_null, label %err.oom, label %copy.slices

copy.slices:
  %f_cnt = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 3
  %cnt = load i32, ptr %f_cnt, align 4
  %cnt64 = zext i32 %cnt to i64
  %copy_bytes = shl i64 %cnt64, 4
  call void @llvm.memcpy.p0.p0.i64(ptr %new_slices, ptr %old_slices, i64 %copy_bytes, i1 false)
  %mask = sub i32 %new_bcap, 1
  br label %rehash.cond

rehash.cond:
  %id = phi i32 [ 0, %copy.slices ], [ %id.next, %rehash.inserted ]
  %more = icmp slt i32 %id, %cnt
  br i1 %more, label %rehash.body, label %commit

rehash.body:
  %ps = getelementptr inbounds %IpSlice, ptr %new_slices, i32 %id
  %sp = getelementptr inbounds %IpSlice, ptr %ps, i32 0, i32 0
  %sl = getelementptr inbounds %IpSlice, ptr %ps, i32 0, i32 1
  %sdata = load ptr, ptr %sp, align 8
  %slen = load i64, ptr %sl, align 8
  %h = call i64 @ip_hash_bytes(ptr %sdata, i64 %slen)
  %h32 = trunc i64 %h to i32
  %slot0 = and i32 %h32, %mask
  br label %probe.loop

probe.loop:
  %slot = phi i32 [ %slot0, %rehash.body ], [ %slot.next, %probe.step ]
  %pb = getelementptr inbounds i32, ptr %new_buckets, i32 %slot
  %val = load i32, ptr %pb, align 4
  %empty = icmp eq i32 %val, -1
  br i1 %empty, label %rehash.store, label %probe.step

probe.step:
  %s1 = add i32 %slot, 1
  %slot.next = and i32 %s1, %mask
  br label %probe.loop

rehash.store:
  store i32 %id, ptr %pb, align 4
  br label %rehash.inserted

rehash.inserted:
  %id.next = add i32 %id, 1
  br label %rehash.cond

commit:
  %f_buckets = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 1
  store ptr %new_buckets, ptr %f_buckets, align 8
  store i32 %new_bcap, ptr %f_bcap, align 4
  store ptr %new_slices, ptr %f_slices, align 8
  store i32 %new_scap, ptr %f_scap, align 4
  ret i32 0

err.oom:
  ret i32 1
}

; Lookup byte slice in interner. Returns ID >= 0 or -1 if absent.
define i32 @ip_interner_lookup(ptr %interner, ptr %bytes, i64 %len) {
entry:
  %h = call i64 @ip_hash_bytes(ptr %bytes, i64 %len)
  %f_buckets = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 1
  %buckets = load ptr, ptr %f_buckets, align 8
  %f_bcap = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 2
  %bcap = load i32, ptr %f_bcap, align 4
  %f_slices = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 4
  %slices = load ptr, ptr %f_slices, align 8
  %mask = sub i32 %bcap, 1
  %h32 = trunc i64 %h to i32
  %slot0 = and i32 %h32, %mask
  br label %probe.loop

probe.loop:
  %slot = phi i32 [ %slot0, %entry ], [ %slot.next, %probe.step ]
  %pb = getelementptr inbounds i32, ptr %buckets, i32 %slot
  %id = load i32, ptr %pb, align 4
  %is_empty = icmp eq i32 %id, -1
  br i1 %is_empty, label %not.found, label %check.eq

check.eq:
  %ps = getelementptr inbounds %IpSlice, ptr %slices, i32 %id
  %sp = getelementptr inbounds %IpSlice, ptr %ps, i32 0, i32 0
  %sl = getelementptr inbounds %IpSlice, ptr %ps, i32 0, i32 1
  %sdata = load ptr, ptr %sp, align 8
  %slen = load i64, ptr %sl, align 8
  %eq = call i1 @ip_bytes_eq(ptr %sdata, i64 %slen, ptr %bytes, i64 %len)
  br i1 %eq, label %found, label %probe.step

probe.step:
  %s1 = add i32 %slot, 1
  %slot.next = and i32 %s1, %mask
  br label %probe.loop

found:
  ret i32 %id

not.found:
  ret i32 -1
}

; Intern byte slice into %interner. Returns ID >= 0, or -1 on OOM.
define i32 @ip_interner_intern(ptr %interner, ptr %bytes, i64 %len) {
entry:
  %existing = call i32 @ip_interner_lookup(ptr %interner, ptr %bytes, i64 %len)
  %found = icmp sge i32 %existing, 0
  br i1 %found, label %ret.existing, label %check.load

ret.existing:
  ret i32 %existing

check.load:
  %f_cnt = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 3
  %cnt = load i32, ptr %f_cnt, align 4
  %f_scap = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 5
  %scap = load i32, ptr %f_scap, align 4
  %need_grow = icmp sge i32 %cnt, %scap
  br i1 %need_grow, label %do.grow, label %insert

do.grow:
  %rc = call i32 @interner_grow(ptr %interner)
  %oom = icmp ne i32 %rc, 0
  br i1 %oom, label %ret.err, label %insert

insert:
  %f_arena = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 0
  %arena = load ptr, ptr %f_arena, align 8
  ; Copy bytes + NUL terminator into arena
  %alloc_len = add i64 %len, 1
  %copy = call ptr @ip_arena_alloc(ptr %arena, i64 %alloc_len, i64 1)
  %c_null = icmp eq ptr %copy, null
  br i1 %c_null, label %ret.err, label %do.copy

do.copy:
  %has_bytes = icmp ugt i64 %len, 0
  br i1 %has_bytes, label %memcpy.bytes, label %term.nul

memcpy.bytes:
  call void @llvm.memcpy.p0.p0.i64(ptr %copy, ptr %bytes, i64 %len, i1 false)
  br label %term.nul

term.nul:
  %p_nul = getelementptr inbounds i8, ptr %copy, i64 %len
  store i8 0, ptr %p_nul, align 1
  ; Store slice at index %cnt
  %f_slices = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 4
  %slices = load ptr, ptr %f_slices, align 8
  %ps = getelementptr inbounds %IpSlice, ptr %slices, i32 %cnt
  %sp = getelementptr inbounds %IpSlice, ptr %ps, i32 0, i32 0
  %sl = getelementptr inbounds %IpSlice, ptr %ps, i32 0, i32 1
  store ptr %copy, ptr %sp, align 8
  store i64 %len, ptr %sl, align 8
  ; Insert into bucket table
  %h = call i64 @ip_hash_bytes(ptr %copy, i64 %len)
  %f_buckets = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 1
  %buckets = load ptr, ptr %f_buckets, align 8
  %f_bcap = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 2
  %bcap = load i32, ptr %f_bcap, align 4
  %mask = sub i32 %bcap, 1
  %h32 = trunc i64 %h to i32
  %slot0 = and i32 %h32, %mask
  br label %probe.loop

probe.loop:
  %slot = phi i32 [ %slot0, %term.nul ], [ %slot.next, %probe.step ]
  %pb = getelementptr inbounds i32, ptr %buckets, i32 %slot
  %val = load i32, ptr %pb, align 4
  %empty = icmp eq i32 %val, -1
  br i1 %empty, label %store.bucket, label %probe.step

probe.step:
  %s1 = add i32 %slot, 1
  %slot.next = and i32 %s1, %mask
  br label %probe.loop

store.bucket:
  store i32 %cnt, ptr %pb, align 4
  %cnt.next = add i32 %cnt, 1
  store i32 %cnt.next, ptr %f_cnt, align 4
  ret i32 %cnt

ret.err:
  ret i32 -1
}

; Accessors for interned strings.
define ptr @ip_interner_str_ptr(ptr %interner, i32 %id) {
entry:
  %f_slices = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 4
  %slices = load ptr, ptr %f_slices, align 8
  %ps = getelementptr inbounds %IpSlice, ptr %slices, i32 %id
  %sp = getelementptr inbounds %IpSlice, ptr %ps, i32 0, i32 0
  %p = load ptr, ptr %sp, align 8
  ret ptr %p
}

define i64 @ip_interner_str_len(ptr %interner, i32 %id) {
entry:
  %f_slices = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 4
  %slices = load ptr, ptr %f_slices, align 8
  %ps = getelementptr inbounds %IpSlice, ptr %slices, i32 %id
  %sl = getelementptr inbounds %IpSlice, ptr %ps, i32 0, i32 1
  %len = load i64, ptr %sl, align 8
  ret i64 %len
}

define i32 @ip_interner_count(ptr %interner) {
entry:
  %f_cnt = getelementptr inbounds %IpInterner, ptr %interner, i32 0, i32 3
  %cnt = load i32, ptr %f_cnt, align 4
  ret i32 %cnt
}
