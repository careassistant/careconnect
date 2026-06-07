#!/usr/bin/env sh
set -e

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="$PROJECT_ROOT/.env.deploy"
if [ -s "$ENV_FILE" ]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  set +a
fi

if [ -z "$DATABASE_URL" ]; then
  echo "Error: DATABASE_URL must be set before deploying"
  echo "  export DATABASE_URL=postgres://postgres:PASSWORD@host.docker.internal:5432/care_connect"
  exit 1
fi

# git co master
#
# if ! git describe --exact-match --tags HEAD > /dev/null 2>&1; then
#   echo "HEAD is not tagged"
#   release_message=$(git log -1 --pretty=%B)
#
#   CURRENT_RELEASE_VERSION=$(git describe --tags --abbrev=0 | awk 'BEGIN { FS = "v" } {print $2}')
#   versions=(${CURRENT_RELEASE_VERSION//./ })
#   major=${versions[0]:-0}
#   minor=${versions[1]:-0}
#   minor_i=$((minor+1))
#   VERSION="v${major:-0}.${minor_i}"
#
#   echo "* creating tag ${VERSION} with ${release_message} on head master branch commit"
#
#   git tag -a $VERSION -m "${release_message} ${VERSION}"
#   git push --tags
#   git push
# fi
#
# git pull --tags
# export RELEASE_VERSION=$(git describe --tags --abbrev=0)
export RELEASE_VERSION='deployment-documentation'
current_branch=$(git rev-parse --abbrev-ref HEAD)
echo "You are on branch: $current_branch"

echo "Checkout ${RELEASE_VERSION}"
git checkout $RELEASE_VERSION

echo "Opening SSH tunnel to registry on careconnect-sg-cpx32-1:5000..."
ssh -L 127.0.0.1:5000:localhost:5000 -N deploy@careconnect-sg-cpx32-1 &
SSH_TUNNEL_PID=$!
trap "kill $SSH_TUNNEL_PID 2>/dev/null; wait $SSH_TUNNEL_PID 2>/dev/null; echo 'SSH tunnel closed'" EXIT

echo "Waiting for registry tunnel..."
for i in $(seq 1 10); do
  if curl -sf http://localhost:5000/v2/ > /dev/null 2>&1; then
    echo "Registry tunnel ready"
    break
  fi
  if ! kill -0 $SSH_TUNNEL_PID 2>/dev/null; then
    echo "Error: SSH tunnel process died — is the registry accessory running on the server?"
    echo "  Run: kamal accessory boot registry"
    exit 1
  fi
  sleep 1
done
if ! curl -sf http://localhost:5000/v2/ > /dev/null 2>&1; then
  echo "Error: Registry at localhost:5000 is not responding after 10s"
  exit 1
fi

echo "Deploying ${RELEASE_VERSION}"
kamal deploy --version $RELEASE_VERSION

kill $SSH_TUNNEL_PID 2>/dev/null
wait $SSH_TUNNEL_PID 2>/dev/null
trap - EXIT
echo "SSH tunnel closed"

echo "Checkout ${current_branch}"
git checkout $current_branch
