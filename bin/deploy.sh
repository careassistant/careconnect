#!/usr/bin/env sh
set -e

git co master

if ! git describe --exact-match --tags HEAD > /dev/null 2>&1; then
  echo "HEAD is not tagged"
  release_message=$(git log -1 --pretty=%B)

  CURRENT_RELEASE_VERSION=$(git describe --tags --abbrev=0 | awk 'BEGIN { FS = "v" } {print $2}')
  versions=(${CURRENT_RELEASE_VERSION//./ })
  major=${versions[0]:-0}
  minor=${versions[1]:-0}
  minor_i=$((minor+1))
  VERSION="v${major:-0}.${minor_i}"

  echo "* creating tag ${VERSION} with ${release_message} on head master branch commit"

  git tag -a $VERSION -m "${release_message} ${VERSION}"
  git push --tags
  git push
fi

git pull --tags
export RELEASE_VERSION=$(git describe --tags --abbrev=0)
current_branch=$(git rev-parse --abbrev-ref HEAD)
echo "You are on branch: $current_branch"

echo "Checkout ${RELEASE_VERSION}"
git checkout $RELEASE_VERSION

echo "Precompile assets"
rm -Rf public/assets
RAILS_ENV=production APARTMENT_DISABLE_INIT=true SECRET_KEY_BASE_DUMMY=1 CONNECT_TIMEOUT=1 ./bin/rails assets:precompile
export AWS_PROFILE=careconnect
# aws s3 sync --acl 'public-read' public/assets s3://cdn.helloassistant.care/assets
aws s3 sync public/assets s3://cdn.helloassistant.care/assets

export AWS_PROFILE=careconnect
echo "Deploying ${RELEASE_VERSION}"
kamal deploy --version $RELEASE_VERSION

echo "Checkout ${current_branch}"
git checkout $current_branch
