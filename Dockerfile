# Minimal image: the static assembly binary and nothing else.
FROM scratch
COPY server /server
# Platforms set $PORT; the binary reads it (falls back to 8099).
ENV PORT=8080
EXPOSE 8080
ENTRYPOINT ["/server"]
