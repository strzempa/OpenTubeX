# Starts Invidious companion. The key comes from the add-on options, or is generated once and kept in
# secret_key.txt in the add-on's folder of the app_configs share, where File Explorer shows it.
key=$(/busybox sed -n 's/.*"secret_key"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9]*\)".*/\1/p' /data/options.json)
if [ -z "$key" ]; then
  file=/config/secret_key.txt
  # Version 1.0.1 kept the key in /data.
  [ -s "$file" ] || [ ! -s /data/secret_key ] || /busybox cp /data/secret_key "$file"
  [ -s "$file" ] || /busybox tr -dc 'A-Za-z0-9' < /dev/urandom | /busybox head -c 16 > "$file"
  key=$(/busybox head -c 16 "$file")
  echo "Secret key for the OpenTubeX management page: $key (also in app_configs/<this app>/secret_key.txt)"
fi
if [ ${#key} -ne 16 ] || [ -n "$(echo "$key" | /busybox tr -d 'A-Za-z0-9')" ]; then
  echo "secret_key must be 16 letters and digits." >&2
  exit 1
fi
export SERVER_SECRET_KEY="$key"
exec /tini -- /app/invidious_companion
