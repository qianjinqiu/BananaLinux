#!/bin/bash
# .ref/perf/gh-api.sh <METHOD> <path> [<json body>] : one call to the GitHub API through this PC's proxy (127.0.0.1:10808,
# the system proxy: git in Git Bash does not pick it up by itself). The token is read from the environment (GH_TOKEN) and
# is never written to a file, a remote or a log.
#   GH_TOKEN=... bash gh-api.sh GET /user
set -u
curl -s --max-time 90 -x http://127.0.0.1:10808 -X "$1" \
    -H "Authorization: Bearer ${GH_TOKEN:?set GH_TOKEN in the environment}" \
    -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" \
    ${3:+-d "$3"} "https://api.github.com$2"
