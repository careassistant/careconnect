#!/usr/bin/env sh
set -e

if [ $# -ne 0 ]; then
  echo "Checkout master branch"
  git checkout master
  release_message=$@

  CURRENT_RELEASE_VERSION=$(git describe --tags --abbrev=0 | awk 'BEGIN { FS = "v" } {print $2}')
  versions=(${CURRENT_RELEASE_VERSION//./ })
  major=${versions[0]:-0}
  minor=${versions[1]:-0}
  minor_i=$((minor+1))
  VERSION="v${major:-0}.${minor_i}"

  echo "* creating tag ${VERSION} with ${release_message} on head master branch commit"

  git tag -a $VERSION -m "${release_message} ${VERSION}"
  git push --tags
fi

git pull --tags
export RELEASE_VERSION=$(git describe --tags --abbrev=0)
current_branch=$(git rev-parse --abbrev-ref HEAD)
echo "You are on branch: $current_branch"

echo "Checkout ${RELEASE_VERSION}"
git checkout $RELEASE_VERSION

export AWS_PROFILE=careconnect
echo "Deploying ${RELEASE_VERSION}"
kamal deploy --version $RELEASE_VERSION

echo "Checkout ${current_branch}"
git checkout $current_branch
