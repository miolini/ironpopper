; ============================================================================
; IronPopper — src/parser/parser.ll
; Pure no_std zero-copy Prolog-subset lexer & parser for Popper input files:
;   - bias.pl  (@ip_parse_bias)
;   - bk.pl    (@ip_parse_bk)
;   - exs.pl   (@ip_parse_exs)
; ============================================================================

%IpSlice = type { ptr, i64 }

%IpInterner = type { ptr, ptr, i32, i32, ptr, i32, i32 }

%IpPredInfo = type {
  i32, i32, i32, i32, i32, i32,
  [8 x i32], [8 x i32],
  i32, i32, ptr,
  ptr, ptr, i32, i32,
  ptr, ptr, ptr, ptr, i32, i32
}

%IpLiteral = type { i32, i32, [8 x i32] }
%IpClause  = type { %IpLiteral, i32, i32, [12 x %IpLiteral] }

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

%IpLexer = type {
  ptr,   ; 0: buf
  i64,   ; 1: len
  i64    ; 2: pos
}

declare i32 @ip_kb_get_or_add_pred(ptr, ptr, i64, i32)
declare ptr @ip_kb_pred_info(ptr, i32)
declare i32 @ip_kb_add_fact(ptr, i32, ptr)
declare i32 @ip_kb_add_bk_rule(ptr, ptr)
declare i32 @ip_kb_add_example(ptr, i1, i32, ptr)
declare i32 @ip_kb_add_asp_con(ptr, i64)
declare i32 @ip_interner_intern(ptr, ptr, i64)
declare ptr @ip_interner_str_ptr(ptr, i32)
declare i64 @ip_interner_str_len(ptr, i32)
declare i1  @ip_bytes_eq(ptr, i64, ptr, i64)

; Constant keyword strings
@.str.head_pred        = private unnamed_addr constant [9 x i8]  c"head_pred"
@.str.body_pred        = private unnamed_addr constant [9 x i8]  c"body_pred"
@.str.type             = private unnamed_addr constant [4 x i8]  c"type"
@.str.direction        = private unnamed_addr constant [9 x i8]  c"direction"
@.str.max_vars         = private unnamed_addr constant [8 x i8]  c"max_vars"
@.str.max_body         = private unnamed_addr constant [8 x i8]  c"max_body"
@.str.max_clauses      = private unnamed_addr constant [11 x i8] c"max_clauses"
@.str.max_rules        = private unnamed_addr constant [9 x i8]  c"max_rules"
@.str.max_literals     = private unnamed_addr constant [12 x i8] c"max_literals"
@.str.non_datalog      = private unnamed_addr constant [11 x i8] c"non_datalog"
@.str.allow_singletons = private unnamed_addr constant [16 x i8] c"allow_singletons"
@.str.functional       = private unnamed_addr constant [10 x i8] c"functional"
@.str.magic_all        = private unnamed_addr constant [15 x i8] c"magic_value_all"
@.str.magic_type       = private unnamed_addr constant [16 x i8] c"magic_value_type"
@.str.magic_val        = private unnamed_addr constant [11 x i8] c"magic_value"
@.str.enable_recursion = private unnamed_addr constant [16 x i8] c"enable_recursion"
@.str.enable_pi        = private unnamed_addr constant [9 x i8]  c"enable_pi"
@.str.unique_type      = private unnamed_addr constant [11 x i8] c"unique_type"
@.str.only_once        = private unnamed_addr constant [9 x i8]  c"only_once"
@.str.in               = private unnamed_addr constant [2 x i8]  c"in"
@.str.out              = private unnamed_addr constant [3 x i8]  c"out"
@.str.pos              = private unnamed_addr constant [3 x i8]  c"pos"
@.str.neg              = private unnamed_addr constant [3 x i8]  c"neg"
@.str.is               = private unnamed_addr constant [2 x i8]  c"is"
@.str.mod              = private unnamed_addr constant [3 x i8]  c"mod"
@.str.findall          = private unnamed_addr constant [7 x i8]  c"findall"
@.str.body_literal     = private unnamed_addr constant [12 x i8] c"body_literal"
@.str.count            = private unnamed_addr constant [5 x i8]  c"count"

; Skip whitespace and comments (% ... \n and /* ... */).
define internal void @lex_skip_ws(ptr %lex) {
entry:
  %p_buf = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 0
  %p_len = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 1
  %p_pos = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  %buf = load ptr, ptr %p_buf, align 8
  %len = load i64, ptr %p_len, align 8
  %pos0 = load i64, ptr %p_pos, align 8
  br label %loop

loop:
  %pos = phi i64 [ %pos0, %entry ], [ %pos.ws, %is.ws ], [ %pos.lc, %line.cmt.done ], [ %pos.bc, %blk.cmt.done ]
  %eof = icmp uge i64 %pos, %len
  br i1 %eof, label %done, label %peek

peek:
  %pc = getelementptr inbounds i8, ptr %buf, i64 %pos
  %c = load i8, ptr %pc, align 1
  %ws1 = icmp eq i8 %c, 32   ; ' '
  %ws2 = icmp eq i8 %c, 9    ; '\t'
  %ws3 = icmp eq i8 %c, 10   ; '\n'
  %ws4 = icmp eq i8 %c, 13   ; '\r'
  %w12 = or i1 %ws1, %ws2
  %w34 = or i1 %ws3, %ws4
  %is_w = or i1 %w12, %w34
  br i1 %is_w, label %is.ws, label %check.pct

is.ws:
  %pos.ws = add i64 %pos, 1
  br label %loop

check.pct:
  %is_pct = icmp eq i8 %c, 37 ; '%'
  br i1 %is_pct, label %line.cmt, label %check.blk

line.cmt:
  %lc_p = phi i64 [ %pos, %check.pct ], [ %lc_next, %line.cmt.step ]
  %lc_eof = icmp uge i64 %lc_p, %len
  br i1 %lc_eof, label %line.cmt.done, label %line.cmt.chk

line.cmt.chk:
  %plc = getelementptr inbounds i8, ptr %buf, i64 %lc_p
  %clc = load i8, ptr %plc, align 1
  %is_nl = icmp eq i8 %clc, 10
  %lc_next = add i64 %lc_p, 1
  br i1 %is_nl, label %line.cmt.done.nl, label %line.cmt.step

line.cmt.step:
  br label %line.cmt

line.cmt.done.nl:
  br label %line.cmt.done

line.cmt.done:
  %pos.lc = phi i64 [ %lc_p, %line.cmt ], [ %lc_next, %line.cmt.done.nl ]
  br label %loop

check.blk:
  %is_slash = icmp eq i8 %c, 47 ; '/'
  %pos1 = add i64 %pos, 1
  %has_next = icmp ult i64 %pos1, %len
  %try_blk = and i1 %is_slash, %has_next
  br i1 %try_blk, label %check.star, label %done

check.star:
  %p1 = getelementptr inbounds i8, ptr %buf, i64 %pos1
  %c1 = load i8, ptr %p1, align 1
  %is_star = icmp eq i8 %c1, 42 ; '*'
  br i1 %is_star, label %blk.cmt.init, label %done

blk.cmt.init:
  %bc0 = add i64 %pos, 2
  br label %blk.cmt

blk.cmt:
  %bc = phi i64 [ %bc0, %blk.cmt.init ], [ %bc.next, %blk.cmt.step ]
  %bc1 = add i64 %bc, 1
  %bc_eof = icmp uge i64 %bc1, %len
  br i1 %bc_eof, label %blk.cmt.eof, label %blk.cmt.chk

blk.cmt.chk:
  %pbc0 = getelementptr inbounds i8, ptr %buf, i64 %bc
  %cbc0 = load i8, ptr %pbc0, align 1
  %pbc1 = getelementptr inbounds i8, ptr %buf, i64 %bc1
  %cbc1 = load i8, ptr %pbc1, align 1
  %s1 = icmp eq i8 %cbc0, 42
  %s2 = icmp eq i8 %cbc1, 47
  %end_blk = and i1 %s1, %s2
  br i1 %end_blk, label %blk.cmt.end, label %blk.cmt.step

blk.cmt.step:
  %bc.next = add i64 %bc, 1
  br label %blk.cmt

blk.cmt.end:
  %bc_after = add i64 %bc, 2
  br label %blk.cmt.done

blk.cmt.eof:
  br label %blk.cmt.done

blk.cmt.done:
  %pos.bc = phi i64 [ %bc_after, %blk.cmt.end ], [ %len, %blk.cmt.eof ]
  br label %loop

done:
  store i64 %pos, ptr %p_pos, align 8
  ret void
}

; Peek current byte after skipping ws, or 0 on EOF.
define internal i8 @lex_peek(ptr %lex) {
entry:
  call void @lex_skip_ws(ptr %lex)
  %p_buf = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 0
  %p_len = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 1
  %p_pos = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  %buf = load ptr, ptr %p_buf, align 8
  %len = load i64, ptr %p_len, align 8
  %pos = load i64, ptr %p_pos, align 8
  %eof = icmp uge i64 %pos, %len
  br i1 %eof, label %ret.eof, label %load.c

load.c:
  %pc = getelementptr inbounds i8, ptr %buf, i64 %pos
  %c = load i8, ptr %pc, align 1
  ret i8 %c

ret.eof:
  ret i8 0
}

; Consume expected single byte %expected. Returns true if matched.
define internal i1 @lex_expect(ptr %lex, i8 %expected) {
entry:
  %c = call i8 @lex_peek(ptr %lex)
  %eq = icmp eq i8 %c, %expected
  br i1 %eq, label %consume, label %fail

consume:
  %p_pos = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  %pos = load i64, ptr %p_pos, align 8
  %pos1 = add i64 %pos, 1
  store i64 %pos1, ptr %p_pos, align 8
  ret i1 true

fail:
  ret i1 false
}

; Check if byte is valid identifier char [a-zA-Z0-9_].
define internal i1 @is_ident_char(i8 %c) {
entry:
  %lo1 = icmp uge i8 %c, 97   ; 'a'
  %hi1 = icmp ule i8 %c, 122  ; 'z'
  %low = and i1 %lo1, %hi1
  %lo2 = icmp uge i8 %c, 65   ; 'A'
  %hi2 = icmp ule i8 %c, 90   ; 'Z'
  %upp = and i1 %lo2, %hi2
  %lo3 = icmp uge i8 %c, 48   ; '0'
  %hi3 = icmp ule i8 %c, 57   ; '9'
  %dig = and i1 %lo3, %hi3
  %und = icmp eq i8 %c, 95    ; '_'
  %a = or i1 %low, %upp
  %b = or i1 %dig, %und
  %res = or i1 %a, %b
  ret i1 %res
}

