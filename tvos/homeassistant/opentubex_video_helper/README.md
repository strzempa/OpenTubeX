# OpenTubeX video helper

Without a proof-of-origin (PO) token, YouTube serves only about the first minute of each stream to the
clients the Apple TV app can use, and refuses videos made for kids to the clients that don't need one.
This Home Assistant add-on runs [Invidious companion](https://github.com/iv-org/invidious-companion),
which mints PO tokens with YouTube's BotGuard and returns stream URLs that play to the end.

1. Copy this folder into the `addons` share of Home Assistant, then reload the add-on store and install
   **OpenTubeX video helper** from Local add-ons.
2. Start it. It generates a secret key and saves it in `secret_key.txt` in its folder of the
   `app_configs` share (File Explorer shows it), and in its log; to choose your own, set `secret_key` to 16 letters
   and digits in its configuration.
3. On the Apple TV, open the management page shown in Settings, and enter the helper's address
   (`http://<home-assistant>:8282`) and the key under Video helper.
