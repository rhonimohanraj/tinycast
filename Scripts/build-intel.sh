#!/bin/bash
# Build an x86_64 Tinycast.app without full Xcode, taking compiled resources from a released app of the
# same version. Usage: build-intel.sh <released Contents dir> <SwiftUI macro plugin dir> <output .app>
set -euo pipefail

CONTENTS="${1:?released Contents directory}" PLUGINS="${2:?macro plugin directory}" APP="${3:?output .app}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${TINYCAST_INTEL_WORK:-$ROOT/build/intel}"
IDENTITY="${SIGNING_IDENTITY:--}"
mkdir -p "$WORK"

# A copy, because xcstrings need Xcode's compiler and the app target must become an executable.
rsync -a --delete --exclude .git --exclude build --exclude .build --exclude website "$ROOT/" "$WORK/src/"
cd "$WORK/src"
python3 - <<'PY'
import re
s = open("Package.swift").read()
s = re.sub(r'\.process\("Resources/(Localizable|InfoPlist)\.xcstrings"\),?\s*', "", s)
s = re.sub(r',\s*resources: \[\s*\.copy\("Resources/EmojiKeywords"\),\s*\.copy\("Resources/NowPlaying\.js"\)\s*\]', "", s)
s = s.replace('"TinycastCloud.entitlements"\n            ]', '"TinycastCloud.entitlements", "Resources"\n            ]')
s = re.sub(r'\.target\(\s*name: "Tinycast",', '.executableTarget(name: "Tinycast",', s)
s = s[:s.index("        .testTarget(")].rstrip().rstrip(",") + "\n    ]\n)\n"
open("Package.swift", "w").write(s)
p = "Packages/CalculatorEngine/Package.swift"
s = open(p).read()
s = s.replace('resources: [.process("Resources")]', 'exclude: ["Resources"]')
s = re.sub(r',\s*\.testTarget\(name: "CalculatorEngineTests".*?\)', "", s)
open(p, "w").write(s)
# The sources hide the entry point, and pick package paths, whenever SwiftPM is the builder.
import pathlib
for path in pathlib.Path("Tinycast").rglob("*.swift"):
    text = path.read_text()
    if "SWIFT_PACKAGE" in text:
        path.write_text(re.sub(r"#if (!?)SWIFT_PACKAGE\b", lambda m: "#if true" if m[1] else "#if false", text))
PY
cat > Packages/CalculatorEngine/Sources/CalculatorEngine/ModuleBundle.swift <<'SWIFT'
import Foundation

extension Bundle {
    /// Stands in for the accessor Xcode generates; the app embeds the released resource bundle.
    static let module: Bundle =
        Bundle.main.url(forResource: "CalculatorEngine_CalculatorEngine", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? .main
}
SWIFT

ARGS=(-c release --triple x86_64-apple-macosx26.0 --scratch-path "$WORK/scratch")
for PLUGIN in "$PLUGINS"/*.dylib; do
    ARGS+=(-Xswiftc -load-plugin-library -Xswiftc "$PLUGIN")
done
swift build "${ARGS[@]}"
BIN="$(swift build "${ARGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP"
ditto "$CONTENTS" "$APP/Contents"
# Upstream's profile and seals belong to its Developer ID, which this build cannot use.
rm -rf "$APP/Contents/embedded.provisionprofile" "$APP/Contents/_CodeSignature" \
    "$APP/Contents/Helpers/Tinycast Dictation.app/Contents/_CodeSignature" \
    "$APP/Contents/Resources/CalculatorEngine_CalculatorEngine.bundle/Contents/_CodeSignature"
DICTATION="$APP/Contents/Helpers/Tinycast Dictation.app"
install -m 755 "$BIN/Tinycast" "$APP/Contents/MacOS/Tinycast"
install -m 755 "$BIN/ClipboardTextHelper" "$BIN/FileIndexHelper" "$APP/Contents/Helpers/"
install -m 755 "$BIN/DictationHelper" "$DICTATION/Contents/MacOS/Tinycast Dictation"
for BINARY in "$APP/Contents/MacOS/Tinycast" "$APP/Contents/Helpers/ClipboardTextHelper" \
    "$APP/Contents/Helpers/FileIndexHelper" "$DICTATION/Contents/MacOS/Tinycast Dictation"; do
    strip -x "$BINARY" 2>/dev/null
    [ "$(lipo -archs "$BINARY")" = x86_64 ] || { echo "${BINARY##*/} is not x86_64" >&2; exit 1; }
done

xattr -cr "$APP"
sign() { codesign --force --options runtime --timestamp=none -s "$IDENTITY" "$@"; }
sign "$APP/Contents/Resources/CalculatorEngine_CalculatorEngine.bundle"
sign "$APP/Contents/Helpers/ClipboardTextHelper"
sign "$APP/Contents/Helpers/FileIndexHelper"
sign "$DICTATION"
sign --entitlements "$ROOT/Tinycast/Tinycast.entitlements" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"