; Read a term/atom/number/quoted-atom/list slice into %out_slice.
; Returns true if non-empty token read.
define internal i1 @lex_read_term(ptr %lex, ptr %out_slice) {
entry:
  %c0 = call i8 @lex_peek(ptr %lex)
  %eof = icmp eq i8 %c0, 0
  br i1 %eof, label %fail, label %dispatch

dispatch:
  %p_buf = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 0
  %p_len = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 1
  %p_pos = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  %buf = load ptr, ptr %p_buf, align 8
  %len = load i64, ptr %p_len, align 8
  %start = load i64, ptr %p_pos, align 8

  ; Quoted atom '...'
  %is_sq = icmp eq i8 %c0, 39
  br i1 %is_sq, label %read.sq, label %check.list

read.sq:
  %sq0 = add i64 %start, 1
  br label %sq.loop

sq.loop:
  %sqp = phi i64 [ %sq0, %read.sq ], [ %sqp.next, %sq.step ]
  %sq_eof = icmp uge i64 %sqp, %len
  br i1 %sq_eof, label %fail, label %sq.chk

sq.chk:
  %psq = getelementptr inbounds i8, ptr %buf, i64 %sqp
  %csq = load i8, ptr %psq, align 1
  %is_end = icmp eq i8 %csq, 39
  br i1 %is_end, label %sq.done, label %sq.step

sq.step:
  %sqp.next = add i64 %sqp, 1
  br label %sq.loop

sq.done:
  %sq_after = add i64 %sqp, 1
  store i64 %sq_after, ptr %p_pos, align 8
  %sq_ptr = getelementptr inbounds i8, ptr %buf, i64 %sq0
  %sq_len = sub i64 %sqp, %sq0
  %os0 = getelementptr inbounds %IpSlice, ptr %out_slice, i32 0, i32 0
  %os1 = getelementptr inbounds %IpSlice, ptr %out_slice, i32 0, i32 1
  store ptr %sq_ptr, ptr %os0, align 8
  store i64 %sq_len, ptr %os1, align 8
  ret i1 true

check.list:
  %is_lb = icmp eq i8 %c0, 91 ; '['
  br i1 %is_lb, label %read.list, label %check.minus

read.list:
  %lp0 = add i64 %start, 1
  br label %list.loop

list.loop:
  %lp = phi i64 [ %lp0, %read.list ], [ %lp.next, %list.step ]
  %depth = phi i32 [ 1, %read.list ], [ %depth.next, %list.step ]
  %l_eof = icmp uge i64 %lp, %len
  br i1 %l_eof, label %fail, label %list.chk

list.chk:
  %pl = getelementptr inbounds i8, ptr %buf, i64 %lp
  %cl = load i8, ptr %pl, align 1
  %inc = icmp eq i8 %cl, 91
  %dec = icmp eq i8 %cl, 93
  %d1 = add i32 %depth, 1
  %d2 = sub i32 %depth, 1
  %d_tmp = select i1 %inc, i32 %d1, i32 %depth
  %depth.next = select i1 %dec, i32 %d2, i32 %d_tmp
  %lp.next = add i64 %lp, 1
  %done_list = icmp eq i32 %depth.next, 0
  br i1 %done_list, label %list.done, label %list.step

list.step:
  br label %list.loop

list.done:
  store i64 %lp.next, ptr %p_pos, align 8
  %l_ptr = getelementptr inbounds i8, ptr %buf, i64 %start
  %l_len = sub i64 %lp.next, %start
  %ol0 = getelementptr inbounds %IpSlice, ptr %out_slice, i32 0, i32 0
  %ol1 = getelementptr inbounds %IpSlice, ptr %out_slice, i32 0, i32 1
  store ptr %l_ptr, ptr %ol0, align 8
  store i64 %l_len, ptr %ol1, align 8
  ret i1 true

check.minus:
  %is_minus = icmp eq i8 %c0, 45 ; '-'
  %is_id0 = call i1 @is_ident_char(i8 %c0)
  %ok0 = or i1 %is_minus, %is_id0
  br i1 %ok0, label %read.word, label %fail

read.word:
  %wp0 = add i64 %start, 1
  br label %word.loop

word.loop:
  %wp = phi i64 [ %wp0, %read.word ], [ %wp.next, %word.step ]
  %w_eof = icmp uge i64 %wp, %len
  br i1 %w_eof, label %word.done, label %word.chk

word.chk:
  %pw = getelementptr inbounds i8, ptr %buf, i64 %wp
  %cw = load i8, ptr %pw, align 1
  %is_idc = call i1 @is_ident_char(i8 %cw)
  br i1 %is_idc, label %word.step, label %check.dot

check.dot:
  ; Allow '.' inside float only if followed by a digit
  %is_dot = icmp eq i8 %cw, 46
  %wp1 = add i64 %wp, 1
  %has_wp1 = icmp ult i64 %wp1, %len
  %try_dot = and i1 %is_dot, %has_wp1
  br i1 %try_dot, label %check.dot.dig, label %word.done

check.dot.dig:
  %pwd = getelementptr inbounds i8, ptr %buf, i64 %wp1
  %cwd = load i8, ptr %pwd, align 1
  %dlo = icmp uge i8 %cwd, 48
  %dhi = icmp ule i8 %cwd, 57
  %is_d = and i1 %dlo, %dhi
  br i1 %is_d, label %word.step, label %word.done

word.step:
  %wp.next = add i64 %wp, 1
  br label %word.loop

word.done:
  store i64 %wp, ptr %p_pos, align 8
  %w_ptr = getelementptr inbounds i8, ptr %buf, i64 %start
  %w_len = sub i64 %wp, %start
  %ow0 = getelementptr inbounds %IpSlice, ptr %out_slice, i32 0, i32 0
  %ow1 = getelementptr inbounds %IpSlice, ptr %out_slice, i32 0, i32 1
  store ptr %w_ptr, ptr %ow0, align 8
  store i64 %w_len, ptr %ow1, align 8
  ret i1 true

fail:
  ret i1 false
}

; Skip forward until and including a statement-terminating '.' (outside quotes/brackets/parens).
define internal void @lex_skip_to_dot(ptr %lex) {
entry:
  %p_buf = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 0
  %p_len = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 1
  %p_pos = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  %buf = load ptr, ptr %p_buf, align 8
  %len = load i64, ptr %p_len, align 8
  %pos0 = load i64, ptr %p_pos, align 8
  br label %loop

loop:
  %pos = phi i64 [ %pos0, %entry ], [ %pos.next, %step ]
  %pdepth = phi i32 [ 0, %entry ], [ %pdepth.next, %step ]
  %eof = icmp uge i64 %pos, %len
  br i1 %eof, label %done, label %chk

chk:
  %pc = getelementptr inbounds i8, ptr %buf, i64 %pos
  %c = load i8, ptr %pc, align 1
  %is_lp = icmp eq i8 %c, 40
  %is_rp = icmp eq i8 %c, 41
  %is_dot = icmp eq i8 %c, 46
  %d_zero = icmp sle i32 %pdepth, 0
  %stop = and i1 %is_dot, %d_zero
  br i1 %stop, label %found.dot, label %step

step:
  %d1 = add i32 %pdepth, 1
  %d2 = sub i32 %pdepth, 1
  %dt = select i1 %is_lp, i32 %d1, i32 %pdepth
  %pdepth.next = select i1 %is_rp, i32 %d2, i32 %dt
  %pos.next = add i64 %pos, 1
  br label %loop

found.dot:
  %after = add i64 %pos, 1
  br label %done

done:
  %final = phi i64 [ %pos, %loop ], [ %after, %found.dot ]
  store i64 %final, ptr %p_pos, align 8
  ret void
}

; Parse decimal integer from slice.
define internal i32 @slice_to_i32(ptr %data, i64 %len) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i.next, %body ]
  %acc = phi i32 [ 0, %entry ], [ %acc.next, %body ]
  %more = icmp ult i64 %i, %len
  br i1 %more, label %body, label %done

body:
  %p = getelementptr inbounds i8, ptr %data, i64 %i
  %c = load i8, ptr %p, align 1
  %d = sub i8 %c, 48
  %d32 = zext i8 %d to i32
  %a10 = mul i32 %acc, 10
  %acc.next = add i32 %a10, %d32
  %i.next = add i64 %i, 1
  br label %loop

done:
  ret i32 %acc
}

; Read a compound-capable term (atom, number, quoted atom, list, or functor(...))
; into %out_slice. Used for predicate arguments like `w(0,0)`.
define internal i1 @lex_read_arg_term(ptr %lex, ptr %out_slice) {
entry:
  %ok = call i1 @lex_read_term(ptr %lex, ptr %out_slice)
  br i1 %ok, label %chk.lp, label %fail

chk.lp:
  %p_buf = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 0
  %p_len = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 1
  %p_pos = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  %buf = load ptr, ptr %p_buf, align 8
  %len = load i64, ptr %p_len, align 8
  %pos = load i64, ptr %p_pos, align 8
  %in_b = icmp ult i64 %pos, %len
  br i1 %in_b, label %peek.lp, label %ret.ok

peek.lp:
  %pc = getelementptr inbounds i8, ptr %buf, i64 %pos
  %c = load i8, ptr %pc, align 1
  %is_lp = icmp eq i8 %c, 40 ; '(' immediately following functor name
  br i1 %is_lp, label %scan.paren.init, label %ret.ok

scan.paren.init:
  %p0 = add i64 %pos, 1
  br label %scan.paren

scan.paren:
  %sp = phi i64 [ %p0, %scan.paren.init ], [ %sp.next, %scan.paren.step ]
  %depth = phi i32 [ 1, %scan.paren.init ], [ %depth.next, %scan.paren.step ]
  %eof = icmp uge i64 %sp, %len
  br i1 %eof, label %fail, label %scan.chk

scan.chk:
  %psp = getelementptr inbounds i8, ptr %buf, i64 %sp
  %csp = load i8, ptr %psp, align 1
  %inc = icmp eq i8 %csp, 40
  %dec = icmp eq i8 %csp, 41
  %d1 = add i32 %depth, 1
  %d2 = sub i32 %depth, 1
  %dt = select i1 %inc, i32 %d1, i32 %depth
  %depth.next = select i1 %dec, i32 %d2, i32 %dt
  %sp.next = add i64 %sp, 1
  %done_p = icmp eq i32 %depth.next, 0
  br i1 %done_p, label %scan.done, label %scan.paren.step

scan.paren.step:
  br label %scan.paren

scan.done:
  store i64 %sp.next, ptr %p_pos, align 8
  %os0 = getelementptr inbounds %IpSlice, ptr %out_slice, i32 0, i32 0
  %os1 = getelementptr inbounds %IpSlice, ptr %out_slice, i32 0, i32 1
  %sptr = load ptr, ptr %os0, align 8
  %end_ptr = getelementptr inbounds i8, ptr %buf, i64 %sp.next
  %s_int = ptrtoint ptr %sptr to i64
  %e_int = ptrtoint ptr %end_ptr to i64
  %new_len = sub i64 %e_int, %s_int
  store i64 %new_len, ptr %os1, align 8
  ret i1 true

ret.ok:
  ret i1 true

fail:
  ret i1 false
}

