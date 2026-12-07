# Merge the current GitHub PR base into the current branch.
set -e
branch=$(git symbolic-ref --quiet --short HEAD)
if ! base=$(gh pr view "$branch" --json baseRefName --jq .baseRefName) || [[ -z "$base" ]]; then
  echo "Cannot determine the PR base for $branch; no branch was pulled." >&2
  exit 1
fi
base_repo=$(gh repo view --json url --jq .url)
git pull --no-rebase "$base_repo" "refs/heads/$base"
