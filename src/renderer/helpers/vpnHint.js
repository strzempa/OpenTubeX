// Fork: a hint under playback errors when the desktop app's internet traffic goes through a VPN.
// Only this fork shows it, so its text isn't in the translated locales.

const TEXT = {
  en: {
    named: name => `${name} is connected, and all internet traffic goes through it. YouTube often blocks VPN addresses: disconnect the VPN and try again.`,
    unnamed: 'A VPN is connected, and all internet traffic goes through it. YouTube often blocks VPN addresses: disconnect the VPN and try again.',
  },
  pl: {
    named: name => `Masz włączony VPN (${name}), przez który idzie cały ruch do internetu. YouTube często blokuje adresy VPN: rozłącz go i spróbuj ponownie.`,
    unnamed: 'Masz włączony VPN, przez który idzie cały ruch do internetu. YouTube często blokuje adresy VPN: rozłącz go i spróbuj ponownie.',
  },
}

/**
 * @param {string} locale the app's locale, such as `pl` or `en-US`
 * @returns {Promise<string|null>} the hint, or null without a VPN or outside the desktop app
 */
export async function getVpnHint(locale) {
  if (!process.env.IS_ELECTRON || typeof window.ftElectron?.getVpnStatus !== 'function') return null
  let status
  try {
    status = await window.ftElectron.getVpnStatus()
  } catch {
    return null
  }
  if (!status?.active) return null
  const text = locale.split('-')[0] === 'pl' ? TEXT.pl : TEXT.en
  return status.name ? text.named(status.name) : text.unnamed
}
