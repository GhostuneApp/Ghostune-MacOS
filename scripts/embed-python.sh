#!/usr/bin/env bash
# Xcode build phase: trims the embedded Python.framework to what yt-dlp needs,
# then signs every binary inside it (notarization rejects unsigned .so / .dylib files).
set -euo pipefail

FW="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/Python.framework"
[ -d "$FW" ] || { echo "Python.framework not embedded"; exit 1; }
V="$FW/Versions/3.14"
LIB="$V/lib/python3.14"

# Not needed at runtime: interpreter executables, GUI launcher, headers, tests, dev tools.
rm -rf "$V/bin" "$V/include" "$V/Resources/Python.app" "$V/lib/pkgconfig" \
       "$FW/Headers" "$V/Headers"
for d in test idlelib tkinter turtledemo ensurepip lib2to3 venv pydoc_data unittest/test \
         config-3.14-darwin site-packages _pyrepl; do
  rm -rf "$LIB/$d"
done
find "$LIB" -name "__pycache__" -type d -prune -exec rm -rf {} +
# Tk is never used.
rm -f "$V"/lib/libtcl* "$V"/lib/libtk* "$LIB"/lib-dynload/_tkinter.*

IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
[ -n "$IDENTITY" ] || IDENTITY="-"
FLAGS=(--force --sign "$IDENTITY" --options runtime)
if [ "$IDENTITY" != "-" ] && [ "${CONFIGURATION:-Debug}" = "Release" ]; then FLAGS+=(--timestamp); fi

find "$V" -type f \( -name "*.so" -o -name "*.dylib" \) -print0 | while IFS= read -r -d '' f; do
  codesign "${FLAGS[@]}" "$f" >/dev/null
done
codesign "${FLAGS[@]}" "$FW" >/dev/null
echo "Python.framework: $(du -sh "$FW" | cut -f1), signed with $IDENTITY"
