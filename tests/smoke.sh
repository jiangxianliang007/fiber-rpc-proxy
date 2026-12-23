#!/bin/sh
# Run from the repository root after docker compose build.
set -eu
export FIBER_RPC_UPSTREAM=127.0.0.1:18117 FIBER_RPC_TOKEN=test
export FIBER_RPC_PORT=8117
export FIBER_RPC_LOG_PARAMS=false
export FIBER_RPC_DISABLED_METHODS=$(sed -n 's/^FIBER_RPC_DISABLED_METHODS=//p' .env.example)
docker compose --env-file .env.example run --rm -T --no-deps --entrypoint sh \
    -e remote_addr=unexpected fiber-rpc-proxy -eu <<'SH'
/docker-entrypoint.sh nginx -t
grep -Fq 'server 127.0.0.1:18117;' /etc/nginx/nginx.conf
grep -Fq '$remote_addr' /etc/nginx/nginx.conf

sed -i 's|/var/log/nginx/access.log|/tmp/access.log|' /etc/nginx/nginx.conf
# Use a loopback backend that checks the injected credential.
sed -i '/^http {/a\
    server { access_log off; listen 127.0.0.1:18117; \
      location = /large { default_type application/json; content_by_lua_block { ngx.print(require("cjson").encode({result=string.rep("a", 4194304)})) } } \
      location / { if ($http_authorization != "Bearer test") { return 401; } return 204; } }
' /etc/nginx/nginx.conf

check() {
    status=$(curl -sS -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer client' \
        -H 'Content-Type: application/json' -d "$2" http://127.0.0.1/)
    if [ "$status" != "$1" ]; then
        echo "Expected $1, got $status for $2" >&2
        exit 1
    fi
}

nginx
[ "$(curl --noproxy '*' -fsS http://127.0.0.1/health)" = ok ]
# A response larger than the proxy buffers must survive both encodings.
curl -fsS -d '{"method":"list_channels"}' http://127.0.0.1/large -o /tmp/plain
[ "$(wc -c < /tmp/plain)" -gt 4194304 ]
curl -fsS -H 'Accept-Encoding: gzip' -D /tmp/headers -d '{"method":"list_channels"}' \
    http://127.0.0.1/large -o /tmp/body.gz
grep -iq '^Content-Encoding: gzip' /tmp/headers
grep -iq '^Vary: Accept-Encoding' /tmp/headers
gzip -dc /tmp/body.gz | cmp - /tmp/plain

check 204 '{"method":"node_info","params":["private-marker"]}'
check 204 '[{"method":"node_info"},{"method":"graph_nodes"}]'
for method in $(echo "$FIBER_RPC_DISABLED_METHODS" | tr , ' '); do
    check 403 "{\"method\":\"$method\"}"
done
check 204 '{"method":"node_info"}'
check 204 '[{"method":"node_info"}]'
check 403 '[{"method":"node_info"},{"method":"send_payment"}]'
batch='['
for i in 1 2 3 4 5 6 7 8 9 10; do
    batch="$batch"'{"method":"node_info"},'
done
check 403 "$batch"'{"method":"send_payment"}]'
for invalid in bad '{}' '[]' '{"method":false}' '[null]'; do
    check 400 "$invalid"
done
nginx -s stop
sleep 1
grep -Fq '"rpc_method":"node_info"' /tmp/access.log
grep -Fq '"rpc_method":"node_info,graph_nodes","rpc_count":"2"' /tmp/access.log
grep -Fq '"rpc_count":"11","blocked_method":"send_payment"' /tmp/access.log
if grep -Eq 'private-marker|/health|Bearer ' /tmp/access.log; then
    echo "Unexpected sensitive data or health check in access log" >&2
    exit 1
fi
export FIBER_RPC_LOG_PARAMS=true
export FIBER_RPC_DISABLED_METHODS=' node_info , node_info '
nginx
check 403 '{"method":"node_info"}'
check 204 '{"method":"send_payment"}'
check 204 '{"method":"parse_invoice","params":[{"invoice":"example-invoice"}]}'
check 403 '[{"method":"graph_nodes","params":[{}]},{"method":"node_info","params":[]}]'
nginx -s stop
sleep 1
luajit - <<'LUA'
local json = require "cjson"
local single, batch, hidden = false, false, false
for line in io.lines("/tmp/access.log") do
    assert(not line:find("Bearer ", 1, true))
    local entry = json.decode(line)
    if entry.req_body == "-" then
        hidden = true
    else
        local body = json.decode(entry.req_body)
        if entry.rpc_method == "parse_invoice" then
            single = body.params[1].invoice == "example-invoice"
        elseif entry.rpc_count == "2" then
            batch = entry.status == 403 and body[1].method == "graph_nodes" and body[2].method == "node_info"
        end
    end
end
assert(single and batch and hidden)
LUA
for invalid in '' 'a,,b' 'bad name'; do
    if FIBER_RPC_DISABLED_METHODS="$invalid" nginx 2>/tmp/error; then
        echo "Unexpected startup with '$invalid'" >&2
        exit 1
    fi
    grep -q FIBER_RPC_DISABLED_METHODS /tmp/error
done
SH
