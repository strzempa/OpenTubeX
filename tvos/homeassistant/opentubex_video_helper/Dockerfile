# Invidious companion runs YouTube's BotGuard to mint proof-of-origin tokens and returns player data whose
# stream URLs play to the end. Its image has no shell, so a static busybox reads the add-on options.
FROM busybox:1.37-musl AS busybox

FROM quay.io/invidious/invidious-companion:latest
COPY --from=busybox /bin/busybox /busybox
COPY run.sh /run.sh
USER root
ENTRYPOINT ["/busybox", "sh", "/run.sh"]
