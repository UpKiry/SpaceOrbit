#!/bin/bash
# Compare the tested tree (the merge commit on PRs) against its base. A rename
# must count as a deletion too. Missing history or a manual run means full CI.
set -euo pipefail
base=${1:-}
if [[ "$base" =~ ^[a-f0-9]{40}$ ]] && git cat-file -e "$base^{commit}" 2>/dev/null &&
    git diff --quiet --no-renames "$base" HEAD -- . \
        ':(exclude)README.md' ':(exclude)AGENTS.md' ':(exclude)Tests/README.md' \
        ':(exclude,glob)Docs/**/*.md' &&
    git diff --quiet --no-renames "$base" HEAD -- Docs/third-party-notices.md; then
    echo false
else
    echo true
fi