; Parse a ground atom `pred(a1, a2, ...)` into %out_pid and %out_args[8], returning arity (>=0) or -1.
define internal i32 @parse_ground_atom(ptr %kb, ptr %lex, ptr %out_pid, ptr %out_args) {
entry:
  %pred_sl = alloca %IpSlice, align 8
  %arg_sl = alloca %IpSlice, align 8
  %nbuf = alloca [4096 x i8], align 1
  %ok_p = call i1 @lex_read_term(ptr %lex, ptr %pred_sl)
  br i1 %ok_p, label %check.lp, label %fail

check.lp:
  %has_lp = call i1 @lex_expect(ptr %lex, i8 40)
  br i1 %has_lp, label %args.loop, label %zero.arity

zero.arity:
  %pp0 = getelementptr inbounds %IpSlice, ptr %pred_sl, i32 0, i32 0
  %pl0 = getelementptr inbounds %IpSlice, ptr %pred_sl, i32 0, i32 1
  %pptr0 = load ptr, ptr %pp0, align 8
  %plen0 = load i64, ptr %pl0, align 8
  %pid0 = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr %pptr0, i64 %plen0, i32 0)
  store i32 %pid0, ptr %out_pid, align 4
  ret i32 0

args.loop:
  %idx = phi i32 [ 0, %check.lp ], [ %idx.next, %more.args ]
  %c_peek = call i8 @lex_peek(ptr %lex)
  %is_rp = icmp eq i8 %c_peek, 41
  br i1 %is_rp, label %close.rp, label %read.arg

read.arg:
  %too_many = icmp sge i32 %idx, 8
  br i1 %too_many, label %fail, label %do.read.arg

do.read.arg:
  %ok_a = call i1 @lex_read_arg_term(ptr %lex, ptr %arg_sl)
  br i1 %ok_a, label %intern.arg, label %fail

intern.arg:
  %ap = getelementptr inbounds %IpSlice, ptr %arg_sl, i32 0, i32 0
  %al = getelementptr inbounds %IpSlice, ptr %arg_sl, i32 0, i32 1
  %aptr = load ptr, ptr %ap, align 8
  %alen = load i64, ptr %al, align 8
  %p_sym = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %can_norm0 = icmp ugt i64 %alen, 2
  %can_norm1 = icmp ule i64 %alen, 4096
  %can_norm = and i1 %can_norm0, %can_norm1
  br i1 %can_norm, label %chk.list.norm, label %intern.raw

chk.list.norm:
  %fc0 = load i8, ptr %aptr, align 1
  %is_lb_n = icmp eq i8 %fc0, 91 ; '['
  br i1 %is_lb_n, label %norm.list, label %intern.raw

norm.list:
  br label %nl.loop

nl.loop:
  %ni = phi i64 [ 0, %norm.list ], [ %ni.next, %nl.step ]
  %no = phi i64 [ 0, %norm.list ], [ %no.next, %nl.step ]
  %nmore = icmp ult i64 %ni, %alen
  br i1 %nmore, label %nl.chk, label %nl.done

nl.chk:
  %np = getelementptr inbounds i8, ptr %aptr, i64 %ni
  %nc = load i8, ptr %np, align 1
  %ws1 = icmp eq i8 %nc, 32
  %ws2 = icmp eq i8 %nc, 9
  %ws3 = icmp eq i8 %nc, 10
  %ws4 = icmp eq i8 %nc, 13
  %w12 = or i1 %ws1, %ws2
  %w34 = or i1 %ws3, %ws4
  %is_ws = or i1 %w12, %w34
  br i1 %is_ws, label %nl.skip, label %nl.copy

nl.copy:
  %nd = getelementptr inbounds [4096 x i8], ptr %nbuf, i64 0, i64 %no
  store i8 %nc, ptr %nd, align 1
  %no1 = add i64 %no, 1
  br label %nl.step

nl.skip:
  br label %nl.step

nl.step:
  %no.next = phi i64 [ %no1, %nl.copy ], [ %no, %nl.skip ]
  %ni.next = add i64 %ni, 1
  br label %nl.loop

nl.done:
  %sid_norm = call i32 @ip_interner_intern(ptr %p_sym, ptr %nbuf, i64 %no)
  br label %intern.done

intern.raw:
  %sid_raw = call i32 @ip_interner_intern(ptr %p_sym, ptr %aptr, i64 %alen)
  br label %intern.done

intern.done:
  %sid = phi i32 [ %sid_norm, %nl.done ], [ %sid_raw, %intern.raw ]
  %bad_s = icmp slt i32 %sid, 0
  br i1 %bad_s, label %fail, label %store.arg

store.arg:
  %dst = getelementptr inbounds i32, ptr %out_args, i32 %idx
  store i32 %sid, ptr %dst, align 4
  %idx.next = add i32 %idx, 1
  %has_comma = call i1 @lex_expect(ptr %lex, i8 44)
  br i1 %has_comma, label %more.args, label %expect.rp

more.args:
  br label %args.loop

expect.rp:
  %ok_rp = call i1 @lex_expect(ptr %lex, i8 41)
  br i1 %ok_rp, label %finish, label %fail

close.rp:
  %ok_rp0 = call i1 @lex_expect(ptr %lex, i8 41)
  br label %finish

finish:
  %arity = phi i32 [ %idx.next, %expect.rp ], [ %idx, %close.rp ]
  %pp = getelementptr inbounds %IpSlice, ptr %pred_sl, i32 0, i32 0
  %pl = getelementptr inbounds %IpSlice, ptr %pred_sl, i32 0, i32 1
  %pptr = load ptr, ptr %pp, align 8
  %plen = load i64, ptr %pl, align 8
  %pid = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr %pptr, i64 %plen, i32 %arity)
  %bad_p = icmp slt i32 %pid, 0
  br i1 %bad_p, label %fail, label %ret.ok

ret.ok:
  store i32 %pid, ptr %out_pid, align 4
  ret i32 %arity

fail:
  ret i32 -1
}

; ============================================================================
; Parse bias.pl into %IpKB. Returns IP_OK (0) or error code.
; ============================================================================
define i32 @ip_parse_bias(ptr %kb, ptr %buf, i64 %len) {
entry:
  %lex = alloca %IpLexer, align 8
  %kw = alloca %IpSlice, align 8
  %s1 = alloca %IpSlice, align 8
  %s2 = alloca %IpSlice, align 8
  %asp_pids = alloca [4 x i32], align 4
  %asp_cvar = alloca [4 x i1], align 1
  %asp_nbl = alloca i32, align 4
  %asp_has_cnt = alloca i1, align 1
  %asp_cnt_k = alloca i32, align 4
  %asp_tok = alloca %IpSlice, align 8
  %asp_a0 = alloca %IpSlice, align 8
  %asp_a1 = alloca %IpSlice, align 8
  %l0 = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 0
  %l1 = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 1
  %l2 = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  store ptr %buf, ptr %l0, align 8
  store i64 %len, ptr %l1, align 8
  store i64 0, ptr %l2, align 8
  br label %stmt.loop

stmt.loop:
  %c = call i8 @lex_peek(ptr %lex)
  %eof = icmp eq i8 %c, 0
  br i1 %eof, label %done, label %read.kw

read.kw:
  ; Parse Clingo ASP integrity constraints (:- ... .)
  %is_colon = icmp eq i8 %c, 58
  br i1 %is_colon, label %parse.asp.con, label %do.kw

parse.asp.con:
  %ac_c1 = call i1 @lex_expect(ptr %lex, i8 58)
  %ac_c2 = call i1 @lex_expect(ptr %lex, i8 45)
  br i1 %ac_c2, label %asp.init, label %skip.stmt

asp.init:
  store i32 0, ptr %asp_nbl, align 4
  store i1 false, ptr %asp_has_cnt, align 1
  store i32 0, ptr %asp_cnt_k, align 4
  br label %asp.loop

asp.loop:
  %ac = call i8 @lex_peek(ptr %lex)
  %ac_eof = icmp eq i8 %ac, 0
  %ac_dot = icmp eq i8 %ac, 46
  %ac_end = or i1 %ac_eof, %ac_dot
  br i1 %ac_end, label %asp.done, label %asp.chk.hash

asp.chk.hash:
  %is_hash = icmp eq i8 %ac, 35 ; '#'
  br i1 %is_hash, label %asp.hash, label %asp.chk.gt

asp.hash:
  %ch1 = call i1 @lex_expect(ptr %lex, i8 35)
  %ok_ht = call i1 @lex_read_term(ptr %lex, ptr %asp_tok)
  br i1 %ok_ht, label %asp.hash.chk, label %asp.loop

asp.hash.chk:
  %htp = load ptr, ptr %asp_tok, align 8
  %p_htl = getelementptr inbounds %IpSlice, ptr %asp_tok, i32 0, i32 1
  %htl = load i64, ptr %p_htl, align 8
  %is_cnt = call i1 @ip_bytes_eq(ptr %htp, i64 %htl, ptr @.str.count, i64 5)
  br i1 %is_cnt, label %asp.set.cnt, label %asp.loop

asp.set.cnt:
  store i1 true, ptr %asp_has_cnt, align 1
  br label %asp.loop

asp.chk.gt:
  %is_gt = icmp eq i8 %ac, 62 ; '>'
  br i1 %is_gt, label %asp.gt, label %asp.chk.ident

asp.gt:
  %cg1 = call i1 @lex_expect(ptr %lex, i8 62)
  %ok_k = call i1 @lex_read_term(ptr %lex, ptr %asp_tok)
  br i1 %ok_k, label %asp.store.k, label %asp.loop

asp.store.k:
  %kp_a = load ptr, ptr %asp_tok, align 8
  %p_kl_a = getelementptr inbounds %IpSlice, ptr %asp_tok, i32 0, i32 1
  %kl_a = load i64, ptr %p_kl_a, align 8
  %kv = call i32 @slice_to_i32(ptr %kp_a, i64 %kl_a)
  store i32 %kv, ptr %asp_cnt_k, align 4
  br label %asp.loop

asp.chk.ident:
  %is_id = call i1 @is_ident_char(i8 %ac)
  br i1 %is_id, label %asp.ident, label %asp.skip1

asp.skip1:
  %p_apos = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  %apos0 = load i64, ptr %p_apos, align 8
  %apos1 = add i64 %apos0, 1
  store i64 %apos1, ptr %p_apos, align 8
  br label %asp.loop

asp.ident:
  %ok_id = call i1 @lex_read_term(ptr %lex, ptr %asp_tok)
  br i1 %ok_id, label %asp.ident.chk, label %asp.skip1

asp.ident.chk:
  %idp = load ptr, ptr %asp_tok, align 8
  %p_idl = getelementptr inbounds %IpSlice, ptr %asp_tok, i32 0, i32 1
  %idl = load i64, ptr %p_idl, align 8
  %is_bl = call i1 @ip_bytes_eq(ptr %idp, i64 %idl, ptr @.str.body_literal, i64 12)
  br i1 %is_bl, label %asp.parse.bl, label %asp.loop

asp.parse.bl:
  %bl_lp = call i1 @lex_expect(ptr %lex, i8 40)
  br i1 %bl_lp, label %asp.bl.a0, label %asp.loop

asp.bl.a0:
  %bl_ok0 = call i1 @lex_read_term(ptr %lex, ptr %asp_a0)
  %bl_cm1 = call i1 @lex_expect(ptr %lex, i8 44)
  %bl_ok1 = call i1 @lex_read_term(ptr %lex, ptr %asp_a1)
  %bl_ok = and i1 %bl_ok0, %bl_ok1
  br i1 %bl_ok, label %asp.bl.rec, label %asp.loop

asp.bl.rec:
  ; Only record concrete lowercase predicate names (skip uppercase vars / '_')
  %a1p = load ptr, ptr %asp_a1, align 8
  %p_a1l = getelementptr inbounds %IpSlice, ptr %asp_a1, i32 0, i32 1
  %a1l = load i64, ptr %p_a1l, align 8
  %a1_empty = icmp eq i64 %a1l, 0
  br i1 %a1_empty, label %asp.loop, label %asp.bl.chklow

asp.bl.chklow:
  %a1c0 = load i8, ptr %a1p, align 1
  %lo_a = icmp uge i8 %a1c0, 97
  %lo_z = icmp ule i8 %a1c0, 122
  %is_low = and i1 %lo_a, %lo_z
  br i1 %is_low, label %asp.bl.store, label %asp.loop

asp.bl.store:
  %cur_nbl = load i32, ptr %asp_nbl, align 4
  %bl_space = icmp slt i32 %cur_nbl, 4
  br i1 %bl_space, label %asp.bl.do, label %asp.loop

asp.bl.do:
  %bl_pid = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr %a1p, i64 %a1l, i32 0)
  %bl_p_ok = icmp sge i32 %bl_pid, 0
  br i1 %bl_p_ok, label %asp.bl.wr, label %asp.loop

