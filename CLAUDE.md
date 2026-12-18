# talkflow

## Git workflow

- Small changes go straight to `main`: copy and text tweaks, docs, comments, config,
  dependency or version bumps, typo and styling fixes, cleanup chores. Verify, commit,
  `git pull --rebase origin main`, `git push origin main`. No branch, no PR.
- New features, product or behavior changes, non-trivial bug fixes, and anything touching
  the release pipeline, signing, the updater, CI, or many files use a branch
  (`feat/...`, `fix/...`) and a PR. Once CI is green, merge it (`gh pr merge --squash`)
  without asking.
- Releases, tags and deploys always need the owner's explicit approval (see
  `docs/releases.md`).
- Never force-push or rewrite history on `main`. When unsure whether a change is small, use
  a PR.
- `main` is protected on GitHub: other contributors must open a PR; only the owner pushes
  directly.

## Mac and Windows ship together

talkflow ships for Mac and Windows. Every release carries both builds, and every Mac
change that users can see (dictation, text rules, app window, setup, settings) gets the
same change in the Windows app (`windows/`) in the same PR or a follow-up before the
next release. Meeting notes and Claude connections are Mac-only for now.

## Windows ships one build

Windows has a single build, x64 (`talkflow-windows-x64-setup.exe`). It runs on
every Windows 10 (1809) or 11 PC, Arm PCs included, through Windows' built-in
emulation. There is no arm64 build, installer, CI job or website choice; do not
add one without the owner asking. (The Mac app is separate and stays universal.)
