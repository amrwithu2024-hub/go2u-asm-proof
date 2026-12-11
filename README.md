# GO2U - Assembly HTTP server

A single static x86-64 binary written in GNU assembler. No libc, no runtime, no framework: socket, bind, listen, accept, read, send, close through raw Linux syscalls.

## Stage 2: request parsing and routing

The server parses the request line (method, path, query string) and the headers, reads the body using `Content-Length`, and routes:

| Route | Response |
| --- | --- |
| `GET /` | the page, with a live request counter |
| `GET /api/health` | `{"ok":true,"service":"go2u-asm-proof","requests":N,...}` |
| `POST /api/echo` | echoes the request body back as an escaped JSON string |
| `GET /api/quote?km=12` | delivery price in baisa and OMR |
| anything else | `404` JSON |

JSON is written byte by byte in assembly, with escaping for quotes, backslashes, `\n`, `\r`, `\t` and control characters, and a correct `Content-Type` and `Content-Length` on every response.

### Quote rule

First 5 km = 600 baisa. Each additional started block of 5 km = 400 baisa. Amounts are printed in baisa and as OMR with three decimals.

    $ curl 'https://go2u-asm-proof.onrender.com/api/quote?km=12'
    {"ok":true,"km":12,"first_block_km":5,"first_block_baisa":600,"extra_block_baisa":400,"blocks":2,"total_baisa":1400,"total_omr":"1.400"}

## Files

- `server.s` - the source
- `server` - the built static binary, built with `as --64` and `ld`
- `Dockerfile` - `FROM scratch`, copies the binary, runs it

The binary reads `PORT` from the environment and falls back to 8099.

    as --64 -o server.o server.s
    ld -o server server.o
