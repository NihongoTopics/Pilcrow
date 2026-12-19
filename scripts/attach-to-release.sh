#!/usr/bin/env bash
# Gives a published release one platform's downloads, and a "Download for <platform>" section in its notes.
# Run by .github/workflows/attach-to-release.yml, which Linux and Windows call when a release is published.
#
#   attach-to-release.sh TAG PLATFORM GUIDE ASSET-REGEX [FILE...]
#
# With files (the platform's build and tries passed): uploads them to TAG, and the section links GUIDE at TAG and
# lists each file's SHA-256. With none (they failed): nothing is uploaded, and the section sends readers to the
# latest earlier release that has a download matching ASSET-REGEX, so a broken build never replaces a working one.
# The section sits between <!-- pilcrow:PLATFORM --> markers, so a rerun replaces it; notes that already have a
# "## Download for PLATFORM" of their own are left as they are.
set -euo pipefail
tag=$1 platform=$2 guide=$3 asset=$4
shift 4
version=${tag#v}
repo=${GITHUB_REPOSITORY:?}
url=${GITHUB_SERVER_URL:-https://github.com}/$repo

if (($#)); then
  for file in "$@"; do
    case $(basename "$file") in
      *"-$version-"*) ;;
      *) echo "::error::$(basename "$file") isn't version $version: release= in scripts/build-app.sh must match the tag $tag"
         exit 1 ;;
    esac
  done
  gh release upload "$tag" "$@" --repo "$repo" --clobber
  section="Built from $tag and tried on a clean $platform by GitHub. The [installation guide]($url/blob/$tag/$guide) has each step.

| Download | SHA-256 |
|---|---|
$(for file in "$@"; do printf '| %s | `%s` |\n' "$(basename "$file")" "$(sha256sum "$file" | cut -d' ' -f1)"; done)"
else
  earlier=
  seen=
  for release in $(gh release list --repo "$repo" --exclude-drafts --limit 100 --json tagName --jq '.[].tagName'); do
    if [ -z "$seen" ]; then
      [ "$release" = "$tag" ] && seen=1
      continue
    fi
    if gh release view "$release" --repo "$repo" --json assets --jq '.assets[].name' | grep -qE -- "$asset"; then
      earlier=$release
      break
    fi
  done
  if [ -n "$earlier" ]; then
    section="The $platform version of $version didn't pass its checks, so this release has no $platform download. Use [${earlier#v}]($url/releases/tag/$earlier), the latest release that has one."
  else
    section="The $platform version of $version didn't pass its checks, so this release has no $platform download."
  fi
fi

notes=$(mktemp)
gh release view "$tag" --repo "$repo" --json body --jq .body > "$notes"
start="<!-- pilcrow:$platform -->"
if ! grep -qF -- "$start" "$notes" && grep -q "^## Download for $platform" "$notes"; then
  echo "The notes of $tag have their own Download for $platform section; leaving them as they are."
  exit 0
fi
BLOCK="$start
## Download for $platform

$section
<!-- /pilcrow:$platform -->
" START=$start END="<!-- /pilcrow:$platform -->" perl -0777 -pi -e '
  s/\Q$ENV{START}\E.*?\Q$ENV{END}\E\r?\n?/$ENV{BLOCK}/s
    or s/^(## Build and checksums)/$ENV{BLOCK}\n$1/m
    or $_ .= "\n$ENV{BLOCK}";
' "$notes"
gh release edit "$tag" --repo "$repo" --notes-file "$notes"
