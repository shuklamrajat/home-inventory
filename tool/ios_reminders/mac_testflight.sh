#!/usr/bin/env bash
# Builds one app, signed for the App Store, on a Mac at a desk and uploads it
# to App Store Connect, where it shows in TestFlight for internal testers.
# The same steps as .github/workflows/testflight.yml, for when the Mac does it.
# It never sends anything to App Review and never touches a version in review.
#
# Usage, from the repository's root, on a clean checkout of update/nine-fixes:
#   KEY_PATH=/path/to/AuthKey_23CY62U443.p8 \
#     tool/ios_reminders/mac_testflight.sh <app> <app dir> <build number>
#
# Needs: Xcode, Flutter, and the App Store Connect key file. Nothing is
# installed. It makes its own certificate, profile and keychain and removes
# all three at the end, also when it fails.
#
# What could go wrong, written down first:
#   1. Changes that aren't on GitHub end up in a build: it stops.
#   2. The build number was used before, or isn't higher: Apple refuses the
#      upload and says so.
#   3. The test banner id ships, or none: the real one is read from
#      testflight.yml, and it stops if it isn't there.
#   4. The Mac's own keychains drop out of the search list: the list is
#      read first and put back at the end.
#   5. It fails halfway and leaves a certificate at Apple: removed on exit.
#   6. The disk fills up: it checks first, and deletes the
#      archive and Xcode's own build files for it after.
#   7. The signing edit to project.pbxproj gets committed: put back on exit.
set -euo pipefail
app=$1 dir=$2 build=$3
: "${KEY_PATH:?Set KEY_PATH to the AuthKey .p8 file}"
export KEY_PATH KEY_ID=${KEY_ID:-23CY62U443} ISSUER_ID=${ISSUER_ID:-6c533719-2e08-486f-a289-b5af02a9047e} TEAM_ID=BTHTLB8L65
export BUNDLE=com.studioswiddle.$app
here=$(cd "$(dirname "$0")" && pwd)
head -n 1 "$KEY_PATH" | grep -q -- '-----BEGIN PRIVATE KEY-----' || { echo "STOPPED: $KEY_PATH isn't a .p8 key"; exit 2; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "STOPPED: this checkout has changes of its own"; exit 2; }
banner=$(grep -F "$BUNDLE" .github/workflows/testflight.yml | grep -oE 'ca-app-pub-[0-9]+/[0-9]+' | head -n 1) || true
[ -n "$banner" ] || { echo "STOPPED: no banner id for $app in testflight.yml"; exit 2; }
free=$(( $(df -k . | awk 'NR==2 {print $4}') / 1048576 ))
[ "$free" -ge "${MIN_FREE_GB:-4}" ] || { echo "STOPPED: $free GB free, and a release build needs about ${MIN_FREE_GB:-4}"; exit 2; }

work=$(mktemp -d); chmod 700 "$work"; sign=$work/sign kc=$work/ci-signing.keychain-db
pbx=$dir/ios/Runner.xcodeproj/project.pbxproj
chains=(); while IFS= read -r line; do chains+=("$line"); done < <(security list-keychains -d user | sed 's/^ *"//; s/"$//')
profile=''
tidy() {
  set +e
  python3 "$here/asc_plain.py" cleanup "$sign" || echo "NOTE: couldn't remove this run's certificate or profile at Apple, see $sign/state.json"
  security list-keychains -d user -s "${chains[@]}"
  security delete-keychain "$kc" 2>/dev/null
  [ -n "$profile" ] && rm -f "$HOME/Library/MobileDevice/Provisioning Profiles/$profile.mobileprovision" "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/$profile.mobileprovision"
  git checkout -q -- "$dir/ios" # it was clean at the start
  rm -rf "$work/app.xcarchive" "$work/derived" "$work/export" "$sign"/dist.* "$sign"/cert.*
}
trap tidy EXIT
command -v caffeinate >/dev/null && { caffeinate -i -w $$ & }

