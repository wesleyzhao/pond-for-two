#!/bin/sh
# Xcode Cloud runs this right after it clones the repository, before it looks for the project.
# The Xcode project is not committed (XcodeGen makes it from project.yml), so this script makes it,
# and writes two things into project.yml first, in Xcode Cloud's throwaway checkout only:
#
#   - the build number: the UTC time, the same numbering scripts/testflight_local.sh uses, so a
#     build made here and one made on a Mac or on GitHub never collide. It is written as the
#     literal CFBundleVersion as well as the build setting, so that it holds whatever Xcode Cloud
#     passes on the command line;
#   - the commit the build is made from (CI_COMMIT), which the app shows in its settings.
#
# Then it resolves the Swift packages, because Xcode Cloud builds with automatic resolution off
# and needs the Package.resolved that a generated project does not carry.
#
# POND_INVITE stays empty, as in every build: people create or join their space in the app.
set -eu

cd "$(dirname "$0")/.."

BUILD="${POND_BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
COMMIT="${CI_COMMIT:-unknown}"
case "$BUILD" in *[!0-9]* | "") echo "error: the build number must be digits only" >&2; exit 1 ;; esac
case "$COMMIT" in *[!0-9a-zA-Z]* | "") echo "error: CI_COMMIT is not a commit id" >&2; exit 1 ;; esac

sed -i.bak -E \
  -e "s/^(    CURRENT_PROJECT_VERSION: )\"1\"\$/\\1\"$BUILD\"/" \
  -e "s/^(        CFBundleVersion: )\\\$\\(CURRENT_PROJECT_VERSION\\)\$/\\1\"$BUILD\"/" \
  -e "s/^(        POND_SOURCE_COMMIT: )\"\"\$/\\1\"$COMMIT\"/" \
  project.yml
rm -f project.yml.bak
for wanted in "CURRENT_PROJECT_VERSION: \"$BUILD\"" "CFBundleVersion: \"$BUILD\"" "POND_SOURCE_COMMIT: \"$COMMIT\""; do
  grep -q "$wanted" project.yml || { echo "error: project.yml no longer has the line this script fills in: $wanted" >&2; exit 1; }
done
echo "Pond build $BUILD from commit $COMMIT"

if ! command -v xcodegen > /dev/null 2>&1; then
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install xcodegen
fi
xcodegen generate

# Xcode Cloud only takes package versions from a Package.resolved that is in the repository, and
# the project is made right here, so there is none: the first build stopped with "a resolved file
# is required when automatic dependency resolution is disabled". Both switches are turned off for
# this machine, and the packages are resolved once now, which writes the file where the build
# looks for it. project.yml names each remote package by its commit, so this cannot pick another
# version.
defaults write com.apple.dt.Xcode IDEPackageOnlyUseVersionsFromResolvedFile -bool NO
defaults write com.apple.dt.Xcode IDEDisableAutomaticPackageResolution -bool NO
xcodebuild -resolvePackageDependencies -project Pond.xcodeproj -scheme Pond \
  -IDEPackageOnlyUseVersionsFromResolvedFile=NO -IDEDisableAutomaticPackageResolution=NO
RESOLVED="Pond.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
if [ -f "$RESOLVED" ]; then echo "Package.resolved written"; else echo "warning: no Package.resolved at $RESOLVED" >&2; fi
