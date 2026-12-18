# Fork changelog

The fork's own changes, newest first, and each merge of the official `development` branch. [CUSTOMIZATIONS.md](CUSTOMIZATIONS.md) describes what the fork changes today and what to keep in merges; this file records when each change arrived.

Format: one section per day; one line per change with its commit, or per official merge with the official commit it brought in and what had to be adapted.

## 2026-12-18

- macOS: Home's video cards show each video's length in the corner of the thumbnail.
- Apple TV: child profiles don't see streams, which YouTube doesn't serve to this app for channels made for kids, and a stream that can't play shows a message instead of closing the app.

## 2026-12-17

- Apple TV: streams on now from subscribed channels in a "Live now" row of Subscriptions, a Live tab on channels that stream, the LIVE badge in Polish lists, and playback of a stream that just ended.

## 2026-12-14

- Apple TV: a `.partial` file left on network storage by a failed write no longer stops every later sync, which had kept changes made in Home Assistant (such as a child's favorite videos) off the Apple TV.
- macOS: a playback error caused by YouTube's blocks says when a VPN carries the traffic, naming the VPN app.
- iOS: the share extension of a dev build uses the dev bundle identifier from `ios/Local.xcconfig`, so the app builds for the user's own team.

## 2026-12-11

- Apple TV: a Start Over button (Od początku) in the player's transport bar, beside Quality.
- macOS: bigger X for closing a tab in the tab bar.

## 2026-12-07

- Android TV: "Who's watching?" with the household profiles from the Apple TV app's network storage (PIN for adults, child limits, Guest without storage), synced with the same `library.json`.
- Fire TV: videos show their picture again instead of a black screen with sound (Amazon WebView draws video behind the window).
- Android TV: Favorites from the Apple TV app at the top of Subscriptions, and a child's search that finds only its own channels.
- Android TV: a child profile has only the Apple TV app's tabs (Subscriptions, Playlists, Channels, History), no Settings, and its profile button switches profiles.
- Android TV: dark theme instead of the TV's light system theme, and the remote reaches the buttons of prompts such as the yt-dlp update.

## 2026-12-06

- Header: no notification bell in the macOS app.
- Merged official `development` up to `954a69619` (266 commits). Conflicts resolved in Home, Subscriptions, default settings, locales, the iOS workflow and the Xcode project. Kept the fork's Home cards with the official status messages and Retry button, the refresh-interval picker in the restructured Subscriptions header, hourly refresh defaults beside the official `newSubscriptionFeedExcludedTypes`, and the `OpenTubeX iPhone & iPad` scheme. Removed `hideRecommendationDetails` from the new official focus presets and its strings again.
- Added this changelog and [CUSTOMIZATIONS.md](CUSTOMIZATIONS.md), and the `fork-customization` and `fork-sync-upstream` skills in `.claude/skills`.

## 2026-12-05

- `b2e242bb6` The app checks the fork for a new commit once a day while open (`8f84e6991` had checked every 15 minutes).
- `b41b33af3` Apple TV: Guest can set the network storage address and has no Channels tab.
- `c5fa3d13a` Apple TV: a Guest profile saved on the Apple TV opens when there are no profiles.

## 2026-12-04

- `51ac99a64` Home: remove new subscription videos and recommendations with an X, with Undo.
- `413774f34` Home: topic pills leave out function words and words only in descriptions.
- `1ece059e4` Header: Home button beside back and forward.
- `e75934ad9` Taller horizontal tab bars with 14px titles.
- `08ad012bf` Home: topic pills above Recommended for you, starting with Mix.
- `eed8d5113` Header: the commits turn into a red update button when the fork has a newer commit.
- `c09417e21` Header: the build's commit and the fork's newest commit, with dates.
- `903f34c68` Updater: a run started by the app sees the app as open.
- `65dae55f0` Updater: runs start detached, so quitting the app doesn't hang.
- `eb993d152` The app checks the fork after launch and installs a finished build on quit.
- `2f878e2f9` Player controls hide after 5 seconds; official release checks are off by default.
- `e6f2fb3b8` Updater: messages go to the log instead of notifications.

## 2026-12-02

- `1c0efe298` Customize Home moved to a header icon; fork update button with the build's commit.
- `b4f834704` Home cards show original titles and channel names.
- `aa96ec31e` The macOS build merges the official `development` first and pushes the merge.
- Merged official `development` three times: version 0.38.4 (`d537d74c4`), up to `4c61f64c2` (`c60f7c3a4`) and up to `837144c80` (`adac93fac`), without conflicts.
- `3297da117` Home: three rows of at most four bigger cards in New since last visit and Recommended for you.
- `916cd9e11` Apple TV: Favorites tab of saved videos.
- `64779318f` Compact, personalized Home as the landing page; Continue watching remove button; Subscriptions refresh-interval picker and hourly refresh.

## 2026-12-01

- `d8e891a9f` Scripts that keep `/Applications/OpenTubeX.app` on the newest build of a branch.

## 2026-11-30

- `9ac81ad0d` Xcode builds the web app before the iOS app.
- `603ed7469` Home: small one-line section headings.
- `f937b9cf6` Home: no page title or description; smaller Customize button.
- `91d45c5a0`, `49a3808e0` iOS: dev bundle identifier and entitlements from a local xcconfig.
- `2d3f4a412` One Xcode workspace; schemes `OpenTubeX iPhone & iPad` and `OpenTubeX Apple TV`.
- `b8e6ee5f6` Player: the phone menu keeps quality and speed, the rest under More.

## 2026-11-28

- `87fe43b95` Apple TV: channel videos load from the Videos tab when feeds fail.

## 2026-11-27

- `9c30cbe0c` Apple TV: original titles and audio unless translation is turned on.
- `dd209bb48` Apple TV: `-mute` debug launch argument.
- `ad6e6f4d5` Apple TV: a child's channel starts over once all its videos are watched.
- `1a69eb215` Apple TV: watched videos move to the end of Subscriptions.
- `1775db112` Apple TV: survives network storage dropping its connection; diagnostic log.
- `07894a604` Apple TV: the first video is focused when a child profile opens.
- `cd4387781` Apple TV: autoplay of the channel's next video, on for children.
- `7790dfec2` Apple TV: Recommended and Continue watching tabs for adults.
- `8f8345f57` Apple TV: the profile tab is first.
- `f514de848` Apple TV: bigger child layout with a thick focus border.
- `c161556f6` Apple TV: whole videos play through a video helper on the home network.

## 2026-11-26

- `d17b8cf5c`, `da667fdf2` iOS: signing team from a Git-ignored xcconfig.
- `c304fa4b9` Apple TV: Only unwatched toggle in Subscriptions.
- `a7dca8d4c` Apple TV: favorite channels' newest videos first in Subscriptions.
- `64951224d` Apple TV: Favorites section in the Channels tab.
- `5d8503d49` Apple TV: no Shorts for children; video lengths in feeds.
- `fc7d11a17` Native Apple TV app.
