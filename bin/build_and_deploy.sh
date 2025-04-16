#!/usr/bin/env sh
set -e

# TODO: on every deployment we get the master tags
# and increment by 1 using semantic versioning
# arg is either a feature or by default bugfix
# indicating where to increment the patch version or the minor version

VERSION=$1
export AWS_PROFILE=careconnect
kamal build --version $VERSION
kamal push --version $VERSION
kamal deploy --version $VERSION
