#!/usr/bin/env bash
# Attaches the files of scripts/package-release.sh to a tag's GitHub release, as the Release workflow's last step
# (ADR-CLARIFY-2026-11-30-005). In this order:
#   1. it checks the tag (vX.Y.Z), and that the folder holds the disk image, the zip and SHA256SUMS.txt, nothing else,
#      and that they match SHA256SUMS.txt, before it asks GitHub anything;
#   2. it reads the repository's tags, to know whether this one is the highest vX.Y.Z, and the tag's release;
#   3. it writes the notes with scripts/release_notes.py: for a tag without a release, the Download section and the
#      tag's CHANGELOG section; for one with a release, its notes with the Download section in place of the old one,
#      or on top;
#   4. only then it writes to GitHub. A tag without a release gets a draft named "Clarify X.Y.Z", then the three files,
#      then is published, as Latest only when no vX.Y.Z tag is higher. A tag with a release gets the three files in
#      place of any of the same name, then its notes; a draft, such as one a failed run leaves, is then published the
#      same way, and a published release keeps its Latest flag.
# GH names the gh command, a stand-in in make release-scripts-check; the workflow gives gh its GH_TOKEN. It exits 2 on a
# wrong argument and 1 when a check, the notes or a call to GitHub fails.
#   scripts/publish-release.sh --tag vX.Y.Z --dir <folder> --changelog <CHANGELOG.md> --repo owner/name
set -euo pipefail

GH="${GH:-gh}"
here="$(cd -P "$(dirname "$0")" && pwd)"

usage() {
  echo "usage: scripts/publish-release.sh --tag vX.Y.Z --dir <folder> --changelog <CHANGELOG.md> --repo owner/name" >&2
  exit 2
}

tag="" dir="" changelog="" repo=""
while (($#)); do
  (($# >= 2)) || usage
  case "$1" in
    --tag) tag="$2" ;;
    --dir) dir="$2" ;;
    --changelog) changelog="$2" ;;
    --repo) repo="$2" ;;
    *) usage ;;
  esac
  shift 2
done
# Whoever runs the workflow by hand types the tag, so it is printed only once it has passed.
if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "publish-release: the tag must look like v1.0.0" >&2
  exit 2
fi
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && -d "$dir" && -f "$changelog" ]] || usage
for tool in "$GH" python3 shasum; do
  command -v "$tool" >/dev/null || {
    echo "publish-release: $tool is missing" >&2
    exit 2
  }
done
version="${tag#v}"

names=("Clarify_${version}_universal.dmg" "Clarify_${version}_universal.zip")
if [[ "$(ls -A "$dir" | sort)" != "$(printf '%s\n' "${names[@]}" SHA256SUMS.txt | sort)" ]]; then
  echo "publish-release: $dir must hold the disk image and zip of $version and SHA256SUMS.txt, and nothing else" >&2
  exit 1
fi
if [[ "$(awk '{ print $2 }' "$dir/SHA256SUMS.txt" | sort)" != "$(printf '%s\n' "${names[@]}" | sort)" ]] ||
  ! (cd "$dir" && shasum -a 256 -c SHA256SUMS.txt >/dev/null); then
  echo "publish-release: the files in $dir do not match SHA256SUMS.txt" >&2
  exit 1
fi
files=()
for name in "${names[@]}" SHA256SUMS.txt; do files+=("$dir/$name"); done

work="$(mktemp -d "${TMPDIR:-/tmp}/clarify-publish.XXXXXX")"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

if ! tags="$("$GH" api "repos/$repo/tags" --paginate --jq '.[].name')"; then
  echo "publish-release: could not read the repository's tags" >&2
  exit 1
fi
highest="$(printf '%s\n' "$tags" | { grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' || true; } | sed 's/^v//' |
  sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)"
latest=false
if [[ "$highest" == "$version" ]]; then latest=true; fi

# gh says "release not found" for a tag without a release; any other failure stops the run, so that a GitHub that
# answers badly never gets a second release for the tag.
if "$GH" release view "$tag" --repo "$repo" --json isDraft,body >"$work/release.json" 2>"$work/view.err"; then
  state="$(python3 -I -c '
import json, sys
release = json.load(open(sys.argv[1], encoding="utf-8"))
open(sys.argv[2], "w", encoding="utf-8", newline="").write(release.get("body") or "")
print("draft" if release.get("isDraft") else "published")
' "$work/release.json" "$work/body.md")"
elif grep -qx 'release not found' "$work/view.err"; then
  state=none
else
  sed 's/^/publish-release: gh: /' "$work/view.err" >&2
  echo "publish-release: could not read the release of $tag" >&2
  exit 1
fi

if [[ "$state" == none ]]; then
  python3 -I "$here/release_notes.py" new --version "$version" --repo "$repo" --changelog "$changelog" >"$work/notes.md"
else
  python3 -I "$here/release_notes.py" merge --version "$version" --repo "$repo" --body "$work/body.md" >"$work/notes.md"
fi

case "$state" in
  none)
    "$GH" release create "$tag" --repo "$repo" --verify-tag --draft --title "Clarify $version" --notes-file "$work/notes.md"
    "$GH" release upload "$tag" --repo "$repo" "${files[@]}"
    "$GH" release edit "$tag" --repo "$repo" --draft=false --latest="$latest"
    echo "publish-release: $tag: made the release with its three files and published it (Latest: $latest)"
    ;;
  draft | published)
    "$GH" release upload "$tag" --repo "$repo" --clobber "${files[@]}"
    "$GH" release edit "$tag" --repo "$repo" --notes-file "$work/notes.md"
    if [[ "$state" == draft ]]; then
      "$GH" release edit "$tag" --repo "$repo" --draft=false --latest="$latest"
      echo "publish-release: $tag: replaced the files and the Download section of the draft and published it (Latest: $latest)"
    else
      echo "publish-release: $tag: replaced the files and the Download section of the release"
    fi
    ;;
esac
