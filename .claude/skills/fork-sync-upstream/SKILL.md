---
name: fork-sync-upstream
description: Merge the official OpenTubeX development branch into this fork's development without losing the fork's customizations, then test, record it in fork/CHANGELOG.md, push and rebuild the Mac app. Use when the user asks to pull in, sync, rebase on or update to the official/upstream repository, or when the macOS updater logs that the official branch conflicts.
---

# Sync the fork with the official repository

This checkout is the fork `strzempa/OpenTubeX`. Its customizations are listed in `fork/CUSTOMIZATIONS.md`, with the files that carry each one and what to keep in a merge. The goal is the newest official `development` plus every customization, on the fork's `development`, with no feature branch (the user wants everything committed straight to `development`).

## 1. Prepare

1. `git status` must be clean, and the branch `development`. Stop and ask if there is uncommitted work you did not make.
2. `git pull --ff-only origin development`: the user also works from a second computer, and the daily updater pushes merges.
3. The official remote is `upstream` (`https://github.com/OpenTubeX/OpenTubeX.git`); add it if missing. `git fetch upstream development`.
4. If `git merge-base --is-ancestor upstream/development HEAD` succeeds, there is nothing to merge: say so and stop.
5. Preview: `git log --oneline HEAD..upstream/development | wc -l` and `git merge-tree --write-tree --name-only HEAD upstream/development` (conflicting files are listed after the tree ID).
6. Read `fork/CUSTOMIZATIONS.md` in full before resolving anything.
7. Record a baseline of failing unit tests on the pre-merge commit if you do not have one (`pnpm run test:unit`), so you can tell merge regressions from failures this Mac already has.

## 2. Merge and resolve

`git merge --no-edit upstream/development`, then resolve each conflicted file (`git diff --name-only --diff-filter=U`).

Rules:
- Resolve hunk by hunk. Never `git checkout --theirs` or `--ours` a whole file: it silently drops the other side's non-conflicting changes in that file (for example the fork's own locale strings).
- Markers are labeled `HEAD`/`upstream/development`, or `ours`/`theirs` after `git checkout -m`. Search for both, and for a bare `=======` line, before staging.
- Default: take the official change and re-apply the fork's customization on top of it, as the entry's "Keep" note says. When the official code was restructured, port the customization into the new structure instead of keeping the old structure.
- `ios/App/App.xcodeproj/project.pbxproj` uses the `kintsugi` merge driver, which this machine may lack, so git leaves it unmerged without markers. Merge it with `git show :1:<path> > base; git show :2:<path> > ours; git show :3:<path> > theirs; git merge-file -p ours base theirs > merged`, check `plutil -lint merged`, and check that both sides' additions are present.
- Locale files: official rewordings win inside conflicts, but keys the fork added stay, and strings of settings the fork removed stay removed (also in every `static/locales/ai/*.yaml`).

## 3. Check what merged without conflicts

Official changes can undo a customization without a conflict. For each entry in `fork/CUSTOMIZATIONS.md`, check that its files still do what it says, especially:
- settings the fork removed (`hideRecommendationDetails`): `grep -rn` the setting name in `src`, `tests` and `static/locales`, including new official code such as presets;
- the iOS scheme name: no `-scheme App` in `.github/workflows`;
- Home: the fork's `HomeShelf` cards, `LARGE_MEDIA_ROWS`/`LARGE_MEDIA_COLUMNS`, `HomeMediaText`, the header customize button, topic pills and remove buttons;
- Subscriptions: the three refresh-interval attributes on `FtRefreshWidget`;
- defaults in `src/settingsDefaults.js`: landing page, `checkForUpdates: false`, `playingInterfaceHideDelay: 5`, hourly feed refresh;
- the fork updater IPC (`setupForkUpdaterIpc`, `forkUpdate` in the preload, `FORK_UPDATE_*` channels).

## 4. Test

Run, and fix what the merge broke (not unrelated failures that the baseline already has):
- `pnpm install --frozen-lockfile`
- `pnpm run typecheck`, `pnpm run lint-json`, `pnpm run lint-yml`
- ESLint and Stylelint on the files the merge changed (`pnpm run lint` over the whole repository can run out of memory on this Mac)
- `node _scripts/aiTranslations.mjs validate --all` and `pnpm run test:unit`; compare with the baseline. Known failures on this Mac: plural-form counts for some AI locales under Node 26, release-tooling tests that use GNU `sed`, and `bundles import.meta.url`.
- E2E: `pnpm run test:e2e:pack`, then `pnpm exec playwright test -c e2e/playwright.config.mjs` with `e2e/tests/offline/home.spec.mjs`, `home-recommendations.spec.mjs`, `subscriptions-header-layout.spec.mjs`, `scheduled-backups.spec.mjs` and the specs for the areas that conflicted. On a Mac whose system language is not English, add `'-AppleLanguages', '(en-GB)'` to the launch arguments in `e2e/helpers/app.mjs` for the run and remove it before committing. Rerun a failure on its own, and check it on the pre-merge commit before blaming the merge.
- If `tvos/` or the Xcode projects changed: `xcodebuild build-for-testing -project tvos/OpenTubeXTV.xcodeproj -scheme "OpenTubeX Apple TV" -sdk appletvsimulator CODE_SIGNING_ALLOWED=NO`, and `xcodebuild -list -project ios/App/App.xcodeproj`.

## 5. Record, commit, push

1. Add a line at the top of `fork/CHANGELOG.md` under today's date: the official commit merged up to, how many commits, which files conflicted and how each customization was kept. Also list official merges the daily updater made on its own since the last entry (commits titled "Merge development from https://github.com/OpenTubeX/OpenTubeX.git").
2. Update `fork/CUSTOMIZATIONS.md` where the merge changed what a customization's files or "Keep" notes should say. Move a customization the official repository now provides to "Adopted upstream", naming the official commit, and remove the fork's duplicate code.
3. Commit the merge with those files: `Merge official development up to <short sha>`, with a body listing the adaptations. Use the attribution trailer from the system prompt.
4. `git push origin development` (the push URL uses the personal account's SSH alias).

## 6. Rebuild the Mac app

Run `~/.local/bin/opentubex-update` in the background. It builds `origin/development` in its own clone. While OpenTubeX is open, the build waits and installs when the app quits; ask the user before quitting the app for them (`osascript -e 'tell application "OpenTubeX" to quit'`, then run the updater again and `open -a OpenTubeX`). Do not put the app's `Contents/MacOS/` path in a command that runs the updater: its `pgrep` would match that command and think the app is open.

## 7. Report

Tell the user, in their language: how many official commits came in, which conflicts there were and how each customization was kept, test results including failures that predate the merge, and whether the new build is installed. The iPhone and Apple TV apps need a build from the computer that has signing set up.
