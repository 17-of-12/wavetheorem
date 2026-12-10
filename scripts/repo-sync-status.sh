#!/usr/bin/env bash
# Are the three trees in step with their remotes? Read-only; fetches nothing unless asked.
#
#   scripts/repo-sync-status.sh          # compare local branch against the last-known remote ref
#   scripts/repo-sync-status.sh --fetch  # fetch first (needs a credential: see gh.md)
#
# Exit 0 when every repo is in step, 1 when any is ahead or behind, 2 when a repo or
# remote ref is missing. Written 2026-12-09 after a day's work piled up in three trees
# and none of them was on GitHub: "+328 commits, no upstream" is the state that made a
# publish look optional.
set -uo pipefail

fetch=0
[ "${1:-}" = "--fetch" ] && fetch=1

# repo | local branch | the ref that means "published" | kind
#
# kind=direct : the branch is pushed as-is, so ahead/behind decide it.
# kind=export : the published branch is a redacted single-commit export of this tree
#               (scripts/publish-public.sh), so ahead/behind is meaningless -- the two
#               histories never meet. For those the question is "does the export of the
#               current tree still match what is published?", and the authority is
#               `scripts/publish-public.sh --check`, which prints a new commit sha when
#               it would change. This script reports the export's date and whether the
#               tree is clean; run the publish script for the real answer.
rows=(
  "[project-home]|master|origin/main|export"
  "[project-home]/projects/loom-optimized|main|origin/main|direct"
  "[project-home]/projects/inkling|master|origin/master|direct"
)

rc=0
printf '%-16s %-8s %-13s %8s %8s  %s\n' repo branch remote ahead behind state
for row in "${rows[@]}"; do
  IFS='|' read -r dir branch remote kind <<< "$row"
  name=$(basename "$dir")
  if [ ! -d "$dir/.git" ] && [ ! -f "$dir/.git" ]; then
    printf '%-16s %-8s %-13s %8s %8s  %s\n' "$name" "$branch" "$remote" - - "MISSING REPO"
    rc=2; continue
  fi
  if [ "$fetch" = 1 ]; then
    git -C "$dir" fetch --quiet origin 2>/dev/null || { printf '%-16s %-8s %-13s %8s %8s  %s\n' "$name" "$branch" "$remote" - - "FETCH FAILED (no credential?)"; rc=2; continue; }
  fi
  if ! git -C "$dir" rev-parse --verify -q "$remote" >/dev/null; then
    printf '%-16s %-8s %-13s %8s %8s  %s\n' "$name" "$branch" "$remote" - - "no $remote (never published?)"
    rc=2; continue
  fi
  if [ "$kind" = export ]; then
    dirty=$(git -C "$dir" status --porcelain | wc -l)
    when=$(git -C "$dir" log -1 --format=%cs "$remote")
    if [ "$dirty" = 0 ]; then state="export $when; tree clean -- run publish-public.sh --check"
    else state="export $when; $dirty uncommitted -- commit, then publish"; rc=1; fi
    printf '%-16s %-8s %-13s %8s %8s  %s\n' "$name" "$branch" "$remote" - - "$state"
    continue
  fi
  counts=$(git -C "$dir" rev-list --count --left-right "$remote...$branch" 2>/dev/null) || { rc=2; continue; }
  behind=${counts%%[[:space:]]*}; ahead=${counts##*[[:space:]]}
  if [ "$ahead" = 0 ] && [ "$behind" = 0 ]; then state="in step"
  elif [ "$ahead" != 0 ] && [ "$behind" = 0 ]; then state="AHEAD -- publish"
  elif [ "$ahead" = 0 ]; then state="behind -- pull"
  else state="DIVERGED"
  fi
  [ "$state" = "in step" ] || rc=1
  printf '%-16s %-8s %-13s %8s %8s  %s\n' "$name" "$branch" "$remote" "$ahead" "$behind" "$state"
done
exit $rc