asp.bl.wr:
  %p_ap = getelementptr inbounds [4 x i32], ptr %asp_pids, i32 0, i32 %cur_nbl
  store i32 %bl_pid, ptr %p_ap, align 4
  ; Check if ClauseArg (asp_a0) is a variable/wildcard (not a concrete digit 0..9)
  %a0p = load ptr, ptr %asp_a0, align 8
  %a0c0 = load i8, ptr %a0p, align 1
  %d_lo = icmp uge i8 %a0c0, 48
  %d_hi = icmp ule i8 %a0c0, 57
  %is_dig = and i1 %d_lo, %d_hi
  %is_cv = xor i1 %is_dig, true
  %p_cv = getelementptr inbounds [4 x i1], ptr %asp_cvar, i32 0, i32 %cur_nbl
  store i1 %is_cv, ptr %p_cv, align 1
  %nbl1 = add i32 %cur_nbl, 1
  store i32 %nbl1, ptr %asp_nbl, align 4
  br label %asp.loop

asp.done:
  %cd_dot = call i1 @lex_expect(ptr %lex, i8 46)
  %fnbl = load i32, ptr %asp_nbl, align 4
  %fhas_cnt = load i1, ptr %asp_has_cnt, align 1
  %fcnt_k = load i32, ptr %asp_cnt_k, align 4
  br i1 %fhas_cnt, label %asp.emit.cnt, label %asp.chk.pair

asp.emit.cnt:
  %cnt_ok1 = icmp eq i32 %fnbl, 1
  %cnt_ok2 = icmp sge i32 %fcnt_k, 1
  %cnt_ok = and i1 %cnt_ok1, %cnt_ok2
  br i1 %cnt_ok, label %asp.do.cnt, label %stmt.loop

asp.do.cnt:
  %cpid = load i32, ptr %asp_pids, align 4
  %cpinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %cpid)
  %p_coo = getelementptr inbounds %IpPredInfo, ptr %cpinfo, i32 0, i32 20
  store i32 %fcnt_k, ptr %p_coo, align 4
  br label %stmt.loop

asp.chk.pair:
  %is_pair = icmp eq i32 %fnbl, 2
  br i1 %is_pair, label %asp.do.pair, label %asp.chk.single

asp.do.pair:
  %pp1 = load i32, ptr %asp_pids, align 4
  %p_pp2 = getelementptr inbounds [4 x i32], ptr %asp_pids, i32 0, i32 1
  %pp2 = load i32, ptr %p_pp2, align 4
  %pk_k2 = shl i64 2, 48
  %pk_p1 = zext i32 %pp1 to i64
  %pk_p1s = shl i64 %pk_p1, 24
  %pk_p2 = zext i32 %pp2 to i64
  %pk_p2s = shl i64 %pk_p2, 8
  %pk_a = or i64 %pk_k2, %pk_p1s
  %pk_pair = or i64 %pk_a, %pk_p2s
  %rc_ap = call i32 @ip_kb_add_asp_con(ptr %kb, i64 %pk_pair)
  br label %stmt.loop

asp.chk.single:
  %is_sgl = icmp eq i32 %fnbl, 1
  br i1 %is_sgl, label %asp.chk.cv, label %stmt.loop

asp.chk.cv:
  %scv = load i1, ptr %asp_cvar, align 1
  br i1 %scv, label %asp.do.forbid, label %stmt.loop

asp.do.forbid:
  %fpid = load i32, ptr %asp_pids, align 4
  %pk_k1 = shl i64 1, 48
  %pk_fp = zext i32 %fpid to i64
  %pk_fps = shl i64 %pk_fp, 24
  %pk_forb = or i64 %pk_k1, %pk_fps
  %rc_af = call i32 @ip_kb_add_asp_con(ptr %kb, i64 %pk_forb)
  br label %stmt.loop

do.kw:
  %ok_kw = call i1 @lex_read_term(ptr %lex, ptr %kw)
  br i1 %ok_kw, label %dispatch.kw, label %skip.stmt

dispatch.kw:
  %kp = getelementptr inbounds %IpSlice, ptr %kw, i32 0, i32 0
  %kl = getelementptr inbounds %IpSlice, ptr %kw, i32 0, i32 1
  %kptr = load ptr, ptr %kp, align 8
  %klen = load i64, ptr %kl, align 8

  ; head_pred(name, arity).
  %is_hp = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.head_pred, i64 9)
  br i1 %is_hp, label %parse.pred.decl, label %chk.bp

chk.bp:
  %is_bp = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.body_pred, i64 9)
  br i1 %is_bp, label %parse.pred.decl, label %chk.type

parse.pred.decl:
  %is_head_flag = phi i1 [ true, %dispatch.kw ], [ false, %chk.bp ]
  %ok1 = call i1 @lex_expect(ptr %lex, i8 40)
  %ok2 = call i1 @lex_read_term(ptr %lex, ptr %s1)
  %ok3 = call i1 @lex_expect(ptr %lex, i8 44)
  %ok4 = call i1 @lex_read_term(ptr %lex, ptr %s2)
  %ok5 = call i1 @lex_expect(ptr %lex, i8 41)
  %ok6 = call i1 @lex_expect(ptr %lex, i8 46)
  %ok_all = and i1 %ok2, %ok4
  br i1 %ok_all, label %reg.pred, label %skip.stmt

reg.pred:
  %np = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 0
  %nl = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 1
  %nptr = load ptr, ptr %np, align 8
  %nlen = load i64, ptr %nl, align 8
  %ap = getelementptr inbounds %IpSlice, ptr %s2, i32 0, i32 0
  %al = getelementptr inbounds %IpSlice, ptr %s2, i32 0, i32 1
  %aptr = load ptr, ptr %ap, align 8
  %alen = load i64, ptr %al, align 8
  %arity = call i32 @slice_to_i32(ptr %aptr, i64 %alen)
  %pid = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr %nptr, i64 %nlen, i32 %arity)
  %bad_pid = icmp slt i32 %pid, 0
  br i1 %bad_pid, label %stmt.loop, label %mark.pred

mark.pred:
  %pinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %pid)
  br i1 %is_head_flag, label %mark.head, label %mark.body

mark.head:
  %p_ish = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 2
  store i32 1, ptr %p_ish, align 4
  %p_hpid = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 7
  store i32 %pid, ptr %p_hpid, align 4
  %p_har = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 8
  store i32 %arity, ptr %p_har, align 4
  br label %stmt.loop

mark.body:
  %p_isb = getelementptr inbounds %IpPredInfo, ptr %pinfo, i32 0, i32 3
  store i32 1, ptr %p_isb, align 4
  br label %stmt.loop

chk.type:
  %is_ty = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.type, i64 4)
  br i1 %is_ty, label %parse.tuple.meta, label %chk.dir

chk.dir:
  %is_dr = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.direction, i64 9)
  br i1 %is_dr, label %parse.tuple.meta, label %chk.mv

parse.tuple.meta:
  %is_type_meta = phi i1 [ true, %chk.type ], [ false, %chk.dir ]
  %t1 = call i1 @lex_expect(ptr %lex, i8 40)
  %t2 = call i1 @lex_read_term(ptr %lex, ptr %s1)
  %t3 = call i1 @lex_expect(ptr %lex, i8 44)
  %t4 = call i1 @lex_expect(ptr %lex, i8 40)
  %tok = and i1 %t2, %t4
  br i1 %tok, label %meta.init, label %skip.stmt

meta.init:
  %mnp = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 0
  %mnl = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 1
  %mnptr = load ptr, ptr %mnp, align 8
  %mnlen = load i64, ptr %mnl, align 8
  %mpid = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr %mnptr, i64 %mnlen, i32 0)
  %mbad = icmp slt i32 %mpid, 0
  br i1 %mbad, label %skip.stmt, label %meta.loop.init

meta.loop.init:
  %mpinfo = call ptr @ip_kb_pred_info(ptr %kb, i32 %mpid)
  br label %meta.loop

meta.loop:
  %midx = phi i32 [ 0, %meta.loop.init ], [ %midx.next, %meta.more ]
  %mc = call i8 @lex_peek(ptr %lex)
  %m_end = icmp eq i8 %mc, 41
  br i1 %m_end, label %meta.close, label %meta.read

meta.read:
  %mok = call i1 @lex_read_term(ptr %lex, ptr %s2)
  br i1 %mok, label %meta.store, label %skip.stmt

meta.store:
  %m_in_range = icmp slt i32 %midx, 8
  br i1 %m_in_range, label %meta.do.store, label %meta.after.store

