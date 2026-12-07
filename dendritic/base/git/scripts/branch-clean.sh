# Delete merged local branches, excluding main/master and checked-out branches.
set -e
status=0
while IFS= read -r branch; do
  case "$branch" in main|master) continue ;; esac
  git branch -d -- "$branch" || status=1
done < <(git for-each-ref --format="%(if)%(worktreepath)%(then)%(else)%(refname:strip=2)%(end)" refs/heads | grep -v "^$")
exit "$status"
