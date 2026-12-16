#!/usr/bin/env bash
# Check out the pinned LuaJIT commit and fail unless HEAD is exactly that commit.
# Called by action.yml before make; tested by scripts/test_env/tests/test_setup_luajit_head.py.
set -eo pipefail
git -C "$LUAJIT_SOURCE" checkout --detach "$LUAJIT_COMMIT"
test "$(git -C "$LUAJIT_SOURCE" rev-parse HEAD)" = "$LUAJIT_COMMIT"
