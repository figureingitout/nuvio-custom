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
