# Automatic macOS builds

These scripts keep `/Applications/OpenTubeX.app` on the newest commit of a branch, for example your fork's
`development` branch with your own fixes. A launchd agent checks the branch once a day. When it has a new
commit, the script builds the app in a separate clone and replaces the installed app.

## Set up a Mac

1. Install the build tools:

   ```bash
   xcode-select --install
   ```

   Install [Homebrew](https://brew.sh), then Node.js:

   ```bash
   brew install node
   ```

   Install Go, which builds one of the app's helpers:

   ```bash
   brew install go
   ```

   Enable pnpm, in the version `package.json` asks for. If your Node.js has no `corepack` command, run
   `brew install corepack` first.

   ```bash
   corepack enable
   ```

2. Clone the repository you want to build, such as your fork:

   ```bash
   git clone https://github.com/<you>/OpenTubeX.git ~/OpenTubeX
   ```

3. Run the installer from the checkout:

   ```bash
   ~/OpenTubeX/_scripts/macos-auto-update/install.sh
   ```

   It builds the `development` branch of the repository the checkout was cloned from (its `origin` remote). The
   first build takes a few minutes, and the app is in `/Applications` when it finishes.

## Official changes

Before each build, the script merges the official repository's `development` branch into your branch and pushes
the merge to your fork, so the app has the newest official changes and yours. It takes the official repository
from your checkout's `upstream` remote, or else uses `https://github.com/OpenTubeX/OpenTubeX.git`, and pushes to
the checkout's push address for `origin`. To push with a personal SSH key, point that address at its host alias
before running the installer:

```bash
git -C ~/OpenTubeX remote set-url --push origin git@github-personal:<you>/OpenTubeX.git
```

- When the official changes conflict with yours, the script builds your branch without them and writes the
  conflict to the log. Merge them by hand in your checkout and push.
- When the push fails, for example on a Mac without your key, the script builds your fork as it is, so every Mac
  installs the same commit.
- The merge commit uses the Mac's Git name and email (`git config --global user.name` and `user.email`). Without
  them, the script doesn't merge.

Your OpenTubeX data, such as history, subscriptions and sync settings, is in
`~/Library/Application Support/OpenTubeX` and stays when the app is replaced.

## Options

| Option | Effect |
| --- | --- |
| `--repo URL` | Builds another repository, for example when `origin` isn't your fork |
| `--branch NAME` | Builds another branch instead of `development` |
| `--upstream URL` | Merges another repository's branch instead of the official one |
| `--upstream-branch NAME` | Merges another branch than `development` of that repository |
| `--no-upstream` | Builds your branch as it is, without merging official changes |
| `--interval SECONDS` | Checks this often instead of every 86400 seconds (once a day) |
| `--no-schedule` | Adds no launchd agent; update by running `opentubex-update` yourself |
| `--no-run` | Doesn't build right away |
| `--uninstall` | Removes the agent, the script and its build clone, and keeps the installed app |

Run the installer again to change these settings. It copies the current `opentubex-update.sh` too, so rerun it
after this folder changes.

## Use

- Update now:

  ```bash
  ~/.local/bin/opentubex-update
  ```

  It builds only when the branch has a new commit. Add `--force` to rebuild anyway.
- The app in `/Applications` also checks for a new commit 30 seconds after it starts, then every 15 minutes
  while it is open, and builds it in the background. A finished build replaces the app when you quit it, so the
  next start runs it.
- When OpenTubeX is open, a new build waits and is installed by the next run after you close the app.
- The log is `~/Library/Logs/opentubex-update.log`. The build clone and its state are in
  `~/.local/share/opentubex-updater`.

The app is built on your Mac and isn't signed, so macOS opens it without a download warning. Builds use the Mac's
own architecture, Apple silicon or Intel.
