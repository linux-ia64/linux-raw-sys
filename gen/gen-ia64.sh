#!/usr/bin/env bash
# Generate linux-raw-sys bindings for IA-64 (ia64), using the in-tree custom
# clang/libclang (which knows the experimental IA64 target) and the real ia64
# uapi headers from the running system mounted at /tmp/epic-t2.
#
# This mirrors gen/src/main.rs::run_bindgen, but for a single architecture
# whose headers are not in mainline Linux anymore.
set -euo pipefail

cd "$(dirname "$0")"   # gen/

RUST_ARCH=ia64
CLANG_TARGET=ia64-unknown-linux
LINUX_INCLUDE=/tmp/ia64-headers-7.1.0/include
LLVM_LIB=/data/dev/ia64/llvm-project/build-llvm/lib
RUSTFMT_BIN=/data/dev/ia64/rust/build/host/rustfmt/bin/rustfmt

export LIBCLANG_PATH="$LLVM_LIB"
export RUSTFMT="$RUSTFMT_BIN"

SRC_ARCH="../src/${RUST_ARCH}"
mkdir -p "$SRC_ARCH"

RUSTFMT_CFG="$(pwd)/bindgen-rustfmt.toml"

# Common blocklist (applied to every module).
COMMON_BLOCK=(
  --blocklist-item '^__UAPI_DEF_.*'
  --blocklist-item 'BITS_PER_LONG'
  --blocklist-item '__BITS_PER_LONG'
  --blocklist-item 'NULL'
)

# Extra blocklist for every module except `general`.
NON_GENERAL_BLOCK=(
  --blocklist-item '^LINUX_VERSION_.*'
  --blocklist-item '__kernel_fd_set'
  --blocklist-item 'fds_bits'
  --blocklist-item '__FD_SETSIZE'
  --blocklist-item '__kernel_sighandler_t'
  --blocklist-item '^F_.*'
  --blocklist-item '^O_.*'
  --blocklist-item '__kernel_fsid_t'
  --blocklist-item '^HUGETLB_FLAG_ENCODE_.*'
  --blocklist-item '^RESOLVE_.*'
)

# Pre-build the ioctl blocklist (applied to every module except `ioctl`).
IOCTL_BLOCK=()
while IFS= read -r line; do
  [ -z "$line" ] && continue
  IOCTL_BLOCK+=( --blocklist-item "$line" )
done < ioctl/generated.txt

ONLY_MOD="${1:-}"

for header in modules/*.h; do
  mod_name="$(basename "$header" .h)"
  if [ -n "$ONLY_MOD" ] && [ "$mod_name" != "$ONLY_MOD" ]; then
    continue
  fi
  out="${SRC_ARCH}/${mod_name}.rs"
  echo ">>> generating ${RUST_ARCH}/${mod_name}.rs"

  EXTRA_BLOCK=()
  [ "$mod_name" != "general" ] && EXTRA_BLOCK+=( "${NON_GENERAL_BLOCK[@]}" )
  [ "$mod_name" != "ioctl" ]   && EXTRA_BLOCK+=( "${IOCTL_BLOCK[@]}" )

  bindgen \
    --rustfmt-configuration-file "$RUSTFMT_CFG" \
    --no-layout-tests \
    --no-doc-comments \
    --default-enum-style=rust_non_exhaustive \
    --use-array-pointers-in-arguments \
    --sort-semantically \
    --use-core \
    --ctypes-prefix crate::ctypes \
    "${COMMON_BLOCK[@]}" \
    "${EXTRA_BLOCK[@]}" \
    --output "$out" \
    "$header" \
    -- \
    --target="$CLANG_TARGET" \
    "-DBITS_PER_LONG=(__SIZEOF_LONG__*__CHAR_BIT__)" \
    -D__WANT_POSIX1B_SIGNALS__ \
    -nostdinc \
    -I "$LINUX_INCLUDE" \
    -I include
done

# --- Wire the ia64 modules into ../src/lib.rs ---------------------------------
# The module dispatch lives in the auto-generated region of lib.rs (which the
# mainline `gen` tool rewrites). ia64 is not in mainline Linux, so we maintain
# its dispatch entries here, in a clearly delimited block that is rewritten in
# place on every run. Re-run this script after running the mainline `gen` tool.
LIB_RS=../src/lib.rs
BEGIN_MARK="// === BEGIN ia64 (maintained by gen/gen-ia64.sh) ==="
END_MARK="// === END ia64 ==="

# Drop any previous ia64 block.
if grep -qF "$BEGIN_MARK" "$LIB_RS"; then
  sed -i "/$BEGIN_MARK/,/$END_MARK/d" "$LIB_RS"
fi
# Trim trailing blank lines left behind.
sed -i -e :a -e '/^\n*$/{$d;N;ba' -e '}' "$LIB_RS"

{
  echo ""
  echo "$BEGIN_MARK"
  for header in modules/*.h; do
    mod_name="$(basename "$header" .h)"
    echo "#[cfg(feature = \"${mod_name}\")]"
    echo "#[cfg(target_arch = \"${RUST_ARCH}\")]"
    echo "#[path = \"${RUST_ARCH}/${mod_name}.rs\"]"
    echo "pub mod ${mod_name};"
  done
  echo "$END_MARK"
} >> "$LIB_RS"

echo "ALL DONE"
