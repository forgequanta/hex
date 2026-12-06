#!/bin/sh
# Copies Rune's `rune-core` and its one path dependency `rune-motion` from the
# revision Hex pins into `third_party/` for the LoongArch64 port, and removes
# the 128-bit-atomic assertion that would otherwise refuse to start on a
# Loongson 3A5000/3A6000 (no `scq`, so no lock-free `AtomicU128`).
#
# Hex's `[patch."https://github.com/anomalyco/rune.git"]` points at the copies,
# so every other Rune crate keeps coming from the pinned git revision.
#
# Usage: scripts/vendor-rune-core.sh [rev]
# Bump `rev` with the `rune*` pins in Cargo.toml and Cargo.lock, as Rune's
# README says; the script reads it from Cargo.toml when it is not given.
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
rev=${1:-$(sed -n 's#^rune-motion = { git = "https://github.com/anomalyco/rune.git", rev = "\(.*\)" }#\1#p' "$root/Cargo.toml")}
[ -n "$rev" ] || {
  echo "Could not read Rune's revision from Cargo.toml; pass it as the argument." >&2
  exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM

echo "Fetching rune $rev..." >&2
git -C "$work" init --quiet
git -C "$work" fetch --quiet --depth 1 https://github.com/anomalyco/rune.git "$rev"
git -C "$work" archive FETCH_HEAD | tar -x -C "$work"

for crate in rune-core rune-motion; do
  rm -rf "$root/third_party/$crate/src"
  cp -R "$work/crates/$crate/src" "$root/third_party/$crate/src"
  chmod -R u+w "$root/third_party/$crate"
done

# The port's only divergence from upstream: `live.rs` asserts lock-free 128-bit
# atomics, which this CPU family does not have. See the comment it leaves.
python3 - "$root/third_party/rune-core/src/live.rs" "$rev" <<'PY'
import sys
path, rev = sys.argv[1], sys.argv[2]
source = open(path).read()
old = """    pub fn new(value: T) -> Self {
        // Wasm without the atomics feature has one thread, so portable-atomic's fallback can't tear.
        assert!(
            cfg!(all(target_family = "wasm", not(target_feature = "atomics"))) || AtomicU128::is_lock_free(),
            "Rune Live requires lock-free 128-bit atomics on this CPU"
        );
        Self { source: Source::new(value.encode().unwrap_or(0)), _t: PhantomData }
    }"""
new = """    pub fn new(value: T) -> Self {
        // Upstream asserts `AtomicU128::is_lock_free()` here, so a desktop CPU without a 128-bit
        // compare-and-swap never runs Rune. LoongArch64 before `scq` (the Loongson 3A5000/3A6000)
        // is such a CPU: portable-atomic's `fallback` feature emulates `AtomicU128` with a
        // sequence lock, so publication is still whole and untorn, only slower, and the
        // assertion would refuse a CPU that works.
        Self { source: Source::new(value.encode().unwrap_or(0)), _t: PhantomData }
    }"""
if old not in source:
    sys.exit(
        f"live.rs at rune {rev} no longer matches the expected `Live::new`; "
        "re-apply the LoongArch64 patch by hand."
    )
open(path, "w").write(source.replace(old, new))
PY

echo "Vendored rune-core and rune-motion from rune $rev." >&2
