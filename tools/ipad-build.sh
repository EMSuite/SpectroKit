#!/bin/bash
# Builds every library of the package for iPad (iOS Simulator, nothing is run), as the iPad apps link them (SpectroKit#157).
#   tools/ipad-build.sh integration   work for the branch `integration`: against FormatoKit's branch of that name
#   tools/ipad-build.sh released      anywhere else: against FormatoKit's newest release
# FormatoKit's HDF5 readers build for iPad on its branch `integration` (FormatoKit#196); its releases up to 0.26.1 do not, so `released`
# fails until the next one. `integration` changes Package.swift and leaves it changed. The names come from the manifest, so a new library is
# built without being named here. Needs Xcode's iOS platform.
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
  integration)
    sed -i '' -E 's#(EMSuite/FormatoKit"), "[^)]*\)#\1, branch: "integration")#' Package.swift
    grep -q 'EMSuite/FormatoKit", branch: "integration")' Package.swift || { echo "Package.swift has no FormatoKit line of the known form"; exit 1; }
    rm -f Package.resolved ;;   # untracked, written by tools/test.sh for the released FormatoKit
  released) ;;
  *) echo "usage: tools/ipad-build.sh integration|released"; exit 2 ;;
esac

names=$(swift package dump-package | jq -r '.products[] | select(.type | has("library")) | .name')
[ -n "$names" ] || { echo "no library found in the manifest"; exit 1; }
for name in $names; do
  echo "::group::$name"
  xcodebuild -scheme "$name" -destination 'generic/platform=iOS Simulator' -quiet build
  echo "::endgroup::"
done
echo "built for iPad: $(echo $names)"
