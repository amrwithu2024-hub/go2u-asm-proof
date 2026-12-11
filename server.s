# ---------------------------------------------------------------------------
# server.s — minimal HTTP/1.1 server in x86-64 assembly, Linux syscalls only.
#
#   build :  as --64 -o server.o server.s && ld -o server server.o
#   run   :  ./server            (listens on 0.0.0.0:8080)
#
# No libc, no dynamic linker, no framework: a static ELF whose entry point is
# _start. Every I/O call is a raw syscall instruction.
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
    .ascii "assembly http server — listening\n"
msg_start_end:
.set msg_start_len, msg_start_end - msg_start

msg_fail:
    .ascii "assembly http server — could not bind/listen\n"
msg_fail_end:
.set msg_fail_len, msg_fail_end - msg_fail

hdr:
    .ascii "HTTP/1.1 200 OK\r\n"
    .ascii "Content-Type: text/html; charset=utf-8\r\n"
    .ascii "Cache-Control: no-store\r\n"
    .ascii "Connection: close\r\n"
    .ascii "Content-Length: "
hdr_end:
.set hdr_len, hdr_end - hdr

crlfcrlf:
    .ascii "\r\n\r\n"

body_pre:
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
    .ascii "code{background:#1c1c1e;border:1px solid #27272a;border-radius:6px;padding:1px 5px;font-size:12px}"
    .ascii ".f{margin-top:22px;color:#71717a;font-size:11.5px;text-align:center}"
    .ascii "</style></head><body><div class='w'>"
    .ascii "<span class='tag'>x86-64 · LINUX · SYSCALLS</span>"
    .ascii "<h1>سيرفر HTTP مكتوب بلغة Assembly</h1>"
    .ascii "<p>الصفحة دي جايه من باينري واحد: مفيش Python، مفيش مكتبة، ومفيش إطار عمل — نداءات نظام لينكس مباشرة.</p>"
    .ascii "<div class='card'><div class='l'>الطلب رقم</div><div class='n'>"
body_pre_end:
.set pre_len, body_pre_end - body_pre

body_post:
    .ascii "</div><div class='l'>لينكس · باينري ثابت</div></div>"
    .ascii "<ul>"
    .ascii "<li>مفيش libc — <code>ld</code> ربط الملف لوحده</li>"
    .ascii "<li>الاستدعاءات: socket · bind · listen · accept · send</li>"
    .ascii "<li>العدّاد بيتزود مع كل طلب، وده رقمه الحقيقي من السيرفر</li>"
    .ascii "</ul>"
    .ascii "<div class='f'>GO2U · إثبات Assembly</div>"
    .ascii "</div></body></html>"
body_post_end:
.set post_len, body_post_end - body_post

# ---------------------------------------------------------------------------
.section .data
.align 4
sockaddr:
    .word AF_INET
    .word 0                     # sin_port — filled at runtime from $PORT (or the default)
    .long 0                     # INADDR_ANY
    .zero 8                     # sin_zero padding

one:
    .long 1

counter:
    .quad 0

# ---------------------------------------------------------------------------
.section .bss
.align 16
reqbuf:     .skip 2048
resbuf:     .skip 8192
itoa_a:     .skip 32
itoa_b:     .skip 32

# ---------------------------------------------------------------------------
.section .text
.global _start

# itoa: rax = value, rdi = one past the end of a scratch buffer.
# Writes the decimal digits backwards; returns rsi = first digit, rcx = count.
itoa:
    mov     $10, %r8
    xor     %rcx, %rcx
1:
    xor     %rdx, %rdx
    div     %r8
    add     $48, %dl
    dec     %rdi
    mov     %dl, (%rdi)
    inc     %rcx
    test    %rax, %rax
    jnz     1b
    mov     %rdi, %rsi
    ret

_start:
    # --- port: $PORT from the environment, else the default ---------------
    mov     (%rsp), %rax                # argc
    lea     16(%rsp,%rax,8), %rsi       # envp = rsp + 16 + argc*8
    mov     $PORT, %r8                  # default port
