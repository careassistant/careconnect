#!/usr/bin/env sh
set -e

CURRENT_RELEASE_VERSION=$(git describe --tags --abbrev=0 | awk 'BEGIN { FS = "v" } {print $2}')
versions=(${CURRENT_RELEASE_VERSION//./ })
major=${versions[0]:-0}
major_i=$((major+1))
VERSION="v${major_i}.0"

git tag -a v1.0.1 -m 'Release version v1.0.1'

CURRENT_RELEASE_VERSION=$(git describe --tags --abbrev=0 | awk 'BEGIN { FS = "v" } {print $2}')
versions=(${CURRENT_RELEASE_VERSION//./ })
major=${versions[0]:-0}
minor=${versions[1]:-0}
minor_i=$((minor+1))
VERSION="v${major:-0}.${minor_i}"

echo "RELEASE_VERSION=$VERSION" >> $GITHUB_ENV

# TODO: on every deployment we get the master tags
# and increment by 1 using semantic versioning
# arg is either a feature or by default bugfix
# indicating where to increment the patch version or the minor version

VERSION=$1
export AWS_PROFILE=careconnect
kamal deploy --version $VERSION
