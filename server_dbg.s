# ---------------------------------------------------------------------------
# server.s — HTTP/1.1 server in x86-64 assembly, Linux syscalls only.
#
#   build :  as --64 -o server.o server.s && ld -o server server.o
#   run   :  PORT=8080 ./server
#
# Stage 2: real request parsing and routing.
#   GET  /                 -> the page, with a live request counter
#   GET  /api/health       -> JSON: service state, request count
#   POST /api/echo         -> JSON: echoes the request body back, escaped
#   GET  /api/quote?km=N   -> JSON: delivery price in baisa and OMR
#
# No libc, no dynamic linker, no framework: a static ELF, entry point _start,
# every I/O call a raw syscall instruction.
# ---------------------------------------------------------------------------

.set SYS_read,       0
.set SYS_write,      1
.set SYS_close,      3
.set SYS_socket,     41
.set SYS_accept,     43
.set SYS_send,       44
.set SYS_bind,       49
.set SYS_listen,     50
.set SYS_setsockopt, 54
.set SYS_exit,       60

.set AF_INET,        2
.set SOCK_STREAM,    1
.set SOL_SOCKET,     1
.set SO_REUSEADDR,   2
.set MSG_NOSIGNAL,   0x4000
.set PORT,           8099

# ---------------------------------------------------------------------------
.section .rodata

msg_start:
    .ascii "assembly http server (stage 2) — listening\n"
msg_start_end:
.set msg_start_len, msg_start_end - msg_start

msg_fail:
    .ascii "assembly http server — could not bind/listen\n"
msg_fail_end:
.set msg_fail_len, msg_fail_end - msg_fail

clen_pat:
    .ascii "content-length"

hexd:
    .ascii "0123456789abcdef"

s_http11:
    .ascii "HTTP/1.1 "
s_http11_end:
.set s_http11_len, s_http11_end - s_http11

s_200:  .asciz "200 OK"
s_400:  .asciz "400 Bad Request"
s_404:  .asciz "404 Not Found"
s_405:  .asciz "405 Method Not Allowed"

s_ct_html: .asciz "text/html; charset=utf-8"
s_ct_json: .asciz "application/json; charset=utf-8"

s_hdr_mid:
    .ascii "\r\nContent-Type: "
s_hdr_mid_end:
.set s_hdr_mid_len, s_hdr_mid_end - s_hdr_mid

s_hdr_tail:
    .ascii "\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: "
s_hdr_tail_end:
.set s_hdr_tail_len, s_hdr_tail_end - s_hdr_tail

s_crlfcrlf:
    .ascii "\r\n\r\n"
s_crlf:
    .ascii "\r\n"

# ---- page -----------------------------------------------------------------
page_pre:
    .ascii "<!doctype html><html lang='ar' dir='rtl'><head><meta charset='utf-8'>"
    .ascii "<meta name='viewport' content='width=device-width,initial-scale=1'>"
    .ascii "<title>Assembly HTTP Server</title><style>"
    .ascii "*{box-sizing:border-box}"
    .ascii "body{margin:0;background:#0b0b0c;color:#f4f4f5;font-family:system-ui,-apple-system,'Segoe UI',Tahoma,Arial,sans-serif;line-height:1.65}"
    .ascii ".w{max-width:520px;margin:0 auto;padding:26px 18px 40px}"
    .ascii ".tag{display:inline-block;font-size:11.5px;font-weight:800;letter-spacing:.4px;color:#111;background:#f5b301;border-radius:7px;padding:3px 9px}"
    .ascii "h1{font-size:21px;margin:14px 0 6px;line-height:1.5}"
    .ascii "p{color:#a1a1aa;font-size:13.5px;margin:0}"
    .ascii ".card{margin-top:18px;background:#161617;border:1px solid #27272a;border-radius:16px;padding:16px;text-align:center}"
    .ascii ".l{color:#a1a1aa;font-size:12px;font-weight:700}"
    .ascii ".n{font-size:44px;font-weight:900;color:#f5b301;line-height:1.2;font-variant-numeric:tabular-nums}"
    .ascii "ul{margin:16px 0 0;padding-inline-start:18px;color:#d4d4d8;font-size:13px}"
    .ascii "li{margin:6px 0}"
    .ascii "code{background:#1c1c1e;border:1px solid #27272a;border-radius:6px;padding:1px 5px;font-size:12px;direction:ltr;display:inline-block}"
    .ascii ".f{margin-top:22px;color:#71717a;font-size:11.5px;text-align:center}"
    .ascii "</style></head><body><div class='w'>"
    .ascii "<span class='tag'>x86-64 · LINUX · SYSCALLS</span>"
    .ascii "<h1>سيرفر HTTP مكتوب بلغة Assembly</h1>"
    .ascii "<p>الصفحة دي جايه من باينري واحد: مفيش Python، مفيش مكتبة، ومفيش إطار عمل — نداءات نظام لينكس مباشرة.</p>"
    .ascii "<div class='card'><div class='l'>الطلب رقم</div><div class='n'>"
page_pre_end:
.set page_pre_len, page_pre_end - page_pre

page_post:
    .ascii "</div><div class='l'>لينكس · باينري ثابت</div></div>"
    .ascii "<ul>"
    .ascii "<li>السيرفر بيقرأ سطر الطلب والهيدرز، وبيقرأ <code>Content-Length</code> في POST</li>"
    .ascii "<li>مسارات: <code>/</code> · <code>/api/health</code> · <code>/api/echo</code> · <code>/api/quote?km=12</code></li>"
    .ascii "<li>ردود JSON مكتوبة بالـassembly، مع escaping و<code>Content-Length</code> صح</li>"
    .ascii "<li>مفيش libc — <code>ld</code> ربط الملف لوحده</li>"
    .ascii "</ul>"
    .ascii "<div class='f'>GO2U · إثبات Assembly</div>"
    .ascii "</div></body></html>"
page_post_end:
.set page_post_len, page_post_end - page_post

# ---- JSON fragments -------------------------------------------------------
j_health_a:
    .ascii "{\"ok\":true,\"service\":\"go2u-asm-proof\",\"runtime\":\"x86-64 assembly, no libc\",\"requests\":"
j_health_a_end:
.set j_health_a_len, j_health_a_end - j_health_a

j_health_b:
    .ascii ",\"routes\":[\"/\",\"/api/health\",\"/api/echo\",\"/api/quote\"],\"syscalls\":[\"socket\",\"bind\",\"listen\",\"accept\",\"read\",\"send\",\"close\"]}"
j_health_b_end:
.set j_health_b_len, j_health_b_end - j_health_b

j_echo_a:
    .ascii "{\"ok\":true,\"method\":\""
j_echo_a_end:
.set j_echo_a_len, j_echo_a_end - j_echo_a

j_echo_b:
    .ascii "\",\"path\":\"/api/echo\",\"received_bytes\":"
j_echo_b_end:
.set j_echo_b_len, j_echo_b_end - j_echo_b

j_echo_c:
    .ascii ",\"body\":\""