meta.do.store:
  %mtp = getelementptr inbounds %IpSlice, ptr %s2, i32 0, i32 0
  %mtl = getelementptr inbounds %IpSlice, ptr %s2, i32 0, i32 1
  %mtptr = load ptr, ptr %mtp, align 8
  %mtlen = load i64, ptr %mtl, align 8
  br i1 %is_type_meta, label %store.type, label %store.dir

store.type:
  %p_tintern = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 3
  %tid = call i32 @ip_interner_intern(ptr %p_tintern, ptr %mtptr, i64 %mtlen)
  %p_aty = getelementptr inbounds %IpPredInfo, ptr %mpinfo, i32 0, i32 6, i32 %midx
  store i32 %tid, ptr %p_aty, align 4
  %p_hty = getelementptr inbounds %IpPredInfo, ptr %mpinfo, i32 0, i32 4
  store i32 1, ptr %p_hty, align 4
  br label %meta.after.store

store.dir:
  %is_in = call i1 @ip_bytes_eq(ptr %mtptr, i64 %mtlen, ptr @.str.in, i64 2)
  %is_out = call i1 @ip_bytes_eq(ptr %mtptr, i64 %mtlen, ptr @.str.out, i64 3)
  %dval0 = select i1 %is_out, i32 2, i32 0
  %dval = select i1 %is_in, i32 1, i32 %dval0
  %p_adr = getelementptr inbounds %IpPredInfo, ptr %mpinfo, i32 0, i32 7, i32 %midx
  store i32 %dval, ptr %p_adr, align 4
  %p_hdr = getelementptr inbounds %IpPredInfo, ptr %mpinfo, i32 0, i32 5
  store i32 1, ptr %p_hdr, align 4
  br label %meta.after.store

meta.after.store:
  %midx.next = add i32 %midx, 1
  %mcomma = call i1 @lex_expect(ptr %lex, i8 44)
  br i1 %mcomma, label %meta.more, label %meta.close

meta.more:
  br label %meta.loop

meta.close:
  %mc1 = call i1 @lex_expect(ptr %lex, i8 41)
  %mc2 = call i1 @lex_expect(ptr %lex, i8 41)
  %mc3 = call i1 @lex_expect(ptr %lex, i8 46)
  br label %stmt.loop

chk.mv:
  %is_mv = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.max_vars, i64 8)
  br i1 %is_mv, label %parse.int.opt, label %chk.mb

chk.mb:
  %is_mb = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.max_body, i64 8)
  br i1 %is_mb, label %parse.int.opt, label %chk.mc

chk.mc:
  %is_mc = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.max_clauses, i64 11)
  br i1 %is_mc, label %parse.int.opt, label %chk.mr

chk.mr:
  %is_mr = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.max_rules, i64 9)
  br i1 %is_mr, label %parse.int.opt, label %chk.ml

chk.ml:
  %is_ml = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.max_literals, i64 12)
  br i1 %is_ml, label %parse.int.opt, label %chk.rec

parse.int.opt:
  %opt_kind = phi i32 [ 0, %chk.mv ], [ 1, %chk.mb ], [ 2, %chk.mc ], [ 2, %chk.mr ], [ 3, %chk.ml ]
  %io1 = call i1 @lex_expect(ptr %lex, i8 40)
  %io2 = call i1 @lex_read_term(ptr %lex, ptr %s1)
  %io3 = call i1 @lex_expect(ptr %lex, i8 41)
  %io4 = call i1 @lex_expect(ptr %lex, i8 46)
  br i1 %io2, label %store.int.opt, label %skip.stmt

store.int.opt:
  %ip = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 0
  %il = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 1
  %iptr = load ptr, ptr %ip, align 8
  %ilen = load i64, ptr %il, align 8
  %ival = call i32 @slice_to_i32(ptr %iptr, i64 %ilen)
  switch i32 %opt_kind, label %stmt.loop [
    i32 0, label %set.mv
    i32 1, label %set.mb
    i32 2, label %set.mc
    i32 3, label %set.ml
  ]

set.mv:
  %p_mv = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 15
  store i32 %ival, ptr %p_mv, align 4
  br label %stmt.loop

set.mb:
  %p_mb = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 16
  store i32 %ival, ptr %p_mb, align 4
  br label %stmt.loop

set.mc:
  %p_mc = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 17
  store i32 %ival, ptr %p_mc, align 4
  br label %stmt.loop

set.ml:
  %p_ml = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 25
  store i32 %ival, ptr %p_ml, align 4
  br label %stmt.loop

chk.rec:
  %is_rec = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.enable_recursion, i64 16)
  br i1 %is_rec, label %set.rec, label %chk.pi

set.rec:
  %p_rec = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 18
  store i32 1, ptr %p_rec, align 4
  %rd = call i1 @lex_expect(ptr %lex, i8 46)
  br label %stmt.loop

chk.pi:
  %is_pi = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.enable_pi, i64 9)
  br i1 %is_pi, label %set.pi, label %chk.ut

set.pi:
  %p_pi = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 19
  store i32 1, ptr %p_pi, align 4
  %pd = call i1 @lex_expect(ptr %lex, i8 46)
  br label %stmt.loop

chk.ut:
  %is_ut = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.unique_type, i64 11)
  br i1 %is_ut, label %parse.ut, label %chk.oo

parse.ut:
  %ut1 = call i1 @lex_expect(ptr %lex, i8 40)
  %ut2 = call i1 @lex_read_term(ptr %lex, ptr %s1)
  %ut3 = call i1 @lex_expect(ptr %lex, i8 41)
  %ut4 = call i1 @lex_expect(ptr %lex, i8 46)
  br i1 %ut2, label %store.ut, label %skip.stmt

store.ut:
  %utp = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 0
  %utl = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 1
  %utptr = load ptr, ptr %utp, align 8
  %utlen = load i64, ptr %utl, align 8
  %p_tin2 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 3
  %utid = call i32 @ip_interner_intern(ptr %p_tin2, ptr %utptr, i64 %utlen)
  %ut_ok1 = icmp sge i32 %utid, 0
  %ut_ok2 = icmp slt i32 %utid, 32
  %ut_ok = and i1 %ut_ok1, %ut_ok2
  br i1 %ut_ok, label %set.ut.bit, label %stmt.loop

set.ut.bit:
  %p_utm = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 20
  %old_utm = load i32, ptr %p_utm, align 4
  %ut_bit = shl i32 1, %utid
  %new_utm = or i32 %old_utm, %ut_bit
  store i32 %new_utm, ptr %p_utm, align 4
  br label %stmt.loop

chk.oo:
  %is_oo = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.only_once, i64 9)
  br i1 %is_oo, label %parse.oo, label %chk.nd

chk.nd:
  %is_nd = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.non_datalog, i64 11)
  br i1 %is_nd, label %set.bflag, label %chk.as

chk.as:
  %is_as = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.allow_singletons, i64 16)
  br i1 %is_as, label %set.bflag, label %chk.fn

chk.fn:
  %is_fn = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.functional, i64 10)
  br i1 %is_fn, label %set.bflag, label %chk.mall

chk.mall:
  %is_mall = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.magic_all, i64 15)
  br i1 %is_mall, label %set.bflag, label %chk.mtype

set.bflag:
  %bf_bit = phi i32 [ 1, %chk.nd ], [ 2, %chk.as ], [ 4, %chk.fn ], [ 8, %chk.mall ]
  %p_bf = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 24
  %old_bf = load i32, ptr %p_bf, align 4
  %new_bf = or i32 %old_bf, %bf_bit
  store i32 %new_bf, ptr %p_bf, align 4
  %bfd = call i1 @lex_expect(ptr %lex, i8 46)
  br label %stmt.loop

chk.mtype:
  %is_mtype = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.magic_type, i64 16)
  br i1 %is_mtype, label %parse.mtype, label %chk.mval

parse.mtype:
  %mt1 = call i1 @lex_expect(ptr %lex, i8 40)
  %mt2 = call i1 @lex_read_term(ptr %lex, ptr %s1)
  %mt3 = call i1 @lex_expect(ptr %lex, i8 41)
  %mt4 = call i1 @lex_expect(ptr %lex, i8 46)
  br i1 %mt2, label %store.mtype, label %skip.stmt

store.mtype:
  %mtp2 = load ptr, ptr %s1, align 8
  %p_mtl2 = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 1
  %mtl2 = load i64, ptr %p_mtl2, align 8
  %p_tin3 = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 3
  %mtid = call i32 @ip_interner_intern(ptr %p_tin3, ptr %mtp2, i64 %mtl2)
  %mt_ok1 = icmp sge i32 %mtid, 0
  %mt_ok2 = icmp slt i32 %mtid, 32
  %mt_ok = and i1 %mt_ok1, %mt_ok2
  br i1 %mt_ok, label %set.mtype, label %stmt.loop

set.mtype:
  %p_mtm = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 29
  %old_mtm = load i32, ptr %p_mtm, align 4
  %mt_bit = shl i32 1, %mtid
  %new_mtm = or i32 %old_mtm, %mt_bit
  store i32 %new_mtm, ptr %p_mtm, align 4
  br label %stmt.loop

chk.mval:
  %is_mval = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.magic_val, i64 11)
  br i1 %is_mval, label %parse.mval, label %skip.stmt

parse.mval:
  %mv1 = call i1 @lex_expect(ptr %lex, i8 40)
  %mv2 = call i1 @lex_read_term(ptr %lex, ptr %s1)
  %mv3 = call i1 @lex_expect(ptr %lex, i8 44)
  %mv4 = call i1 @lex_read_term(ptr %lex, ptr %s2)
  %mv5 = call i1 @lex_expect(ptr %lex, i8 41)
  %mv6 = call i1 @lex_expect(ptr %lex, i8 46)
  %mv_ok = and i1 %mv2, %mv4
  br i1 %mv_ok, label %store.mval, label %skip.stmt

store.mval:
  %mvp1 = load ptr, ptr %s1, align 8
  %p_mvl1 = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 1
  %mvl1 = load i64, ptr %p_mvl1, align 8
  %mv_pid = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr %mvp1, i64 %mvl1, i32 0)
  %mv_pok = icmp sge i32 %mv_pid, 0
  br i1 %mv_pok, label %emit.mval, label %stmt.loop

emit.mval:
  %mvp2 = load ptr, ptr %s2, align 8
  %p_mvl2 = getelementptr inbounds %IpSlice, ptr %s2, i32 0, i32 1
  %mvl2 = load i64, ptr %p_mvl2, align 8
  %mv_arg = call i32 @slice_to_i32(ptr %mvp2, i64 %mvl2)
  %pk_k4 = shl i64 4, 48
  %pk_mp = zext i32 %mv_pid to i64
  %pk_mps = shl i64 %pk_mp, 24
  %pk_ma = zext i32 %mv_arg to i64
  %pk_mas = shl i64 %pk_ma, 8
  %pk_m0 = or i64 %pk_k4, %pk_mps
  %pk_mv = or i64 %pk_m0, %pk_mas
  %rc_mv = call i32 @ip_kb_add_asp_con(ptr %kb, i64 %pk_mv)
  br label %stmt.loop

