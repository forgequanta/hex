#!/bin/sh
# Wraps a LoongArch64 (loong64) Linux release executable in a .deb, and writes
# a portable .tar.gz beside it:
#
#   package-linux-loong64.sh <executable> <version> <dist>
#
# writes <dist>/hex-<version>-linux-loong64.deb and
# <dist>/hex-<version>-linux-loong64.tar.gz.
#
# scripts/package-linux.sh builds both the .deb and the .rpm with nfpm, which
# has no loong64 release (goreleaser/nfpm publishes x86_64, aarch64, armv6,
# ppc64le, s390x and riscv64), so this uses dpkg-deb, which every Debian-family
# loong64 system has. The .deb contents and metadata mirror
# packaging/linux/nfpm.yaml; the .tar.gz carries the payload for systems
# without dpkg.
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
[ $# -eq 3 ] || {
  echo "Usage: $0 <executable> <version> <dist>" >&2
  exit 1
}
executable=$(realpath "$1") version=$2 dist=$(realpath "$3")
case "$(uname -m)" in
  loongarch64) ;;
  *)
    echo "This packages a LoongArch64 build; this machine is $(uname -m)." >&2
    exit 1
    ;;
esac
command -v dpkg-deb >/dev/null 2>&1 || {
  echo "Packaging requires dpkg-deb." >&2
  exit 1
}
test "$(head -c 4 "$executable" | od -An -tx1 | tr -d ' ')" = 7f454c46
file "$executable" | grep -q 'ELF 64-bit.*LoongArch' || {
  echo "$executable is not a LoongArch ELF executable." >&2
  exit 1
}

# Debian and RPM order a tilde before a release and allow no hyphen in the
# upstream version: 0.0.0-dev-42 is 0.0.0~dev.42, 2.5.0-beta.1 is 2.5.0~beta.1.
package_version=$(printf '%s' "$version" | sed -e 's/-/~/' -e 's/-/./g')
mkdir -p "$dist"

temporary=$(mktemp -d)
trap 'rm -rf "$temporary"' EXIT HUP INT TERM
package="$temporary/hex_${package_version}_loong64"
mkdir -p "$package/DEBIAN" \
  "$package/usr/bin" \
  "$package/usr/share/applications" \
  "$package/usr/share/icons/hicolor" \
  "$package/usr/lib/systemd/user" \
  "$package/usr/share/licenses/hex" \
  "$package/usr/share/doc/hex"

install -m755 "$executable" "$package/usr/bin/hex"
sed 's#@HEX_BIN@#/usr/bin/hex#g' "$root/packaging/anomaly.hex.desktop" \
  > "$package/usr/share/applications/anomaly.hex.desktop"
cp -R "$root/packaging/linux/icons/hicolor" "$package/usr/share/icons/"
cp "$root/packaging/hex.service" "$package/usr/lib/systemd/user/hex.service"
cp "$root/LICENSE" "$package/usr/share/licenses/hex/LICENSE"
cp "$root/packaging/linux/refresh-desktop.sh" "$package/usr/share/doc/hex/refresh-desktop.sh"

installed_size=$(du -sk --exclude=DEBIAN "$package" | cut -f1)
# Package files are root-owned and not group- or world-writable, as nfpm's
# `file_info` modes make them; keep the executable bit only on hex and the
# postinst scripts below.
find "$package" -type d -exec chmod 0755 {} +
find "$package" -type f -exec chmod 0644 {} +
chmod 0755 "$package/usr/bin/hex" "$package/usr/share/doc/hex/refresh-desktop.sh"
cat > "$package/DEBIAN/control" <<EOF
Package: hex
Version: $package_version
Architecture: loong64
Maintainer: Anomaly <hex@anoma.ly>
Section: utils
Priority: optional
Homepage: https://anoma.ly/hex
Installed-Size: $installed_size
Depends: libc6 (>= 2.36), libgcc-s1, libstdc++6 (>= 12), libasound2t64 | libasound2, libssl3t64 | libssl3, libopenblas0, libvulkan1, libxkbcommon0, libxkbcommon-x11-0, libx11-6, libxcb1, libxcursor1, libxi6, libwayland-client0, curl
Recommends: mesa-vulkan-drivers, wl-clipboard, wtype, xdg-utils
Description: Hex voice dictation: hold a key, speak, and it types.
 Local speech recognition with optional voice commands (Linux beta).
EOF
cat > "$package/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
/usr/share/doc/hex/refresh-desktop.sh
EOF
cp "$package/DEBIAN/postinst" "$package/DEBIAN/postrm"
chmod 0755 "$package/DEBIAN/postinst" "$package/DEBIAN/postrm"

# The user unit's ExecStart is /usr/bin/hex; the payload lands there, so the
# service works after install without a `systemctl --user enable` by hand.

deb="$dist/hex-$version-linux-loong64.deb"
dpkg-deb --root-owner-group -Zxz --build "$package" "$deb" >&2

# The same payload as a tarball, rooted at / like the .deb's file tree, for
# systems that do not use dpkg.
tarball="$dist/hex-$version-linux-loong64.tar.gz"
( cd "$package" && tar -czf "$tarball" ./usr ) >&2

echo "$deb"
echo "$tarball"