j_echo_c_end:
.set j_echo_c_len, j_echo_c_end - j_echo_c

j_echo_d:
    .ascii "\"}"
j_echo_d_end:
.set j_echo_d_len, j_echo_d_end - j_echo_d

j_quote_a:
    .ascii "{\"ok\":true,\"km\":"
j_quote_a_end:
.set j_quote_a_len, j_quote_a_end - j_quote_a

j_quote_b:
    .ascii ",\"first_block_km\":5,\"first_block_baisa\":600,\"extra_block_baisa\":400,\"blocks\":"
j_quote_b_end:
.set j_quote_b_len, j_quote_b_end - j_quote_b

j_quote_c:
    .ascii ",\"total_baisa\":"
j_quote_c_end:
.set j_quote_c_len, j_quote_c_end - j_quote_c

j_quote_d:
    .ascii ",\"total_omr\":\""
j_quote_d_end:
.set j_quote_d_len, j_quote_d_end - j_quote_d

j_quote_e:
    .ascii "\"}"
j_quote_e_end:
.set j_quote_e_len, j_quote_e_end - j_quote_e

j_err_a:
    .ascii "{\"ok\":false,\"error\":\""
j_err_a_end:
.set j_err_a_len, j_err_a_end - j_err_a

j_err_b:
    .ascii "\"}"
j_err_b_end:
.set j_err_b_len, j_err_b_end - j_err_b

e_not_found: .asciz "not found"
e_use_post:  .asciz "use POST with a body"
e_bad_km:    .asciz "km must be a whole number between 1 and 100000"

# ---------------------------------------------------------------------------
.section .data
.align 4
sockaddr:
    .word AF_INET
    .word 0
    .long 0
    .zero 8

one:
    .long 1

.align 8
counter:    .quad 0
lfd:        .quad 0
st_ptr:     .quad 0
ct_ptr:     .quad 0
clen:       .quad 0
orders_len:   .quad 0
orders_count: .quad 0
rec_ptr:      .quad 0
rec_len:      .quad 0
body_ptr:     .quad 0
body_len:     .quad 0
v_from:       .quad 0
v_from_len:   .quad 0
v_to:         .quad 0
v_to_len:     .quad 0
v_payer:      .quad 0
v_payer_len:  .quad 0
v_note:       .quad 0
v_note_len:   .quad 0
v_km:         .quad 0
v_baisa:      .quad 0
v_id:         .quad 0

# ---------------------------------------------------------------------------
.section .bss
.align 16
reqbuf:     .skip 16384
bodybuf:    .skip 32768
outbuf:     .skip 2048
numbuf:     .skip 64
orders_buf: .skip 65536
fptr:       .skip 64
flen:       .skip 64
rec_tmp:    .skip 2048

# ---------------------------------------------------------------------------
.section .text
.global _start

# strlen: rdi -> rax
strlen:
    xor     %rax, %rax
1:  cmpb    $0, (%rdi,%rax)
    je      2f
    inc     %rax
    jmp     1b
2:  ret

# app_str: rdi = dest cursor, rsi = NUL string. rdi advances.
app_str:
1:  movb    (%rsi), %al
    test    %al, %al
    je      2f
    movb    %al, (%rdi)
    inc     %rsi
    inc     %rdi
    jmp     1b
2:  ret

# app_num: rdi = dest cursor, rax = value. rdi advances.
app_num:
    lea     numbuf+32(%rip), %rsi
    mov     $10, %r8
    xor     %rcx, %rcx
1:  xor     %rdx, %rdx
    div     %r8
    add     $48, %dl
    dec     %rsi
    mov     %dl, (%rsi)
    inc     %rcx
    test    %rax, %rax
    jnz     1b
    rep     movsb
    ret

# app_num3: rdi = dest cursor, rax = 0..999, zero padded to 3 digits.
app_num3:
    mov     $10, %r8
    mov     $3, %rcx
    lea     numbuf+8(%rip), %rsi
1:  xor     %rdx, %rdx
    div     %r8
    add     $48, %dl
    dec     %rsi
    mov     %dl, (%rsi)
    dec     %rcx
    jnz     1b
    mov     $3, %rcx
    rep     movsb
    ret

# json_esc: rdi = dest, rsi = src, rdx = len. rdi advances.
json_esc:
    xor     %r8, %r8
1:  cmp     %rdx, %r8
    jae     9f
    movzbl  (%rsi,%r8), %eax
    inc     %r8
    cmp     $34, %al
    je      .esc_q
    cmp     $92, %al
    je      .esc_bs
    cmp     $10, %al
    je      .esc_n
    cmp     $13, %al
    je      .esc_r
    cmp     $9, %al
    je      .esc_t
    cmp     $32, %al
    jb      .esc_u
    movb    %al, (%rdi)
    inc     %rdi
    jmp     1b
.esc_q:
    movb    $92, (%rdi)
    movb    $34, 1(%rdi)
    add     $2, %rdi
    jmp     1b
.esc_bs:
    movb    $92, (%rdi)
    movb    $92, 1(%rdi)
    add     $2, %rdi
    jmp     1b
.esc_n:
    movb    $92, (%rdi)
    movb    $110, 1(%rdi)
    add     $2, %rdi
    jmp     1b
.esc_r:
    movb    $92, (%rdi)
    movb    $114, 1(%rdi)
    add     $2, %rdi
    jmp     1b
.esc_t:
    movb    $92, (%rdi)
    movb    $116, 1(%rdi)
    add     $2, %rdi
    jmp     1b
.esc_u:
    mov     %eax, %r10d
    shr     $4, %r10d
    and     $15, %r10d
    mov     %eax, %r11d
    and     $15, %r11d
    lea     hexd(%rip), %r9
    movzbl  (%r9,%r10), %r10d
    movzbl  (%r9,%r11), %r11d
    movb    $92, (%rdi)
    movb    $117, 1(%rdi)
    movb    $48, 2(%rdi)
    movb    $48, 3(%rdi)
    movb    %r10b, 4(%rdi)
    movb    %r11b, 5(%rdi)
    add     $6, %rdi
    jmp     1b
9:  ret

# streq: rdi = a (NUL), rsi = b (NUL) -> rax = 1 if equal
streq:
1:  movzbl  (%rdi), %eax
    movzbl  (%rsi), %ecx
    cmp     %ecx, %eax
    jne     2f
    test    %eax, %eax
    je      3f
    inc     %rdi
    inc     %rsi
    jmp     1b
2:  xor     %rax, %rax
    ret
3:  mov     $1, %rax
    ret

# atoi_span: rsi = ptr, rdx = len -> rax = value, rcx = 1 ok / 0 invalid
atoi_span:
    xor     %rax, %rax
    xor     %r8, %r8
    test    %rdx, %rdx
    jz      .ai_bad
1:  cmp     %rdx, %r8
    jae     .ai_ok
    movzbl  (%rsi,%r8), %ecx
    sub     $48, %ecx
    cmp     $9, %ecx
    ja      .ai_bad
    imul    $10, %rax, %rax
    add     %rcx, %rax
    inc     %r8
    jmp     1b
