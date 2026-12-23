FROM fabiocicerchia/nginx-lua:1.30.9-alpine3.25.0

RUN --mount=type=secret,id=ca_bundle,target=/etc/ssl/certs/ca-certificates.crt \
    apk add --no-cache lua5.1-cjson \
    && ln -s /usr/lib/lua/5.1/cjson.so /usr/local/lib/lua/5.1/cjson.so \
    && luajit -e 'assert(require("cjson.safe"))'

COPY --chmod=755 configure-upstream.sh /docker-entrypoint.d/40-configure-upstream.sh
