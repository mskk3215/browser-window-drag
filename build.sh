#!/bin/bash
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
output="${1:-"$root/build/Browser Window Drag.app"}"
output_dir="$(dirname -- "$output")"
mkdir -p "$output_dir"
stage="$(mktemp -d "$output_dir/.chrome-window-drag.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Browser Window Drag.app"

mkdir -p "$app/Contents/MacOS"
cp -- "$root/Info.plist" "$app/Contents/Info.plist"
/usr/bin/swiftc -O -warnings-as-errors "$root/ChromeWindowDrag.swift" -o "$app/Contents/MacOS/ChromeWindowDrag"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"

/usr/bin/swift - "$app" "$output" <<'SWIFT'
import Foundation

let files = FileManager.default
let builtApp = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = URL(fileURLWithPath: CommandLine.arguments[2])

do {
    if files.fileExists(atPath: destination.path) {
        let attributes = try files.attributesOfItem(atPath: destination.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let identifier = Bundle(url: builtApp)?.bundleIdentifier,
              Bundle(url: destination)?.bundleIdentifier == identifier else {
            fputs("Refusing to replace an unrelated item at \(destination.path).\n", stderr)
            exit(1)
        }
        _ = try files.replaceItemAt(destination, withItemAt: builtApp, options: .usingNewMetadataOnly)
    } else {
        try files.moveItem(at: builtApp, to: destination)
    }
} catch {
    fputs("Could not install the app: \(error.localizedDescription)\n", stderr)
    exit(1)
}
SWIFT

printf '%s\n' "$output"
