const { execFileSync } = require('node:child_process')

// Embed the checked-out commit. Release workflows build the release commit,
// while GITHUB_SHA names the commit they were dispatched from, and F-Droid
// must reproduce the bundle without GitHub's environment.
module.exports = function getBuildCommit() {
  try {
    return execFileSync('git', ['rev-parse', 'HEAD'], {
      cwd: __dirname,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore']
    }).trim()
  } catch {
    return process.env.GITHUB_SHA ?? ''
  }
}

// When the checked-out commit was made, as an ISO 8601 date, or '' without Git
module.exports.getBuildCommitDate = function getBuildCommitDate() {
  try {
    return execFileSync('git', ['log', '-1', '--format=%cI', 'HEAD'], {
      cwd: __dirname,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore']
    }).trim()
  } catch {
    return ''
  }
}