parse.oo:
  %oo1 = call i1 @lex_expect(ptr %lex, i8 40)
  %oo2 = call i1 @lex_read_term(ptr %lex, ptr %s1)
  %oo3 = call i1 @lex_expect(ptr %lex, i8 41)
  %oo4 = call i1 @lex_expect(ptr %lex, i8 46)
  br i1 %oo2, label %store.oo, label %skip.stmt

store.oo:
  %oop = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 0
  %ool = getelementptr inbounds %IpSlice, ptr %s1, i32 0, i32 1
  %ooptr = load ptr, ptr %oop, align 8
  %oolen = load i64, ptr %ool, align 8
  %oopid = call i32 @ip_kb_get_or_add_pred(ptr %kb, ptr %ooptr, i64 %oolen, i32 0)
  %oo_ok = icmp sge i32 %oopid, 0
  br i1 %oo_ok, label %set.oo, label %stmt.loop

set.oo:
  %oopi = call ptr @ip_kb_pred_info(ptr %kb, i32 %oopid)
  %p_oo = getelementptr inbounds %IpPredInfo, ptr %oopi, i32 0, i32 20
  store i32 1, ptr %p_oo, align 4
  br label %stmt.loop

skip.stmt:
  call void @lex_skip_to_dot(ptr %lex)
  br label %stmt.loop

done:
  ret i32 0
}

; ============================================================================
; Check if a slice looks like a non-ground Prolog pattern (starts with [A-Z_], or contains '|' or '_').
define internal i1 @slice_is_nonground(ptr %data, i64 %len) {
entry:
  %empty = icmp eq i64 %len, 0
  br i1 %empty, label %ret.false, label %chk0

chk0:
  %c0 = load i8, ptr %data, align 1
  %up1 = icmp uge i8 %c0, 65 ; 'A'
  %up2 = icmp ule i8 %c0, 90 ; 'Z'
  %is_up = and i1 %up1, %up2
  %is_u0 = icmp eq i8 %c0, 95 ; '_'
  %bad0 = or i1 %is_up, %is_u0
  br i1 %bad0, label %ret.true, label %scan.loop

scan.loop:
  %i = phi i64 [ 0, %chk0 ], [ %i.next, %scan.step ]
  %more = icmp ult i64 %i, %len
  br i1 %more, label %scan.body, label %ret.false

scan.body:
  %p = getelementptr inbounds i8, ptr %data, i64 %i
  %c = load i8, ptr %p, align 1
  %is_pipe = icmp eq i8 %c, 124 ; '|'
  br i1 %is_pipe, label %ret.true, label %scan.step

scan.step:
  %i.next = add i64 %i, 1
  br label %scan.loop

ret.true:
  ret i1 true

ret.false:
  ret i1 false
}

; Helper: map a term symbol ID into var index 0..15 (for [A-Z]* or _),
; or negative constant -(sym_id + 1) for ground terms (lowercase/digits/lists).
; Returns -2147483648 on error (empty or >16 vars).
define internal i32 @map_rule_var(ptr %kb, i32 %sym_id, ptr %var_syms, ptr %p_nvars) {
entry:
  %p_si = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %sp = call ptr @ip_interner_str_ptr(ptr %p_si, i32 %sym_id)
  %sl = call i64 @ip_interner_str_len(ptr %p_si, i32 %sym_id)
  %empty = icmp eq i64 %sl, 0
  br i1 %empty, label %ret.err, label %chk.up

chk.up:
  %c0 = load i8, ptr %sp, align 1
  %u1 = icmp uge i8 %c0, 65
  %u2 = icmp ule i8 %c0, 90
  %is_up = and i1 %u1, %u2
  %is_und = icmp eq i8 %c0, 95 ; '_'
  %is_var = or i1 %is_up, %is_und
  br i1 %is_var, label %chk.anon, label %ret.const

ret.const:
  %neg_c0 = add i32 %sym_id, 1
  %neg_c = sub i32 0, %neg_c0
  ret i32 %neg_c

chk.anon:
  %is_s1 = icmp eq i64 %sl, 1
  %is_anon = and i1 %is_und, %is_s1
  br i1 %is_anon, label %add.anon, label %search.init

add.anon:
  %nva = load i32, ptr %p_nvars, align 4
  %fulla = icmp sge i32 %nva, 16
  br i1 %fulla, label %ret.err, label %do.add.anon

do.add.anon:
  %pnewa = getelementptr inbounds i32, ptr %var_syms, i32 %nva
  store i32 -1, ptr %pnewa, align 4
  %nva1 = add i32 %nva, 1
  store i32 %nva1, ptr %p_nvars, align 4
  ret i32 %nva

search.init:
  %nv = load i32, ptr %p_nvars, align 4
  br label %loop

loop:
  %i = phi i32 [ 0, %search.init ], [ %i.next, %step ]
  %more = icmp slt i32 %i, %nv
  br i1 %more, label %body, label %add.new

body:
  %pv = getelementptr inbounds i32, ptr %var_syms, i32 %i
  %vs = load i32, ptr %pv, align 4
  %eq = icmp eq i32 %vs, %sym_id
  br i1 %eq, label %ret.found, label %step

ret.found:
  ret i32 %i

step:
  %i.next = add i32 %i, 1
  br label %loop

add.new:
  %full = icmp sge i32 %nv, 16
  br i1 %full, label %ret.err, label %do.add

do.add:
  %pnew = getelementptr inbounds i32, ptr %var_syms, i32 %nv
  store i32 %sym_id, ptr %pnew, align 4
  %nv1 = add i32 %nv, 1
  store i32 %nv1, ptr %p_nvars, align 4
  ret i32 %nv

ret.err:
  ret i32 -2147483648
}

