#!/usr/bin/env bash
set -euo pipefail

upstream=pingdotgg/t3code
repo=${GITHUB_REPOSITORY:?}
base=refs/remotes/origin/main
label=upstream-sync
bot='41898282+github-actions[bot]@users.noreply.github.com'
marker=.github/upstream-sync-conflict.md

# GitHub's latest published release excludes drafts and prereleases. Also require a stable SemVer tag.
tag=$(gh api "repos/$upstream/releases/latest" --jq .tag_name)
if [[ ! $tag =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "Latest upstream release is not a stable vMAJOR.MINOR.PATCH tag: $tag" >&2
  exit 1
fi
branch="sync/upstream-$tag"
ref="refs/heads/$branch"

# Private ref namespace: an identically named fork tag cannot affect the comparison.
git fetch --no-tags origin "refs/heads/main:$base"
git fetch --no-tags "https://github.com/$upstream.git" "+refs/tags/v*:refs/upstream-tags/v*"
release=$(git rev-parse "refs/upstream-tags/$tag^{commit}")
if git merge-base --is-ancestor "$release" "$base"; then
  echo "$tag is already in main's history."
  exit 0
fi
last=$(git for-each-ref --merged="$base" --sort=-version:refname --format='%(refname:strip=2)' refs/upstream-tags |
  awk '/^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/ && !found { print; found=1 }')
if [[ -n $last ]] && [[ $(printf '%s\n' "$last" "$tag" | sort -V | tail -1) != "$tag" ]]; then
  echo "Ignoring $tag: main already contains newer stable $last."
  exit 0
fi

# Never replace a maintainer's branch. An explicit lease also protects edits made mid-run.
previous=$(git ls-remote --heads origin "$ref" | cut -f1)
if [[ -n $previous ]]; then
  git fetch --no-tags origin "$ref"
  if [[ $(git show -s --format=%ae "$previous") != "$bot" ]] ||
    ! git show -s --format=%B "$previous" | grep -Fx "Upstream-Sync: $tag" >/dev/null; then
    echo "$branch is maintained by a human; leaving it alone."
    exit 0
  fi
fi

body=$(mktemp)
trap 'rm -f "$body"' EXIT
git config user.name 'github-actions[bot]'
git config user.email "$bot"
git config core.hooksPath /dev/null
git checkout --detach "$base"

conflict=false
if git merge --no-ff --no-commit "$release"; then
  git commit -m "Merge upstream $tag" -m "Upstream-Sync: $tag"
  cat > "$body" <<TEXT
Merge [upstream $tag](https://github.com/$upstream/releases/tag/$tag) (\`$release\`) into the fork, keeping the upstream parent in history.

Please review the fork behavior and run the normal checks. Use a **merge commit** to retain upstream ancestry; do not squash or rebase this PR. This workflow never merges PRs.
TEXT
else
  conflicts=$(git diff --name-only --diff-filter=U)
  if [[ -z $conflicts ]]; then
    echo 'Git failed without unresolved paths; not opening a conflict PR.' >&2
    exit 1
  fi
  git merge --abort
  conflict=true
  cat > "$body" <<TEXT
[Upstream $tag](https://github.com/$upstream/releases/tag/$tag) (\`$release\`) conflicts with fork main. **This draft is not a merge and must not be merged.**

Conflicting paths:

$(printf '%s\n' "$conflicts" | sed 's/^/    /')

To resolve locally, check out this branch, remove \`$marker\`, commit the removal, fetch the upstream tag, and merge it with \`git merge --no-ff $tag\`. Resolve conflicts, test, push the resolution to this branch, update this description, and mark the PR ready for review. Use a **merge commit** to retain upstream ancestry. The workflow leaves maintainer commits alone.
TEXT
  cp "$body" "$marker"
  git add -- "$marker"
  git commit -m "Report upstream $tag merge conflicts" -m "Upstream-Sync: $tag"
fi

# Do not rewrite an unchanged result on every scheduled run.
if [[ -z $previous ]] ||
  [[ $(git rev-parse HEAD^{tree}) != "$(git rev-parse "$previous^{tree}")" ]] ||
  [[ $(git show -s --format=%P HEAD) != "$(git show -s --format=%P "$previous")" ]]; then
  git push --force-with-lease="$ref:$previous" origin "HEAD:$ref"
fi

if ! gh api "repos/$repo/labels/$label" --silent 2>/dev/null; then
  gh label create "$label" --repo "$repo" --color 0366d6 --description 'Stable upstream sync proposal'
fi
pr=$(gh pr list --repo "$repo" --base main --head "$branch" --state open --json number --jq '.[0].number // empty')
if [[ -z $pr ]]; then
  create=(pr create --repo "$repo" --base main --head "$branch" --title "chore: sync upstream $tag"
    --label "$label" --body-file "$body")
  if $conflict; then create+=(--draft); fi
  gh "${create[@]}"
else
  if $conflict; then gh pr ready "$pr" --repo "$repo" --undo; fi
  gh pr edit "$pr" --repo "$repo" --body-file "$body" --add-label "$label"
fi
