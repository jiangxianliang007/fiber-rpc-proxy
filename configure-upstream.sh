#!/bin/sh
set -eu

# Only a single host and port may be written into the NGINX server directive.
address=${FIBER_RPC_UPSTREAM:-}
port=${address##*:}
invalid() {
    echo "FIBER_RPC_UPSTREAM must be host:port or [IPv6]:port (1-65535)" >&2
    exit 1
}

case "$address" in
    *[[:space:]]*) invalid ;;
esac
printf '%s\n' "$address" | grep -Eq '^([a-zA-Z0-9_][a-zA-Z0-9_.-]*|\[[0-9a-fA-F:.]+\]):[0-9]{1,5}$' || invalid
[ "$port" -ge 1 ] && [ "$port" -le 65535 ] || invalid

printf 'server %s;\n' "$address" > /etc/nginx/fiber-upstream.conf
