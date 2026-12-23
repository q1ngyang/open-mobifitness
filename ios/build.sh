#!/bin/bash
# Run only inside the verified external working copy. No upload or signing step.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]] || { echo 'Requires the designated Mac' >&2; exit 1; }
: "${OPENMOBI_HOST_UUID:?Expected Mac hardware UUID required}"
: "${OPENMOBI_VOLUME_UUID:?Expected external volume UUID required}"
: "${DEV_TEMP_BASE:?Set the verified Developer/OpenMOBI path}"
: "${OPENMOBI_BATCH:?Set the private batch identifier}"
: "${OPENMOBI_SOURCE:?Set the verified snapshot SHA256}"
[[ "$OPENMOBI_BATCH" =~ ^test-[0-9]+$ && "$OPENMOBI_SOURCE" =~ ^[a-f0-9]{64}$ ]]
mode=${1:-}
case "$mode" in
    check|feedback|autopip|device|ordinary|plain|test|home|dashboard|pip|availability|unit|transfer|profiles|calendar|reports|statistics|periods|curve|matched|totals|access|backup|avatar|diagnostics|rotation|features|flows|navigation|switchlang|deletion|small|scan|ownership|claim|plans|compile|pair|duration|resize|screen|screenresume|more|fixed|fixedlarge|pipwindows|monitor|interrupt|media|allow|deny|soak|windows|tile|tilepip|languages|larger|split|posture|duoedit) ;;
    *) echo "Usage: ios/build.sh check|feedback|autopip|device|ordinary|plain|test|home|dashboard|pip|availability|unit|transfer|profiles|calendar|reports|statistics|periods|curve|matched|totals|access|backup|avatar|diagnostics|rotation|features|flows|navigation|switchlang|deletion|small|scan|ownership|claim|plans|compile|pair|duration|resize|screen|screenresume|more|fixed|fixedlarge|pipwindows|monitor|interrupt|media|allow|deny|soak|windows|tile|tilepip|languages|larger|split|posture|duoedit [Simulator UUID]" >&2; exit 2 ;;
esac
base=$DEV_TEMP_BASE
guard() {
    [[ $(ioreg -rd1 -c IOPlatformExpertDevice | awk -F'"' '/IOPlatformUUID/ {print $4}') == "$OPENMOBI_HOST_UUID" ]]
    local volume="${base%/Developer/OpenMOBI}"
    [[ "$volume" =~ ^/Volumes/[^/]+$ && "$base" == "$volume/Developer/OpenMOBI" ]]
    [[ -w "$base" ]]
    [[ $(pwd -P) == "$base/work/open-mobifitness" ||
        $(pwd -P) == "$base/work/$OPENMOBI_BATCH/$OPENMOBI_SOURCE" ]]
    diskutil info -plist "$volume" | /usr/bin/python3 -c '
import os,sys,plistlib
d=plistlib.loads(sys.stdin.buffer.read())
volume,base=sys.argv[1:3]
if not (d.get("MountPoint")==volume and d.get("Internal") is False and
        d.get("VolumeUUID")==os.environ["OPENMOBI_VOLUME_UUID"] and os.path.ismount(volume)
        and os.path.realpath(base)==base and os.stat(base).st_dev==os.stat(volume).st_dev):
    sys.exit("External SSD verification failed")
s=os.statvfs(base)
if s.f_bavail*s.f_frsize<20*1024**3: sys.exit("Insufficient free space")
for item in sys.argv[3:]:
    if os.path.commonpath([os.path.realpath(item),base])!=base: sys.exit("External path escaped")
' "$volume" "$base" "$@"
}
guard
if [[ $(pwd -P) == "$base/work/$OPENMOBI_BATCH/$OPENMOBI_SOURCE" ]]; then
    [[ $(shasum -a 256 .source.sha256 | cut -c1-64) == "$OPENMOBI_SOURCE" ]]
    shasum -a 256 -c .source.sha256 --quiet
