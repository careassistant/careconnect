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

# ── Registry cleanup: keep only latest 5 tags ─────────────────────────────
_cleanup_old_tags() {
  IMAGE="qen/careconnect/app"
  REG="http://localhost:5000/v2/${IMAGE}"
  KEEP=5

  echo "Cleaning up old registry tags (keeping latest ${KEEP})..."

  tags_json=$(curl -sf "${REG}/tags/list" 2>/dev/null) || { echo "  Warning: could not list tags"; return; }
  all_tags=$(echo "$tags_json" | grep -o '"tags":\[[^]]*\]' | grep -o '"[^"]*"' | tr -d '"')
  tag_count=$(echo "$all_tags" | grep -c . 2>/dev/null || echo 0)

  if [ "$tag_count" -le "$KEEP" ]; then
    echo "  ${tag_count} tags found, nothing to clean up"
    return
  fi

  dated=""
  for tag in $all_tags; do
    manifest=$(curl -sf -H "Accept: application/vnd.docker.distribution.manifest.v2+json" \
      "${REG}/manifests/${tag}" 2>/dev/null) || continue
    config_digest=$(echo "$manifest" | grep -o '"digest":"sha256:[^"]*"' | head -1 | sed 's/"digest":"//;s/"//')
    [ -z "$config_digest" ] && continue
    created=$(curl -sf "${REG}/blobs/${config_digest}" 2>/dev/null \
      | grep -o '"created":"[^"]*"' | head -1 | sed 's/"created":"//;s/"//')
    [ -n "$created" ] && dated="${dated}${created} ${tag}\n"
  done

  tags_to_delete=$(printf "%b" "$dated" | sort -r | awk -v keep="$KEEP" 'NR > keep {print $2}')

  if [ -z "$tags_to_delete" ]; then
    echo "  Could not determine tag ages, skipping cleanup"
    return
  fi

  for tag in $tags_to_delete; do
    digest=$(curl -sf -I \
      -H "Accept: application/vnd.docker.distribution.manifest.v2+json" \
      "${REG}/manifests/${tag}" 2>/dev/null \
      | grep -i "docker-content-digest:" | awk '{print $2}' | tr -d '\r\n')
    [ -z "$digest" ] && continue
    if curl -sf -X DELETE "${REG}/manifests/${digest}" -o /dev/null 2>/dev/null; then
      echo "  Deleted: ${tag}"
    else
      echo "  Warning: could not delete ${tag} — ensure REGISTRY_STORAGE_DELETE_ENABLED=true"
    fi
  done
}
_cleanup_old_tags

kill $SSH_TUNNEL_PID 2>/dev/null
wait $SSH_TUNNEL_PID 2>/dev/null
trap - EXIT
echo "SSH tunnel closed"

echo "Checkout ${current_branch}"
git checkout $current_branch
