---
name: fork-customization
description: Record a change the user makes to this fork in fork/CUSTOMIZATIONS.md and fork/CHANGELOG.md, so official merges keep it. Use for every new feature, fix or behavior change committed to the fork's development (desktop, iPhone, Apple TV, build scripts), and when the user asks to list or document the fork's customizations.
---

# Record a fork customization

The fork `strzempa/OpenTubeX` keeps two files about its own changes:

- `fork/CUSTOMIZATIONS.md`: what the fork changes today, grouped by area (Home, Subscriptions, Header and tabs, Player, Updates and the macOS build, iOS and Xcode, Apple TV app, Tests). Each entry has a heading, one or two sentences on the behavior, `Files:` that carry it, and, when an official refactor could undo it, `Keep:` with what to restore in a merge.
- `fork/CHANGELOG.md`: one section per day, newest first, one line per change or official merge.

## When the user asks for a change

1. Before starting, `git pull --ff-only origin development` (there is a second computer and an updater that pushes merges) and read `fork/CUSTOMIZATIONS.md`, so the change fits what the fork already does.
2. Make the change on `development` as usual (AGENTS.md rules apply: tests, lint, translations, no user content in commits). Strings in a component only this fork shows may stay in that component in English and Polish instead of `static/locales`, as `FtForkUpdate.vue` does.
3. In the same commit:
   - Add or update the entry in `fork/CUSTOMIZATIONS.md`. Change an existing entry when the change extends it; do not add a second entry for the same feature. Name every file that carries the behavior, including settings defaults, migrations, IPC, locales and tests. Write a `Keep:` note when the change edits official code that the official repository is likely to rework (shared views, settings defaults, workflows, project files).
   - Add a line at the top of `fork/CHANGELOG.md` under today's date (`## YYYY-MM-DD`, creating it if needed): area and a short description. A commit cannot name its own hash, so leave it out; the next edit to the changelog may add it.
4. Commit straight to `development` and `git push origin development` once the user approves the commit.

## When the user asks for the list

Read `fork/CUSTOMIZATIONS.md` and summarize it in the user's language. If it seems out of date, compare it with `git log --no-merges upstream/development..origin/development` and `git diff --name-status upstream/development origin/development`, then update both files.

## When a customization goes away

If the user drops a customization, or the official repository adopts it, remove or move its entry ("Adopted upstream", with the official commit) and add a changelog line saying so.