fi
project="$base/build/projects/open-mobifitness"
export TMPDIR="$base/tmp/" GRADLE_USER_HOME="$base/cache/gradle" KONAN_DATA_DIR="$base/cache/konan"
export CLANG_MODULE_CACHE_PATH="$base/cache/clang" SWIFTPM_MODULECACHE_OVERRIDE="$base/cache/swiftpm"
export JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=\"$TMPDIR\""
export GRADLE_OPTS="-Dkonan.data.dir=\"$KONAN_DATA_DIR\""
sdk=$(xcrun --sdk iphoneos --show-sdk-version)
[[ "$sdk" =~ ^[0-9]+\.[0-9]+ ]] && (( ${sdk%%.*} >= 27 )) || exit 1
if [[ ${sdk%%.*} == 27 && "$sdk" =~ ^27\.0($|\.) ]]; then echo "SDK 27.1+ required"; exit 1; fi
xcodebuild -version
if [[ "$mode" != device && "$mode" != ordinary ]]; then xcrun simctl list devices available; fi
[[ "$mode" != check ]] || exit 0
run="$base/verification/ios/$OPENMOBI_SOURCE/$OPENMOBI_BATCH-$mode-$(date -u +%Y%m%dT%H%M%SZ)"
dd="$project/xcode/DerivedData/$OPENMOBI_BATCH-$mode"
packages="$project/xcode/SourcePackages"
paths=("$base/cache/xcode" "$project" "$project/project-cache" "$project/kotlin" "$project/outputs/ios-protocol" "$dd" "$packages" "$run" "$TMPDIR" "$GRADLE_USER_HOME" "$KONAN_DATA_DIR" "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE")
guard "${paths[@]}"
mkdir -p "${paths[@]}"
mkdir "$run/results" "$run/logs" "$run/screenshots"
configuration=Debug
scheme=OpenMOBI
if [[ "$mode" == ordinary || "$mode" == plain ]]; then configuration=Release; fi
if [[ "$mode" == plain ]]; then scheme=OpenMOBIOrdinary; fi
platform=IosArm64
destination="generic/platform=iOS"
if [[ "$mode" != device && "$mode" != ordinary ]]; then
    [[ ${2:-} =~ ^[A-Fa-f0-9-]{36}$ ]] || exit 2
    destination="platform=iOS Simulator,id=$2"
    if [[ "$mode" == compile ]]; then destination="generic/platform=iOS Simulator"; fi
    platform=IosSimulatorArm64
fi
guard "${paths[@]}"
./gradlew -p ios/Protocol --project-cache-dir "$project/project-cache/ios" \
    "-Pkotlin.project.persistent.dir=$project/kotlin/ios" "link${configuration}Framework$platform" 2>&1 | tee "$run/logs/kotlin.log"
frameworks="$project/outputs/ios-protocol/bin/i${platform:1}/$(echo "$configuration" | tr A-Z a-z)Framework"
guard "${paths[@]}" "$frameworks"
test -d "$frameworks/OpenProtocol.framework"
assets="$project/xcode/assets/$OPENMOBI_SOURCE/$configuration"
icons="$assets/Brand.xcassets/AppIcon.appiconset"
guard "$icons"
mkdir -p "$icons"
/usr/bin/python3 ios/Resources.py "$assets" "$configuration"
cp ios/AppIcon.json "$icons/Contents.json"
for style in light dark; do
    sips -z 1024 1024 "app/src/main/res/drawable-nodpi/brand_$style.png" --out "$icons/$style.png" >/dev/null
done
args=("OPENMOBI_ASSETS=$assets" -project ios/OpenMOBI.xcodeproj -scheme "$scheme" -configuration "$configuration"
    -destination "$destination" -derivedDataPath "$dd" -clonedSourcePackagesDirPath "$packages"
    "CACHE_ROOT=$base/cache/xcode" "CCHROOT=$base/cache/xcode" "OPENMOBI_FRAMEWORKS=$frameworks" "CLANG_MODULE_CACHE_PATH=$CLANG_MODULE_CACHE_PATH" -jobs 2)
