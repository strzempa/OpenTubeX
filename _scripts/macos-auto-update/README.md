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

   Enable pnpm, in the version `package.json` asks for:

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

Your OpenTubeX data, such as history, subscriptions and sync settings, is in
`~/Library/Application Support/OpenTubeX` and stays when the app is replaced.

## Options

| Option | Effect |
| --- | --- |
| `--repo URL` | Builds another repository, for example when `origin` isn't your fork |
| `--branch NAME` | Builds another branch instead of `development` |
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
- When OpenTubeX is open, a new build waits and is installed by the next run after you close the app.
- The log is `~/Library/Logs/opentubex-update.log`. The build clone and its state are in
  `~/.local/share/opentubex-updater`.

The app is built on your Mac and isn't signed, so macOS opens it without a download warning. Builds use the Mac's
own architecture, Apple silicon or Intel.
