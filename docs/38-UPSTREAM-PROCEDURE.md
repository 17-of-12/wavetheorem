# 38 — Upstream procedure

How work gets from this working tree to `github.com/17-of-12/wavetheorem`. Written 2026-12-01 after
the first publish attempt, because there was no procedure and the obvious one (push this tree) is
wrong in three separate ways.

## What upstream is

| | |
|---|---|
| repo | `https://github.com/17-of-12/wavetheorem` (public, default branch `main`) |
| licence | MIT, `Copyright (c) 2026 17 of 12 Research` — recorded in `LICENSE` and `NOTICE`; the split-licence note in `NOTICE` governs vendored material |
| CI | `.github/workflows/gate.yml` — runs the gate on every push and PR |
| contents | 235 files at the time of writing: the Lean development, the pinned verifier patch, the CPU gate, and release scaffolding |

It is **not** a mirror of this tree. It is a curated, redacted export:

- **Redacted.** `scripts/check-redacted.sh` fails on any local path, hostname, GPU serial, PCI BDF or
  private address. It reports **161 files with hits** in this working tree — that is expected, and it
  is why the gate must be run against the export, never against the source.
- **Curated.** `scripts/rocjitsu-qual` (193 files), `backups/`, `dist/`, `tmp/`, `reference/`,
  `artifacts/` and the Strata code-object evidence are deliberately not published. The exclusion
  list is `.publish/exclude.txt`; it is auditable and short.
- **A superset in this tree.** The twelve files that existed only upstream — `LICENSE`, `NOTICE`,
  `CITATION.cff`, `Makefile`, `THEOREMS.md`, `.github/workflows/gate.yml`, `docs/REVIEW-20261202.md`
  and the five release scripts — were pulled back in on 2026-12-01 (`766b5be`), so nothing is now
  maintained only on the remote.

## The two branches

| branch | what it is | pushed? |
|---|---|---|
| `master` | this working tree: complete, unredacted, with operational evidence | **never** |
| `public` | `origin/main` + one export commit, rebuilt on every publish | yes, fast-forward only |

`public` is disposable by construction: it is rebuilt from `master` and always sits exactly one
commit ahead of `origin/main`.

## The procedure

```sh
# 1. every publish starts from a clean tree -- the export is a commit
git status --porcelain --untracked-files=no     # must be empty

# 2. build the export, apply scrubbing, run the redaction gate (default)
scripts/publish-public.sh --check

# 3. push the fast-forward
scripts/publish-public.sh --push
```

`--build` stops after producing the commit; `--check` also runs `check-redacted.sh` against the
export; `--push` adds the push. The export is built in a **throwaway git worktree**, so the working
tree is never checked out, cleared or modified by a publish — an earlier draft of this script did
clear the working tree in place, which is exactly the class of mistake that loses a day.

Scrubbing rules live in `.publish/scrub.txt` (pattern|replacement, applied in one Python pass,
case-insensitively for host names). The placeholder vocabulary is defined in the header of
`scripts/check-redacted.sh`; **keep the two in step**.

## Prerequisites, both manual by design

1. **A credential.** This host has no key, no `gh` login and no token file, but it does hold the
   **GitHub App** that can push: `Pragma-17of12` (App ID `5922290`, installation `185802080`, org
   `17-of-12`, installation scope *all repositories*, permissions include `contents:write` and
   `workflows:write`), with its key at `[user-home]/.config/fleet-filter/pragma-17of12.pem`
   (mode 0600). Facts as recorded in `[project-home]/projects/fleet-filter/gh.md`.

   `scripts/mint-gh-token.sh` mints a one-hour installation token to stdout. Keep it in the
   environment and let a credential helper read it, so it never lands on a command line:

   ```sh
   GH_TOKEN=$(scripts/mint-gh-token.sh) \
     git -c credential.helper='!f() { echo username=x-access-token; echo "password=$GH_TOKEN"; }; f' \
     push origin public:main
   ```

   Two hazards: a token in a URL appears in `ps` and shell history, and the App cannot rotate its own
   key — rotation happens in the app settings page and invalidates every token in flight. `gh auth
   login` or a deploy key are equally valid alternatives; the App is simply what exists here.
2. **An identity for the export commit.** Defaults to
   `GIT_AUTHOR_NAME="17 of 12 Research"`, `GIT_AUTHOR_EMAIL="research@17-of-12.invalid"`. Set both
   to a real address if the published history should attribute to a GitHub account — a
   `@users.noreply.github.com` address is the safe choice.

## Rules that are not negotiable

- **Never force-push `main`.** The export is built on top of the fetched branch, so a normal push
  always fast-forwards. If it does not, the remote moved: fetch, rebuild, look at the diff, then
  push. A force here would destroy whatever the other side published.
- **Never publish from a dirty tree.** `publish-public.sh` refuses; do not work around it, because
  the export is a commit and a dirty tree publishes a state that never existed.
- **Never publish `scripts/rocjitsu-qual`, `backups/`, `dist/`, `reference/` or any `.co` evidence.**
  If one of those must go out, it is a licensing decision (see `NOTICE`), not a `.gitignore` edit.
- **One writer at a time.** This tree has already carried commits from three identities
  (`[user]`, `WaveProof scaffold`, `17 of 12 Research`). Two sessions committing to one checkout
  while a card window runs is how a deployment gets shipped from an uncommitted tree.

## State as of writing

- `public` = `c040e1c`, exactly 1 commit ahead of `origin/main` (`1e93240`).
- Export: **274 files**, 206 excluded, **463 substitutions across 62 files**, redaction gate **PASS**.
- Push: **done 2026-12-01** — `1e93240..c040e1c public -> main`, verified by re-fetching: remote
  `main` = `c040e1c`, 275 files, identical to the export.
- `inkling` has no remote and is a separate project; decide whether it gets its own repo before it
  drifts further from the published story.