# The simulator framework above is iosSimulatorArm64. In Release, Xcode
# also requests Intel slices by default, even on the Apple silicon runner.
if [[ "$mode" == compile || "$mode" == plain ]]; then args+=(ARCHS=arm64); fi
xcodebuild "${args[@]}" -showBuildSettings > "$run/logs/build-settings.txt"
guard "${paths[@]}"
awk -v prefix="$base/" '/^ +(CACHE_ROOT|CCHROOT|OBJROOT|SYMROOT|PROJECT_TEMP_DIR|CONFIGURATION_BUILD_DIR|CLANG_MODULE_CACHE_PATH) = / {
    if(index($3,prefix)!=1) exit 1
}' "$run/logs/build-settings.txt"
checkOrdinary() {
    local app=$1
    guard "$app"
    /usr/bin/python3 - "$app" <<'PYTHON'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
catalog = json.loads((p / "Catalog.json").read_bytes())
for locale, labels in catalog["labels"].items():
    assert not ({"start_demo","exit_demo","debug_build_help","demo_description"} & labels.keys())
binary = (p/"OpenMOBI").read_bytes()
for marker in [b"-failFirstStoreOpen",b"-demoFixture",b"-mbepFixture",b"-faultFixture",b"-browserFixture",b"-ownerFixture",b"-claimFixture",b"-curveFixture",b"-matchedFixture",b"-reportFixture",b"OPENMOBI_TEST_STORE",b"DemoTelemetry",b"DebugSamples",b"CounterFixture",b"-missingCounters",b"-delayedCounters"]:
    assert marker not in binary, marker
print("ordinary local build, no simulator injection or debug dataset code")
PYTHON
}
if [[ "$mode" == plain ]]; then
    # A normal simulator build has a different bundle ID from Debug. Never
    # replace an existing installation or touch the shared user's records.
    xcrun simctl listapps "$2" | plutil -convert xml1 -o - -- - | /usr/bin/python3 -c '
import plistlib, sys
apps = plistlib.loads(sys.stdin.buffer.read())
if "org.openmobifitness.ios" in apps:
    sys.exit("Existing ordinary installation; refusing to replace it")
