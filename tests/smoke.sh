#!/bin/sh
# Run from the repository root after docker compose build.
set -eu
docker run --rm -i --entrypoint sh --env-file .env.example -e FIBER_RPC_TOKEN=test \
    -v "$PWD/nginx.conf:/tmp/proxy.conf:ro" fiber-rpc-proxy:local -eu <<'SH'
# Use a loopback backend that checks the injected credential.
configure=/docker-entrypoint.d/40-configure-upstream.sh
for invalid in '' 'http://fiber:8117' 'fiber:0' 'fiber:65536' 'fiber:8117;extra'; do
    if FIBER_RPC_UPSTREAM="$invalid" "$configure" 2>/tmp/error; then
        echo "Unexpected upstream accepted: $invalid" >&2
        exit 1
    fi
    grep -q FIBER_RPC_UPSTREAM /tmp/error
done
for address in 'fiber:8117' '[::1]:8117' '127.0.0.1:18117'; do
    FIBER_RPC_UPSTREAM="$address" "$configure"
    grep -Fxq "server $address;" /etc/nginx/fiber-upstream.conf
done
sed '/^http {/a\
    server { listen 127.0.0.1:18117; location / { if ($http_authorization != "Bearer test") { return 401; } return 204; } }
' /tmp/proxy.conf >/etc/nginx/nginx.conf

check() {
    status=$(curl -sS -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer client' \
        -H 'Content-Type: application/json' -d "$2" http://127.0.0.1/)
    if [ "$status" != "$1" ]; then
        echo "Expected $1, got $status for $2" >&2
        exit 1
    fi
}

nginx
for method in $(echo "$FIBER_RPC_DISABLED_METHODS" | tr , ' '); do
    check 403 "{\"method\":\"$method\"}"
done
check 204 '{"method":"node_info"}'
check 204 '[{"method":"node_info"}]'
check 403 '[{"method":"node_info"},{"method":"send_payment"}]'
for invalid in bad '{}' '[]' '{"method":false}' '[null]'; do
    check 400 "$invalid"
done
nginx -s stop
sleep 1
export FIBER_RPC_DISABLED_METHODS=' node_info , node_info '
nginx
check 403 '{"method":"node_info"}'
check 204 '{"method":"send_payment"}'
nginx -s stop
sleep 1
for invalid in '' 'a,,b' 'bad name'; do
    if FIBER_RPC_DISABLED_METHODS="$invalid" nginx 2>/tmp/error; then
        echo "Unexpected startup with '$invalid'" >&2
        exit 1
    fi
    grep -q FIBER_RPC_DISABLED_METHODS /tmp/error
done
SH
