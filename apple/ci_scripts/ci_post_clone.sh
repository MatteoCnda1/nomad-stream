#!/bin/sh
# Xcode Cloud : numéro de build = numéro de build Xcode Cloud, pour que chaque envoi TestFlight soit unique.
set -e
cd "$CI_PRIMARY_REPOSITORY_PATH/apple"
if [ -n "$CI_BUILD_NUMBER" ]; then
  sed -i '' "s/CURRENT_PROJECT_VERSION = [0-9]*;/CURRENT_PROJECT_VERSION = $CI_BUILD_NUMBER;/" Nomad.xcodeproj/project.pbxproj
fi
