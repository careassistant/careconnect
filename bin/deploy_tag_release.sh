#!/usr/bin/env sh
set -e

if [ $# -ne 0 ]; then
  release_message=$@
  echo "Argument(s) provided: $release_message"

  CURRENT_RELEASE_VERSION=$(git describe --tags --abbrev=0 | awk 'BEGIN { FS = "v" } {print $2}')
  versions=(${CURRENT_RELEASE_VERSION//./ })
  major=${versions[0]:-0}
  minor=${versions[1]:-0}
  minor_i=$((minor+1))
  VERSION="v${major:-0}.${minor_i}"

  git tag -a $VERSION -m "${release_message} ${VERSION}"
  git push --tags
fi

TAGGED_RELEASE=$(git describe --tags --abbrev=0)

echo "Checkout ${TAGGED_RELEASE}"
git co $TAGGED_RELEASE

export AWS_PROFILE=careconnect
echo "Deploying ${TAGGED_RELEASE}"
kamal deploy --version $TAGGED_RELEASE
