#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

version=1.14.4
case "$(uname -m)" in
  arm64) target=darwin-arm64; digest=0d8c7f5ed5d587b0f1a5e9772a708ec3bfa4ac4c9329604b01d8d9c2ba406838 ;;
  x86_64) target=darwin-amd64-legacy-macos-10.13; digest=4591d9641e4cfda5de331414e8447aac56d10e43e01e413ef1cb8cf0e711a460 ;;
  *) exit 1 ;;
esac
base="sing-box-$version-$target"
archive=".tools/$base.tar.gz"
mkdir -p .tools dist
stage=$(mktemp -d "$PWD/dist/.assemble.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
if [[ ! -f "$archive" ]]; then
  curl --fail --location --proto '=https' --proto-redir '=https' --retry 2 \
    "https://github.com/SagerNet/sing-box/releases/download/v$version/$base.tar.gz" -o "$stage/core.tar.gz"
  echo "$digest  $stage/core.tar.gz" | shasum -a 256 -c -
  mv "$stage/core.tar.gz" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 -c -
swift build -c release -Xswiftc -gnone -Xswiftc -file-prefix-map -Xswiftc "$PWD=/NodeLane" \
  -Xcc -g0 -Xcc "-ffile-prefix-map=$PWD=/NodeLane"
bin=$(swift build -c release --show-bin-path)
app="$stage/NodeLane.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Library/LaunchDaemons"
install -m 644 Resources/Info.plist "$contents/"
install -m 644 Resources/NodeLane.icns Resources/GPL-3.0.txt Resources/sing-box-LICENSE.txt "$contents/Resources/"
install -m 644 .build/checkouts/Yams/LICENSE "$contents/Resources/Yams-LICENSE.txt"
install -m 644 Resources/com.serein431.nodelane.helper.plist "$contents/Library/LaunchDaemons/"
install -m 755 "$bin/NodeLane" "$bin/LaneHelper" "$contents/MacOS/"
strip -S "$contents/MacOS/NodeLane" "$contents/MacOS/LaneHelper"
tar -xOf "$archive" "$base/sing-box" > "$contents/Resources/sing-box"
chmod 755 "$contents/Resources/sing-box"
plutil -lint "$contents/Info.plist" "$contents/Library/LaunchDaemons/com.serein431.nodelane.helper.plist"
identity=${CODE_SIGN_IDENTITY:--}
codesign --force --sign "$identity" --identifier com.serein431.nodelane.core "$contents/Resources/sing-box"
codesign --force --sign "$identity" --identifier com.serein431.nodelane.helper "$contents/MacOS/LaneHelper"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
if [[ -e dist/NodeLane.app ]]; then mv dist/NodeLane.app "$stage/previous.app"; fi
mv "$app" dist/NodeLane.app
ditto -c -k --norsrc --noextattr --keepParent dist/NodeLane.app "$stage/NodeLane.zip"
package="NodeLane-$(uname -m).zip"
mv "$stage/NodeLane.zip" "dist/$package"
(
  cd dist
  shasum -a 256 "$package" > "$package.sha256"
  shasum -a 256 -c "$package.sha256"
)
