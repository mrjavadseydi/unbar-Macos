#!/bin/bash
# Xcode build phase: compile the Go core for every $ARCHS into the app bundle.
# Go's own build cache makes the no-change case well under a second.
set -euo pipefail
# The caller's Go wins; the rest is for Xcode itself, whose PATH has no Homebrew.
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin"
command -v go >/dev/null || { echo "error: Go 1.26+ is required (brew install go)"; exit 1; }

out="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers/unbar-core"
tmp="$DERIVED_FILE_DIR/core"
mkdir -p "$(dirname "$out")" "$tmp"
slices=()
for arch in $ARCHS; do
  case $arch in arm64) goarch=arm64 ;; x86_64) goarch=amd64 ;; *) echo "error: arch $arch"; exit 1 ;; esac
  # env -i: Xcode's SDKROOT/CC/LD settings must not leak into the Go build.
  (cd "$SRCROOT/core" && env -i PATH="$PATH" HOME="$HOME" CGO_ENABLED=0 GOOS=darwin GOARCH=$goarch \
    go build -trimpath -ldflags="-s -w" -o "$tmp/$arch" ./cmd/unbar-core)
  slices+=("$tmp/$arch")
done
lipo -create "${slices[@]}" -output "$out"
codesign --force --options runtime --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$out"
