#!/usr/bin/env sh
set -e

RELEASE_TAG=$(git describe --tags --abbrev=0)

echo "Checkout ${RELEASE_TAG}"
git co $RELEASE_TAG

export AWS_PROFILE=careconnect
echo "Deploying ${RELEASE_TAG}"
kamal deploy --version $RELEASE_TAG