.ai_ok:
    mov     $1, %rcx
    ret
.ai_bad:
    xor     %rcx, %rcx
    ret

# find_hend: rsi = buf, rdx = len -> rax = offset just past CRLFCRLF, or -1
find_hend:
    xor     %rcx, %rcx
    sub     $3, %rdx
    js      .fh_none
1:  cmp     %rdx, %rcx
    jae     .fh_none
    cmpb    $13, (%rsi,%rcx)
    jne     2f
    cmpb    $10, 1(%rsi,%rcx)
    jne     2f
    cmpb    $13, 2(%rsi,%rcx)
    jne     2f
    cmpb    $10, 3(%rsi,%rcx)
    jne     2f
    lea     4(%rcx), %rax
    ret
2:  inc     %rcx
    jmp     1b
.fh_none:
    mov     $-1, %rax
    ret

# find_clen: rdi = header bytes, rdx = len -> rax = value or -1
find_clen:
    xor     %rcx, %rcx
    mov     %rdx, %r9
    sub     $15, %r9
    js      .fc_none
1:  cmp     %r9, %rcx
    ja      .fc_none
    lea     (%rdi,%rcx), %r10
    xor     %r8, %r8
    lea     clen_pat(%rip), %r11
2:  movzbl  (%r10,%r8), %eax
    or      $0x20, %eax
    movzbl  (%r11,%r8), %edx
    cmp     %edx, %eax
    jne     3f
    inc     %r8
    cmp     $14, %r8
    jb      2b
    lea     14(%r10), %r10
4:  movzbl  (%r10), %eax
    cmp     $58, %eax
    je      5f
    cmp     $32, %eax
    jne     .fc_none
    inc     %r10
    jmp     4b
5:  inc     %r10
6:  movzbl  (%r10), %eax
    cmp     $32, %eax
    jne     7f
    inc     %r10
    jmp     6b
7:  xor     %rax, %rax
8:  movzbl  (%r10), %edx
    sub     $48, %edx
    cmp     $9, %edx
    ja      9f
    imul    $10, %rax, %rax
    add     %rdx, %rax
    inc     %r10
    jmp     8b
9:  ret
3:  inc     %rcx
    jmp     1b
.fc_none:
    mov     $-1, %rax
    ret


# count_lines: rsi = buf, rdx = len -> rax = newline count
count_lines:
    xor     %rax, %rax
    xor     %rcx, %rcx
1:  cmp     %rdx, %rcx
    jae     2f
    cmpb    $10, (%rsi,%rcx)
    jne     3f
    inc     %rax
3:  inc     %rcx
    jmp     1b
2:  ret

# load_orders: read the store file into orders_buf, set orders_len / orders_count
load_orders:
    mov     $2, %rax                    # open
    lea     data_file(%rip), %rdi
    xor     %rsi, %rsi
    xor     %rdx, %rdx
    syscall
    test    %rax, %rax
    js      .lo_none
    mov     %rax, %rbx
    xor     %r12, %r12
1:  xor     %rax, %rax                  # read
    mov     %rbx, %rdi
    lea     orders_buf(%rip), %rsi
    add     %r12, %rsi
    mov     $65536, %rdx
    sub     %r12, %rdx
    syscall
    test    %rax, %rax
    jle     2f
    add     %rax, %r12
    cmp     $60000, %r12
    jb      1b
2:  mov     $3, %rax                    # close
    mov     %rbx, %rdi
    syscall
.lo_none:
    mov     %r12, orders_len(%rip)
    lea     orders_buf(%rip), %rsi
    mov     %r12, %rdx
    call    count_lines
    mov     %rax, orders_count(%rip)
    ret

# append_record: rsi = record, rdx = length. Writes to the file and to memory.
append_record:
    mov     %rsi, rec_ptr(%rip)
    mov     %rdx, rec_len(%rip)
    mov     $2, %rax                    # open O_WRONLY|O_CREAT|O_APPEND
    lea     data_file(%rip), %rdi
    mov     $0x441, %rsi
    mov     $0644, %rdx
    syscall
    test    %rax, %rax
    js      .ar_mem
    mov     %rax, %rbx
    mov     $1, %rax                    # write
    mov     %rbx, %rdi
    mov     rec_ptr(%rip), %rsi
    mov     rec_len(%rip), %rdx
    syscall
    mov     $3, %rax                    # close
    mov     %rbx, %rdi
    syscall
.ar_mem:
    mov     orders_len(%rip), %rax
    lea     orders_buf(%rip), %rdi
    add     %rax, %rdi
    mov     rec_ptr(%rip), %rsi
    mov     rec_len(%rip), %rcx
    rep     movsb
    mov     orders_len(%rip), %rax
    add     rec_len(%rip), %rax
    mov     %rax, orders_len(%rip)
    mov     orders_count(%rip), %rax
    inc     %rax
    mov     %rax, orders_count(%rip)
    ret

# json_field: rdi = body, rdx = len, rsi = key -> rax = value ptr, rcx = len, r8 = 1 if quoted
json_field:
    mov     %rdx, %r9
    xor     %rcx, %rcx
1:  cmp     %r9, %rcx
    jae     .jf_none
    cmpb    $34, (%rdi,%rcx)
    jne     2f
    lea     1(%rdi,%rcx), %r10
    mov     %rsi, %r11
3:  movzbl  (%r11), %eax
    test    %al, %al
    jz      4f
    cmpb    %al, (%r10)
    jne     2f
    inc     %r10
    inc     %r11
    jmp     3b
4:  cmpb    $34, (%r10)
    jne     2f
    lea     1(%r10), %r10
5:  movzbl  (%r10), %eax
    cmp     $58, %al
    je      6f
    cmp     $32, %al
    je      7f
    cmp     $9, %al
    je      7f
    jmp     2f
7:  inc     %r10
    jmp     5b
6:  inc     %r10
8:  movzbl  (%r10), %eax
    cmp     $32, %al
    jne     9f
    inc     %r10
    jmp     8b
9:  cmp     $34, %al
    je      .jf_str
    mov     %r10, %rax
    xor     %rcx, %rcx
10: movzbl  (%r10,%rcx), %eax
    cmp     $44, %al
    je      .jf_numdone
    cmp     $125, %al
    je      .jf_numdone
    cmp     $32, %al
    je      .jf_numdone
    test    %al, %al
    jz      .jf_numdone
    inc     %rcx
    jmp     10b
.jf_numdone:
    xor     %r8, %r8
    ret
.jf_str:
    inc     %r10
    mov     %r10, %rax
    xor     %rcx, %rcx
11: movzbl  (%r10,%rcx), %eax
    cmp     $34, %al
    je      .jf_strdone
    test    %al, %al
    jz      .jf_strdone
    inc     %rcx
    jmp     11b
.jf_strdone:
    mov     $1, %r8
    ret
2:  inc     %rcx
    jmp     1b
.jf_none:
    xor     %rax, %rax
    xor     %rcx, %rcx
    xor     %r8, %r8
    ret

