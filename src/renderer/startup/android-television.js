// AndroidUiPlugin.java runs this before the page's scripts on Android TV and
// Google TV, so that settings can start with defaults for TVs.
globalThis.opentubexTelevision = true

// Fire OS's WebView draws video behind the window, which therefore turns
// transparent while the player fills it (fireOsVideo.css, AndroidUiPlugin.setVideoHole).
if (/\bAFT[A-Z0-9]+\b/.test(navigator.userAgent)) {
  const root = document.documentElement
  root.classList.add('fireOsVideoOverlay')
  let hole = false
  new MutationObserver(() => {
    const fullWindow = root.classList.contains('appPlayerFullWindow')
    if (fullWindow === hole) return
    hole = fullWindow
    globalThis.Capacitor?.Plugins?.AndroidUi?.setVideoHole({ enabled: hole })
  }).observe(root, { attributes: true, attributeFilter: ['class'] })
}
