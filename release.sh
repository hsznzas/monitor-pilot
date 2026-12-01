#!/bin/zsh
# Publishes a new Monitor Pilot version that every installed copy can update to.
#
#   ./release.sh 1.3 "What changed, in plain words"
#
# Steps: set VERSION, build, zip, sign the zip with the Keychain key, commit, tag,
# push, and create the GitHub release with the zip and its .sig attached.
set -euo pipefail
cd "$(dirname "$0")"

NEW=${1:?usage: ./release.sh <version> "release notes"}
NOTES=${2:-"Monitor Pilot $NEW"}

[[ "$NEW" =~ '^[0-9]+(\.[0-9]+)*$' ]] || { echo "Version must look like 1.3 or 1.3.1"; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit or stash your changes first."; exit 1; }
OLD=$(tr -d ' \n' < VERSION)
if [[ "$(printf '%s\n%s\n' "$OLD" "$NEW" | sort -V | tail -1)" != "$NEW" || "$OLD" == "$NEW" ]]; then
  echo "New version $NEW must be higher than $OLD"; exit 1
fi
gh auth status >/dev/null 2>&1 || { echo "Log in to GitHub first: gh auth login"; exit 1; }

mkdir -p build
swiftc -O tools/release-sign.swift -o build/release-sign
# The Keychain key must match the public key built into the app, or no install would accept it.
KEY=$(build/release-sign pubkey)
APPKEY=$(grep -o 'static let publicKey = "[^"]*"' Sources/Updater.swift | cut -d'"' -f2)
[[ "$KEY" == "$APPKEY" ]] || { echo "The Keychain release key does not match the key in Sources/Updater.swift. Stopping."; exit 1; }
[[ -z "$(git tag -l "v$NEW")" ]] || { echo "Tag v$NEW already exists."; exit 1; }

# Build and sign first. If anything fails before the commit, VERSION goes back to how it was.
trap 'git checkout -q VERSION 2>/dev/null' ERR
echo "$NEW" > VERSION
./build.sh
rm -f build/MonitorPilot.zip build/MonitorPilot.zip.sig
ditto -c -k --sequesterRsrc --keepParent build/MonitorPilot.app build/MonitorPilot.zip
build/release-sign sign build/MonitorPilot.zip
trap - ERR

git add VERSION
git commit -q -m "chore: release $NEW"
git tag "v$NEW"
git push -q origin HEAD
git push -q origin "v$NEW"
gh release create "v$NEW" build/MonitorPilot.zip build/MonitorPilot.zip.sig \
  --title "Monitor Pilot $NEW" --notes "$NOTES"

echo "Released $NEW. Installed copies will offer the update within a few hours, or right away with Check now."