# price_for_km: rax = km -> rax = baisa, rcx = extra blocks
price_for_km:
    mov     %rax, %r10
    xor     %rcx, %rcx
    cmp     $5, %r10
    jbe     1f
    mov     %r10, %rax
    sub     $5, %rax
    add     $4, %rax
    xor     %rdx, %rdx
    mov     $5, %r8
    div     %r8
    mov     %rax, %rcx
1:  mov     %rcx, %rax
    imul    $400, %rax, %rax
    add     $600, %rax
    ret

# copy_san: rdi = dest cursor, rsi = src, rdx = len. Replaces '|' and newlines with a space.
copy_san:
1:  test    %rdx, %rdx
    jz      2f
    movzbl  (%rsi), %eax
    cmp     $124, %al
    jne     3f
    mov     $32, %al
3:  cmp     $10, %al
    jne     4f
    mov     $32, %al
4:  cmp     $13, %al
    jne     5f
    mov     $32, %al
5:  movb    %al, (%rdi)
    inc     %rdi
    inc     %rsi
    dec     %rdx
    jmp     1b
2:  ret

# next_field: rbx = cursor, rbp = end -> rax = ptr, rdx = len, rbx advanced
next_field:
    mov     %rbx, %rax
    xor     %rdx, %rdx
1:  cmp     %rbp, %rbx
    jae     2f
    movzbl  (%rbx), %ecx
    cmp     $124, %cl
    je      2f
    cmp     $10, %cl
    je      2f
    inc     %rbx
    inc     %rdx
    jmp     1b
2:  cmp     %rbp, %rbx
    jae     3f
    cmpb    $10, (%rbx)
    je      3f
    inc     %rbx
3:  ret

# emit_order_json: rdi = cursor, rsi = record, rdx = len -> rdi advanced
emit_order_json:
    push    %rbx
    push    %rbp
    push    %r12
    push    %r13
    mov     %rsi, %rbx
    lea     (%rsi,%rdx), %rbp
    lea     fptr(%rip), %r12
    lea     flen(%rip), %r13
    push    %r14
    xor     %r14, %r14
1:  cmp     $7, %r14
    jae     2f
    call    next_field
    mov     %rax, (%r12,%r14,8)
    mov     %rdx, (%r13,%r14,8)
    inc     %r14
    jmp     1b
2:
    # id
    lea     j_id(%rip), %rsi
    call    app_str
    mov     0(%r12), %rsi
    mov     0(%r13), %rcx
    rep     movsb
    # from
    lea     j_from(%rip), %rsi
    call    app_str
    mov     8(%r12), %rsi
    mov     8(%r13), %rdx
    call    json_esc
    # to
    lea     j_to(%rip), %rsi
    call    app_str
    mov     16(%r12), %rsi
    mov     16(%r13), %rdx
    call    json_esc
    # km
    lea     j_km(%rip), %rsi
    call    app_str
    mov     24(%r12), %rsi
    mov     24(%r13), %rcx
    rep     movsb
    # total_baisa
    lea     j_tb(%rip), %rsi
    call    app_str
    mov     32(%r12), %rsi
    mov     32(%r13), %rcx
    rep     movsb
    # total_omr from the same baisa field
    mov     32(%r12), %rsi
    mov     32(%r13), %rdx
    call    atoi_span
    mov     %rax, %r9
    lea     j_omr(%rip), %rsi
    call    app_str
    mov     %r9, %rax
    xor     %rdx, %rdx
    mov     $1000, %r8
    div     %r8
    mov     %rdx, %rbx
    call    app_num
    movb    $46, (%rdi)
    inc     %rdi
    mov     %rbx, %rax
    call    app_num3
    # payer
    lea     j_payer(%rip), %rsi
    call    app_str
    mov     40(%r12), %rsi
    mov     40(%r13), %rdx
    call    json_esc
    # note
    lea     j_note(%rip), %rsi
    call    app_str
    mov     48(%r12), %rsi
    mov     48(%r13), %rdx
    call    json_esc
    lea     j_qend(%rip), %rsi
    call    app_str
    movb    $125, (%rdi)
    inc     %rdi
    pop     %r14
    pop     %r13
    pop     %r12
    pop     %rbp
    pop     %rbx
    ret

# ---------------------------------------------------------------------------
_start:
    # --- port from $PORT, else the default ---------------------------------
    mov     (%rsp), %rax
    lea     16(%rsp,%rax,8), %rsi
    mov     $PORT, %r8
.env_scan:
    mov     (%rsi), %rdi
    test    %rdi, %rdi
    jz      .env_done
    cmpl    $0x54524f50, (%rdi)
    jne     .env_next
    cmpb    $0x3d, 4(%rdi)
    jne     .env_next
    lea     5(%rdi), %rbx
    xor     %eax, %eax
.port_digits:
    movzbl  (%rbx), %edx
    sub     $48, %edx
    cmp     $9, %edx
    ja      .port_parsed
    imul    $10, %rax, %rax
    add     %rdx, %rax
    inc     %rbx
    jmp     .port_digits
.port_parsed:
    test    %rax, %rax
    jz      .env_next
    cmp     $65535, %rax
    ja      .env_next
    mov     %rax, %r8
.env_next:
    add     $8, %rsi
    jmp     .env_scan
.env_done:
    mov     %r8, %rax
    mov     %rax, %rdx
    and     $0xFF, %rax
    shl     $8, %rax
    shr     $8, %rdx
    or      %rdx, %rax
    mov     %ax, sockaddr+2(%rip)

    mov     $SYS_socket, %rax
    mov     $AF_INET, %rdi
    mov     $SOCK_STREAM, %rsi
    xor     %rdx, %rdx
    syscall
    test    %rax, %rax
    js      .fail
    mov     %rax, lfd(%rip)

    mov     $SYS_setsockopt, %rax
    mov     lfd(%rip), %rdi
    mov     $SOL_SOCKET, %rsi
    mov     $SO_REUSEADDR, %rdx
    lea     one(%rip), %r10
    mov     $4, %r8
    syscall

    mov     $SYS_bind, %rax
    mov     lfd(%rip), %rdi
    lea     sockaddr(%rip), %rsi
    mov     $16, %rdx
    syscall
    test    %rax, %rax
    js      .fail

    mov     $SYS_listen, %rax
    mov     lfd(%rip), %rdi
    mov     $64, %rsi
    syscall
    test    %rax, %rax
    js      .fail

    call    load_orders

    mov     $SYS_write, %rax
    mov     $1, %rdi
    lea     msg_start(%rip), %rsi
    mov     $msg_start_len, %rdx
    syscall

.accept:
    mov     $SYS_accept, %rax
    mov     lfd(%rip), %rdi
    xor     %rsi, %rsi
    xor     %rdx, %rdx
    syscall
    test    %rax, %rax
    js      .accept
    mov     %rax, %r13                  # connection fd

    mov     counter(%rip), %rax
    inc     %rax
    mov     %rax, counter(%rip)

    # --- read until the headers are complete -------------------------------
    xor     %r12, %r12                  # bytes read so far
