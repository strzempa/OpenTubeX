// Fork: tells the player whether internet traffic goes through a VPN, because YouTube often blocks
// VPN addresses and the playback error alone doesn't say that the VPN is the cause.
import { execFile } from 'node:child_process'

import { IpcChannels } from '../constants'
import { handleTrusted } from './ipc'

/** Tunnel interfaces of VPN clients; a route to the internet through one means a VPN carries the traffic. */
const VPN_INTERFACE = /^(?:utun|ipsec|ppp|tun|tap|wg|tailscale|nordlynx|proton|mullvad)/i

/** VPN clients named in the hint, matched against running process names. */
const KNOWN_VPN_APPS = [
  ['AWS VPN Client', /AWS VPN Client/],
  ['Tailscale', /Tailscale|tailscaled/],
  ['WireGuard', /WireGuard|wireguard-go/],
  ['OpenVPN Connect', /OpenVPN Connect/],
  ['Tunnelblick', /Tunnelblick/],
  ['Cisco Secure Client', /Cisco Secure Client|vpnagentd/],
  ['GlobalProtect', /GlobalProtect/],
  ['FortiClient', /FortiClient|FortiTray/],
  ['NordVPN', /NordVPN/],
  ['Proton VPN', /ProtonVPN|Proton VPN/],
  ['Mullvad VPN', /Mullvad/],
  ['Surfshark', /Surfshark/],
  ['ExpressVPN', /ExpressVPN/],
  ['Zscaler', /Zscaler/],
  ['OpenVPN', /(?:^|\/)openvpn$/m],
]

/** An address on the internet, only looked up in the routing table: nothing is sent to it. */
const INTERNET_ADDRESS = '1.1.1.1'

/**
 * @param {string} file
 * @param {string[]} args
 * @returns {Promise<string>} the output, or an empty string when the command fails
 */
function run(file, args) {
  return new Promise(resolve => {
    execFile(file, args, { timeout: 3000, maxBuffer: 4 * 1024 * 1024 }, (error, stdout) => {
      resolve(error ? '' : stdout)
    })
  })
}

/**
 * @param {NodeJS.Platform} platform
 * @param {string} output of `route -n get` (macOS) or `ip route get` (Linux)
 * @returns {string|null} the interface the route leaves through
 */
export function parseRouteInterface(platform, output) {
  const match = platform === 'darwin' ? /^\s*interface:\s*(\S+)/m.exec(output) : /\bdev\s+(\S+)/.exec(output)
  return match?.[1] ?? null
}

/**
 * @param {string} processList running process names or paths, one per line
 * @returns {string|null}
 */
export function findVpnAppName(processList) {
  return KNOWN_VPN_APPS.find(([, pattern]) => pattern.test(processList))?.[0] ?? null
}

/**
 * @param {NodeJS.Platform} [platform]
 * @returns {Promise<{ active: boolean, interface: string | null, name: string | null }>}
 */
export async function getVpnStatus(platform = process.platform) {
  let routeOutput = ''
  if (platform === 'darwin') {
    routeOutput = await run('/sbin/route', ['-n', 'get', INTERNET_ADDRESS])
  } else if (platform === 'linux') {
    routeOutput = await run('ip', ['route', 'get', INTERNET_ADDRESS])
  }

  const routeInterface = parseRouteInterface(platform, routeOutput)
  if (routeInterface === null || !VPN_INTERFACE.test(routeInterface)) {
    return { active: false, interface: routeInterface, name: null }
  }

  const processList = await run('/bin/ps', ['-axo', 'comm='])
  return { active: true, interface: routeInterface, name: findVpnAppName(processList) }
}

export function setupVpnStatusIpc() {
  handleTrusted(IpcChannels.GET_VPN_STATUS, () => getVpnStatus(), { active: false, interface: null, name: null })
}
