#!/bin/sh
# Builds farvater-core's iOS bindings into Frameworks/FarvaterCore.xcframework and regenerates the
# open-source licenses page (App/Resources/licenses.txt).
# Needs Go, upstream gomobile (golang.org/x/mobile, not a fork) and Xcode.
set -e
APP=$(cd "$(dirname "$0")/.." && pwd)
CORE=${FARVATER_CORE:-"$HOME/Desktop/проекты iOS/Farvater/farvater-core"}
GOMOBILE=${GOMOBILE:-"$HOME/go/bin-xmobile/gomobile"}
# gomobile runs the go on PATH and ignores go.mod's toolchain line; use that
# toolchain so the bindings get its standard library (security fixes).
GO=$(cd "$CORE" && go env GOROOT)/bin/go

# Built from a copy at a fixed, neutral path: Go records module directories in
# the binary's build info, and the developer's home folder has no business in a
# shipped app.
WORK=/tmp/farvater-core
SHIM=$(mktemp -d)
trap 'rm -rf "$SHIM" "$WORK"' EXIT
rm -rf "$WORK"
rsync -a --exclude .git --exclude local "$CORE/" "$WORK/"

# gomobile runs `go mod tidy`, which also loads tests of dependencies; those
# import packages that farvater-core's clean-room shim leaves out on purpose.
# For Apple targets gomobile sets GOFLAGS itself (GOFLAGS=-e is lost, unlike
# the Android build), so a `go` shim adds -e to that one command.
cat > "$SHIM/go" <<SH
#!/bin/sh
if [ "\$1" = mod ] && [ "\$2" = tidy ]; then shift 2; exec "$GO" mod tidy -e "\$@"; fi
exec "$GO" "\$@"
SH
chmod +x "$SHIM/go"
export PATH="$SHIM:$(dirname "$GOMOBILE"):$(dirname "$GO"):$PATH"

cd "$WORK"
echo "core: building with $("$GO" version | awk '{print $3}')"
nice -n 10 "$GOMOBILE" bind -target=ios/arm64,iossimulator/arm64 -iosversion 17.0 -trimpath \
  -ldflags="-s -w" -o "$APP/Frameworks/FarvaterCore.xcframework" ./mobile
echo "core: $(du -sh "$APP/Frameworks/FarvaterCore.xcframework" | cut -f1)"

# The open-source licenses page (App/Resources/licenses.txt).
HEV="$APP/hev-socks5-tunnel"
{
  echo "Farvater for iOS includes the following open-source software."
  echo
  ./tools/licenses.sh
  printf '==== hev-socks5-tunnel ====\n\n'; cat "$HEV/LICENSE"; echo
  printf '==== hev-socks5-core ====\n\n'; cat "$HEV/src/core/LICENSE"; echo
  printf '==== hev-task-system ====\n\n'; cat "$HEV/third-part/hev-task-system/LICENSE"; echo
  printf '==== lwIP ====\n\n'; cat "$HEV/third-part/lwip/LICENSE"; echo
  printf '==== yaml (a branch of libyaml) ====\n\n'; cat "$HEV/third-part/yaml/License"; echo
  printf '==== libyaml ====\n\n'; cat "$APP/licenses/libyaml.txt"; echo
  printf '==== Geologica (font) ====\n\n'; cat "$APP/licenses/OFL-Geologica.txt"; echo
  printf '==== Martian Mono (font) ====\n\n'; cat "$APP/licenses/OFL-MartianMono.txt"; echo
} > "$APP/App/Resources/licenses.txt"
echo "licenses: $(wc -c < "$APP/App/Resources/licenses.txt") bytes"
