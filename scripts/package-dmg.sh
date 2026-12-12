#!/bin/sh
set -eu

app=${1:?Usage: package-dmg.sh path/to/SecVisualHost.app path/to/output.dmg}
output=${2:?Usage: package-dmg.sh path/to/SecVisualHost.app path/to/output.dmg}
test -d "$app"
mkdir -p "$(dirname "$output")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT HUP INT TERM

ditto "$app" "$stage/SecVisual Host.app"
# Public previews should not expose a personal development certificate in the
# distributed binary. This is not a substitute for Developer ID notarization.
codesign --force --deep --sign - "$stage/SecVisual Host.app"
codesign --verify --deep --strict "$stage/SecVisual Host.app"
ditto "$(dirname "$0")/../ThirdPartyLicenses" "$stage/ThirdPartyLicenses"
ln -s /Applications "$stage/Applications"
cat > "$stage/READ ME.txt" <<'EOF'
SecVisual Preview

Drag SecVisual Host to Applications. The iPhone/iPad Receiver is not in this
DMG; build and install it from the GitHub source with your own Apple development
team. Both devices must be on a reachable local network.

This experimental Mac app uses the private CGVirtualDisplay API. This preview
is ad hoc signed, not notarized for public distribution. macOS may
refuse to open it. See the README on GitHub before installing.
EOF

hdiutil create -volname 'SecVisual Preview' -srcfolder "$stage" -format UDZO -ov "$output"
hdiutil verify "$output"
