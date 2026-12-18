# Fork customizations

This fork (`strzempa/OpenTubeX`) builds on the official `OpenTubeX/OpenTubeX` `development` branch. This file lists what the fork changes, so official changes can be merged in without losing any of it. Each entry names the files that carry it and what to keep when a merge conflicts there.

- Add an entry here, and a line to [CHANGELOG.md](CHANGELOG.md), with every new customization (the `fork-customization` skill does both).
- Merge official changes with the `fork-sync-upstream` skill, which checks every entry below after the merge.
- An entry that the official repository has adopted moves to the "Adopted upstream" section at the end, with the official commit.

## Home

### Compact, personalized Home is the landing page
Home opens with Continue watching, New since last visit and Recommended for you as compact cards (title, channel, views, age, and the video's length, or Live, in the corner of the thumbnail, as in the watch queue). Installations that never chose a landing page open Home, older ones too, and a saved layout that still matches the former default moves to the new one.
- Files: `src/renderer/views/Home/Home.vue`, `Home.css`, `HomeMediaStats.vue`, `HomeMediaDuration.vue`, `HomeShelf.vue`, `HomeSectionHeading.vue`, `src/renderer/helpers/homeSections.js`, `src/datastores/settingsMigrations.js`, `src/renderer/helpers/settings-migrations.js`, `src/settingsDefaults.js` (`resolveDefaultLandingPage`), `src/main/tabs/tabPreferences.js`, `src/main/backupArchiveWorker.js`.
- Keep: the fork's `HomeShelf` card grids (official Home uses `FtAutoGrid` lists of `ft-list-video`); `isFormerDefaultHomeSectionLayout` in the migrations; Home as the default for every installation (no `LEGACY_DEFAULT_LANDING_PAGE`). Official improvements to Home's status messages, loaders and buttons can be taken around the fork's cards.

### Three rows of four bigger cards
New since last visit and Recommended for you page by three rows of at most four cards; wider windows make cards bigger instead of adding columns.
- Files: `src/renderer/helpers/homeShelfPagination.js` (`maxColumns`), `HomeShelf.vue` (`maxColumns` prop), `Home.vue` (`LARGE_MEDIA_ROWS`, `LARGE_MEDIA_COLUMNS`, `.largeMedia`), `Home.css`.

### No page title or description, small one-line section headings
- Files: `Home.vue` (visually hidden `h1`), `Home.css` (`.sectionHeading`), `HomeSectionHeading.vue`.

### Customize Home is a header icon
While Home is on screen, a sliders icon beside search opens the section customizer. Phone and TV layouts keep the in-page button.
- Files: `src/renderer/helpers/homeCustomizer.js`, `src/renderer/components/TopNav/TopNav.vue` and `TopNav.scss` (`homeCustomizeButton`), `Home.vue` (`presentedHomePage`, `showsCustomizeButton`).

### Remove items from Home with an X, with Undo
Continue watching, new subscription videos and recommendations each have an X. Removed subscription videos stay in Subscriptions; removed recommendations are not recommended again.
- Files: `Home.vue`, `src/settingsDefaults.js` (`continueWatchingHiddenVideoIds`, `homeHiddenSubscriptionVideoIds`), `src/renderer/store/modules/settings.js`, `src/renderer/store/modules/history.js`, `src/renderer/helpers/sync-setting-labels.js`.

### Topic pills above Recommended for you
Pills name the main interests of the watch history (Mix first); a topic searches for it and ranks results with the same profile.
- Files: `Home.vue` (`.recommendationTopics`), `Home.css`, `src/renderer/composables/useHomeRecommendations.js`, `src/renderer/helpers/recommendations.js`, `static/locales/en-US.yaml` and `pl.yaml` (`Home Page.Mix`, `Home Page.Recommendation topics`) with their AI completions.

### Recommendation details setting removed
Compact cards have no recommendation reasons, so `hideRecommendationDetails` is gone.
- Files: `src/settingsDefaults.js`, `src/datastores/settingsMigrations.js` (`REMOVED_SETTINGS`), `src/renderer/components/Settings/Focus/DistractionSettings.vue`, `src/renderer/helpers/settingPresets.js` (`LIGHT_FOCUS_KEYS`), `tests/unit/setting-presets.test.mjs`.
- Keep: official changes may bring the setting back, for example in new presets or chips; remove `hideRecommendationDetails` and its `Hide Recommendation Details` and `Chips.Recommendation Details` strings (en-US and every `static/locales/ai` file) again.

### Original titles and channel names on Home cards
When untranslated text is preferred in the entire app, Home cards look up the creator's title and channel name through oEmbed, like the other video lists.
- Files: `src/renderer/views/Home/HomeMediaText.vue`, `Home.vue`.

## Subscriptions

### Refresh-interval picker, hourly refresh by default
The refresh widget in the Subscriptions header has a picker for how often the open feed refreshes, and the feeds refresh every hour by default.
- Files: `src/renderer/views/Subscriptions/Subscriptions.vue` (`AUTO_REFRESH_INTERVAL_SETTINGS`, `autoRefreshIntervalOptions`, `updateCurrentAutoRefreshInterval` and the three `FtRefreshWidget` attributes), `src/renderer/components/FtRefreshWidget/FtRefreshWidget.vue` and `.scss`, `src/settingsDefaults.js` (`subscription*AutoRefreshInterval: '3600000'`).
- Keep: when the official header is restructured, add the `auto-refresh-interval-options`, `auto-refresh-interval-value` and `@change-auto-refresh-interval` attributes to its `FtRefreshWidget` again.

## Header and tabs

### Home button beside back and forward
- Files: `src/renderer/components/TopNav/TopNav.vue`, `TopNav.scss`.

### No notification bell in the macOS app
The macOS app leaves the bell (in-app notification history) out of the header; notifications still show in macOS Notification Center. Other platforms keep it.
- Files: `src/renderer/components/TopNav/TopNav.vue` (`hidesNotificationCenter`).
- Keep: E2E tests that open the bell (`notification-center.spec.mjs` and others) run on Linux in CI; on a Mac they cannot find it.

### Taller horizontal tab bars with 14px titles
Tabs are 36px tall; the top bar is 38px and the bottom bar 40px. Vertical tabs keep 12px titles.
- Files: `src/renderer/App.css` (`--top-tab-bar-height`, `--bottom-tab-bar-height`), `src/renderer/components/TabBar/TabBar.css`, `SortableTab.vue`.

### Bigger tab close button in the macOS app
In the macOS app the X that closes a tab has a 14px icon in a button about 24px across, instead of 10px in about 14px. Other platforms keep the small one.
- Files: `src/renderer/components/TabBar/SortableTab.vue` (`IS_MAC_DESKTOP`, `.largeCloseButton`).
- Keep: the class on the tab's `.closeButton` if the official tab markup changes.

## Player

### Phone menu shows quality and speed, the rest under More
- Files: `src/renderer/components/FtShakaVideoPlayer/FtShakaVideoPlayer.vue`, `player-components/MoreSettingsGroup.js`, `player-components/CaptionSelection.js`, `src/renderer/components/Settings/Appearance/InterfaceCustomizer/PlayerPreview.vue`, `tests/unit/player-ui-configure.test.mjs`.

### Controls hide after 5 seconds of playback
- Files: `src/settingsDefaults.js` (`playingInterfaceHideDelay: 5`).

### VPN hint under YouTube block errors
When playback fails with YouTube's IP block, a bot check or missing formats, and the desktop app's route to the internet goes through a VPN tunnel (utun, wg, tun, ppp…), the error adds a line naming the VPN app (AWS VPN Client, Tailscale, WireGuard and others) and suggests disconnecting it. macOS and Linux; the text is English and Polish in the helper.
- Files: `src/main/vpnStatus.js`, `src/main/index.js` (`setupVpnStatusIpc`), `src/constants.js` (`GET_VPN_STATUS`), `src/preload/interface.js` (`getVpnStatus`), `src/renderer/helpers/vpnHint.js`, `src/renderer/views/Watch/Watch.js` (`vpnHint`, `updateVpnHint`), `Watch.vue`, `Watch.scss` (`.vpnHint`).
- Keep: the `vpnHint` paragraph after `errorMessage` in the Watch error overlay if official reworks it.

## Updates and the macOS build

### Official release checks are off by default
The fork is installed from its own builds, so official release notices only get in the way.
- Files: `src/settingsDefaults.js` (`checkForUpdates: false`).

### Automatic macOS build of the fork
A launchd agent builds `development` daily in its own clone, first merging the official `development` and pushing the merge to the fork, and replaces `/Applications/OpenTubeX.app` once the app is closed. A conflict builds the fork as it is and is logged.
- Files: `_scripts/macos-auto-update/` (`install.sh`, `opentubex-update.sh`, `README.md`).

### Fork update button and build commit in the header
On Macs set up with the script above, the header shows the build's commit and the fork's newest commit with their dates; a red button builds the newest commit or restarts to install a ready build. The app checks the fork once a day while open and installs a finished build when it quits.
- Files: `src/main/forkUpdater.js`, `src/main/index.js` (`setupForkUpdaterIpc`), `src/preload/interface.js` (`forkUpdate`), `src/constants.js` (`FORK_UPDATE_*` channels), `src/renderer/components/FtForkUpdate/FtForkUpdate.vue`, `TopNav.vue`, `_scripts/buildCommit.js`, `_scripts/createRendererConfig.js`.
- Keep: the component's own English and Polish strings (fork-only, not in `static/locales`).

## iOS and Xcode

### One workspace with clear scheme names
`OpenTubeX.xcworkspace` holds the iOS and Apple TV projects; the iOS scheme is `OpenTubeX iPhone & iPad` instead of `App`.
- Files: `OpenTubeX.xcworkspace/`, `ios/App/App.xcodeproj/xcshareddata/xcschemes/OpenTubeX iPhone & iPad.xcscheme`, `.github/workflows/ios.yml` and `package-ios.yml` (`-scheme 'OpenTubeX iPhone & iPad'`).
- Keep: official workflow changes that use `-scheme App` take the fork's scheme name.

### Signing from Git-ignored xcconfigs
The signing team, dev bundle identifier and entitlements come from `ios/Signing.xcconfig`, which includes `tvos/Local.xcconfig` and an optional `ios/Local.xcconfig`. The Debug widget and share extensions take their identifiers from the same dev bundle identifier, so another team's build signs.
- Files: `ios/Signing.xcconfig`, `ios/debug.xcconfig`, `ios/.gitignore`, `ios/App/App.xcodeproj/project.pbxproj`, `tests/unit/ios-build-identity.test.mjs`.
- Keep: the share extension's Debug `APP_BUNDLE_IDENTIFIER = "$(OPENTUBEX_DEV_BUNDLE_IDENTIFIER)"` (official has `org.opentubex.app.dev`). `project.pbxproj` uses the `kintsugi` merge driver, which this Mac does not have; merge it with `git merge-file` and keep the markers `prepareIos.mjs` needs. Never save it from Xcode's own rewrite.

### Xcode builds the web app
A Build Web App phase runs `pack:ios` and `cap copy` before the iOS app's sources. CI and `OPENTUBEX_SKIP_WEB_BUILD=YES` skip it.
- Files: `_scripts/buildIosWeb.sh`, `ios/App/App.xcodeproj/project.pbxproj`.

## Apple TV app

A native SwiftUI app in `tvos/OpenTubeXTV` (project `tvos/OpenTubeXTV.xcodeproj`, scheme `OpenTubeX Apple TV`), beside the official repository's own Apple TV app in `tvos/OpenTubeX`, which official merges update and the fork leaves as it is. Its features: profiles (adult with PIN, child, Guest saved on the Apple TV), subscriptions from RSS with a Videos-tab fallback, Favorites of channels and videos, Only unwatched and watched-last ordering, Recommended and Continue watching for adults, autoplay of the channel's next video, a Start Over button in the player's transport bar, a bigger child layout, original titles and audio unless translation is on, playback through a video helper (`tvos/homeassistant`), a local management page, and network storage on an SMB share synced with a three-way merge. Each write to the share first removes a `.partial` copy left by a failed one, since AMSMB2 won't overwrite it and every later sync would fail (`Storage/NetworkStorage.swift`). Streams: a channel that streams gets Videos and Live tabs (`Views/ChannelView.swift`); after each feed refresh the Live tabs of subscribed channels fill a "Live now" row above the feed, and channels without a Live tab, for which YouTube answers with the whole home tab, are asked again only once a week (`Library/FeedModel.swift`, `feed.noLiveTab.v1`). A stream plays from YouTube's HLS manifest: clients that don't return one for a stream on now are skipped, and a stream that just ended plays from it too. Lists read the live badge by its style, as YouTube translates its text. Child profiles don't see streams (`Permissions.seesLive`: no Live now row, Live tab or live cards, and their refresh skips the Live tabs): YouTube refuses streams made for kids to the visionOS client and the IOS client returns no HLS manifest for them, and a stream on now without one fails with a message instead of building the player from its separate streams, which crashed the app.
- Files: `tvos/OpenTubeXTV`, `tvos/OpenTubeXTVTests`, `tvos/OpenTubeXTV.xcodeproj`, `tvos/homeassistant`, `tvos/Signing.xcconfig`, `tvos/Local.xcconfig.example`, `tvos/.gitignore`, `tvos/TODO.md`.
- Check after a merge: `xcodebuild build-for-testing -project tvos/OpenTubeXTV.xcodeproj -scheme "OpenTubeX Apple TV" -sdk appletvsimulator CODE_SIGNING_ALLOWED=NO`.

## Android TV app

### Household profiles from the Apple TV app's network storage

In the TV layout of the Android app (Fire TV, Android TV), a "Who's watching?" screen opens on start with the profiles the fork's Apple TV app keeps on the SMB share, read and written as a guest. Each one becomes a separate profile here with its own settings (`household-<name>`). Adults with a PIN enter it on a remote-friendly keypad, five wrong PINs lock it for five minutes. Child profiles get the parental settings (no search bar, family-friendly only, no Shorts, comments or recommendations, Subscriptions as the start page), may only open Subscriptions, History, playlists, videos and channels they are subscribed to, and a video from another channel goes back to Subscriptions. Guest uses this device's shared profile and only shows when the storage has no profiles or can't be reached and no copy is cached. Switching profiles from the profile menu opens the picker. Subscriptions sync with `library.json` by the Apple TV app's three-way merge, history keeps each video's latest entry (500 at most), and favorites are left as the storage has them. The storage address is set on the picker ("Network storage") and kept in the device's local storage.
- Files: `src/renderer/helpers/householdProfiles/index.js`, `src/renderer/helpers/householdProfiles/libraryFile.js`, `src/renderer/components/HouseholdProfilePicker/HouseholdProfilePicker.vue`, `src/renderer/App.vue` (picker in the template, start after `dataReady`, stop on unmount), `android/app/src/main/java/org/opentubex/app/NetworkStoragePlugin.java`, `android/app/src/main/java/org/opentubex/app/SmbFolder.java`, `android/app/src/main/java/org/opentubex/app/MainActivity.java` (registers the plugin), `android/app/build.gradle` (`eu.agno3.jcifs:jcifs-ng`), `android/app/proguard-rules.pro` (keeps jcifs and BouncyCastle), `tests/unit/household-library-file.test.mjs`.
- Keep: the files must stay readable by the Apple TV app: dates without fractions of a second, `isLive` on every video, unknown fields kept. If the official app reworks profile switching (`setActiveProfile`, `loadDataScope`), the separate-profile datastores or the tab navigation service, re-check the picker's guard and the child page check.
- Build: `pnpm run capacitor:sync:android`, then `./android/gradlew --project-dir android :app:assembleNightly -PtestAbi=armeabi-v7a` for a 32-bit Fire TV, and `adb install -r android/app/build/outputs/apk/nightly/app-nightly.apk`.

### Child profiles on Android TV look like the Apple TV app's

- A child profile's navigation has only Search, Subscriptions, Playlists, Channels and History (`navigationItems` in `CHILD_SETTINGS`, `helpers/householdProfiles/index.js`).
- A child's search finds only its own channels, without YouTube's suggestions: `/childsearch/:query` (`views/HouseholdChildSearch`, route in `router/index.js`) matches channel names, then titles of the videos already in the feed cache and history, then each channel's own YouTube search where the channel still has one (`helpers/householdProfiles/childSearch.js`). `getTextSearchDestination` in `TopNav.vue` sends a child there, and other `/search/` links are redirected by `enforceChildPage`.
- Subscriptions shows "Favorites" first: the 8 newest videos of the profile's favorite channels from the Apple TV app's `library.json`, then "All subscriptions" (`SubscriptionsVideos.vue`, `household.favorites`).
- Children get no Settings: the rail hides its Settings button and notification bell (`TvNavRail.vue`), the Settings window closes if anything opens it, and the profile button opens "Who's watching?" instead of the quick settings (`toggleMenu` and `openProfilePanelFromContextMenu` in `FtQuickSettingsMenu.vue`).

### Video on Fire TV

Fire OS's WebView (Amazon WebView) draws video in a SurfaceView behind the app's window, so the picture was black with sound only. On Amazon devices the window is translucent (`MainActivity.java`). While the player fills the window, `startup/android-television.js` calls `AndroidUi.setVideoHole`, which makes the window background transparent (`StartupBackground.setVideoHole`), and `helpers/fireOsVideo.css` (bundled in `_scripts/rspack.capacitor.config.js`) clears the page's backgrounds and hides the TV rail. The WebView keeps no top padding there (`setPageScrollbarInsetTop`), because Amazon's SurfaceView is laid out below it and lost the bottom of the picture. Inline players stay black on Fire TV. Keep all of it when official changes touch the window background, the page backdrop or the player's full-window mode.

### Dark theme and reachable prompts on the TV layout

- A TV layout on Android that follows the system theme switches to the system dark theme, because TVs report a light one (`App.vue`, the watch after `watch(baseTheme, updateTheme)`). Choosing a light theme by hand still sticks.
- A toast that waits for an answer, such as the yt-dlp update, takes the remote's focus to its main button once no modal (the profile picker) is open, keeps it among its buttons, and gives it back when it closes (`FtToast/FtToastItem.vue`, `TOAST_LAYER_SELECTOR` in `helpers/gamepadNavigation.js`). Keep both when official changes touch toasts or remote navigation.

## Tests the fork changed

The fork's E2E and unit tests follow its behavior: `e2e/tests/offline/home.spec.mjs`, `home-recommendations.spec.mjs`, `navigation-latency.spec.mjs`, `navigation-responsiveness.spec.mjs`, `offline-downloads.spec.mjs`, `player-time-display.spec.mjs`, `scheduled-backups.spec.mjs`, `subscriptions-header-layout.spec.mjs`, `e2e/helpers/app.mjs`, `e2e/helpers/player.mjs`, and `tests/unit/home-*.test.mjs`, `household-library-file.test.mjs`, `recommendations.test.mjs`, `scheduled-backups.test.mjs`, `settings-migrations.test.mjs`, `setting-presets.test.mjs`, `player-ui-configure.test.mjs`, `ios-build-identity.test.mjs`. When an official change conflicts with them, keep the fork's expectations and take the official ones everywhere else.

## Adopted upstream

None yet.
