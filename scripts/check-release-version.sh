#!/bin/bash
# Checks that a release tag looks like v1.2.3 and matches a version.
# usage: check-release-version.sh <tag> <marketing-version>
set -euo pipefail

tag="${1:-}"
marketing_version="${2:-}"

if ! [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: release tags must look like v1.2.3" >&2
  exit 1
fi

if [[ "${tag#v}" != "$marketing_version" ]]; then
  echo "error: tag $tag does not match the macOS MARKETING_VERSION '$marketing_version'" >&2
  exit 1
fi

echo "Tag $tag matches MARKETING_VERSION."
