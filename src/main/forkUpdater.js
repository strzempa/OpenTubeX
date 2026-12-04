// @ts-check
import { app } from 'electron'
import { spawn } from 'node:child_process'
import { existsSync } from 'node:fs'
import { open, readFile } from 'node:fs/promises'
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
// Starting the app checks for a new commit once it has settled, so the build doesn't slow down its start.
const LAUNCH_CHECK_DELAY_MS = 30_000

/** @type {import('node:child_process').ChildProcess | null} */
let child = null
let startedAt = 0
let failed = false
let installScheduled = false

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

/** @param {string} name */
async function readState(name) {
  try {
    return (await readFile(path.join(STATE_DIR, name), 'utf8')).trim()
  } catch {
    return ''
  }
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
  const [installedCommit, stagedCommit, repositoryUrl, lockHeld, lastLog] = await Promise.all([
    readState('installed.commit'),
    readState('staged.commit'),
    readRepositoryUrl(),
    isLockHeld(),
    readLastLogMessage()
  ])
  const running = child !== null || lockHeld
  return {
    available: true,
    running,
    failed: !running && failed,
    installedCommit,
    stagedCommit: hasStagedBuild() ? stagedCommit : '',
    repositoryUrl,
    // Only messages from this run, so an old one doesn't read as its progress
    message: !running || lastLog.loggedAt >= startedAt - 1000 ? lastLog.message : ''
  }
}

async function broadcastStatus() {
  sendToAppWindows(IpcChannels.FORK_UPDATE_STATUS_CHANGED, await getStatus())
}

async function startUpdate() {
  if (!isAvailable() || child !== null || await isLockHeld()) return getStatus()
  // The run writes to the updater's log, and keeps going when the app quits meanwhile.
  const log = await open(LOG, 'a')
  try {
    startedAt = Date.now()
    failed = false
    // At a low priority, so a build doesn't make playback stutter
    child = spawn('/usr/bin/nice', ['-n', '10', '/bin/bash', SCRIPT], { detached: true, stdio: ['ignore', log.fd, log.fd] })
  } finally {
    await log.close()
  }
  child.once('error', () => { failed = true })
  child.once('exit', (code) => {
    failed ||= code !== 0
    child = null
    broadcastStatus()
  })
  child.unref()
  return getStatus()
}

/**
 * Runs the updater once this app has quit, which installs a finished build then.
 * @param {boolean} reopen whether to open the app again afterwards
 */
function installAfterQuit(reopen) {
  if (installScheduled) return
  installScheduled = true
  // Waits for every OpenTubeX process to end, as the updater installs only then.
  const script = 'while kill -0 "$3" 2>/dev/null; do sleep 1; done; sleep 2; "$0" >> "$1" 2>&1; [ "$4" = 1 ] && open "$2"'
  spawn('/bin/bash', ['-c', script, SCRIPT, LOG, appBundlePath(), String(process.pid), reopen ? '1' : '0'], {
    detached: true,
    stdio: 'ignore'
  }).unref()
}

/** Quits so the updater can replace the app, which then opens again */
function installAndRestart() {
  if (!isAvailable()) return
  installAfterQuit(true)
  app.quit()
}

/**
 * Checks the fork for a new commit after the app starts and builds it in the background.
 * A finished build is installed when the app quits, so the next start runs it. A run that
 * is still building when the app quits installs its build itself.
 */
export function startForkUpdateOnLaunch() {
  if (!isInstalledApp()) return
  setTimeout(() => {
    startUpdate().catch(error => console.error('Failed to start the fork updater', error))
  }, LAUNCH_CHECK_DELAY_MS).unref()
  app.on('quit', () => {
    if (hasStagedBuild()) installAfterQuit(false)
  })
}

export function setupForkUpdaterIpc() {
  handleTrusted(IpcChannels.FORK_UPDATE_GET_STATUS, () => getStatus(), { available: false })
  handleTrusted(IpcChannels.FORK_UPDATE_START, () => startUpdate(), { available: false })
  handleTrusted(IpcChannels.FORK_UPDATE_INSTALL, () => installAndRestart(), undefined)
}
