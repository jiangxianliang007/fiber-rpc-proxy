FROM fabiocicerchia/nginx-lua:1.31.9-alpine3.24.4

# Install the pinned cjson.safe source rock without resolving the LuaRocks manifest.
RUN apk add --no-cache gcc musl-dev coreutils \
    && luarocks --lua-version=5.1 install https://luarocks.org/lua-cjson-2.1.0.10-1.src.rock --deps-mode=none \
    && luajit -e 'package.cpath = "/usr/local/lib/lua/5.1/?.so;" .. package.cpath; assert(require("cjson.safe"))'