echo "$app build $build from $(git rev-parse --short HEAD), $(grep '^version' "$dir/pubspec.yaml"), $(flutter --version 2>/dev/null | head -n 1)"
(cd "$dir" && flutter pub get --offline --enforce-lockfile >/dev/null \
  && flutter build ios --release --config-only --no-codesign --build-number="$build" --dart-define=ADMOB_BANNER_ID="$banner")

python3 "$here/asc_plain.py" setup "$BUNDLE" "$sign"
state() { python3 -c "import json, sys; print(json.load(open('$sign/state.json'))[sys.argv[1]])" "$1"; }
name=$(state profile_name) profile=$(state profile_uuid)
pass=$(/usr/bin/openssl rand -hex 16)
security create-keychain -p "$pass" "$kc"
security set-keychain-settings -lut 7200 "$kc"
security unlock-keychain -p "$pass" "$kc"
/usr/bin/openssl x509 -inform DER -in "$sign/cert.cer" -out "$sign/cert.pem"
/usr/bin/openssl pkcs12 -export -inkey "$sign/dist.key" -in "$sign/cert.pem" -out "$sign/dist.p12" -passout "pass:$pass"
security import "$sign/dist.p12" -k "$kc" -P "$pass" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$kc" >/dev/null
security list-keychains -d user -s "$kc" "${chains[@]}"
rm -f "$sign/dist.key" "$sign/dist.p12"
for d in "$HOME/Library/MobileDevice/Provisioning Profiles" "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; do
  mkdir -p "$d"; cp "$sign/profile.mobileprovision" "$d/$profile.mobileprovision"
done

# Only the app target: on the xcodebuild line it would reach the packages too.
PBX=$pbx PROFILE_NAME=$name python3 - <<'PY'
import os, re
p, b, name, team = (os.environ[k] for k in ("PBX", "BUNDLE", "PROFILE_NAME", "TEAM_ID"))
s, n = open(p).read(), 0
def fix(m):
    global n
    body = m.group(0)
    if f"PRODUCT_BUNDLE_IDENTIFIER = {b};" not in body:
        return body
    n += 1
    body = re.sub(r"\s*CODE_SIGN_STYLE = \w+;", "", body)
    body = re.sub(r'\s*"?CODE_SIGN_IDENTITY(\[[^]]*\])?"? = [^;]*;', "", body)
    body = re.sub(r"\s*(PROVISIONING_PROFILE_SPECIFIER|DEVELOPMENT_TEAM) = [^;]*;", "", body)
    add = (f'\n\t\t\t\tCODE_SIGN_STYLE = Manual;\n\t\t\t\tCODE_SIGN_IDENTITY = "Apple Distribution";'
           f'\n\t\t\t\tDEVELOPMENT_TEAM = {team};\n\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = "{name}";')
    return body.replace("buildSettings = {", "buildSettings = {" + add, 1)
s = re.sub(r"buildSettings = \{.*?\n\t\t\t\};", fix, s, flags=re.S)
assert n, "no build configuration with the app's bundle id"
open(p, "w").write(s)
PY

log=$work/build.log
run() { "$@" > "$log" 2>&1 || { tail -n 40 "$log"; echo "FAIL $1 $2, whole log: $log"; exit 1; }; }
run xcodebuild -workspace "$dir/ios/Runner.xcworkspace" -scheme Runner -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$work/app.xcarchive" -derivedDataPath "$work/derived" archive OTHER_CODE_SIGN_FLAGS="--keychain $kc"
info=$work/app.xcarchive/Products/Applications/Runner.app/Info.plist
echo "archived $(plutil -extract CFBundleIdentifier raw "$info") $(plutil -extract CFBundleShortVersionString raw "$info") ($(plutil -extract CFBundleVersion raw "$info"))"
cat > "$work/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key><dict><key>$BUNDLE</key><string>$name</string></dict>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
run xcodebuild -exportArchive -archivePath "$work/app.xcarchive" -exportOptionsPlist "$work/export.plist" \
  -exportPath "$work/export" -authenticationKeyPath "$KEY_PATH" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER_ID"
echo "UPLOADED $app build $build to TestFlight. Nothing was sent to review."
