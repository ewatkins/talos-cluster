#!/bin/sh
# Brings every clone under ~/projects (one or two levels deep) up to date
# with its upstream, then marks each as trusted in Claude Code. Runs before
# any Claude process can write ~/.claude.json back over the edit.
# Best-effort: every failure path exits 0.
# Ported from code-server's `z-git-pull` init container.
for GITDIR in "${HOME}"/projects/*/.git "${HOME}"/projects/*/*/.git; do
  [ -d "${GITDIR}" ] || continue
  REPO="${GITDIR%/.git}"
  cd "${REPO}" || continue
  if ! git rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1; then
    echo "${REPO}: no upstream, skipping"
    continue
  fi
  echo "${REPO}:"
  timeout 30 git pull --rebase --autostash 2>&1 || {
    echo "pull failed, leaving the checkout as-is"
    git rebase --abort 2>/dev/null || true
  }
done

JQ="${HOME}/.local/bin/jq"
CFG="${HOME}/.claude.json"
if [ -s "${CFG}" ] && [ -x "${JQ}" ]; then
  REPOS=$(for G in "${HOME}"/projects/*/.git "${HOME}"/projects/*/*/.git; do
    [ -d "${G}" ] && echo "${G%/.git}"
  done | "${JQ}" -R . | "${JQ}" -s .)
  if "${JQ}" --argjson repos "${REPOS}" \
      'reduce $repos[] as $r (.; .projects[$r] = ((.projects[$r] // {}) + {hasTrustDialogAccepted: true}))' \
      "${CFG}" > "${CFG}.tmp" && "${JQ}" -e .projects "${CFG}.tmp" >/dev/null; then
    chmod --reference="${CFG}" "${CFG}.tmp" && mv "${CFG}.tmp" "${CFG}"
    echo "claude: $(echo "${REPOS}" | "${JQ}" length) clones trusted"
  else
    rm -f "${CFG}.tmp"
    echo "claude: could not update ${CFG}, leaving it as-is"
  fi
fi
exit 0
