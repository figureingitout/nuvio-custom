#!/usr/bin/env bash
# Signs an unsigned IPA with Apple's managed certificate and uploads it to
# TestFlight. Runs on macOS.
# Usage: upload.sh <unsigned.ipa> <build number> <team ID>
set -euo pipefail

ipa="$1"; build_number="$2"; team="$3"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
umask 077
python3 "$(dirname "$0")/private_key.py" "${work}/api.p8"

archive="${work}/Nuvio.xcarchive"
mkdir -p "${archive}/Products/Applications"
unzip -q "${ipa}" -d "${work}/app"
ditto "${work}/app/Payload/Nuvio.app" "${archive}/Products/Applications/Nuvio.app"
app="${archive}/Products/Applications/Nuvio.app"

for plist in "${app}/Info.plist" "${app}/PlugIns/DownloadsWidgetExtension.appex/Info.plist"; do
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${build_number}" "${plist}"
done
# The video libraries are linked into the app itself. The build also embeds an
# empty copy of each one, which Xcode leaves unsigned here and Apple then
# rejects. Leave those out, after checking that they are empty and unused.
otool -L "${app}/Nuvio" "${app}/PlugIns/DownloadsWidgetExtension.appex/DownloadsWidgetExtension" > "${work}/links"
for framework in "${app}/Frameworks/"*.framework; do
    [[ -d "${framework}" ]] || continue
    name="$(basename "${framework}" .framework)"
    size="$(stat -f %z "${framework}/${name}")"
    files="$(find "${framework}" -type f | wc -l | tr -d ' ')"
    if grep -qF "/${name}.framework/" "${work}/links" || (( size > 65536 || files != 2 )); then
        echo "${name}.framework is in use or not empty, so it can't be left out." >&2
        exit 1
    fi
    rm -r "${framework}"
    echo "Left out empty ${name}.framework"
done
rmdir "${app}/Frameworks" 2>/dev/null || true

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${app}/Info.plist")"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${app}/Info.plist")"

/usr/libexec/PlistBuddy \
    -c "Add :ArchiveVersion integer 2" \
    -c "Add :CreationDate date $(date)" \
    -c "Add :Name string Nuvio" \
    -c "Add :SchemeName string iosApp" \
    -c "Add :ApplicationProperties dict" \
    -c "Add :ApplicationProperties:ApplicationPath string Applications/Nuvio.app" \
    -c "Add :ApplicationProperties:Architectures array" \
    -c "Add :ApplicationProperties:Architectures:0 string arm64" \
    -c "Add :ApplicationProperties:CFBundleIdentifier string ${bundle_id}" \
    -c "Add :ApplicationProperties:CFBundleShortVersionString string ${version}" \
    -c "Add :ApplicationProperties:CFBundleVersion string ${build_number}" \
    -c "Add :ApplicationProperties:Team string ${team}" \
    "${archive}/Info.plist" >/dev/null

/usr/libexec/PlistBuddy \
    -c "Add :method string app-store-connect" \
    -c "Add :destination string upload" \
    -c "Add :signingStyle string automatic" \
    -c "Add :teamID string ${team}" \
    -c "Add :manageAppVersionAndBuildNumber bool false" \
    -c "Add :testFlightInternalTestingOnly bool true" \
    "${work}/options.plist" >/dev/null

xcodebuild -exportArchive \
    -archivePath "${archive}" \
    -exportOptionsPlist "${work}/options.plist" \
    -exportPath "${work}/export" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "${work}/api.p8" \
    -authenticationKeyID "${ASC_KEY_ID}" \
    -authenticationKeyIssuerID "${ASC_ISSUER_ID}"
