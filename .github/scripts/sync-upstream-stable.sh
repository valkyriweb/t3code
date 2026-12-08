#!/usr/bin/env bash
set -euo pipefail

upstream=pingdotgg/t3code
repo=${GITHUB_REPOSITORY:?}
owner=${repo%%/*}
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
ensure_label() {
  if ! gh api "repos/$repo/labels/$label" --silent 2>/dev/null; then
    gh label create "$label" --repo "$repo" --color 0366d6 --description 'Stable upstream sync proposal'
  fi
}

report_workflow_block() {
  local title='Upstream sync requires a manual workflow-file update' issue
  ensure_label
  cat > "$body" <<TEXT
[Upstream $tag](https://github.com/$upstream/releases/tag/$tag) (\`$release\`) changes GitHub workflow files in its history or proposed tree. The default \`GITHUB_TOKEN\` cannot push those changes. This run did not push or update a PR.

Use your normal authenticated Git and GitHub CLI in a fresh clone:

\`\`\`bash
set -e
git clone --branch main https://github.com/$repo.git "t3code-$tag-manual-sync"
cd "t3code-$tag-manual-sync"
git switch -c "$branch"
git fetch --no-tags https://github.com/$upstream.git "refs/tags/$tag"
test "\$(git rev-parse 'FETCH_HEAD^{commit}')" = "$release"
git merge --no-ff "$release"
\`\`\`

If the merge conflicts, resolve and commit it before proceeding. Run the normal fork checks, then push only the proposal branch:

\`\`\`bash
git push --force-with-lease="$ref:$previous" origin "HEAD:$ref"
\`\`\`

The lease refuses to overwrite changes made since the workflow checked the branch. If it fails, inspect the remote branch before proceeding. If a proposal PR is already open, update its description and mark it ready after testing. Otherwise open one:

\`\`\`bash
gh pr create --repo "$repo" --base main --head "$branch" --title "chore: sync upstream $tag" --label "$label" --body "Merge upstream $tag ($release), retaining upstream ancestry. Use a merge commit, not squash or rebase."
\`\`\`

Close this issue when handled. To automate future workflow-file updates, set the optional repository secret \`SYNC_PUSH_TOKEN\` (a fine-grained PAT for this repository with Contents, Pull requests, and Workflows read/write).
TEXT
  issue=$(gh api --paginate -X GET "repos/$repo/issues" -f state=open -f labels="$label" \
    --jq ".[] | select(.pull_request == null and .title == \"$title\") | .number")
  if [[ -n $issue ]]; then
    gh issue edit "${issue%%$'\n'*}" --repo "$repo" --body-file "$body"
  else
    gh issue create --repo "$repo" --title "$title" --label "$label" --body-file "$body"
  fi
}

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
  if [[ -z ${SYNC_PUSH_TOKEN:-} ]]; then
    # Check incoming commits as well as the ref's new tree: upstream may have edited and
    # then reverted a workflow, or a previous proposal may have a different workflow tree.
    workflow_history=$(git log --full-history -m --format=%H "$base..HEAD" -- .github/workflows/)
    workflow_diff=$(git diff --name-only "${previous:-$base}" HEAD -- .github/workflows/)
    if [[ -n $workflow_history || -n $workflow_diff ]]; then
      report_workflow_block
      exit 0
    fi
  fi
  git push --force-with-lease="$ref:$previous" origin "HEAD:$ref"
fi

ensure_label
export GH_TOKEN=${SYNC_PUSH_TOKEN:-${GH_TOKEN:?}}
# The REST head filter accepts owner:branch; the repository ID also excludes same-owner forks.
proposal=$(gh api -X GET "repos/$repo/pulls" -f state=open -f base=main -f head="$owner:$branch" \
  --jq 'map(select(.head.repo.id == .base.repo.id)) | .[0] // empty')
if [[ -z $proposal ]]; then
  create=(pr create --repo "$repo" --base main --head "$branch" --title "chore: sync upstream $tag"
    --label "$label" --body-file "$body")
  if $conflict; then create+=(--draft); fi
  gh "${create[@]}"
else
  pr=$(jq -r .number <<< "$proposal")
  draft=$(jq -r .draft <<< "$proposal")
  if $conflict && ! $draft; then gh pr ready "$pr" --repo "$repo" --undo; fi
  if ! jq -e --arg body "$(cat "$body")" --arg label "$label" \
    '(.body | rtrimstr("\n")) == $body and any(.labels[]; .name == $label)' <<< "$proposal" >/dev/null; then
    gh pr edit "$pr" --repo "$repo" --body-file "$body" --add-label "$label"
  fi
  if ! $conflict && $draft; then gh pr ready "$pr" --repo "$repo"; fi
fi
