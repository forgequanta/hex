# Hex on LoongArch64 (loong64) Linux

This branch ports Hex 3.6.1 to LoongArch64: it builds, runs, transcribes, and
packages on Loongnix 25 with a Loongson 3A6000. Everything else in Hex is
unchanged; the changes here are the ones a LoongArch64 build needs.

## What changed, and why

| File | Change | Why |
| --- | --- | --- |
| `src/updater/linux.rs` | `TARGET` and `PACKAGES` arms for `target_arch = "loongarch64"` | Upstream only names `linux-x64` and `linux-arm64`; without the arms the crate does not compile. No release artifact exists for loong64, so the updater never finds one. |
| `src/transcription/gpu_health.rs` | `/usr/lib/loongarch64-linux-gnu` in the ICU search path | Debian multiarch puts Vulkan ICD libraries there; the driver-health fingerprint otherwise misses them. |
| `scripts/build-linux.sh`, `scripts/package-linux.sh` | accept `loongarch64` | Build and package the architecture instead of refusing it. |
| `scripts/package-linux-loong64.sh` | new | nfpm publishes no loong64 binary, so the `.deb` and a portable `.tar.gz` are built with `dpkg-deb`. |
| `.github/release/install-linux.sh`, `scripts/test-install-linux-release.sh` | accept `loongarch64` | Local (source) installs and the 2.3.1-install adoption path work; downloading still fails with "Hex has no linux-loong64 build". |
| `third_party/rune-core`, `third_party/rune-motion`, `Cargo.toml` `[patch]` | vendored `rune-core` with one assertion removed | See below. |
| `scripts/vendor-rune-core.sh` | new | Re-makes the vendored crates when Hex's Rune pin moves. |

### The Rune 128-bit atomic patch

Rune's `Live` refuses to start unless `portable-atomic`'s `AtomicU128` is
lock-free:

```text
Rune Live requires lock-free 128-bit atomics on this CPU
```

That needs `scq` (`target_feature = "scq"`), which Loongson 3A5000 and 3A6000
do not have. `portable-atomic`'s `fallback` feature (on by default) emulates
`AtomicU128` with a sequence lock: publication stays whole and untorn, only
slower. So the port vendors `rune-core` at the pinned Rune revision with that
one assertion removed, and `rune-motion` beside it because `rune-core` depends
on it by path. The `[patch."https://github.com/anomalyco/rune.git"]` section
points every Rune crate at the copy, so the rest of Rune still comes from the
pinned git revision.

When Hex's Rune pin moves, re-make the copies:

```sh
scripts/vendor-rune-core.sh <rev>
```

The script fails loudly if upstream's `Live::new` changed enough that the patch
no longer applies.

## Build

Dependencies (Loongnix 25, all from the official repositories):

```sh
sudo apt install build-essential cmake ninja-build pkg-config clang \
  libasound2-dev libssl-dev libopenblas-dev libvulkan-dev glslc spirv-headers \
  glslang-tools libx11-xcb-dev libxcursor-dev libxi-dev libxrandr-dev \
  libxkbcommon-dev libxkbcommon-x11-dev libwayland-dev libfontconfig1-dev libfreetype-dev
```

A Rust toolchain that knows `loongarch64-unknown-linux-gnu` and is new enough
for the pinned dependencies. This machine uses rustup's 1.100.1 in the user's
home; the distribution's 1.85 is too old for some dependencies.

```sh
cargo build --release --locked \
  --config 'profile.release.lto=false'
```

Do not add `TRANSCRIBE_CMAKE_ARGS="-DGGML_NATIVE=OFF"`: that switch is for
portable x86 builds. On loongarch64 ggml picks `-march=loongarch64 -mlsx -mlasx`
itself, and turning it off only makes inference slower.

The executable lands in `target/release/hex`:

```text
ELF 64-bit LSB pie executable, LoongArch, interpreter /lib64/ld-linux-loongarch-lp64d.so.1
```

## Package

`scripts/package-linux.sh` needs nfpm, which has no loong64 build, so this
branch adds `scripts/package-linux-loong64.sh`:

```sh
mkdir -p dist
scripts/package-linux-loong64.sh target/release/hex 3.6.1 dist
```

It writes:

```text
dist/hex-3.6.1-linux-loong64.deb      # /usr/bin/hex, desktop entry, icons, systemd user unit
dist/hex-3.6.1-linux-loong64.tar.gz   # the same /usr tree, for systems without dpkg
```

Install and run:

```sh
sudo apt install ./dist/hex-3.6.1-linux-loong64.deb
hex app                       # or `hex start`, or the application launcher
hex model install sense_voice_small
```

## Released build

A build of this branch is published at
<https://github.com/forgequanta/hex/releases/tag/v3.6.1-loong64>:

| Artifact | Download |
| --- | --- |
| `.deb` | <https://github.com/forgequanta/hex/releases/download/v3.6.1-loong64/hex-3.6.1-linux-loong64.deb> |
| `.tar.gz` | <https://github.com/forgequanta/hex/releases/download/v3.6.1-loong64/hex-3.6.1-linux-loong64.tar.gz> |

```sh
curl -fLO https://github.com/forgequanta/hex/releases/download/v3.6.1-loong64/hex-3.6.1-linux-loong64.deb
sudo apt install ./hex-3.6.1-linux-loong64.deb
```

The `.deb` depends on `libopenblas0` as well as the libraries the upstream
package names, because `transcribe.cpp` links OpenBLAS on Linux.

## Verified

On Loongnix 25, Loongson 3A6000, 1920×1080 X11 (KWin), no Vulkan driver:

- `hex --version`, `hex status`, `hex model list`
- the window: General, Output, History, Meetings, Annotate, Labs render
  (software Vulkan through `VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json`;
  the LoongGPU driver here exposes no Vulkan device)
- `hex transcribe` with SenseVoice Small on a JFK sample:
  `And so my fellow Americans ask not what your country can do for you, ask what you can do for your country.`
- the hold-shortcut dictation path from `HEX_AUDIO_FIXTURE` through capture,
  transcription, and output: the same sentence, with the CPU backend
- `hex model install` through a Hugging Face mirror or proxy
- the release `.deb` installs, launches, and transcribes; the footer reads
  "Updated by your package manager"
- `scripts/test-install-linux-release.sh` passes on loong64
- `cargo test --bin hex`: 4020 passed. The one failure,
  `transcription::models::tests::installed_only_verification_never_downloads_or_replaces_an_invalid_model`,
  is timing-sensitive and passes when run alone.

The golden-image tests render with this machine's fonts (Noto CJK as the
sans-serif fallback) and its home directory (`~/文档`), so they compare only
on a machine whose fixtures match upstream's; on this one the window itself
renders correctly, which is what matters for the port.

## Notes and limits

- **Updates.** The release service names no `linux-loong64` artifact, so Hex
  never replaces itself here. A package-managed install says so in the footer;
  a source install carries the `source-build` marker.
- **GPU.** Transcription runs on the CPU: this LoongGPU (LG110) driver has no
  Vulkan device, so `transcribe.cpp` reports only the CPU. The window still
  needs a Vulkan driver, and lavapipe (`lvp_icd.json`) works.
- **Audio.** PipeWire's ALSA compatibility loads, but the meeting watcher warns
  `PipeWire is awaiting a fresh graph`; dictation itself uses ALSA and works.
- **Wayland.** Only X11 was exercised here. The Wayland code paths compile and
  are unmodified.
- **Language.** The UI follows the saved `ui_language`; it shows Chinese on
  this machine because that is what Hex's settings chose.
