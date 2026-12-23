set -euo pipefail
bundle_id=com.shu39a.amadaoffline
build_root="$PWD/build"
mkdir -p "$build_root/ios/ipa"
# Read the matching profile installed by Codemagic's ios_signing step.
python3 - "$bundle_id" "$build_root" <<'PY'
import pathlib, plistlib, subprocess, sys
bundle_id, output = sys.argv[1:]
library = pathlib.Path.home() / "Library"
profiles = []
for directory in ("MobileDevice/Provisioning Profiles", "Developer/Xcode/UserData/Provisioning Profiles"):
    for path in (library / directory).glob("*.mobileprovision"):
        profile = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", str(path)]))
        entitlements = profile["Entitlements"]
        prefix = profile["ApplicationIdentifierPrefix"][0]
        if entitlements["application-identifier"] == prefix + "." + bundle_id and not entitlements.get("get-task-allow") and not profile.get("ProvisionedDevices") and not profile.get("ProvisionsAllDevices"):
            profiles.append(profile)
if not profiles:
    sys.exit("No matching App Store distribution profile installed")
profile = max(profiles, key=lambda p: p["ExpirationDate"])
team, uuid = profile["TeamIdentifier"][0], profile["UUID"]
options = dict(method="app-store-connect", signingStyle="manual", teamID=team, provisioningProfiles={bundle_id: uuid}, manageAppVersionAndBuildNumber=False)
root = pathlib.Path(output)
(root / "ExportOptions.plist").write_bytes(plistlib.dumps(options))
(root / "team").write_text(team)
(root / "profile").write_text(uuid)
PY
# v4.0: 失敗したときに、最初のエラー行をログの最後にまとめて出す(Codemagicの結果から原因が分かるように)
if ! xcodebuild -project SheetMaster.xcodeproj -scheme SheetMaster -configuration Release -destination 'generic/platform=iOS' -archivePath "$build_root/SheetMaster.xcarchive" SHEET_MASTER_BUILD_NUMBER="${PROJECT_BUILD_NUMBER:?}" SHEET_MASTER_SIGNING_TEAM="$(cat "$build_root/team")" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Distribution" PROVISIONING_PROFILE_SPECIFIER="$(cat "$build_root/profile")" archive 2>&1 | tee "$build_root/xcodebuild.log"; then
  echo "===== xcodebuild のエラー(最初の40件) ====="
  grep -E "error:|ARCHIVE FAILED|The following build commands failed" "$build_root/xcodebuild.log" | head -40 || true
  exit 65
fi
archived_app="$build_root/SheetMaster.xcarchive/Products/Applications/SheetMaster.app/Info.plist"
test "$(plutil -extract CFBundleShortVersionString raw "$archived_app")" = "5.0.102"
test "$(plutil -extract CFBundleIdentifier raw "$archived_app")" = "$bundle_id"
test "$(plutil -extract CFBundleVersion raw "$archived_app")" = "$PROJECT_BUILD_NUMBER"
xcodebuild -exportArchive -archivePath "$build_root/SheetMaster.xcarchive" -exportOptionsPlist "$build_root/ExportOptions.plist" -exportPath "$build_root/ios/ipa"

