#!/bin/bash
# Build the native Mac app and print where the .app landed.
#
#   ./build-mac.sh            Release build: build/Release/Cascade.app
#   ./build-mac.sh debug      Debug build:   build/Debug/Cascade.app
#   ./build-mac.sh --run      either of the above, then launch it
#
# Release is the real app (xyz.chaosinc.cascade) and shares settings and
# sign-in with an installed copy. Debug is xyz.chaosinc.cascade.dev and keeps
# its own. Both are ad-hoc signed, so they run on this Mac only.
#
# SYMROOT puts the output in apple/build/ (gitignored) instead of a hashed
# folder under ~/Library/Developer/Xcode/DerivedData.
set -euo pipefail
cd "$(dirname "$0")"

CONFIG=Release
RUN=0
for arg in "$@"; do
  case "$arg" in
    debug|Debug) CONFIG=Debug ;;
    release|Release) CONFIG=Release ;;
    --run) RUN=1 ;;
    *) echo "Unknown argument: $arg (try debug, release, --run)" >&2; exit 1 ;;
  esac
done

# The project is generated and untracked, so regenerate it to pick up any
# change to project.yml.
xcodegen generate --quiet

xcodebuild -project Cascade.xcodeproj -scheme CascadeMac \
  -configuration "$CONFIG" -destination 'platform=macOS' \
  SYMROOT="$PWD/build" build -quiet

APP="$PWD/build/$CONFIG/Cascade.app"
echo "Built: $APP"
if [ "$RUN" = 1 ]; then open "$APP"; fi
