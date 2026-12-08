#!/usr/bin/env bash
set -euo pipefail
src=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/sync-upstream-stable.sh
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
reject() {
  if "$@"; then
    printf 'Expected command to fail: %s\n' "$*" >&2
    return 1
  fi
}
unset SYNC_PUSH_TOKEN
export GH_TOKEN=fixture-default
export GITHUB_REPOSITORY=valkyriweb/t3code MOCK="$root" PATH="$root/bin:$PATH"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.file://$root/upstream.insteadOf" GIT_CONFIG_VALUE_0=https://github.com/pingdotgg/t3code.git
export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.com
export GIT_COMMITTER_NAME=Fixture GIT_COMMITTER_EMAIL=fixture@example.com
mkdir "$root/bin"
cat > "$root/bin/gh" <<'GH'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >> "$MOCK/calls"
if [[ $1 == api && $2 == */latest ]]; then cat "$MOCK/latest"; exit; fi
if [[ $1 == api && $2 == */labels/upstream-sync ]]; then exit 0; fi
if [[ $1 == api && $* == *'/pulls '* ]]; then
  [[ " $* " == *' -f head=valkyriweb:sync/upstream-'* ]]
  jq_query=${!#}
  jq -n "[ {number: 99, head: {repo: {id: 8}}, base: {repo: {id: 2}}} ]" |
    if [[ -f $MOCK/own-pr ]]; then
      jq --slurpfile own "$MOCK/own-pr" '. + $own'
    else
      cat
    fi | jq -c "$jq_query | select(. != null)"
  exit
fi
if [[ $1 == api && $* == *'/issues '* ]]; then
  [[ $GH_TOKEN == fixture-default && " $* " == *' -f labels=upstream-sync '* ]]
  if [[ -f $MOCK/issue ]]; then echo 67; fi
  exit 0
fi
if [[ $1 == issue || $1 == pr && ( $2 == create || $2 == edit ) ]]; then
  kind=$1 operation=$2
  flags=" $* "
  while [[ $# -gt 1 ]]; do if [[ $1 == --body-file ]]; then cp "$2" "$MOCK/$kind-body"; break; fi; shift; done
  if [[ $kind == issue ]]; then
    [[ $GH_TOKEN == fixture-default ]]
    if [[ $operation == edit ]]; then [[ $flags == ' issue edit 67 '* ]]; fi
    touch "$MOCK/issue"
  elif [[ $operation == create ]]; then
    draft=false
    if [[ $flags == *' --draft '* ]]; then draft=true; fi
    if [[ $flags == *v1.4.0* ]]; then [[ $GH_TOKEN == fixture-optional ]]; fi
    jq -n --argjson draft "$draft" --rawfile body "$MOCK/pr-body" \
      '{number: 42, $draft, $body, labels: [{name: "upstream-sync"}], head: {repo: {id: 2}}, base: {repo: {id: 2}}}' > "$MOCK/own-pr"
  else
    [[ $flags == ' pr edit 42 '* ]]
    jq --rawfile body "$MOCK/pr-body" '.body = $body' "$MOCK/own-pr" > "$MOCK/pr-next"
    mv "$MOCK/pr-next" "$MOCK/own-pr"
  fi
  exit 0
fi
if [[ $1 == pr && $2 == ready ]]; then
  [[ $3 == 42 ]]
  draft=false
  if [[ $* == *--undo ]]; then draft=true; fi
  jq --argjson draft "$draft" '.draft = $draft' "$MOCK/own-pr" > "$MOCK/pr-next"
  mv "$MOCK/pr-next" "$MOCK/own-pr"
  exit 0
fi
exit 1
GH
chmod +x "$root/bin/gh"
# Bot identity is read from the actual commit, so don't let fixture env override it.
run_sync() { (cd "$root/runner"; env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL bash "$src"); }
git init -q -b main "$root/upstream"
cd "$root/upstream"
printf 'initial\n' > shared.txt
git add shared.txt; git commit -qm initial; git tag v1.0.0
git clone -q --bare . "$root/fork.git"
git clone -q "$root/fork.git" "$root/fork"
git clone -q "$root/fork.git" "$root/runner"
cd "$root/fork"
mkdir -p .github; touch .github/.keep
printf 'fork edits\n' > shared.txt; git add .; git commit -qm fork; git push -q origin main
main=$(git rev-parse HEAD)
cd "$root/upstream"
printf 'new upstream feature\n' > feature.txt; git add .; git commit -qm stable; git tag v1.1.0
latest=$(git rev-parse HEAD); echo v1.1.0 > "$root/latest"
run_sync
auto=$(git --git-dir="$root/fork.git" rev-parse refs/heads/sync/upstream-v1.1.0)
[[ $(git --git-dir="$root/fork.git" show -s --format=%P "$auto") == "$main $latest" ]]
grep -q 'pr create.*--label upstream-sync' "$root/calls"
run_sync
[[ $(git --git-dir="$root/fork.git" rev-parse refs/heads/sync/upstream-v1.1.0) == "$auto" ]]
reject grep -Eq '^pr (edit|ready)' "$root/calls"
echo 'PASS clean merge, correct repository head, no-op avoids push and PR edits'
cd "$root/fork"; git fetch -q origin refs/heads/sync/upstream-v1.1.0; git merge -q --ff-only FETCH_HEAD; git push -q origin main
before=$(wc -l < "$root/calls")
run_sync
after=$(wc -l < "$root/calls"); [[ $((after-before)) == 1 ]]
echo 'PASS skips an incorporated stable release'
cd "$root/upstream"; printf 'upstream also edits\n' > shared.txt; git commit -qam conflict; git tag v1.2.0; echo v1.2.0 > "$root/latest"
rm "$root/own-pr"; run_sync
grep -q 'pr create.*v1.2.0.*--draft' "$root/calls"
grep -q '    shared.txt' "$root/pr-body"
ref=refs/heads/sync/upstream-v1.2.0; git --git-dir="$root/fork.git" cat-file -e "$ref:.github/upstream-sync-conflict.md"
echo 'PASS conflict paths in draft PR, stage leaves no conflict markers in tracked files'
# Resolve the conflict on main without hot-wiring the proposal branch.
cd "$root/fork"
printf 'initial\n' > shared.txt; git commit -qam 'main restores upstream baseline'; git push -q origin main
main=$(git rev-parse HEAD)
run_sync
jq -e '.draft == false' "$root/own-pr" >/dev/null
reject grep -q '^pr ready 42 .*--undo' "$root/calls"
grep -q '^pr edit 42 ' "$root/calls"
grep -q '^pr ready 42 ' "$root/calls"
run_sync
[[ $(grep -c '^pr edit 42 ' "$root/calls") == 1 && $(grep -c '^pr ready 42 ' "$root/calls") == 1 ]]
echo 'PASS promotes a resolved draft, updates its body once'
cd "$root/fork"; git fetch -q origin "$ref"; git switch -q --detach FETCH_HEAD; git commit --allow-empty -qm 'maintainer resolving'; git push -q origin "HEAD:$ref"
manual=$(git rev-parse HEAD)
run_sync
[[ $(git --git-dir="$root/fork.git" rev-parse "$ref") == "$manual" ]]
[[ $(git --git-dir="$root/fork.git" rev-parse refs/heads/main) == "$main" ]]
echo 'PASS keeps maintainer resolution and never changes main'

cd "$root/upstream"
mkdir -p .github/workflows; printf 'name: fixture\n' > .github/workflows/fixture.yml
rm "$root/own-pr"
git add .; git commit -qm 'adds workflow'; git tag v1.3.0; echo v1.3.0 > "$root/latest"
run_sync
reject git --git-dir="$root/fork.git" show-ref --verify --quiet refs/heads/sync/upstream-v1.3.0
grep -q '^issue create .*--label upstream-sync' "$root/calls"
grep -q 'refs/tags/v1.3.0' "$root/issue-body"
grep -q 'git push --force-with-lease="refs/heads/sync/upstream-v1.3.0:" origin "HEAD:refs/heads/sync/upstream-v1.3.0"' "$root/issue-body"

# Workflow history matters even if the tag's final tree has no workflow diff.
git rm -q .github/workflows/fixture.yml; git commit -qm 'reverts workflow'; git tag v1.4.0
echo v1.4.0 > "$root/latest"
run_sync
reject git --git-dir="$root/fork.git" show-ref --verify --quiet refs/heads/sync/upstream-v1.4.0
[[ $(grep -c '^issue create ' "$root/calls") == 1 ]]
grep -q '^issue edit 67 ' "$root/calls"
grep -q 'refs/tags/v1.4.0' "$root/issue-body"
grep -q 'gh pr create .*--head "sync/upstream-v1.4.0"' "$root/issue-body"
[[ ! -f $root/own-pr ]]
echo 'PASS workflow diff or history with no PAT opens or updates one issue, without pushing'

SYNC_PUSH_TOKEN=fixture-optional run_sync
latest=$(git rev-parse HEAD)
[[ $(git --git-dir="$root/fork.git" show -s --format=%P refs/heads/sync/upstream-v1.4.0) == "$main $latest" ]]
[[ $(git --git-dir="$root/fork.git" rev-parse refs/heads/main) == "$main" ]]
grep -q '^pr create .*v1.4.0' "$root/calls"
echo 'PASS optional PAT allows the workflow merge and proposal, without changing main'