.read_more:
    mov     $SYS_read, %rax
    mov     %r13, %rdi
    lea     reqbuf(%rip), %rsi
    add     %r12, %rsi
    mov     $16384, %rdx
    sub     %r12, %rdx
    syscall
    test    %rax, %rax
    jle     .close_conn
    add     %rax, %r12
    lea     reqbuf(%rip), %rsi
    mov     %r12, %rdx
    call    find_hend
    cmp     $-1, %rax
    jne     .have_headers
    cmp     $16000, %r12
    jb      .read_more
    jmp     .close_conn

.have_headers:
    mov     %rax, %r15                  # body start offset

    # --- request line: method SP path SP version --------------------------
    lea     reqbuf(%rip), %rbx
    xor     %rcx, %rcx
.find_sp1:
    cmpb    $32, (%rbx,%rcx)
    je      .sp1
    inc     %rcx
    cmp     $64, %rcx
    jb      .find_sp1
    jmp     .close_conn
.sp1:
    movb    $0, (%rbx,%rcx)
    mov     %rbx, %r14                  # method string
    lea     1(%rbx,%rcx), %r9           # path string
    mov     %r9, %r10
.find_sp2:
    movzbl  (%r10), %eax
    cmp     $32, %al
    je      .sp2
    test    %al, %al
    jz      .path_ready
    inc     %r10
    jmp     .find_sp2
.sp2:
    movb    $0, (%r10)
.path_ready:
    # split "?query" off the path
    mov     %r9, %r11
    xor     %r8, %r8                    # query ptr = 0 when absent
.qscan:
    movzbl  (%r11), %eax
    test    %al, %al
    jz      .qdone
    cmp     $63, %al
    jne     .qnext
    movb    $0, (%r11)
    lea     1(%r11), %r8
    jmp     .qdone
.qnext:
    inc     %r11
    jmp     .qscan
.qdone:
    mov     %r8, qptr(%rip)
    mov     %r9, pptr(%rip)

    # --- Content-Length ----------------------------------------------------
    lea     reqbuf(%rip), %rdi
    mov     %r15, %rdx
    call    find_clen
    cmp     $-1, %rax
    jne     1f
    xor     %rax, %rax
1:  mov     %rax, clen(%rip)
    cmp     $3000, %rax
    jbe     2f
    movq    $3000, clen(%rip)
2:
    # --- read the body if it has not fully arrived -------------------------
    mov     %r15, %rax
    add     clen(%rip), %rax            # needed total
    cmp     %r12, %rax
    jbe     .body_ready
.read_body:
    mov     $SYS_read, %rax
    mov     %r13, %rdi
    lea     reqbuf(%rip), %rsi
    add     %r12, %rsi
    mov     $16384, %rdx
    sub     %r12, %rdx
    syscall
    test    %rax, %rax
    jle     .body_ready
    add     %rax, %r12
    mov     %r15, %rax
    add     clen(%rip), %rax
    cmp     %r12, %rax
    ja      .read_body
.body_ready:

    # --- route -------------------------------------------------------------
    mov     pptr(%rip), %rdi
    lea     r_root(%rip), %rsi
    call    streq
    test    %rax, %rax
    jnz     .route_page

    mov     pptr(%rip), %rdi
    lea     r_health(%rip), %rsi
    call    streq
    test    %rax, %rax
    jnz     .route_health

    mov     pptr(%rip), %rdi
    lea     r_echo(%rip), %rsi
    call    streq
    test    %rax, %rax
    jnz     .route_echo

    mov     pptr(%rip), %rdi
    lea     r_quote(%rip), %rsi
    call    streq
    test    %rax, %rax
    jnz     .route_quote

    mov     pptr(%rip), %rdi
    lea     r_orders(%rip), %rsi
    call    streq
    test    %rax, %rax
    jnz     .route_orders

    mov     pptr(%rip), %rdi
    lea     r_dash(%rip), %rsi
    call    streq
    test    %rax, %rax
    jnz     .route_dash

    jmp     .route_404