'
    xcodebuild "${args[@]}" -parallel-testing-enabled NO -resultBundlePath "$run/results/OpenMOBI.xcresult" \
        -only-testing:OpenMOBIUITests/OrdinaryUITests test 2>&1 | tee "$run/logs/test.log"
    app="$dd/Build/Products/Release-iphonesimulator/OpenMOBI.app"
    checkOrdinary "$app"
    [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist") == org.openmobifitness.ios ]]
    exit 0
fi
if [[ "$mode" != device && "$mode" != ordinary ]]; then
    if [[ "$mode" == compile ]]; then
        xcodebuild "${args[@]}" -parallel-testing-enabled NO build-for-testing 2>&1 | tee "$run/logs/compile.log"
        exit 0
    fi
    suite=OpenMOBIUITests/TrainingUITests
    filters=(-skip-testing:OpenMOBIUITests/PictureInPictureUITests -skip-testing:"$suite"/testWindowOwnership -skip-testing:"$suite"/testTiledWindows -skip-testing:"$suite"/testTiledPictureRestoration -skip-testing:"$suite"/testTimedTraining -skip-testing:"$suite"/testLanguageMatrix -skip-testing:"$suite"/testLargerText -skip-testing:"$suite"/testPostureTransitions -skip-testing:"$suite"/testDuoSplitView)
    filters+=(-skip-testing:OpenMOBIUITests/DuoEditorUITests -skip-testing:OpenMOBIUITests/FeatureUITests -skip-testing:OpenMOBIUITests/FlowUITests)
    filters+=(-skip-testing:OpenMOBIUITests/PictureDurationUITests)
    filters+=(-skip-testing:OpenMOBIUITests/NotificationUITests)
    if [[ "$mode" == media ]]; then filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testOtherMedia); fi
    if [[ "$mode" == allow ]]; then filters=(-only-testing:OpenMOBIUITests/NotificationUITests/testOpen); fi
    if [[ "$mode" == deny ]]; then filters=(-only-testing:OpenMOBIUITests/NotificationUITests/testDenied); fi
    if [[ "$mode" == pipwindows ]]; then
        filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testWindowRestoration
            -only-testing:OpenMOBIUITests/PictureDurationUITests/testDestroyPictureWindow)
    fi
    if [[ "$mode" == screenresume ]]; then
        [[ "$TEST_RUNNER_OPENMOBI_RECOVER_STORE" =~ ^[0-9A-F-]{36}$ ]]
        [[ "$TEST_RUNNER_OPENMOBI_RECOVER_SESSION" =~ ^[0-9A-F-]{36}$ ]]
        [[ "$TEST_RUNNER_OPENMOBI_RECOVER_POINT" =~ ^[1-9][0-9]*$ ]]
        filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testColdRecoveryAfterDisplayInterruption)
    fi
    if [[ "$mode" == screen ]]; then filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testDisplayPowerTransition); fi
    if [[ "$mode" == more ]]; then filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testSecondLivePage); fi
    if [[ "$mode" == fixed ]]; then filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testFixedViews -test-timeouts-enabled NO); fi
    if [[ "$mode" == fixedlarge ]]; then filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testLargeFixedViews -test-timeouts-enabled NO); fi
    if [[ "$mode" == resize ]]; then
        filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testLiveReadingsReturnToDashboard
            -only-testing:OpenMOBIUITests/PictureDurationUITests/testSystemResize)
    fi
    if [[ "$mode" == duration ]]; then filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testComparison -test-timeouts-enabled NO); fi
    if [[ "$mode" == interrupt ]]; then filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testLostLinkAndPendingConfirmation); fi
    if [[ "$mode" == monitor ]]; then
        filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testControlOnly
            -only-testing:OpenMOBIUITests/PictureDurationUITests/testCustomControlOnly
            -only-testing:OpenMOBIUITests/PictureDurationUITests/testRestoreWhileEditing)
    fi
    if [[ "$mode" == flows ]]; then filters=(-only-testing:OpenMOBIUITests/FlowUITests); fi
    if [[ "$mode" == navigation ]]; then
        filters=(-only-testing:OpenMOBIUITests/FlowUITests/testStorageRetryRestoresPausedWorkout
            -only-testing:OpenMOBIUITests/FlowUITests/testTabStacksAndEdgeBack
            -only-testing:OpenMOBIUITests/FlowUITests/testWorkoutBackDestinationsAndReturn)
    fi
    if [[ "$mode" == switchlang ]]; then filters=(-only-testing:OpenMOBIUITests/FlowUITests/testSwitchLanguageDuringPausedPlan); fi
    if [[ "$mode" == small ]]; then filters=(-only-testing:OpenMOBIUITests/FlowUITests/testReadOnlySmallEquipment); fi
    if [[ "$mode" == scan ]]; then
        filters=(-only-testing:OpenMOBIUITests/DeviceUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/DeviceUITests)
    fi
    if [[ "$mode" == claim ]]; then
        filters=(-only-testing:OpenMOBIUITests/ClaimUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/ClaimUITests)
    fi
    if [[ "$mode" == ownership ]]; then
        filters=(-only-testing:OpenMOBIUITests/OwnershipUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/OwnershipUITests)
    fi
    if [[ "$mode" == deletion ]]; then filters=(-only-testing:OpenMOBIUITests/OwnershipUITests/testCorrectOwnerThenCancelAndConfirmDelete); fi
    if [[ "$mode" == plans ]]; then
        filters=(-only-testing:OpenMOBIUITests/PlanUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/PlanUITests)
    fi
    if [[ "$mode" == matched ]]; then
        filters=(-only-testing:OpenMOBIUITests/MatchedUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/MatchedUITests)
    fi
    if [[ "$mode" == curve ]]; then
        filters=(-only-testing:OpenMOBIUITests/PowerChartUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/PowerChartUITests)
    fi
    if [[ "$mode" == periods ]]; then
        filters=(-only-testing:OpenMOBIUITests/PeriodUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/PeriodUITests)
    fi
    if [[ "$mode" == statistics ]]; then
        filters=(-only-testing:OpenMOBIUITests/StatisticsUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/StatisticsUITests)
    fi
    if [[ "$mode" == reports ]]; then
        filters=(-only-testing:OpenMOBIUITests/ReportUITests -test-timeouts-enabled NO)
    else
        filters+=(-skip-testing:OpenMOBIUITests/ReportUITests)
    fi
    if [[ "$mode" == totals ]]; then
        filters=(-only-testing:OpenMOBIUITests/AccessUITests/testLargeCounters)
    elif [[ "$mode" == access ]]; then
        filters=(-only-testing:OpenMOBIUITests/AccessUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/AccessUITests)
    fi
    if [[ "$mode" == diagnostics ]]; then filters=(-only-testing:OpenMOBITests/DiagnosticsTests -only-testing:OpenMOBIUITests/FeatureUITests/testDiagnosticFileAndCancel -only-testing:OpenMOBIUITests/FeatureUITests/testSettingsLogsAndOfflineUpdates); fi
    if [[ "$mode" == rotation ]]; then filters=(-only-testing:"$suite"/testTrainingAndRecovery -only-testing:"$suite"/testStagedRotationAndSave); fi
    if [[ "$mode" == features ]]; then filters=(-only-testing:OpenMOBIUITests/FeatureUITests); fi
    if [[ "$mode" == home ]]; then filters=(-only-testing:OpenMOBITests -only-testing:OpenMOBIUITests/HomeUITests); fi
    if [[ "$mode" == dashboard ]]; then filters=(-only-testing:OpenMOBIUITests/DashboardUITests); fi
    if [[ "$mode" == availability ]]; then filters=(-only-testing:"$suite"/testDisplayAvailabilityAndWorkoutContinuity); fi
    if [[ "$mode" == pip ]]; then filters=(-only-testing:OpenMOBIUITests/PictureInPictureUITests); fi
    if [[ "$mode" == unit ]]; then filters=(-only-testing:OpenMOBITests); fi
    if [[ "$mode" == backup ]]; then
        filters=(-only-testing:OpenMOBIUITests/BackupUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/BackupUITests)
    fi
    if [[ "$mode" == avatar ]]; then
        filters=(-only-testing:OpenMOBIUITests/AvatarUITests)
    else
        filters+=(-skip-testing:OpenMOBIUITests/AvatarUITests)
    fi
    if [[ "$mode" == transfer ]]; then
        filters=(-only-testing:OpenMOBITests/TransferFixtureTests/testAndroidArchive -test-timeouts-enabled NO)
    elif [[ "$mode" == calendar ]]; then
        filters=(-only-testing:OpenMOBITests/TransferFixtureTests/testAndroidCalendarAndClaimedHistory -test-timeouts-enabled NO)
    elif [[ "$mode" == profiles ]]; then
        filters=(-only-testing:OpenMOBITests/TransferFixtureTests/testAndroidProfilesAndPlans -only-testing:OpenMOBITests/TransferFixtureTests/testAndroidReportRows)
    elif [[ "$mode" == pair ]]; then
        filters=(-only-testing:OpenMOBITests/TransferFixtureTests/testAndroidCSV)
    else
        filters+=(-skip-testing:OpenMOBITests/TransferFixtureTests)
    fi
    if [[ "$mode" == feedback ]]; then
        filters=(-only-testing:OpenMOBIUITests/DashboardUITests/testChineseWorkoutInstruments
            -only-testing:OpenMOBIUITests/FlowUITests/testAdaptiveSettingsAndDevices
            -only-testing:OpenMOBIUITests/FeatureUITests/testDisplayModesAndLimits
            -only-testing:OpenMOBIUITests/TrainingUITests/testDisplayAvailabilityAndWorkoutContinuity)
    fi
    if [[ "$mode" == autopip ]]; then
        filters=(-only-testing:OpenMOBIUITests/PictureDurationUITests/testAutomaticPictureOnAppSwitch)
    fi
    if [[ "$mode" == tilepip ]]; then filters=(-only-testing:"$suite"/testTiledPictureRestoration); fi
    if [[ "$mode" == tile ]]; then filters=(-only-testing:"$suite"/testTiledWindows); fi
    if [[ "$mode" == windows ]]; then filters=(-only-testing:"$suite"/testWindowOwnership); fi
    if [[ "$mode" == larger ]]; then filters=(-only-testing:"$suite"/testLargerText); fi
    if [[ "$mode" == languages ]]; then filters=(-only-testing:"$suite"/testLanguageMatrix); fi
    if [[ "$mode" == split ]]; then filters=(-only-testing:"$suite"/testDuoSplitView); fi
    if [[ "$mode" == duoedit ]]; then filters=(-only-testing:OpenMOBIUITests/DuoEditorUITests); fi
    if [[ "$mode" == posture ]]; then filters=(-only-testing:"$suite"/testPostureTransitions); fi
    if [[ "$mode" == soak ]]; then
        filters=(-only-testing:OpenMOBIUITests/TrainingUITests/testTimedTraining)
        filters+=(-test-timeouts-enabled NO)
    fi
    xcodebuild "${args[@]}" -parallel-testing-enabled NO -resultBundlePath "$run/results/OpenMOBI.xcresult" \
        "${filters[@]}" test 2>&1 | tee "$run/logs/test.log"
    exit 0
