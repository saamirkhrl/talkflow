# Windows parity: where things stand (paused 2026-12-18)

- PR #131 (Windows back in releases, CI and site) is merged and live.
- This branch, feat/windows-parity, ports Mac 0.4.1 dictation features to Windows:
  text rules, hands-free + pill fixes, long holds, app window + light/dark + tray,
  new setup with a words step, and a UI snapshot mode. Not pushed, no PR yet.
- Verified on the Simran PC at dbf96f7: Core tests (677) and the full e2e.ps1.
  Later builds were blocked there by Smart App Control (unsigned exe), so the
  snapshot, app window and setup checks on the real PC are still open.
- Old worker worktrees: wp-hold, wp-setup, wp-text, wp-ui (merged in here).

## Resume
1. Review the diff (`git diff feat/windows-back...feat/windows-parity`), push, open a
   PR on top of main; let Windows CI run and read its ui-snapshots artifact.
2. Owner decides: Smart App Control on the PC, and code signing for the Windows app.
3. Video: record the real app on the PC (or a CI runner) with
   C:\Users\simra\tf-video (ffmpeg, email-16k.wav, chat-16k.wav, icons.ps1, shot.ps1),
   TALKFLOW_TEST_AUDIO + TALKFLOW_TEST_INJECTED_KEYS. Output goes to
   ~/Desktop/talkflow-windows-launch/ next to post.md.

Late fix round (unreviewed, not merged here): branch wp/ui commit f0e1ce1 adds the
tray foreground tracker, scroll restore on rebuilds, a saved setupCompleted flag and
safer snapshot fonts/icon. Builds with 0 warnings and Core tests pass on the Mac; not run
on Windows. Review it against b02d6ff, then merge into feat/windows-parity.