# ---- GET / ----------------------------------------------------------------
.route_page:
    lea     bodybuf(%rip), %rdi
    lea     page_pre(%rip), %rsi
    mov     $page_pre_len, %rcx
    rep     movsb
    mov     counter(%rip), %rax
    call    app_num
    lea     page_post(%rip), %rsi
    mov     $page_post_len, %rcx
    rep     movsb
    lea     s_ct_html(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_200(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish

# ---- GET /api/health ------------------------------------------------------
.route_health:
    lea     bodybuf(%rip), %rdi
    lea     j_health_a(%rip), %rsi
    mov     $j_health_a_len, %rcx
    rep     movsb
    mov     counter(%rip), %rax
    call    app_num
    lea     j_health_b(%rip), %rsi
    mov     $j_health_b_len, %rcx
    rep     movsb
    lea     s_ct_json(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_200(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish

# ---- POST /api/echo -------------------------------------------------------
.route_echo:
    mov     %r14, %rdi
    lea     m_post(%rip), %rsi
    call    streq
    test    %rax, %rax
    jnz     .echo_ok
    lea     bodybuf(%rip), %rdi
    lea     j_err_a(%rip), %rsi
    mov     $j_err_a_len, %rcx
    rep     movsb
    lea     e_use_post(%rip), %rsi
    call    app_str
    lea     j_err_b(%rip), %rsi
    mov     $j_err_b_len, %rcx
    rep     movsb
    lea     s_ct_json(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_405(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish
.echo_ok:
    lea     bodybuf(%rip), %rdi
    lea     j_echo_a(%rip), %rsi
    mov     $j_echo_a_len, %rcx
    rep     movsb
    mov     %r14, %rsi
    call    app_str
    lea     j_echo_b(%rip), %rsi
    mov     $j_echo_b_len, %rcx
    rep     movsb
    mov     clen(%rip), %rax
    call    app_num
    lea     j_echo_c(%rip), %rsi
    mov     $j_echo_c_len, %rcx
    rep     movsb
    lea     reqbuf(%rip), %rsi
    add     %r15, %rsi
    mov     clen(%rip), %rdx
    call    json_esc
    lea     j_echo_d(%rip), %rsi
    mov     $j_echo_d_len, %rcx
    rep     movsb
    lea     s_ct_json(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_200(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish

# ---- GET /api/quote?km=N --------------------------------------------------
.route_quote:
    mov     qptr(%rip), %rsi
    test    %rsi, %rsi
    jz      .quote_bad
    # expect "km=" prefix
    cmpb    $107, (%rsi)                # 'k'
    jne     .quote_bad
    cmpb    $109, 1(%rsi)               # 'm'
    jne     .quote_bad
    cmpb    $61, 2(%rsi)                # '='
    jne     .quote_bad
    lea     3(%rsi), %rsi
    mov     %rsi, %rdi
    call    strlen
    mov     %rax, %rdx
    call    atoi_span
    test    %rcx, %rcx
    jz      .quote_bad
    test    %rax, %rax
    jz      .quote_bad
    cmp     $100000, %rax
    ja      .quote_bad
    mov     %rax, %r10                  # km
    # blocks = km > 5 ? (km-5+4)/5 : 0
    xor     %r11, %r11                  # blocks
    cmp     $5, %rax
    jbe     1f
    sub     $5, %rax
    add     $4, %rax
    xor     %rdx, %rdx
    mov     $5, %r8
    div     %r8
    mov     %rax, %r11
1:  # total = 600 + blocks*400
    mov     %r11, %rax
    imul    $400, %rax, %rax
    add     $600, %rax
    mov     %rax, %r9                   # total baisa
    # omr parts
    xor     %rdx, %rdx
    mov     $1000, %r8
    div     %r8
    mov     %rax, %rbx                  # omr integer
    mov     %rdx, %rbp                  # baisa fraction

    lea     bodybuf(%rip), %rdi
    lea     j_quote_a(%rip), %rsi
    mov     $j_quote_a_len, %rcx
    rep     movsb
    mov     %r10, %rax
    call    app_num
    lea     j_quote_b(%rip), %rsi
    mov     $j_quote_b_len, %rcx
    rep     movsb
    mov     %r11, %rax
    call    app_num
    lea     j_quote_c(%rip), %rsi
    mov     $j_quote_c_len, %rcx
    rep     movsb
    mov     %r9, %rax
    call    app_num
    lea     j_quote_d(%rip), %rsi
    mov     $j_quote_d_len, %rcx
    rep     movsb
    mov     %rbx, %rax
    call    app_num
    movb    $46, (%rdi)                 # '.'
    inc     %rdi
    mov     %rbp, %rax
    call    app_num3
    lea     j_quote_e(%rip), %rsi
    mov     $j_quote_e_len, %rcx
    rep     movsb
    lea     s_ct_json(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_200(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish
.quote_bad:
    lea     bodybuf(%rip), %rdi
    lea     j_err_a(%rip), %rsi
    mov     $j_err_a_len, %rcx
    rep     movsb
    lea     e_bad_km(%rip), %rsi
    call    app_str
    lea     j_err_b(%rip), %rsi
    mov     $j_err_b_len, %rcx
    rep     movsb
    lea     s_ct_json(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_400(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish


# ---- /api/orders ----------------------------------------------------------
.route_orders:
    mov     %r14, %rdi
    lea     m_post(%rip), %rsi
    call    streq
    test    %rax, %rax
    jnz     .orders_create
    jmp     .orders_list

.orders_list:
    lea     bodybuf(%rip), %rdi
    lea     j_orders_a(%rip), %rsi
    mov     $j_orders_a_len, %rcx
    rep     movsb
    mov     orders_count(%rip), %rax
    call    app_num
    lea     j_orders_b(%rip), %rsi
    mov     $j_orders_b_len, %rcx
    rep     movsb
    lea     orders_buf(%rip), %rbx
    xor     %r12, %r12
    xor     %rbp, %rbp
.ol_loop:
    mov     orders_len(%rip), %rax
    cmp     %rax, %r12
    jae     .ol_end
    lea     (%rbx,%r12), %rsi
    xor     %rdx, %rdx
1:  mov     orders_len(%rip), %rax
    mov     %r12, %rcx
    add     %rdx, %rcx
    cmp     %rax, %rcx
    jae     2f
    cmpb    $10, (%rsi,%rdx)
    je      2f
    inc     %rdx
    jmp     1b
2:  test    %rdx, %rdx
    jz      .ol_skip
    mov     %rdx, rec_len(%rip)
    test    %rbp, %rbp
    jz      3f
    movb    $44, (%rdi)
    inc     %rdi
3:  mov     $1, %rbp
    call    emit_order_json
    mov     rec_len(%rip), %rax
    add     %rax, %r12
    inc     %r12
    jmp     .ol_loop
.ol_skip:
    inc     %r12
    jmp     .ol_loop
.ol_end:
    lea     j_orders_c(%rip), %rsi
    mov     $j_orders_c_len, %rcx
    rep     movsb
    lea     s_ct_json(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_200(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish

.orders_create:
    lea     reqbuf(%rip), %rax
    add     %r15, %rax
    mov     %rax, body_ptr(%rip)
    mov     clen(%rip), %rax
    mov     %rax, body_len(%rip)
    test    %rax, %rax
    jz      .oc_bad
    # from
    mov     body_ptr(%rip), %rdi
    mov     body_len(%rip), %rdx
    lea     f_from(%rip), %rsi
    call    json_field
    test    %rax, %rax
    jz      .oc_bad
    test    %rcx, %rcx
    jz      .oc_bad
    mov     %rax, v_from(%rip)
    mov     %rcx, v_from_len(%rip)
    push %rax
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    mov $1, %rax
    mov $1, %rdi
    lea m1(%rip), %rsi
    mov $1, %rdx
    syscall
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rax

    # to
    mov     body_ptr(%rip), %rdi
    mov     body_len(%rip), %rdx
    lea     f_to(%rip), %rsi
    call    json_field
    test    %rax, %rax
    jz      .oc_bad
    test    %rcx, %rcx
    jz      .oc_bad
    mov     %rax, v_to(%rip)
    mov     %rcx, v_to_len(%rip)
    push %rax
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    mov $1, %rax
    mov $1, %rdi
    lea m2(%rip), %rsi
    mov $1, %rdx
    syscall
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rax

    # km
    mov     body_ptr(%rip), %rdi
    mov     body_len(%rip), %rdx
    lea     f_km(%rip), %rsi
    call    json_field
    push %rax
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    mov $1, %rax
    mov $1, %rdi
    lea m8(%rip), %rsi
    mov $1, %rdx
    syscall
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rax
    test    %rax, %rax
    jz      .oc_bad
    mov     %rax, %rsi
    mov     %rcx, %rdx
    call    atoi_span
    push %rax
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    mov $1, %rax
    mov $1, %rdi
    lea m9(%rip), %rsi
    mov $1, %rdx
    syscall
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rax

    test    %rcx, %rcx
    jz      .oc_bad
    test    %rax, %rax
    jz      .oc_bad
    cmp     $100000, %rax
    ja      .oc_bad
    mov     %rax, v_km(%rip)
    push %rax
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    mov $1, %rax
    mov $1, %rdi
    lea m3(%rip), %rsi
    mov $1, %rdx
    syscall
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rax

    # payer (optional)
    movq    $0, v_payer(%rip)
    movq    $0, v_payer_len(%rip)
    mov     body_ptr(%rip), %rdi
    mov     body_len(%rip), %rdx
    lea     f_payer(%rip), %rsi
    call    json_field
    test    %rax, %rax
    jz      1f
    mov     %rax, v_payer(%rip)
    mov     %rcx, v_payer_len(%rip)
1:  # note (optional)
    movq    $0, v_note(%rip)
    movq    $0, v_note_len(%rip)
    mov     body_ptr(%rip), %rdi
    mov     body_len(%rip), %rdx
    lea     f_note(%rip), %rsi
    call    json_field
    test    %rax, %rax
    jz      2f
    mov     %rax, v_note(%rip)
    mov     %rcx, v_note_len(%rip)
2:
    push %rax
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    mov $1, %rax
    mov $1, %rdi
    lea m4(%rip), %rsi
    mov $1, %rdx
    syscall
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rax
    # price
    mov     v_km(%rip), %rax
    call    price_for_km
    mov     %rax, v_baisa(%rip)
    push %rax
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    mov $1, %rax
    mov $1, %rdi
    lea m5(%rip), %rsi
    mov $1, %rdx
    syscall
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rax

    # id = count + 1
    mov     orders_count(%rip), %rax
    inc     %rax
    mov     %rax, v_id(%rip)
    # build the record
    lea     rec_tmp(%rip), %rdi
    mov     v_id(%rip), %rax
    call    app_num
    movb    $124, (%rdi)
    inc     %rdi
    mov     v_from(%rip), %rsi
    mov     v_from_len(%rip), %rdx
    call    copy_san
    movb    $124, (%rdi)
    inc     %rdi
    mov     v_to(%rip), %rsi
    mov     v_to_len(%rip), %rdx
    call    copy_san
    movb    $124, (%rdi)
    inc     %rdi
    mov     v_km(%rip), %rax
    call    app_num
    movb    $124, (%rdi)
    inc     %rdi
    mov     v_baisa(%rip), %rax
    call    app_num
    movb    $124, (%rdi)
    inc     %rdi
    mov     v_payer(%rip), %rsi
    mov     v_payer_len(%rip), %rdx
    call    copy_san
    movb    $124, (%rdi)
    inc     %rdi
    mov     v_note(%rip), %rsi
    mov     v_note_len(%rip), %rdx
    call    copy_san
    movb    $10, (%rdi)
    inc     %rdi
    push %rax
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    mov $1, %rax
    mov $1, %rdi
    lea m6(%rip), %rsi
    mov $1, %rdx
    syscall
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rax
    lea     rec_tmp(%rip), %rsi
    mov     %rdi, %rdx
    sub     %rsi, %rdx
    mov     %rdx, rec_len(%rip)
    call    append_record
    push %rax
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    mov $1, %rax
    mov $1, %rdi
    lea m7(%rip), %rsi
    mov $1, %rdx
    syscall
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rax

    # respond 201 with the stored order
    lea     bodybuf(%rip), %rdi
    lea     j_created_a(%rip), %rsi
    mov     $j_created_a_len, %rcx
    rep     movsb
    lea     rec_tmp(%rip), %rsi
    mov     rec_len(%rip), %rdx
    call    emit_order_json
    lea     j_created_b(%rip), %rsi
    mov     $j_created_b_len, %rcx
    rep     movsb
    lea     s_ct_json(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_201(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish
.oc_bad:
    lea     bodybuf(%rip), %rdi
    lea     j_err_a(%rip), %rsi
    mov     $j_err_a_len, %rcx
    rep     movsb
    lea     e_bad_body(%rip), %rsi
    call    app_str
    lea     j_err_b(%rip), %rsi
    mov     $j_err_b_len, %rcx
    rep     movsb
    lea     s_ct_json(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_400(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish

# ---- /dashboard -----------------------------------------------------------
.route_dash:
    lea     bodybuf(%rip), %rdi
    lea     dash_a(%rip), %rsi
    mov     $dash_a_len, %rcx
    rep     movsb
    lea     dash_b(%rip), %rsi
    mov     $dash_b_len, %rcx
    rep     movsb
    lea     s_ct_html(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_200(%rip), %rax
    mov     %rax, st_ptr(%rip)
    jmp     .finish

# ---- anything else --------------------------------------------------------
.route_404:
    lea     bodybuf(%rip), %rdi
    lea     j_err_a(%rip), %rsi
    mov     $j_err_a_len, %rcx
    rep     movsb
    lea     e_not_found(%rip), %rsi
    call    app_str
    lea     j_err_b(%rip), %rsi
    mov     $j_err_b_len, %rcx
    rep     movsb
    lea     s_ct_json(%rip), %rax
    mov     %rax, ct_ptr(%rip)
    lea     s_404(%rip), %rax
    mov     %rax, st_ptr(%rip)

# ---- send it --------------------------------------------------------------
.finish:
    lea     bodybuf(%rip), %rbx
    mov     %rdi, %r15
    sub     %rbx, %r15                  # body length

    lea     outbuf(%rip), %rdi
    lea     s_http11(%rip), %rsi
    mov     $s_http11_len, %rcx
    rep     movsb
    mov     st_ptr(%rip), %rsi
    call    app_str
    lea     s_hdr_mid(%rip), %rsi
    mov     $s_hdr_mid_len, %rcx
    rep     movsb
    mov     ct_ptr(%rip), %rsi
    call    app_str
    lea     s_hdr_tail(%rip), %rsi
    mov     $s_hdr_tail_len, %rcx
    rep     movsb
    mov     %r15, %rax
    call    app_num
    lea     s_crlfcrlf(%rip), %rsi
    mov     $4, %rcx
    rep     movsb

    lea     outbuf(%rip), %rsi
    mov     %rdi, %rdx
    sub     %rsi, %rdx
    mov     $SYS_send, %rax
    mov     %r13, %rdi
    mov     $MSG_NOSIGNAL, %r10
    xor     %r8, %r8
    xor     %r9, %r9
    syscall

    lea     bodybuf(%rip), %rsi
    mov     %r15, %rdx
    mov     $SYS_send, %rax
    mov     %r13, %rdi
    mov     $MSG_NOSIGNAL, %r10
    xor     %r8, %r8
    xor     %r9, %r9
    syscall

.close_conn:
    mov     $SYS_close, %rax
    mov     %r13, %rdi
    syscall
    jmp     .accept

.fail:
    mov     $SYS_write, %rax
    mov     $1, %rdi
    lea     msg_fail(%rip), %rsi
    mov     $msg_fail_len, %rdx
    syscall
    mov     $SYS_exit, %rax
    mov     $1, %rdi
    syscall

# ---------------------------------------------------------------------------
.section .rodata

dash_a:
    .ascii "<!doctype html><html lang='ar' dir='rtl'><head><meta charset='utf-8'>"
    .ascii "<meta name='viewport' content='width=device-width,initial-scale=1'>"
    .ascii "<title>GO2U · لوحة الأوردرات</title><style>"
    .ascii "*{box-sizing:border-box}"
    .ascii "body{margin:0;background:#0b0b0c;color:#f4f4f5;font-family:system-ui,-apple-system,'Segoe UI',Tahoma,Arial,sans-serif;line-height:1.6}"
    .ascii ".w{max-width:560px;margin:0 auto;padding:22px 16px 40px}"
    .ascii ".tag{display:inline-block;font-size:11px;font-weight:800;color:#111;background:#f5b301;border-radius:6px;padding:3px 8px}"
    .ascii "h1{font-size:19px;margin:12px 0 4px}"
    .ascii "p.sub{color:#a1a1aa;font-size:13px;margin:0 0 14px}"
    .ascii ".warn{background:#2a1d05;border:1px solid #6b4b06;color:#fcd34d;border-radius:12px;padding:10px 12px;font-size:12.5px;margin:0 0 16px}"
    .ascii "form{background:#161617;border:1px solid #27272a;border-radius:14px;padding:12px;margin:0 0 18px}"
    .ascii "label{display:block;font-size:11.5px;color:#a1a1aa;font-weight:700;margin:6px 0 3px}"
    .ascii "input{width:100%;background:#0f0f10;border:1px solid #303033;color:#f4f4f5;border-radius:9px;padding:9px 10px;font-size:14px;font-family:inherit}"
    .ascii "button{margin-top:10px;width:100%;background:#f5b301;color:#111;border:0;border-radius:10px;padding:11px;font-size:14px;font-weight:800;font-family:inherit}"
    .ascii "table{width:100%;border-collapse:collapse;font-size:12.5px}"
    .ascii "th{color:#a1a1aa;font-size:11px;text-align:right;padding:6px 4px;border-bottom:1px solid #27272a;font-weight:700}"
    .ascii "td{padding:7px 4px;border-bottom:1px solid #1b1b1d;vertical-align:top}"
    .ascii ".n{color:#f5b301;font-weight:800}"
    .ascii ".f{margin-top:18px;color:#71717a;font-size:11px;text-align:center}"
    .ascii "</style></head><body><div class='w'>"
    .ascii "<span class='tag'>ASSEMBLY · NO LIBC</span>"
    .ascii "<h1>لوحة الأوردرات</h1>"
    .ascii "<p class='sub'>الطلبات دي متخزنة على السيرفر اللي شغال دلوقتي: <span class='n' id='cnt'>...</span> أوردر.</p>"
    .ascii "<div class='warn'>البيانات مش دائمة. على الخطة المجانية القرص بيتمسح مع النوم أو إعادة النشر، فالأوردرات دي للعرض بس ومش تعتبر سجل حقيقي.</div>"
    .ascii "<form id='f'><label>من</label><input id='a' value='المعبيلة' required>"
    .ascii "<label>إلى</label><input id='b' value='الخوض' required>"
    .ascii "<label>المسافة بالكيلو</label><input id='k' value='12' inputmode='numeric' required>"
    .ascii "<button type='submit'>أضف أوردر</button></form>"
    .ascii "<table><thead><tr><th>#</th><th>المسار</th><th>كم</th><th>السعر</th><th>الدافع</th></tr></thead>"
    .ascii "<tbody id='rows'></tbody></table>"
    .ascii "<div class='f'>GO2U · إثبات Assembly</div>"
    .ascii "</div>"
dash_a_end:
.set dash_a_len, dash_a_end - dash_a

dash_b:
    .ascii "<script>"
    .ascii "function load(){fetch('/api/orders').then(function(r){return r.json()}).then(function(d){"
    .ascii "document.getElementById('cnt').textContent=d.count;"
    .ascii "var tb=document.getElementById('rows');tb.innerHTML='';"
    .ascii "d.orders.slice().reverse().forEach(function(o){"
    .ascii "var tr=document.createElement('tr');"
    .ascii "[o.id,o.from+' إلى '+o.to,o.km,o.total_omr,o.payer||'-'].forEach(function(v){"
    .ascii "var td=document.createElement('td');td.textContent=v;tr.appendChild(td)});"
    .ascii "tb.appendChild(tr)})}).catch(function(){document.getElementById('cnt').textContent='?'})}"
    .ascii "document.getElementById('f').addEventListener('submit',function(e){e.preventDefault();"
    .ascii "var body=JSON.stringify({from:document.getElementById('a').value,to:document.getElementById('b').value,"
    .ascii "km:parseInt(document.getElementById('k').value,10),payer:'sender'});"
    .ascii "fetch('/api/orders',{method:'POST',headers:{'Content-Type':'application/json'},body:body})"
    .ascii ".then(function(){load()})});"
    .ascii "load();setInterval(load,5000);"
    .ascii "</script></body></html>"
dash_b_end:
.set dash_b_len, dash_b_end - dash_b

m1: .ascii "1"
m2: .ascii "2"
m3: .ascii "3"
m4: .ascii "4"
m5: .ascii "5"
m6: .ascii "6"
m7: .ascii "7"
m8: .ascii "8"
m9: .ascii "9"
data_file: .asciz "/tmp/go2u-orders.db"
f_from:   .asciz "from"
f_to:     .asciz "to"
f_km:     .asciz "km"
f_payer:  .asciz "payer"
f_note:   .asciz "note"

s_201:    .asciz "201 Created"

j_orders_a:
    .ascii "{\"ok\":true,\"count\":"
j_orders_a_end:
.set j_orders_a_len, j_orders_a_end - j_orders_a
j_orders_b:
    .ascii ",\"durable\":false,\"orders\":["
j_orders_b_end:
.set j_orders_b_len, j_orders_b_end - j_orders_b
j_orders_c:
    .ascii "]}"
j_orders_c_end:
.set j_orders_c_len, j_orders_c_end - j_orders_c

j_id:     .ascii "{\"id\":"
    .byte 0
j_id_end:
.set j_id_len, j_id_end - j_id
j_from:   .ascii ",\"from\":\""
    .byte 0
j_from_end:
.set j_from_len, j_from_end - j_from
j_to:     .ascii "\",\"to\":\""
    .byte 0
j_to_end:
.set j_to_len, j_to_end - j_to
j_km:     .ascii "\",\"km\":"
    .byte 0
j_km_end:
.set j_km_len, j_km_end - j_km
j_tb:     .ascii ",\"total_baisa\":"
    .byte 0
j_tb_end:
.set j_tb_len, j_tb_end - j_tb
j_omr:    .ascii ",\"total_omr\":\""
    .byte 0
j_omr_end:
.set j_omr_len, j_omr_end - j_omr
j_payer:  .ascii "\",\"payer\":\""
    .byte 0
j_payer_end:
.set j_payer_len, j_payer_end - j_payer
j_note:   .ascii "\",\"note\":\""
    .byte 0
j_note_end:
.set j_note_len, j_note_end - j_note
j_qend:   .ascii "\""
    .byte 0
j_qend_end:
.set j_qend_len, j_qend_end - j_qend
j_created_a:
    .ascii "{\"ok\":true,\"order\":"
j_created_a_end:
.set j_created_a_len, j_created_a_end - j_created_a
j_created_b:
    .ascii "}"
j_created_b_end:
.set j_created_b_len, j_created_b_end - j_created_b

e_bad_body: .asciz "send a JSON body with from, to and km"
e_bad_km2:  .asciz "km must be a whole number between 1 and 100000"

r_root:   .asciz "/"
r_health: .asciz "/api/health"
r_echo:   .asciz "/api/echo"
r_quote:  .asciz "/api/quote"
r_orders: .asciz "/api/orders"
r_dash:   .asciz "/dashboard"
m_post:   .asciz "POST"

.section .bss
.align 8
qptr:     .skip 8
pptr:     .skip 8
