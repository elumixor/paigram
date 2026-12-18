#!/bin/bash
# Prepare an isolated candidate branch. Never run upstream code or overwrite the user's checkout.
set -euo pipefail
base=$(cat build-system/telegram-reviewed.sha)
repo=https://github.com/TelegramMessenger/Telegram-iOS.git
git fetch --no-recurse-submodules --no-tags --filter=blob:none "$repo" master
head=$(git rev-parse FETCH_HEAD)
echo "Reviewed through $base. Telegram now at $head."
[[ $base != "$head" ]] || exit 0
git merge-base --is-ancestor "$base" "$head" || { echo "Upstream history diverged"; exit 1; }
areas=(submodules/{TelegramCallsUI,TelegramVoip,TelegramAudio,TelegramUI/Components/Calls,TelegramCore/Sources/Calls} Telegram/NotificationService third-party/{webrtc,tgcalls})
git log --no-merges --format='%h %s' "$base..$head" -- "${areas[@]}"
[[ ${1:-} == --prepare ]] || exit 0
branch="telegram-review/${head:0:12}"
if git ls-remote --exit-code origin "refs/heads/$branch" >/dev/null; then exit 0; fi
dir=$(mktemp -d)
git worktree add --detach "$dir" HEAD
trap 'git worktree remove --force "$dir"' EXIT
# Only small, isolated fixes. Engine or build system changes require explicit integration.
while read -r sha; do
  files=$(git diff-tree --no-commit-id --name-only -r "$sha")
  [[ -n "$files" ]] || continue
  if grep -qvE '^submodules/(TelegramCallsUI|TelegramUI/Components/Calls|TelegramVoip|TelegramAudio)/([A-Za-z0-9_-]+/)*[A-Za-z0-9_+-]+\.swift$|^Telegram/NotificationService/Sources/[A-Za-z0-9_+-]+\.swift$' <<<"$files"; then continue; fi
  lines=$(git diff-tree -r --numstat "$sha" | awk '{n+=$1+$2}END{print n+0}')
  (( lines <= 180 )) || continue
  git -C "$dir" cherry-pick -x "$sha" || git -C "$dir" cherry-pick --abort
done < <(git log --reverse --no-merges --format=%H --regexp-ignore-case --grep='fix\|crash\|overlap\|reconnect\|regression\|no longer' "$base..$head" -- "${areas[@]}")
if [[ $(git -C "$dir" rev-parse HEAD) != "$(git rev-parse HEAD)" ]]; then
  git -C "$dir" push origin "HEAD:refs/heads/$branch"
  echo "Review $branch and run the simulator and signed build before merging."
fi