fi
xcodebuild "${args[@]}" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO ARCHS=arm64 build 2>&1 | tee "$run/logs/device.log"
app="$dd/Build/Products/$configuration-iphoneos/OpenMOBI.app"
guard "${paths[@]}" "$app"
readKey() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist"; }
build=$(readKey CFBundleVersion)
[[ "$build" =~ ^[1-9][0-9]*$ && $(readKey CFBundleShortVersionString) == 0.3.7 ]]
if [[ "$mode" == ordinary ]]; then
    [[ $(readKey CFBundleIdentifier) == org.openmobifitness.ios && $(readKey DTPlatformName) == iphoneos ]]
    checkOrdinary "$app"
    exit 0
fi
[[ $(readKey CFBundleIdentifier) == org.openmobifitness.ios.debug && $(readKey DTPlatformName) == iphoneos ]]
[[ $(lipo -archs "$app/OpenMOBI") == arm64 ]]
xcrun vtool -show-build "$app/OpenMOBI" | grep -E 'platform IOS$'
otool -L "$app/OpenMOBI" | tee "$run/logs/dependencies.txt"
if tail -n +2 "$run/logs/dependencies.txt" | grep -E 'Simulator|/Users/|/Volumes/|@rpath/OpenProtocol|XCTest'; then exit 1; fi
[[ -z $(find "$app" \( -name '*.mobileprovision' -o -name '_CodeSignature' -o -name '*.log' -o -name '*.p12' -o -name '*.xctest' -o -name '*.dSYM' -o -name '*.pem' \) -print) ]]
out="$base/artifacts/ios/0.3.7-$build/$OPENMOBI_SOURCE"
guard "$out/ipa" "$out/checksums" "$run/Payload"
mkdir -p "$out/ipa" "$out/checksums"
ipa="OpenMOBI-iOS-0.3.7-$build-arm64-debug-unsigned.ipa"
[[ ! -e "$out/ipa/$ipa" && ! -e "$out/checksums/$ipa.sha256" ]]
mkdir "$run/Payload"
ditto "$app" "$run/Payload/OpenMOBI.app"
# Keep the local build's debugger map in DerivedData. Only the unsigned
# package copy should omit the absolute object and source paths it contains.
binary="$run/Payload/OpenMOBI.app/OpenMOBI"
guard "$run/Payload" "$out/ipa" "$out/checksums"
xcrun strip -S "$binary"
[[ $(lipo -archs "$binary") == arm64 ]]
uuid=$(xcrun dwarfdump --uuid "$app/OpenMOBI" | cut -d ' ' -f2)
[[ "$uuid" =~ ^[a-fA-F0-9-]{36}$ && $(xcrun dwarfdump --uuid "$binary" | cut -d ' ' -f2) == "$uuid" ]]
otool -L "$binary" > "$run/logs/payload-dependencies.txt"
cmp <(tail -n +2 "$run/logs/dependencies.txt") <(tail -n +2 "$run/logs/payload-dependencies.txt")
/usr/bin/python3 - "$binary" "$base" <<'PY'
from pathlib import Path
import sys
image=Path(sys.argv[1]).read_bytes()
if any(path in image for path in (sys.argv[2].encode(),b'/Users/',b'/Volumes/')):
    sys.exit("Local build path found in device executable")
PY
guard "$out/ipa" "$out/checksums"
(cd "$run" && /usr/bin/zip -qry "$out/ipa/$ipa" Payload)
(cd "$out/ipa" && unzip -tq "$ipa" && shasum -a 256 "$ipa" > "$out/checksums/$ipa.sha256")
