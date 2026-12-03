; ============================================================================
; IronPopper — src/core/arena.ll
; Pure no_std bump/region arena allocator with overflow-checked arithmetic.
;
; Exported API:
;   i32  @ip_arena_init(ptr %arena, ptr %base, i64 %cap)
;   ptr  @ip_arena_alloc(ptr %arena, i64 %size, i64 %align)
;   ptr  @ip_arena_calloc(ptr %arena, i64 %size, i64 %align)
;   i64  @ip_arena_save(ptr %arena)
;   void @ip_arena_restore(ptr %arena, i64 %mark)
;   i64  @ip_arena_used(ptr %arena)
;   i64  @ip_arena_remaining(ptr %arena)
;   i32  @ip_version()
; ============================================================================

%IpArena = type {
  ptr,   ; 0: base
  i64,   ; 1: cap
  i64    ; 2: offset
}

declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg)
declare { i64, i1 } @llvm.uadd.with.overflow.i64(i64, i64)

; Returns packed version: 0x0000_0100 (0.1.0)
define i32 @ip_version() {
entry:
  ret i32 256
}

; Initialize an arena over caller-provided [base, base + cap).
; Returns IP_OK (0) or IP_ERR_INVALID_ARG (3).
define i32 @ip_arena_init(ptr %arena, ptr %base, i64 %cap) {
entry:
  %arena_null = icmp eq ptr %arena, null
  %base_null = icmp eq ptr %base, null
  %bad_ptr = or i1 %arena_null, %base_null
  br i1 %bad_ptr, label %err.invalid, label %init

init:
  %p_base = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 0
  store ptr %base, ptr %p_base, align 8
  %p_cap = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 1
  store i64 %cap, ptr %p_cap, align 8
  %p_off = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 2
  store i64 0, ptr %p_off, align 8
  ret i32 0

err.invalid:
  ret i32 3
}

; Bump-allocate %size bytes with power-of-two %align (0 or 1 treated as 1).
; Returns pointer inside arena, or null on OOM / overflow.
define ptr @ip_arena_alloc(ptr %arena, i64 %size, i64 %align) {
entry:
  %arena_null = icmp eq ptr %arena, null
  br i1 %arena_null, label %ret.null, label %check.align

check.align:
  ; Effective align = (align <= 1) ? 1 : align
  %align_le1 = icmp ule i64 %align, 1
  %eff_align = select i1 %align_le1, i64 1, i64 %align
  %align_m1 = sub i64 %eff_align, 1
  ; Verify power of two: (eff_align & (eff_align - 1)) == 0
  %pow2_check = and i64 %eff_align, %align_m1
  %not_pow2 = icmp ne i64 %pow2_check, 0
  br i1 %not_pow2, label %ret.null, label %compute

compute:
  %p_off = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 2
  %cur_off = load i64, ptr %p_off, align 8
  ; aligned_off = (cur_off + align_m1) & ~align_m1  (checked)
  %add_align = call { i64, i1 } @llvm.uadd.with.overflow.i64(i64 %cur_off, i64 %align_m1)
  %ov1 = extractvalue { i64, i1 } %add_align, 1
  br i1 %ov1, label %ret.null, label %mask.align

mask.align:
  %sum_align = extractvalue { i64, i1 } %add_align, 0
  %inv_mask = xor i64 %align_m1, -1
  %aligned_off = and i64 %sum_align, %inv_mask
  ; new_off = aligned_off + size (checked)
  %add_size = call { i64, i1 } @llvm.uadd.with.overflow.i64(i64 %aligned_off, i64 %size)
  %ov2 = extractvalue { i64, i1 } %add_size, 1
  br i1 %ov2, label %ret.null, label %check.cap

check.cap:
  %new_off = extractvalue { i64, i1 } %add_size, 0
  %p_cap = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 1
  %cap = load i64, ptr %p_cap, align 8
  %oom = icmp ugt i64 %new_off, %cap
  br i1 %oom, label %ret.null, label %commit

commit:
  store i64 %new_off, ptr %p_off, align 8
  %p_base = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 0
  %base = load ptr, ptr %p_base, align 8
  %res = getelementptr inbounds i8, ptr %base, i64 %aligned_off
  ret ptr %res

ret.null:
  ret ptr null
}

; Zero-initialized bump allocation.
define ptr @ip_arena_calloc(ptr %arena, i64 %size, i64 %align) {
entry:
  %ptr = call ptr @ip_arena_alloc(ptr %arena, i64 %size, i64 %align)
  %is_null = icmp eq ptr %ptr, null
  br i1 %is_null, label %done, label %zero

zero:
  %is_empty = icmp eq i64 %size, 0
  br i1 %is_empty, label %done, label %do.memset

do.memset:
  call void @llvm.memset.p0.i64(ptr %ptr, i8 0, i64 %size, i1 false)
  br label %done

done:
  ret ptr %ptr
}

; Save current arena offset watermark.
define i64 @ip_arena_save(ptr %arena) {
entry:
  %is_null = icmp eq ptr %arena, null
  br i1 %is_null, label %ret.zero, label %load.off

load.off:
  %p_off = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 2
  %off = load i64, ptr %p_off, align 8
  ret i64 %off

ret.zero:
  ret i64 0
}

; Restore arena offset watermark (clamped to current offset).
define void @ip_arena_restore(ptr %arena, i64 %mark) {
entry:
  %is_null = icmp eq ptr %arena, null
  br i1 %is_null, label %done, label %check

check:
  %p_off = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 2
  %cur = load i64, ptr %p_off, align 8
  %valid = icmp ule i64 %mark, %cur
  br i1 %valid, label %store.mark, label %done

store.mark:
  store i64 %mark, ptr %p_off, align 8
  br label %done

done:
  ret void
}

; Return bytes currently used.
define i64 @ip_arena_used(ptr %arena) {
entry:
  %is_null = icmp eq ptr %arena, null
  br i1 %is_null, label %ret.zero, label %load.off

load.off:
  %p_off = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 2
  %off = load i64, ptr %p_off, align 8
  ret i64 %off

ret.zero:
  ret i64 0
}

; Return bytes remaining.
define i64 @ip_arena_remaining(ptr %arena) {
entry:
  %is_null = icmp eq ptr %arena, null
  br i1 %is_null, label %ret.zero, label %compute

compute:
  %p_cap = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 1
  %cap = load i64, ptr %p_cap, align 8
  %p_off = getelementptr inbounds %IpArena, ptr %arena, i32 0, i32 2
  %off = load i64, ptr %p_off, align 8
  %rem = sub i64 %cap, %off
  ret i64 %rem

ret.zero:
  ret i64 0
}
