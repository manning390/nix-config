# Check out a matching local branch, prompting when there are multiple matches.
set -e
if [[ $# -ne 1 || -z "$1" ]]; then
  echo "Usage: git fd <branch-name-substring>" >&2
  exit 1
fi
mapfile -t branches < <(git for-each-ref --format="%(refname:strip=2)" refs/heads | grep -F -- "$1")
if [[ ${#branches[@]} -eq 0 ]]; then
  echo "No matching local branches." >&2
  exit 1
elif [[ ${#branches[@]} -eq 1 ]]; then
  branch="${branches[0]}"
else
  branch=$(printf "%s\n" "${branches[@]}" | fzf --prompt="Branch> " --select-1 --exit-0)
  [[ -n "$branch" ]] || exit 1
fi
git checkout "$branch"
