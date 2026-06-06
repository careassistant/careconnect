#!/usr/bin/env sh
set -e

if [ -z "$DATABASE_URL" ]; then
  echo "Error: DATABASE_URL must be set before deploying"
  echo "  export DATABASE_URL=postgres://postgres:PASSWORD@host.docker.internal:5432/care_connect"
  exit 1
fi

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

echo "Opening SSH tunnel to registry on 5.223.94.89:5000..."
ssh -L 5000:localhost:5000 -N root@5.223.94.89 &
SSH_TUNNEL_PID=$!
trap "kill $SSH_TUNNEL_PID 2>/dev/null; wait $SSH_TUNNEL_PID 2>/dev/null; echo 'SSH tunnel closed'" EXIT
sleep 2

echo "Deploying ${RELEASE_VERSION}"
kamal deploy --version $RELEASE_VERSION

kill $SSH_TUNNEL_PID 2>/dev/null
wait $SSH_TUNNEL_PID 2>/dev/null
trap - EXIT
echo "SSH tunnel closed"

echo "Checkout ${current_branch}"
git checkout $current_branch
