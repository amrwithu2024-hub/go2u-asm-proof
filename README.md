# GO2U - Assembly HTTP server proof

A single static x86-64 binary written in GNU assembler. No libc, no runtime, no framework: socket, bind, listen, accept, read, write, exit through raw Linux syscalls.

It serves one page with a live request counter.

- `server.s` - the source (307 lines)
- `server` - the built static binary (about 15 KB), built with `as --64` and `ld`
- `Dockerfile` - `FROM scratch`, copies the binary, runs it

The binary reads `PORT` from the environment and falls back to 8099.

Build:

    as --64 -o server.o server.s
    ld -o server server.o
