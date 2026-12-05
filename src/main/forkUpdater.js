// @ts-check
import { app } from 'electron'
import { execFile, spawn } from 'node:child_process'
import { existsSync, rmSync, writeFileSync } from 'node:fs'
import { open, readFile, stat } from 'node:fs/promises'
import { homedir } from 'node:os'
import path from 'node:path'

import { IpcChannels } from '../constants'
import { handleTrusted, sendToAppWindows } from './ipc'

// The macOS updater from _scripts/macos-auto-update builds a fork's branch and installs it.
// When install.sh has set it up, the app can start it instead of waiting for its daily run.
const SCRIPT = path.join(homedir(), '.local', 'bin', 'opentubex-update')
const STATE_DIR = path.join(homedir(), '.local', 'share', 'opentubex-updater')
const LOG = path.join(homedir(), 'Library', 'Logs', 'opentubex-update.log')
const LOG_LINE = /^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d (.+)$/
const INSTALLED_APP = '/Applications/OpenTubeX.app'
// The exit code of the last run this app started
const RUN_STATUS = path.join(STATE_DIR, 'last-run.status')
// Makes the run after the app quits open it again
const REOPEN_MARKER = path.join(STATE_DIR, 'reopen-after-install')
// Starting the app checks for a new commit once it has settled, so the build doesn't slow down its start.
const LAUNCH_CHECK_DELAY_MS = 30_000
// While the app stays open it checks again once a day, so the header shows commits pushed meanwhile.
// A check only fetches; it builds when the branch has a new commit.
const PERIODIC_CHECK_MS = 24 * 60 * 60_000
// A run can take a moment to take the updater's lock after it starts.
const LOCK_GRACE_MS = 10_000

let startedAt = 0
let installScheduled = false
/** @type {ReturnType<typeof setInterval> | undefined} */
let runWatcher

function isAvailable() {
  return process.platform === 'darwin' && existsSync(SCRIPT)
}

function appBundlePath() {
  return path.resolve(app.getPath('exe'), '..', '..', '..')
}

/** Only the app the updater installs updates itself, not development or E2E builds */
function isInstalledApp() {
  return isAvailable() && appBundlePath() === INSTALLED_APP && !process.env.OPENTUBEX_E2E_USER_DATA_DIR
}

function hasStagedBuild() {
  return existsSync(path.join(STATE_DIR, 'staged', 'OpenTubeX.app'))
}

/**
 * Starts a shell script that keeps running on its own. The shell that starts it exits at once,
 * so the app holds no child process: Node waits for its children when the app exits, which
 * would keep the app from quitting and the updater from replacing it.
 * @param {string} script
 * @param {string[]} args the script's $0, $1 and so on
 */
function startDetached(script, args) {
  spawn('/bin/bash', ['-c', 'nohup /bin/bash -c "$0" "$@" </dev/null >/dev/null 2>&1 &', script, ...args], {
    stdio: 'ignore'
  })
}

/** The exit code of the last run this app started, once it has ended */
async function readRunExitCode() {
  if (startedAt === 0) return null
  try {
    if ((await stat(RUN_STATUS)).mtimeMs < startedAt - 1000) return null
    return Number((await readFile(RUN_STATUS, 'utf8')).trim())
  } catch {
    return null
  }
}

/** @param {string} name */
async function readState(name) {
  try {
    return (await readFile(path.join(STATE_DIR, name), 'utf8')).trim()
  } catch {
    return ''
  }
}

