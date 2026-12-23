#!/usr/bin/env bash
# Signs an unsigned IPA with the files made by prepare.py. Runs on macOS.
# Usage: sign.sh <unsigned.ipa> <signing folder> <signed.ipa>
set -euo pipefail

ipa="$1"; signing="$2"; output="$3"
work="$(mktemp -d)"
keychain="${work}/signing.keychain-db"
password="$(uuidgen)"
trap 'security delete-keychain "${keychain}" 2>/dev/null || true; rm -rf "${work}"' EXIT

openssl x509 -inform DER -in "${signing}/dev.cer" -out "${work}/dev.pem"
/usr/bin/openssl pkcs12 -export -inkey "${signing}/dev.key" -in "${work}/dev.pem" \
    -out "${work}/dev.p12" -passout "pass:${password}"
curl --fail --silent --show-error --location -o "${work}/wwdr.cer" \
    https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer

security create-keychain -p "${password}" "${keychain}"
security set-keychain-settings -lut 3600 "${keychain}"
security unlock-keychain -p "${password}" "${keychain}"
security import "${work}/wwdr.cer" -k "${keychain}"
security import "${work}/dev.p12" -k "${keychain}" -P "${password}" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "${password}" "${keychain}" >/dev/null
security list-keychains -d user -s "${keychain}" login.keychain-db
identity="$(security find-identity -v -p codesigning "${keychain}" | awk 'NR==1 {print $2}')"
[[ "${identity}" =~ ^[0-9A-F]{40}$ ]] || { echo "No usable signing identity." >&2; exit 1; }

unzip -q "${ipa}" -d "${work}/app"
app="${work}/app/Payload/Nuvio.app"
widget="${app}/PlugIns/DownloadsWidgetExtension.appex"

sign_bundle() {
    local bundle="$1" profile="$2" name="$3"
    local plist="${work}/${name}.plist" entitlements="${work}/${name}.entitlements"
    cp "${profile}" "${bundle}/embedded.mobileprovision"
    security cms -D -i "${profile}" -o "${plist}"
    local bundle_id team
    bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${bundle}/Info.plist")"
    team="$(/usr/libexec/PlistBuddy -c 'Print :TeamIdentifier:0' "${plist}")"
    /usr/libexec/PlistBuddy \
        -c "Add :application-identifier string ${team}.${bundle_id}" \
        -c "Add :com.apple.developer.team-identifier string ${team}" \
        -c "Add :get-task-allow bool true" \
        -c "Add :keychain-access-groups array" \
        -c "Add :keychain-access-groups:0 string ${team}.${bundle_id}" \
        "${entitlements}" >/dev/null
    codesign --force --sign "${identity}" --keychain "${keychain}" \
        --entitlements "${entitlements}" --generate-entitlement-der "${bundle}"
}

while IFS= read -r -d '' framework; do
    codesign --force --sign "${identity}" --keychain "${keychain}" "${framework}"
done < <(find "${app}/Frameworks" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0)
sign_bundle "${widget}" "${signing}/widget.mobileprovision" widget
sign_bundle "${app}" "${signing}/app.mobileprovision" app
codesign --verify --deep --strict --verbose=2 "${app}"

(cd "${work}/app" && /usr/bin/zip -qry "${work}/signed.ipa" Payload)
mv "${work}/signed.ipa" "${output}"
echo "Signed ${output}"
