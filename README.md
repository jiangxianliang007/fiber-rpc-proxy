# Fiber RPC proxy

NGINX + Lua filters restricted Fiber RPC methods and authenticates upstream requests using a server-side Biscuit token. Clients do not need the upstream token. This is a shared public RPC proxy, not a tenant-authenticated LSP gateway.

For routing to multiple Fiber nodes with a client bearer token and a JSON-RPC method allowlist, see the [multi-node gateway](multi-node-whitelist/README.md). Its Compose project and environment configuration live in that directory.

Both Dockerfiles pin NGINX 1.30.9. For a version upgrade, update both image tags, rebuild and recreate each deployed service.

## Configuration

1. Enable `rpc.biscuit_public_key` on Fiber. Keep the backend RPC private and reachable only from trusted hosts.
2. Generate a dedicated least-privilege Biscuit token using the [Fiber authentication guide](https://github.com/nervosnetwork/fiber/blob/develop/docs/biscuit-auth.md). For a public read-only proxy, start with:

```
read("node");
read("graph");
```

Grant other read permissions only if their data is intended to be public. Do not use an admin, tenant, or write-capable token for this public proxy.
3. Create a local `.env` file with restrictive permissions (do not commit it):

```sh
umask 077
cp .env.example .env
chmod 600 .env
```

Edit `.env` to set the published host port, private upstream address and raw Biscuit token (without the Bearer prefix):

```dotenv
FIBER_RPC_PORT=8117
FIBER_RPC_UPSTREAM=192.168.1.100:8117
FIBER_RPC_TOKEN=your_biscuit_token
FIBER_RPC_DISABLED_METHODS=open_channel,accept_channel,shutdown_channel,update_channel,commitment_signed,add_tlc,remove_tlc,submit_commitment_transaction,cancel_invoice,send_payment,connect_peer,disconnect_peer
```

Set `FIBER_RPC_UPSTREAM` to a trusted address reachable from the container, such as `fiber:8117` on a shared Docker network or `[fd00::1]:8117`. Omit the URL scheme and path. The proxy sends its Biscuit token to this address. `FIBER_RPC_PORT` publishes the proxy's internal port 80 on the host.

The image runs `envsubst` on `nginx.conf.template` at startup. Only `FIBER_RPC_UPSTREAM` is substituted. Supply a trusted, single `host:port` value because it is inserted directly into the NGINX configuration. Lua reads the token and disabled methods from the environment.

**Upgrading an existing installation?** Move your previous upstream address from `nginx.conf` into `.env` as `FIBER_RPC_UPSTREAM`. Leave the template unchanged. After setup, edit `.env` and run `docker compose up -d --force-recreate` to change the address.

For initial setup or upgrade, run

```sh
docker compose build --pull
docker compose up -d
docker compose exec fiber-rpc-proxy nginx -t
```

Missing or malformed token configuration prevents NGINX startup. Fiber validates the signature, expiry and method permissions. Rotate the token by updating the local file and running `docker compose up -d --force-recreate`. Environment variables are visible to privileged Docker operators. Do not enable debug logging or expose backend traffic to untrusted networks.

## Restricted methods

For an existing installation, copy the `FIBER_RPC_DISABLED_METHODS` line from `.env.example` into your local `.env` before upgrading. The example preserves all 12 original restrictions.

Edit the comma-separated list to add or remove methods. Names are case-sensitive. Surrounding spaces and duplicates are harmless. Missing values, empty entries and characters outside letters, digits, underscores, dots and hyphens prevent startup. Run `docker compose up -d --force-recreate` after editing. A match blocks the entire request, including any other calls in a batch.

The denylist is not a complete authorization policy; the upstream token must enforce least privilege, including for newly introduced RPC methods.

## Health and access logs

Compose checks `http://127.0.0.1/health` inside the container every 30 seconds. This loopback-only endpoint checks NGINX liveness without contacting Fiber or writing an access log. Use `docker compose ps` to check health and `node_info` to verify the backend separately.

Run `docker compose logs -f fiber-rpc-proxy` to see timestamped JSON logs. `method` is the HTTP verb. `rpc_method` lists up to the first 10 inspected methods, `rpc_count` shows the total number of calls, and `blocked_method` identifies the first denied method even beyond the first 10. A dash indicates an unavailable value. Names longer than 64 bytes or containing characters outside letters, digits, underscores, dots and hyphens appear as `?`. Query strings and authorization headers are omitted.

To inspect all parameters, set `FIBER_RPC_LOG_PARAMS=true` in `.env` and run `docker compose up -d --force-recreate`. The `req_body` field contains the original JSON request as an escaped string, including IDs, parameters, every batch entry and blocked calls. It defaults to `"-"` when logging is disabled. Inspect it with

```sh
docker compose logs --no-log-prefix fiber-rpc-proxy | jq -R 'fromjson? | .req_body | fromjson?'
```

Full bodies can contain invoices, payment secrets and other private data. Large requests can produce large log entries. Restrict log access and retention, then set the flag back to `false` and recreate the container after debugging.

## Verify

After building, run `sh tests/smoke.sh` from the repository root to test filtering with a local mock backend.

For a live check, replace `8117` with your configured host port.

```sh
curl -sS http://127.0.0.1:8117/ -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"node_info","params":[]}'
```

Expect a successful response with a valid token granting node read access. A client-supplied Authorization header is replaced, not forwarded. A denied method such as open_channel must return HTTP 403 even if included in a batch. Invalid, expired or insufficiently privileged upstream tokens must be rejected by Fiber.