/** The newest commit of the built branch that the updater's clone has fetched, with its date */
async function readLatestCommit() {
  const branch = /^BRANCH=["']?([^"'\n]*)/m.exec(await readState('config'))?.[1] || 'development'
  return new Promise((resolve) => {
    execFile('git', ['-C', path.join(STATE_DIR, 'source'), 'log', '-1', '--format=%H%x09%cI', `origin/${branch}`],
      { encoding: 'utf8', timeout: 5000 },
      (error, stdout) => {
        const [commit = '', date = ''] = error ? [] : stdout.trim().split('\t')
        resolve({ commit, date })
      })
  })
}

async function readRepositoryUrl() {
  const repository = /^REPO_URL=["']?([^"'\n]*)/m.exec(await readState('config'))?.[1] ?? ''
  const github = /^(?:https:\/\/github\.com\/|git@[^:]+:)([^/]+\/[^/]+?)(?:\.git)?$/.exec(repository)
  return github ? `https://github.com/${github[1]}` : ''
}

/** A run that the LaunchAgent started holds the lock with its PID */
async function isLockHeld() {
  const pid = Number(await readState(path.join('lock.d', 'pid')))
  if (!Number.isInteger(pid) || pid <= 0) return false
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

/** The last message the updater logged, without reading the whole log */
async function readLastLogMessage() {
  let file
  try {
    file = await open(LOG, 'r')
    const { size } = await file.stat()
    const length = Math.min(size, 16_384)
    const { buffer } = await file.read(Buffer.alloc(length), 0, length, size - length)
    const lines = buffer.toString('utf8').split('\n')
    for (let index = lines.length - 1; index >= 0; index--) {
      const match = LOG_LINE.exec(lines[index])
      if (match) return { message: match[1], loggedAt: new Date(lines[index].slice(0, 19).replace(' ', 'T')).getTime() }
    }
  } catch {
    // No log yet
  } finally {
    await file?.close()
  }
  return { message: '', loggedAt: 0 }
}

async function getStatus() {
  if (!isAvailable()) return { available: false }
  const [installedCommit, stagedCommit, repositoryUrl, lockHeld, lastLog, exitCode, latest] = await Promise.all([
    readState('installed.commit'),
    readState('staged.commit'),
    readRepositoryUrl(),
    isLockHeld(),
    readLastLogMessage(),
    readRunExitCode(),
    readLatestCommit()
  ])
  const running = lockHeld || (exitCode === null && startedAt > 0 && Date.now() - startedAt < LOCK_GRACE_MS)
  return {
    available: true,
    running,
    failed: !running && exitCode !== null && exitCode !== 0,
    installedCommit,
    stagedCommit: hasStagedBuild() ? stagedCommit : '',
    latestCommit: latest.commit,
    latestCommitDate: latest.date,
    repositoryUrl,
    // Only messages from this run, so an old one doesn't read as its progress
    message: !running || lastLog.loggedAt >= startedAt - 1000 ? lastLog.message : ''
  }
}

async function broadcastStatus() {
  sendToAppWindows(IpcChannels.FORK_UPDATE_STATUS_CHANGED, await getStatus())
}

/** Tells the windows when a run ends, as nothing else reports it */
function watchRun() {
  clearInterval(runWatcher)
  runWatcher = setInterval(async () => {
    if ((await getStatus()).running) return
    clearInterval(runWatcher)
    broadcastStatus()
  }, 3000)
  runWatcher.unref()
}

async function startUpdate() {
  if (!isAvailable() || (await getStatus()).running) return getStatus()
  startedAt = Date.now()
  // At a low priority, so a build doesn't make playback stutter. The run writes to the updater's
  // log and keeps going when the app quits meanwhile, then installs its build itself.
  startDetached('/usr/bin/nice -n 10 /bin/bash "$0" >> "$1" 2>&1; echo $? > "$2"', [SCRIPT, LOG, RUN_STATUS])
  watchRun()
  return getStatus()
}

/**
 * Runs the updater once this app has quit, which installs a finished build then, or gets
 * and builds a newer commit first. It starts now because the app can't start it while quitting.
 */
function installAfterQuit() {
  if (installScheduled) return
  installScheduled = true
  // Waits for the app's main process to end, as the updater installs only after that.
  const waiter = 'while kill -0 "$3" 2>/dev/null; do sleep 1; done; sleep 2; ' +
    '/usr/bin/nice -n 10 /bin/bash "$0" >> "$1" 2>&1; if [ -f "$4" ]; then rm -f "$4"; open "$2"; fi'
  startDetached(waiter, [SCRIPT, LOG, appBundlePath(), String(process.pid), REOPEN_MARKER])
}

/** Quits so the updater can replace the app, which then opens again */
function installAndRestart() {
  if (!isAvailable()) return
  writeFileSync(REOPEN_MARKER, '')
  installAfterQuit()
  app.quit()
}

function checkForUpdate() {
  startUpdate().catch(error => console.error('Failed to start the fork updater', error))
}

/**
 * Checks the fork for a new commit after the app starts, and once a day while it runs,
 * and builds it in the background. A finished build replaces the app after it quits, so the
 * next start runs it.
 */
export function startForkUpdateOnLaunch() {
  if (!isInstalledApp()) return
  // Left by a restart that didn't happen, it would reopen the app after a quit.
  rmSync(REOPEN_MARKER, { force: true })
  installAfterQuit()
  setTimeout(() => {
    checkForUpdate()
    setInterval(checkForUpdate, PERIODIC_CHECK_MS).unref()
  }, LAUNCH_CHECK_DELAY_MS).unref()
}

export function setupForkUpdaterIpc() {
  handleTrusted(IpcChannels.FORK_UPDATE_GET_STATUS, () => getStatus(), { available: false })
  handleTrusted(IpcChannels.FORK_UPDATE_START, () => startUpdate(), { available: false })
  handleTrusted(IpcChannels.FORK_UPDATE_INSTALL, () => installAndRestart(), undefined)
}