; Parse bk.pl ground facts and pure Horn-clause rules into %IpKB. Returns IP_OK (0) or error code.
; ============================================================================
define i32 @ip_parse_bk(ptr %kb, ptr %buf, i64 %len) {
entry:
  %lex = alloca %IpLexer, align 8
  %pid = alloca i32, align 4
  %args = alloca [8 x i32], align 4
  %bpid = alloca i32, align 4
  %bargs = alloca [8 x i32], align 4
  %rule_cl = alloca %IpClause, align 8
  %var_syms = alloca [16 x i32], align 4
  %nvars = alloca i32, align 4
  %t1_s = alloca %IpSlice, align 8
  %t2_s = alloca %IpSlice, align 8
  %t3_s = alloca %IpSlice, align 8
  %op_s = alloca %IpSlice, align 8
  %l0 = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 0
  %l1 = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 1
  %l2 = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  store ptr %buf, ptr %l0, align 8
  store i64 %len, ptr %l1, align 8
  store i64 0, ptr %l2, align 8
  br label %stmt.loop

stmt.loop:
  %c = call i8 @lex_peek(ptr %lex)
  %eof = icmp eq i8 %c, 0
  br i1 %eof, label %done, label %chk.dir

chk.dir:
  %is_colon = icmp eq i8 %c, 58
  br i1 %is_colon, label %skip.stmt, label %read.fact

read.fact:
  %ar = call i32 @parse_ground_atom(ptr %kb, ptr %lex, ptr %pid, ptr %args)
  %bad = icmp slt i32 %ar, 0
  br i1 %bad, label %skip.stmt, label %chk.dot

chk.dot:
  ; If terminated by '.', it's a ground fact; if followed by ':-', try parsing a Horn rule!
  %has_dot = call i1 @lex_expect(ptr %lex, i8 46)
  br i1 %has_dot, label %add.fact, label %chk.neck

chk.neck:
  %has_col = call i1 @lex_expect(ptr %lex, i8 58)
  br i1 %has_col, label %chk.dash, label %skip.stmt

chk.dash:
  %has_dsh = call i1 @lex_expect(ptr %lex, i8 45)
  br i1 %has_dsh, label %parse.rule.init, label %skip.stmt

parse.rule.init:
  store i32 0, ptr %nvars, align 4
  %hpid_r = load i32, ptr %pid, align 4
  %rh0 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 0, i32 0
  %rh1 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 0, i32 1
  store i32 %hpid_r, ptr %rh0, align 4
  store i32 %ar, ptr %rh1, align 4
  br label %rh.loop

rh.loop:
  %rhk = phi i32 [ 0, %parse.rule.init ], [ %rhk.next, %rh.step ]
  %rhm = icmp slt i32 %rhk, %ar
  br i1 %rhm, label %rh.body, label %rb.init

rh.body:
  %p_ha = getelementptr inbounds [8 x i32], ptr %args, i32 0, i32 %rhk
  %ha_s = load i32, ptr %p_ha, align 4
  %hv = call i32 @map_rule_var(ptr %kb, i32 %ha_s, ptr %var_syms, ptr %nvars)
  %hv_bad = icmp eq i32 %hv, -2147483648
  br i1 %hv_bad, label %skip.stmt, label %rh.step

rh.step:
  %p_rhv = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 0, i32 2, i32 %rhk
  store i32 %hv, ptr %p_rhv, align 4
  %rhk.next = add i32 %rhk, 1
  br label %rh.loop

rb.init:
  br label %rb.loop

rb.loop:
  %bi = phi i32 [ 0, %rb.init ], [ %bi.next, %rb.more ]
  %too_long = icmp sge i32 %bi, 12
  br i1 %too_long, label %skip.stmt, label %rb.read

rb.read:
  %bc0 = call i8 @lex_peek(ptr %lex)
  ; Check cut '!' (33)
  %is_cut = icmp eq i8 %bc0, 33
  br i1 %is_cut, label %rb.cut, label %rb.chk.naf

rb.cut:
  %ccut = call i1 @lex_expect(ptr %lex, i8 33)
  %cut_p0 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 0
  %cut_p1 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 1
  store i32 -1, ptr %cut_p0, align 4
  store i32 0, ptr %cut_p1, align 4
  br label %rb.after.lit

rb.chk.naf:
  ; Check negation-as-failure '\+' (92, 43)
  %is_bsl = icmp eq i8 %bc0, 92
  br i1 %is_bsl, label %rb.naf, label %rb.chk.infix

rb.naf:
  %c_bs = call i1 @lex_expect(ptr %lex, i8 92)
  %c_pl = call i1 @lex_expect(ptr %lex, i8 43)
  br i1 %c_pl, label %rb.read.atom, label %skip.stmt

rb.chk.infix:
  ; Save lexer pos and check if first term is followed by '(' (atom) or infix op (=, \=, <, >, =<, >=, is)
  %save_pos = load i64, ptr %l2, align 8
  %ok_t1 = call i1 @lex_read_term(ptr %lex, ptr %t1_s)
  br i1 %ok_t1, label %rb.peek.op, label %skip.stmt

rb.peek.op:
  %nc_op = call i8 @lex_peek(ptr %lex)
  %is_lp_op = icmp eq i8 %nc_op, 40
  br i1 %is_lp_op, label %rb.chk.findall, label %rb.parse.infix

rb.chk.findall:
  %fap0 = load ptr, ptr %t1_s, align 8
  %p_fal0 = getelementptr inbounds %IpSlice, ptr %t1_s, i32 0, i32 1
  %fal0 = load i64, ptr %p_fal0, align 8
  %is_fa_kw = call i1 @ip_bytes_eq(ptr %fap0, i64 %fal0, ptr @.str.findall, i64 7)
  br i1 %is_fa_kw, label %rb.parse.findall, label %rb.restore.atom

rb.parse.findall:
  %fa_lp = call i1 @lex_expect(ptr %lex, i8 40)
  %fa_ok1 = call i1 @lex_read_term(ptr %lex, ptr %t2_s) ; template var
  %fa_c1 = call i1 @lex_expect(ptr %lex, i8 44)
  %fa_gar = call i32 @parse_ground_atom(ptr %kb, ptr %lex, ptr %bpid, ptr %bargs)
  %fa_c2 = call i1 @lex_expect(ptr %lex, i8 44)
  %fa_ok2 = call i1 @lex_read_term(ptr %lex, ptr %t3_s) ; list var
  %fa_rp = call i1 @lex_expect(ptr %lex, i8 41)
  %fa_g1 = icmp sgt i32 %fa_gar, 0
  %fa_g2 = icmp sle i32 %fa_gar, 6
  %fa_ga = and i1 %fa_g1, %fa_g2
  %fa_t12 = and i1 %fa_ok1, %fa_ok2
  %fa_all = and i1 %fa_ga, %fa_t12
  br i1 %fa_all, label %rb.fa.emit, label %skip.stmt

rb.fa.emit:
  %fa_gpid0 = load i32, ptr %bpid, align 4
  %fa_p1000 = add i32 %fa_gpid0, 1000
  %fa_enc = sub i32 0, %fa_p1000
  %fa_tot_ar = add i32 %fa_gar, 2
  %fa_l0 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 0
  %fa_l1 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 1
  store i32 %fa_enc, ptr %fa_l0, align 4
  store i32 %fa_tot_ar, ptr %fa_l1, align 4
  br label %rb.fa.mloop

rb.fa.mloop:
  %fak = phi i32 [ 0, %rb.fa.emit ], [ %fak.next, %rb.fa.mstep ]
  %fam = icmp slt i32 %fak, %fa_gar
  br i1 %fam, label %rb.fa.mbody, label %rb.fa.tail

rb.fa.mbody:
  %p_fab = getelementptr inbounds [8 x i32], ptr %bargs, i32 0, i32 %fak
  %fab_s = load i32, ptr %p_fab, align 4
  %fab_v = call i32 @map_rule_var(ptr %kb, i32 %fab_s, ptr %var_syms, ptr %nvars)
  %fab_bad = icmp eq i32 %fab_v, -2147483648
  br i1 %fab_bad, label %skip.stmt, label %rb.fa.mstep

rb.fa.mstep:
  %p_fav = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 2, i32 %fak
  store i32 %fab_v, ptr %p_fav, align 4
  %fak.next = add i32 %fak, 1
  br label %rb.fa.mloop

rb.fa.tail:
  %p_si_fa = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %fat2p = load ptr, ptr %t2_s, align 8
  %p_fat2l = getelementptr inbounds %IpSlice, ptr %t2_s, i32 0, i32 1
  %fat2l = load i64, ptr %p_fat2l, align 8
  %fat2_sid = call i32 @ip_interner_intern(ptr %p_si_fa, ptr %fat2p, i64 %fat2l)
  %fa_tv = call i32 @map_rule_var(ptr %kb, i32 %fat2_sid, ptr %var_syms, ptr %nvars)
  %fat3p = load ptr, ptr %t3_s, align 8
  %p_fat3l = getelementptr inbounds %IpSlice, ptr %t3_s, i32 0, i32 1
  %fat3l = load i64, ptr %p_fat3l, align 8
  %fat3_sid = call i32 @ip_interner_intern(ptr %p_si_fa, ptr %fat3p, i64 %fat3l)
  %fa_lv = call i32 @map_rule_var(ptr %kb, i32 %fat3_sid, ptr %var_syms, ptr %nvars)
  %fa_b1 = icmp eq i32 %fa_tv, -2147483648
  %fa_b2 = icmp eq i32 %fa_lv, -2147483648
  %fa_b = or i1 %fa_b1, %fa_b2
  br i1 %fa_b, label %skip.stmt, label %rb.fa.fin

rb.fa.fin:
  %fa_gar1 = add i32 %fa_gar, 1
  %p_ftv = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 2, i32 %fa_gar
  %p_flv = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 2, i32 %fa_gar1
  store i32 %fa_tv, ptr %p_ftv, align 4
  store i32 %fa_lv, ptr %p_flv, align 4
  br label %rb.after.lit

rb.restore.atom:
  store i64 %save_pos, ptr %l2, align 8
  br label %rb.read.atom

rb.parse.infix:
  ; Intern t1
  %t1p = load ptr, ptr %t1_s, align 8
  %p_t1l = getelementptr inbounds %IpSlice, ptr %t1_s, i32 0, i32 1
  %t1l = load i64, ptr %p_t1l, align 8
  %p_si_inf = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  %t1_sid = call i32 @ip_interner_intern(ptr %p_si_inf, ptr %t1p, i64 %t1l)
  %v1_inf = call i32 @map_rule_var(ptr %kb, i32 %t1_sid, ptr %var_syms, ptr %nvars)
  %v1_bad = icmp eq i32 %v1_inf, -2147483648
  br i1 %v1_bad, label %skip.stmt, label %rb.inf.disp

rb.inf.disp:
  %op_eq = icmp eq i8 %nc_op, 61  ; '=' or '=<'
  br i1 %op_eq, label %rb.inf.eq, label %rb.inf.chk.neq

rb.inf.eq:
  %ce1 = call i1 @lex_expect(ptr %lex, i8 61)
  %ce2 = call i1 @lex_expect(ptr %lex, i8 60) ; '=<'
  %eq_pid = select i1 %ce2, i32 -6, i32 -2
  br label %rb.inf.bin.rhs

rb.inf.chk.neq:
  %op_bs = icmp eq i8 %nc_op, 92 ; '\='
  br i1 %op_bs, label %rb.inf.neq, label %rb.inf.chk.lt

rb.inf.neq:
  %cn1 = call i1 @lex_expect(ptr %lex, i8 92)
  %cn2 = call i1 @lex_expect(ptr %lex, i8 61)
  br i1 %cn2, label %rb.inf.neq.ok, label %skip.stmt
rb.inf.neq.ok:
  br label %rb.inf.bin.rhs

rb.inf.chk.lt:
  %op_lt = icmp eq i8 %nc_op, 60 ; '<'
  br i1 %op_lt, label %rb.inf.lt, label %rb.inf.chk.gt
rb.inf.lt:
  %clt1 = call i1 @lex_expect(ptr %lex, i8 60)
  br label %rb.inf.bin.rhs

rb.inf.chk.gt:
  %op_gt = icmp eq i8 %nc_op, 62 ; '>' or '>='
  br i1 %op_gt, label %rb.inf.gt, label %rb.inf.chk.is
rb.inf.gt:
  %cgt1 = call i1 @lex_expect(ptr %lex, i8 62)
  %cgt2 = call i1 @lex_expect(ptr %lex, i8 61)
  %gt_pid = select i1 %cgt2, i32 -7, i32 -5
  br label %rb.inf.bin.rhs

rb.inf.bin.rhs:
  %bin_pid = phi i32 [ %eq_pid, %rb.inf.eq ], [ -3, %rb.inf.neq.ok ], [ -4, %rb.inf.lt ], [ %gt_pid, %rb.inf.gt ]
  %ok_t2b = call i1 @lex_read_term(ptr %lex, ptr %t2_s)
  br i1 %ok_t2b, label %rb.inf.bin.emit, label %skip.stmt

rb.inf.bin.emit:
  %t2bp = load ptr, ptr %t2_s, align 8
  %p_t2bl = getelementptr inbounds %IpSlice, ptr %t2_s, i32 0, i32 1
  %t2bl = load i64, ptr %p_t2bl, align 8
  %t2b_sid = call i32 @ip_interner_intern(ptr %p_si_inf, ptr %t2bp, i64 %t2bl)
  %v2_inf = call i32 @map_rule_var(ptr %kb, i32 %t2b_sid, ptr %var_syms, ptr %nvars)
  %v2_bad = icmp eq i32 %v2_inf, -2147483648
  br i1 %v2_bad, label %skip.stmt, label %rb.inf.bin.st

rb.inf.bin.st:
  %ib0 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 0
  %ib1 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 1
  %iba0 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 2, i32 0
  %iba1 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 2, i32 1
  store i32 %bin_pid, ptr %ib0, align 4
  store i32 2, ptr %ib1, align 4
  store i32 %v1_inf, ptr %iba0, align 4
  store i32 %v2_inf, ptr %iba1, align 4
  br label %rb.after.lit

rb.inf.chk.is:
  %ok_isw = call i1 @lex_read_term(ptr %lex, ptr %op_s)
  br i1 %ok_isw, label %rb.inf.is.cmp, label %skip.stmt

rb.inf.is.cmp:
  %iswp = load ptr, ptr %op_s, align 8
  %p_iswl = getelementptr inbounds %IpSlice, ptr %op_s, i32 0, i32 1
  %iswl = load i64, ptr %p_iswl, align 8
  %is_kw_is = call i1 @ip_bytes_eq(ptr %iswp, i64 %iswl, ptr @.str.is, i64 2)
  br i1 %is_kw_is, label %rb.inf.is.t2, label %skip.stmt

rb.inf.is.t2:
  %ok_t2a = call i1 @lex_read_term(ptr %lex, ptr %t2_s)
  br i1 %ok_t2a, label %rb.inf.is.op, label %skip.stmt

rb.inf.is.op:
  %aop_c = call i8 @lex_peek(ptr %lex)
  %is_ap = icmp eq i8 %aop_c, 43 ; '+'
  br i1 %is_ap, label %rb.is.add, label %rb.is.csub
rb.is.add:
  %ca1 = call i1 @lex_expect(ptr %lex, i8 43)
  br label %rb.is.t3
rb.is.csub:
  %is_asub = icmp eq i8 %aop_c, 45 ; '-'
  br i1 %is_asub, label %rb.is.sub, label %rb.is.cmul
rb.is.sub:
  %cs1 = call i1 @lex_expect(ptr %lex, i8 45)
  br label %rb.is.t3
rb.is.cmul:
  %is_amul = icmp eq i8 %aop_c, 42 ; '*'
  br i1 %is_amul, label %rb.is.mul, label %rb.is.cdiv
rb.is.mul:
  %cm1 = call i1 @lex_expect(ptr %lex, i8 42)
  br label %rb.is.t3
rb.is.cdiv:
  %is_adiv = icmp eq i8 %aop_c, 47 ; '//'
  br i1 %is_adiv, label %rb.is.div, label %rb.is.cmod
rb.is.div:
  %cd1 = call i1 @lex_expect(ptr %lex, i8 47)
  %cd2 = call i1 @lex_expect(ptr %lex, i8 47)
  br label %rb.is.t3
rb.is.cmod:
  %ok_mw = call i1 @lex_read_term(ptr %lex, ptr %op_s)
  br i1 %ok_mw, label %rb.is.mod.chk, label %skip.stmt
rb.is.mod.chk:
  %mwp = load ptr, ptr %op_s, align 8
  %p_mwl = getelementptr inbounds %IpSlice, ptr %op_s, i32 0, i32 1
  %mwl = load i64, ptr %p_mwl, align 8
  %is_kw_mod = call i1 @ip_bytes_eq(ptr %mwp, i64 %mwl, ptr @.str.mod, i64 3)
  br i1 %is_kw_mod, label %rb.is.t3, label %skip.stmt

rb.is.t3:
  %is_pid = phi i32 [ -10, %rb.is.add ], [ -11, %rb.is.sub ], [ -12, %rb.is.mul ], [ -13, %rb.is.div ], [ -14, %rb.is.mod.chk ]
  %ok_t3a = call i1 @lex_read_term(ptr %lex, ptr %t3_s)
  br i1 %ok_t3a, label %rb.is.emit, label %skip.stmt

rb.is.emit:
  %t2ap = load ptr, ptr %t2_s, align 8
  %p_t2al = getelementptr inbounds %IpSlice, ptr %t2_s, i32 0, i32 1
  %t2al = load i64, ptr %p_t2al, align 8
  %t2a_sid = call i32 @ip_interner_intern(ptr %p_si_inf, ptr %t2ap, i64 %t2al)
  %v2_is = call i32 @map_rule_var(ptr %kb, i32 %t2a_sid, ptr %var_syms, ptr %nvars)
  %t3ap = load ptr, ptr %t3_s, align 8
  %p_t3al = getelementptr inbounds %IpSlice, ptr %t3_s, i32 0, i32 1
  %t3al = load i64, ptr %p_t3al, align 8
  %t3a_sid = call i32 @ip_interner_intern(ptr %p_si_inf, ptr %t3ap, i64 %t3al)
  %v3_is = call i32 @map_rule_var(ptr %kb, i32 %t3a_sid, ptr %var_syms, ptr %nvars)
  %is_b1 = icmp eq i32 %v2_is, -2147483648
  %is_b2 = icmp eq i32 %v3_is, -2147483648
  %is_bad = or i1 %is_b1, %is_b2
  br i1 %is_bad, label %skip.stmt, label %rb.is.st

rb.is.st:
  %ia0 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 0
  %ia1 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 1
  %iaa0 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 2, i32 0
  %iaa1 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 2, i32 1
  %iaa2 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 2, i32 2
  store i32 %is_pid, ptr %ia0, align 4
  store i32 3, ptr %ia1, align 4
  store i32 %v1_inf, ptr %iaa0, align 4
  store i32 %v2_is, ptr %iaa1, align 4
  store i32 %v3_is, ptr %iaa2, align 4
  br label %rb.after.lit

rb.read.atom:
  %is_naf_atom = phi i1 [ true, %rb.naf ], [ false, %rb.restore.atom ]
  %bar = call i32 @parse_ground_atom(ptr %kb, ptr %lex, ptr %bpid, ptr %bargs)
  %bar_bad = icmp sle i32 %bar, 0
  br i1 %bar_bad, label %skip.stmt, label %rb.map.init

rb.map.init:
  %bpid_raw = load i32, ptr %bpid, align 4
  %bpid_p100 = add i32 %bpid_raw, 100
  %bpid_neg = sub i32 0, %bpid_p100
  %bpid_v = select i1 %is_naf_atom, i32 %bpid_neg, i32 %bpid_raw
  %bl0 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 0
  %bl1 = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 1
  store i32 %bpid_v, ptr %bl0, align 4
  store i32 %bar, ptr %bl1, align 4
  br label %rb.map.loop

rb.map.loop:
  %bk = phi i32 [ 0, %rb.map.init ], [ %bk.next, %rb.map.step ]
  %bkm = icmp slt i32 %bk, %bar
  br i1 %bkm, label %rb.map.body, label %rb.after.lit

rb.map.body:
  %p_ba = getelementptr inbounds [8 x i32], ptr %bargs, i32 0, i32 %bk
  %ba_s = load i32, ptr %p_ba, align 4
  %bv = call i32 @map_rule_var(ptr %kb, i32 %ba_s, ptr %var_syms, ptr %nvars)
  %bv_bad = icmp eq i32 %bv, -2147483648
  br i1 %bv_bad, label %skip.stmt, label %rb.map.step

rb.map.step:
  %p_rbv = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 3, i32 %bi, i32 2, i32 %bk
  store i32 %bv, ptr %p_rbv, align 4
  %bk.next = add i32 %bk, 1
  br label %rb.map.loop

rb.after.lit:
  %bi.next = add i32 %bi, 1
  %has_cm = call i1 @lex_expect(ptr %lex, i8 44)
  br i1 %has_cm, label %rb.more, label %rb.end

rb.more:
  br label %rb.loop

rb.end:
  %has_rdot = call i1 @lex_expect(ptr %lex, i8 46)
  br i1 %has_rdot, label %rb.commit, label %skip.stmt

rb.commit:
  %p_rnb = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 1
  %p_rnv = getelementptr inbounds %IpClause, ptr %rule_cl, i32 0, i32 2
  %nv_fin = load i32, ptr %nvars, align 4
  store i32 %bi.next, ptr %p_rnb, align 4
  store i32 %nv_fin, ptr %p_rnv, align 4
  %rc_r = call i32 @ip_kb_add_bk_rule(ptr %kb, ptr %rule_cl)
  %ok_r = icmp eq i32 %rc_r, 0
  br i1 %ok_r, label %stmt.loop, label %ret.err.r

ret.err.r:
  ret i32 %rc_r

add.fact:
  ; Skip non-ground Prolog pattern facts like `tail([_|T],T).` or `head([H|_],H).`
  %p_si_bk = getelementptr inbounds %IpKB, ptr %kb, i32 0, i32 1
  br label %ng.loop

ng.loop:
  %ngi = phi i32 [ 0, %add.fact ], [ %ngi.next, %ng.step ]
  %ngm = icmp slt i32 %ngi, %ar
  br i1 %ngm, label %ng.body, label %do.add.fact

ng.body:
  %p_nga = getelementptr inbounds [8 x i32], ptr %args, i32 0, i32 %ngi
  %ng_sid = load i32, ptr %p_nga, align 4
  %ng_sp = call ptr @ip_interner_str_ptr(ptr %p_si_bk, i32 %ng_sid)
  %ng_sl = call i64 @ip_interner_str_len(ptr %p_si_bk, i32 %ng_sid)
  %is_ng = call i1 @slice_is_nonground(ptr %ng_sp, i64 %ng_sl)
  br i1 %is_ng, label %stmt.loop, label %ng.step

ng.step:
  %ngi.next = add i32 %ngi, 1
  br label %ng.loop

do.add.fact:
  %pid_val = load i32, ptr %pid, align 4
  %rc = call i32 @ip_kb_add_fact(ptr %kb, i32 %pid_val, ptr %args)
  %ok = icmp eq i32 %rc, 0
  br i1 %ok, label %stmt.loop, label %ret.err

skip.stmt:
  call void @lex_skip_to_dot(ptr %lex)
  br label %stmt.loop

ret.err:
  ret i32 %rc

done:
  ret i32 0
}

