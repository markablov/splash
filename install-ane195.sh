#!/bin/sh
# Install the ANE-fix build Splash 1.9.1-m1-ane195 (paperniuk/splash#195 fix
# 47652778) on an Apple Silicon Mac. No Xcode, no compiling.
#
#   curl -fsSL https://github.com/markablov/splash/releases/download/1.9.1-m1-ane195/install-ane195.sh | sh
#
# Downloads the CI-built archive from the markablov/splash fork, checks its
# SHA-256, unpacks it under ~/Library/Application Support/Splash-M1/1.9.1-m1-ane195
# beside the existing 1.9.1-m1, and repoints `current` at it, so the old build
# stays as a rollback. Model weights live in the Hugging Face cache and are
# not re-downloaded. This never touches an official `splash` from Homebrew.
#
# Stop the running server first: repointing `current` under a live server is
# refused below. In PowerShell on the Windows box: `splash-stop`.
#
#   SPLASH_M1_BASE_URL  download base override (default: the fork's release)
#   SPLASH_M1_HOME      install directory (default: ~/Library/Application Support/Splash-M1)
#   SPLASH_BIN_DIR      where to put `splash-m1` (default: Homebrew bin or ~/.local/bin)
set -eu

VERSION=1.9.1-m1-ane195
NAME="splash-$VERSION-arm64-macos26"
BASE=${SPLASH_M1_BASE_URL:-"https://github.com/markablov/splash/releases/download/$VERSION"}
URL="$BASE/$NAME.tar.gz"
APP=${SPLASH_M1_HOME:-"$HOME/Library/Application Support/Splash-M1"}

fail() { echo "splash-m1 install: $*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || fail "needs an Apple Silicon Mac."
os=$(sw_vers -productVersion)
major=${os%%.*}
minor=${os#"$major"}
minor=${minor#.}
minor=${minor%%.*}
[ -n "$minor" ] || minor=0
[ "$major" -gt 26 ] 2>/dev/null || { [ "$major" -eq 26 ] && [ "$minor" -ge 4 ]; } \
    || fail "needs macOS 26.4 or newer; this Mac runs $os."

if pgrep -f 'Splash-M1/.*server[/.]server' >/dev/null 2>&1; then
    fail "a splash-m1 server is still running; stop it first (PowerShell: splash-stop), then run this again."
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
echo "Downloading $NAME.tar.gz ..."
curl -fL --progress-bar "$URL" -o "$tmp/$NAME.tar.gz" || fail "download failed: $URL"
curl -fsSL "$URL.sha256" -o "$tmp/sha256" || fail "checksum download failed"
want=$(tr -d '[:space:]' < "$tmp/sha256")
got=$(shasum -a 256 "$tmp/$NAME.tar.gz" | awk '{print $1}')
[ "$want" = "$got" ] || fail "checksum mismatch (expected $want, got $got)"

mkdir -p "$APP"
rm -rf "$APP/$VERSION.partial"
mkdir "$APP/$VERSION.partial"
tar -xzf "$tmp/$NAME.tar.gz" -C "$APP/$VERSION.partial" --strip-components 1
xattr -dr com.apple.quarantine "$APP/$VERSION.partial" 2>/dev/null || true
rm -rf "$APP/$VERSION"
mv "$APP/$VERSION.partial" "$APP/$VERSION"
ln -sfn "$VERSION" "$APP/current"

if [ -n "${SPLASH_BIN_DIR:-}" ]; then
    bin=$SPLASH_BIN_DIR
elif [ -d /opt/homebrew/bin ] && [ -w /opt/homebrew/bin ]; then
    bin=/opt/homebrew/bin
else
    bin="$HOME/.local/bin"
fi
mkdir -p "$bin"
cat > "$bin/splash-m1" <<EOF
#!/bin/sh
export PYTHONDONTWRITEBYTECODE=1
exec "$APP/current/python/bin/python3" -u "$APP/current/install/launcher.py" "\$@"
EOF
chmod 0755 "$bin/splash-m1"

"$bin/splash-m1" --version
cat <<'EOF'

Installed. Now recalibrate the Neural Engine FFN split once for Muse
Glimmer (dense models only; MoE models such as Flash-Next do not use it).
The old build's stored calibration is bad, so do not just start normally
first. In a Mac Terminal, with the server stopped, run this once:

  splash-m1 serve --model meta-models/Muse-Glimmer-1.5-30B-GGUF:INT4-Q4_K \
    --host 0.0.0.0 --port 8080 --api-key 1234 \
    --default-reasoning-effort xhigh --max-context 1M \
    --idle-release 10m --weights auto --recalibrate-ane

Wait for a log line like "Neural Engine FFN split at share ..." (about a
minute; no ANECCompile() FAILED, no --ane-ffn-share needed), then Ctrl+C.
Later starts use the stored calibration, e.g. launch pi normally.

Rollback, server stopped:
  ln -sfn 1.9.1-m1 "$HOME/Library/Application Support/Splash-M1/current"
EOF
