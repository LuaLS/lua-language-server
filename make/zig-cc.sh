#!/usr/bin/env bash
set -eu

target=$1
shift
driver=c++
args=()
for arg in "$@"; do
    case "$arg" in
        *.c) driver=cc ;;
        -lstdc++fs|-lstdc++|-Wl,-Bstatic|-Wl,-Bdynamic|-static-libgcc) continue ;;
    esac
    args+=("$arg")
done
exec zig "$driver" -target "$target" "${args[@]}"