.env_scan:
    mov     (%rsi), %rdi
    test    %rdi, %rdi
    jz      .env_done
    cmpl    $0x54524f50, (%rdi)         # "PORT"
    jne     .env_next
    cmpb    $0x3d, 4(%rdi)              # "="
    jne     .env_next
    lea     5(%rdi), %rbx
    xor     %eax, %eax
.port_digits:
    movzbl  (%rbx), %edx
    sub     $48, %rdx
    cmp     $9, %rdx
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
    # sin_port = htons(port): swap the two bytes
    mov     %r8, %rax
    mov     %rax, %rdx
    and     $0xFF, %rax
    shl     $8, %rax
    shr     $8, %rdx
    or      %rdx, %rax
    mov     %ax, sockaddr+2(%rip)

    # socket(AF_INET, SOCK_STREAM, 0)
    mov     $SYS_socket, %rax
    mov     $AF_INET, %rdi
    mov     $SOCK_STREAM, %rsi
    xor     %rdx, %rdx
    syscall
    test    %rax, %rax
    js      .fail
    mov     %rax, %r12                  # listening socket

    # setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, 4)
    mov     $SYS_setsockopt, %rax
    mov     %r12, %rdi
    mov     $SOL_SOCKET, %rsi
    mov     $SO_REUSEADDR, %rdx
    lea     one(%rip), %r10
    mov     $4, %r8
    syscall

    # bind(fd, &sockaddr, 16)
    mov     $SYS_bind, %rax
    mov     %r12, %rdi
    lea     sockaddr(%rip), %rsi
    mov     $16, %rdx
    syscall
    test    %rax, %rax
    js      .fail

    # listen(fd, 64)
    mov     $SYS_listen, %rax
    mov     %r12, %rdi
    mov     $64, %rsi
    syscall
    test    %rax, %rax
    js      .fail

    # say we are up
    mov     $SYS_write, %rax
    mov     $1, %rdi
    lea     msg_start(%rip), %rsi
    mov     $msg_start_len, %rdx
    syscall

.accept:
    # accept(fd, NULL, NULL)
    mov     $SYS_accept, %rax
    mov     %r12, %rdi
    xor     %rsi, %rsi
    xor     %rdx, %rdx
    syscall
    test    %rax, %rax
    js      .accept                     # EINTR and friends: just try again
    mov     %rax, %r13                  # connection

    # read the request (we answer anything, so we only drain it)
    xor     %rax, %rax                  # SYS_read
    mov     %r13, %rdi
    lea     reqbuf(%rip), %rsi
    mov     $2048, %rdx
    syscall

    # request number -> digits
    mov     counter(%rip), %rax
    inc     %rax
    mov     %rax, counter(%rip)
    lea     itoa_a+32, %rdi
    call    itoa
    mov     %rsi, %rbx                  # counter digits
    mov     %rcx, %r15                  # how many

    # body length = pre + digits + post
    mov     $pre_len, %rax
    add     %r15, %rax
    add     $post_len, %rax
    lea     itoa_b+32, %rdi
    call    itoa
    mov     %rsi, %r14                  # length digits
    mov     %rcx, %r11                  # how many

    # build the response in resbuf
    lea     resbuf(%rip), %rdi
    lea     hdr(%rip), %rsi
    mov     $hdr_len, %rcx
    rep movsb

    mov     %r14, %rsi
    mov     %r11, %rcx
    rep movsb

    lea     crlfcrlf(%rip), %rsi
    mov     $4, %rcx
    rep movsb

    lea     body_pre(%rip), %rsi
    mov     $pre_len, %rcx
    rep movsb

    mov     %rbx, %rsi
    mov     %r15, %rcx
    rep movsb

    lea     body_post(%rip), %rsi
    mov     $post_len, %rcx
    rep movsb

    # send(conn, resbuf, len, MSG_NOSIGNAL)
    lea     resbuf(%rip), %rsi
    mov     %rdi, %rdx
    sub     %rsi, %rdx
    mov     $SYS_send, %rax
    mov     %r13, %rdi
    mov     $MSG_NOSIGNAL, %r10
    syscall

    # close(conn)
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
