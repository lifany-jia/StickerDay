#!/bin/bash
set -eu

# Run from any directory; select the same Xcode toolchain used by the iOS build.
cd "$(dirname "$0")/../.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build --product StickerDayModelSmokeTests
validation_bin_dir="$(swift build --show-bin-path)"
validation_output_dir="$(mktemp -d /private/tmp/StickerDayViewModelChecks.XXXXXX)"
xcrun swiftc -parse-as-library \
    -I "$validation_bin_dir/Modules" \
    Sources/StickerDayApp/TodayRecordViewModel.swift \
    Sources/StickerDayApp/StatsViewModel.swift \
    Sources/StickerDayApp/StickerEditMask.swift \
    Sources/StickerDayApp/StickerPhotoProcessor.swift \
    Tests/StickerDayAppValidation/main.swift \
    "$validation_bin_dir"/StickerDayModels.build/*.swift.o \
    -o "$validation_output_dir/checks"
"$validation_output_dir/checks"
