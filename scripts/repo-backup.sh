#!/usr/bin/env bash
# repo-backup.sh -- nightly git-bundle backup for the lean-kernel research repo
# and the unpushed lark range. This host is the only copy of both, so the job:
#   1. bundles lean-kernel full history (master) into backups/lean-kernel-<DATE>.bundle
#   2. bundles the unpushed lark range (tmp/lark main vs GitHub tip) into
#      backups/lark-unpushed-<DATE>.bundle, re-pinning the prerequisite to the
#      current GitHub main tip when it advanced and is contained in local main
#   3. verifies every new bundle (git bundle verify)
#   4. copies all current bundles off-host to 192.168.4.10 (separate machine)
#   5. prunes old bundles by date-sorted name (local keep 7, remote keep 14);
#      pruning lists candidates read-only first, then rm's named files only
#
# Restore:
#   lean-kernel: git clone backups/lean-kernel-<DATE>.bundle lean-kernel-restore
#   lark:        git clone https://github.com/harsh-nod/lark lark
#                cd lark && git fetch <bundle> main:main-restored
# Cron: 35 4 * * * ([user] crontab on open-terminal / 192.168.6.115)
set -euo pipefail

REPO=[project-home]
LARK=$REPO/tmp/lark
BACKUP_DIR=$REPO/backups
REMOTE_HOST=[user]@192.168.4.10
REMOTE_DIR=[user-home]/backups/git-bundles
# Known GitHub main tip as of 2026-11-25 (verified ancestor of local main).
# Re-pinned automatically below when GitHub main advances into local main.
LARK_PIN=0911ad6ec09aea6bc9dd37ae4526165a531e62c1
LOCAL_KEEP=7
REMOTE_KEEP=14
DATE=$(date +%Y%m%d)
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10)

LOG() { echo "[$(date '+%F %T')] $*"; }
SSH() { ssh "${SSH_OPTS[@]}" "$REMOTE_HOST" "$@"; }

mkdir -p "$BACKUP_DIR"

# --- 1. lean-kernel full-history bundle (master) ---------------------------
LK_BUNDLE=$BACKUP_DIR/lean-kernel-$DATE.bundle
if [ -e "$LK_BUNDLE" ]; then
  LOG "skip lean-kernel bundle: $LK_BUNDLE already exists"
else
  git -C "$REPO" bundle create "$LK_BUNDLE" master
  # verify runs against the CWD repo for prerequisite lookup: use -C so it
  # checks against the right repository regardless of where this runs from
  git -C "$REPO" bundle verify "$LK_BUNDLE" >/dev/null
  LOG "created $LK_BUNDLE ($(du -h "$LK_BUNDLE" | cut -f1))"
fi

# --- 2. lark unpushed-range bundle ------------------------------------------
if [ -d "$LARK/.git" ]; then
  LARK_TIP=$(git -C "$LARK" rev-parse main)
  GH_TIP=$(git -C "$LARK" ls-remote origin refs/heads/main 2>/dev/null | cut -f1 || true)
  if [ -z "$GH_TIP" ]; then
    LOG "warning: GitHub unreachable; using pinned prereq ${LARK_PIN:0:8}"
    GH_TIP=""
  fi
  PREREQ=$LARK_PIN
  if [ -n "$GH_TIP" ] && [ "$GH_TIP" != "$LARK_TIP" ] \
     && git -C "$LARK" merge-base --is-ancestor "$GH_TIP" main 2>/dev/null; then
    PREREQ=$GH_TIP
    LOG "re-pinned lark prereq to GitHub main ${GH_TIP:0:8}"
  fi
  if [ -n "$GH_TIP" ] && [ "$LARK_TIP" = "$GH_TIP" ]; then
    LOG "lark main matches GitHub main: no unpushed range, skipping"
  else
    LB_BUNDLE=$BACKUP_DIR/lark-unpushed-$DATE.bundle
    # list-heads takes a full-ref glob; "main" alone never matches refs/heads/main
    HEAD_TIP=""
    if [ -e "$LB_BUNDLE" ]; then
      HEAD_TIP=$(git bundle list-heads "$LB_BUNDLE" 2>/dev/null | awk '$2=="refs/heads/main"{print $1}')
    fi
    if [ -n "$HEAD_TIP" ] && [ "$HEAD_TIP" = "$LARK_TIP" ]; then
      LOG "skip lark bundle: $LB_BUNDLE already at current tip ${LARK_TIP:0:8}"
    else
      [ -e "$LB_BUNDLE" ] && LB_BUNDLE=$BACKUP_DIR/lark-unpushed-$DATE-$(date +%H%M).bundle
      git -C "$LARK" bundle create "$LB_BUNDLE" "$PREREQ..main"
      # prerequisite (GitHub tip) only exists in the lark repo, so verify there
      git -C "$LARK" bundle verify "$LB_BUNDLE" >/dev/null
      COUNT=$(git -C "$LARK" rev-list --count "$PREREQ..main")
      LOG "created $LB_BUNDLE (prereq ${PREREQ:0:8}, $COUNT unpushed commits, $(du -h "$LB_BUNDLE" | cut -f1))"
    fi
  fi
else
  LOG "warning: lark checkout missing at $LARK; skipping lark bundle"
fi

# --- 3. off-host copy (ships every current local bundle of each family) ----
SSH mkdir -p "$REMOTE_DIR"
for f in "$BACKUP_DIR"/lean-kernel-*.bundle "$BACKUP_DIR"/lark-unpushed-*.bundle; do
  [ -e "$f" ] || continue
  scp -q "${SSH_OPTS[@]}" "$f" "$REMOTE_HOST:$REMOTE_DIR/"
done
LOG "off-host copy done -> $REMOTE_HOST:$REMOTE_DIR"

# --- 4. retention pruning (read-only listing first, then named rm) ---------
for pattern in "lean-kernel-*.bundle" "lark-unpushed-*.bundle"; do
  OLD=$(ls -1 "$BACKUP_DIR"/$pattern 2>/dev/null | sort | head -n -"$LOCAL_KEEP" || true)
  for f in $OLD; do
    LOG "prune local $f"
    rm "$BACKUP_DIR/$f"
  done
  OLD=$(SSH "ls -1 $REMOTE_DIR/$pattern 2>/dev/null | sort | head -n -$REMOTE_KEEP" || true)
  for f in $OLD; do
    LOG "prune remote $f"
    SSH "rm $REMOTE_DIR/$f"
  done
done

LOG "backup complete: $(ls -1 "$BACKUP_DIR"/*.bundle 2>/dev/null | wc -l) local bundles, latest lean tip $(git -C "$REPO" rev-parse --short master)"
