#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] || { [ "$#" -eq 3 ] && [ "$3" != "macos" ]; }; then
    echo "Usage: release/make-appcasts.sh /path/to/release-assets /path/to/Sparkle/bin [macos]" >&2
    exit 64
fi
assets="$(cd "$1" && pwd)"
sparkle_bin="$(cd "$2" && pwd)"
source "$here/update-channel.sh"

version="$(plutil -extract CFBundleShortVersionString raw "$here/../macos/Info.plist")"
macos_build="$(plutil -extract CFBundleVersion raw "$here/../macos/Info.plist")"
bundle_id="$(plutil -extract CFBundleIdentifier raw "$here/../macos/Info.plist")"
macos_minimum="$(plutil -extract LSMinimumSystemVersion raw "$here/../macos/Info.plist")"
windows_build="$(awk -F '"' '/VALUE "ProductVersion"/ {print $4}' "$here/../windows/diktovka.rc")"

make_appcast() {
    local platform="$1" account="$2" key="$3" feed="$4" build="$5" filename="$6"
    local package="$assets/$filename" signature
    if [ "$("$sparkle_bin/generate_keys" --account "$account" -p)" != "$key" ]; then
        echo "Keychain update key for $account differs from the one embedded in Diktovka." >&2
        exit 1
    fi
    signature="$("$sparkle_bin/sign_update" --account "$account" -p "$package")"
    "$sparkle_bin/sign_update" --account "$account" --verify "$package" "$signature"
    python3 - "$assets" "$platform" "$feed" "$version" "$build" "$filename" "$signature" "$bundle_id" "$macos_minimum" <<'PY'
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

directory, platform, feed, version, build, name, signature, bundle_id, macos_minimum = sys.argv[1:]
namespace = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", namespace)

def sparkle(name):
    return f"{{{namespace}}}{name}"

release_url, _ = feed.split("/latest/download/", 1)
rss = ET.Element("rss", version="2.0")
channel = ET.SubElement(rss, "channel")
ET.SubElement(channel, "title").text = "Diktovka"
ET.SubElement(channel, "link").text = f"{release_url}/tag/v{version}"
ET.SubElement(channel, "description").text = "Diktovka yangilanishlari"
item = ET.SubElement(channel, "item")
ET.SubElement(item, "title").text = f"Diktovka {version}"
ET.SubElement(item, "link").text = f"{release_url}/tag/v{version}"
ET.SubElement(item, sparkle("version")).text = build
ET.SubElement(item, sparkle("shortVersionString")).text = version
attributes = {
    "url": f"{release_url}/download/v{version}/{name}",
    "length": str((Path(directory) / name).stat().st_size),
    "type": "application/octet-stream",
    sparkle("edSignature"): signature,
}
if platform == "macos":
    ET.SubElement(channel, sparkle("bundleIdentifier")).text = bundle_id
    ET.SubElement(item, sparkle("minimumSystemVersion")).text = macos_minimum
else:
    ET.SubElement(item, sparkle("minimumSystemVersion")).text = "10.0"
    attributes[sparkle("os")] = "windows-x64"
    attributes[sparkle("version")] = build
    attributes[sparkle("shortVersionString")] = version
ET.SubElement(item, "enclosure", attributes)
ET.indent(rss, space="  ")
ET.ElementTree(rss).write(Path(directory) / f"appcast-{platform}.xml", encoding="utf-8", xml_declaration=True)
PY
}

make_appcast macos Diktovka-macOS "$macos_update_key" "$macos_appcast" "$macos_build" "Diktovka-macOS-$version-app.zip"
if [ "${3:-}" != macos ]; then
    make_appcast windows Diktovka-Windows "$windows_update_key" "$windows_appcast" "$windows_build" "Diktovka-Windows-x64-$version.exe"
fi
"$sparkle_bin/sign_update" --account Diktovka-macOS "$assets/appcast-macos.xml"
"$sparkle_bin/sign_update" --account Diktovka-macOS --verify "$assets/appcast-macos.xml"
