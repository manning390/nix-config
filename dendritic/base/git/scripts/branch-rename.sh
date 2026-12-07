# Rename a branch, including its origin branch when present.
set -e
if [[ $# -ne 2 ]]; then
  echo "Usage: git bm <old-branch> <new-branch>" >&2
  exit 1
fi
git check-ref-format --branch "$1" >/dev/null
git check-ref-format --branch "$2" >/dev/null
remote_ref=""
if git remote get-url origin >/dev/null 2>&1; then
  remote_ref=$(git ls-remote --heads origin "refs/heads/$1")
fi
git branch -m "$1" "$2"
if [[ -n "$remote_ref" ]]; then
  git push --atomic --set-upstream origin "refs/heads/$2:refs/heads/$2" ":refs/heads/$1"
fi
