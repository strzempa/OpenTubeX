# OpenTubeX TV: TODO

## Parental mode

Modeled on the desktop app's Parental Control settings (`src/renderer/components/Settings/Focus/ParentalControlSettings.vue`):

- A PIN that protects Settings and subscription changes, settable from the local network page too.
- Hide Search, so only subscribed channels can be watched.
- Show family-friendly videos only, using `isFamilySafe` from the player response (`microformat.playerMicroformatRenderer.isFamilySafe`).
- Hide the Unsubscribe button and channel links.

## Other follow-ups

- Channel avatars: imported subscriptions have none, and the RSS feed doesn't include them.
- App icon and Top Shelf image (layered tvOS brand assets).
- A fallback stream source, such as Invidious, in case YouTube starts requiring PO tokens for the iOS client.
