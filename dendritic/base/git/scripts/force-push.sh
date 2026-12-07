# Add, commit, and force-push to the configured upstream with a lease.
set -e
git rev-parse --verify "@{upstream}" >/dev/null
msg=$(curl --fail --silent --show-error --max-time 10 https://whatthecommit.com/index.txt)
[[ -n "$msg" ]]
git add --all
git commit -m "$msg -yolo"
git push --force-with-lease
