#!/bin/bash
# Build with this Mac's signing identity and safely update the installed copy.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
target="/Applications/my_applications/RippleType.app"
app=".build/RippleType.app"
identifier="local.havenville.RippleType"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
stop_install() { echo "$1"; exit 1; }

[[ -w "$(dirname "$target")" ]] || stop_install "Cannot write to $(dirname "$target")."
[[ ! -L "$target" && -d "$target" ]] || stop_install "Expected an installed copy at $target."
[[ "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == "$identifier" ]] ||
    stop_install "The existing application is not RippleType."
echo "Building RippleType $version. Please save any unsaved transcript and quit RippleType."
bash build.sh
team_id() { codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
old_team="$(team_id "$target")"
if [[ -n "$old_team" && "$old_team" != "not set" && "$old_team" != "$(team_id "$app")" ]]; then
    stop_install "Signing team changed. Your installed copy was left in place. Check the signing identity in the RippleType cache."
fi

# Let the user finish any recording and quit normally. Never force a quit.
if pgrep -x RippleType >/dev/null; then
    echo "Waiting for you to quit RippleType with Command + Q…"
    while pgrep -x RippleType >/dev/null; do sleep 1; done
fi
stage="$(mktemp -d "$(dirname "$target")/.RippleType.XXXXXXXX")"
cp -R "$app" "$stage/RippleType.app"
codesign --verify --deep --strict "$stage/RippleType.app"
[[ "$(plutil -extract CFBundleShortVersionString raw "$stage/RippleType.app/Contents/Info.plist")" == "$version" ]]
mkdir -p dist
backup="$PWD/dist/RippleType-backup-$(date +%Y%m%d-%H%M%S).zip"
ditto -c -k --keepParent --norsrc "$target" "$backup"
unzip -tq "$backup"
echo "Previous version saved to $backup"
swift - "$stage/RippleType.app" "$target" <<'SWIFT'
import AppKit
let staged = CommandLine.arguments[1], destination = CommandLine.arguments[2]
guard !NSWorkspace.shared.runningApplications.isEmpty,
      NSRunningApplication.runningApplications(withBundleIdentifier: "local.havenville.RippleType").isEmpty else {
    print("Cannot confirm that RippleType has quit. No changes made.")
    exit(1)
}
// A same-volume swap leaves the original in place if the operation fails.
guard renamex_np(staged, destination, UInt32(RENAME_SWAP)) == 0 else {
    perror("Unable to replace RippleType")
    exit(1)
}
SWIFT
codesign --verify --deep --strict "$target"
echo "Installed RippleType $version."
# The previous bundle is already archived in dist.
mv "$stage/RippleType.app" "$PWD/.build/previous-$(basename "$stage").backup"
rmdir "$stage"
open "$target"
swift - "$target" <<'SWIFT'
import AppKit
let target = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
let deadline = Date().addingTimeInterval(12)
repeat {
    if let owner = NSWorkspace.shared.menuBarOwningApplication,
       owner.bundleURL?.resolvingSymlinksInPath().path == target.path, owner.activationPolicy == .regular {
        print("RippleType owns the menu bar. Move the pointer to the top edge to reveal it.")
        exit(0)
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
} while Date() < deadline
print("The update is installed. Could not confirm menu ownership. Focus RippleType and check the top edge.")
SWIFT