; ============================================================================
; Parse exs.pl (`pos(...)` and `neg(...)`) into %IpKB.
; ============================================================================
define i32 @ip_parse_exs(ptr %kb, ptr %buf, i64 %len) {
entry:
  %lex = alloca %IpLexer, align 8
  %kw = alloca %IpSlice, align 8
  %pid = alloca i32, align 4
  %args = alloca [8 x i32], align 4
  %l0 = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 0
  %l1 = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 1
  %l2 = getelementptr inbounds %IpLexer, ptr %lex, i32 0, i32 2
  store ptr %buf, ptr %l0, align 8
  store i64 %len, ptr %l1, align 8
  store i64 0, ptr %l2, align 8
  br label %stmt.loop

stmt.loop:
  %c = call i8 @lex_peek(ptr %lex)
  %eof = icmp eq i8 %c, 0
  br i1 %eof, label %done, label %read.kw

read.kw:
  %ok_kw = call i1 @lex_read_term(ptr %lex, ptr %kw)
  br i1 %ok_kw, label %chk.pn, label %skip.stmt

chk.pn:
  %kp = getelementptr inbounds %IpSlice, ptr %kw, i32 0, i32 0
  %kl = getelementptr inbounds %IpSlice, ptr %kw, i32 0, i32 1
  %kptr = load ptr, ptr %kp, align 8
  %klen = load i64, ptr %kl, align 8
  %is_pos = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.pos, i64 3)
  br i1 %is_pos, label %parse.inner, label %chk.neg

chk.neg:
  %is_neg = call i1 @ip_bytes_eq(ptr %kptr, i64 %klen, ptr @.str.neg, i64 3)
  br i1 %is_neg, label %parse.inner, label %skip.stmt

parse.inner:
  %pos_flag = phi i1 [ true, %chk.pn ], [ false, %chk.neg ]
  %ok_lp = call i1 @lex_expect(ptr %lex, i8 40)
  br i1 %ok_lp, label %read.atom, label %skip.stmt

read.atom:
  %ar = call i32 @parse_ground_atom(ptr %kb, ptr %lex, ptr %pid, ptr %args)
  %bad = icmp slt i32 %ar, 0
  br i1 %bad, label %skip.stmt, label %close.ex

close.ex:
  %ok_rp = call i1 @lex_expect(ptr %lex, i8 41)
  %ok_dot = call i1 @lex_expect(ptr %lex, i8 46)
  %pid_val = load i32, ptr %pid, align 4
  %rc = call i32 @ip_kb_add_example(ptr %kb, i1 %pos_flag, i32 %pid_val, ptr %args)
  %ok = icmp eq i32 %rc, 0
  br i1 %ok, label %stmt.loop, label %ret.err

skip.stmt:
  call void @lex_skip_to_dot(ptr %lex)
  br label %stmt.loop

ret.err:
  ret i32 %rc

done:
  ret i32 0
}
