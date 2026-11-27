import Foundation

/// The page `LibraryServer` serves at `/`. Plain HTML and JavaScript, in English and Polish.
enum ManagementPage {
    static let html = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>OpenTubeX TV</title>
<style>
:root { color-scheme: light dark; --bg: #f5f5f7; --card: #fff; --text: #1d1d1f; --muted: #6e6e73; --line: #d2d2d7; --accent: #d70015; --ok: #1a7f37; }
@media (prefers-color-scheme: dark) { :root { --bg: #111; --card: #1c1c1e; --text: #f5f5f7; --muted: #a1a1a6; --line: #3a3a3c; --accent: #ff453a; --ok: #32d74b; } }
* { box-sizing: border-box; }
body { margin: 0; font: 16px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: var(--bg); color: var(--text); }
main { max-width: 880px; margin: 0 auto; padding: 24px 16px 64px; }
h1 { font-size: 28px; margin: 0 0 4px; }
h2 { font-size: 19px; margin: 0 0 12px; }
p { margin: 0 0 12px; }
[hidden] { display: none !important; }
.muted { color: var(--muted); }
section { background: var(--card); border: 1px solid var(--line); border-radius: 14px; padding: 20px; margin-top: 20px; }
button, .button, select { font: inherit; border: 1px solid var(--line); background: var(--card); color: var(--text); border-radius: 10px; padding: 8px 14px; cursor: pointer; text-decoration: none; display: inline-flex; gap: 6px; align-items: center; }
button.primary { background: var(--accent); border-color: var(--accent); color: #fff; }
button:disabled { opacity: .5; cursor: default; }
textarea, input[type=search], input[type=text], input[type=password] { width: 100%; font: inherit; color: var(--text); background: var(--bg); border: 1px solid var(--line); border-radius: 10px; padding: 10px; }
input.short { width: auto; flex: 1; min-width: 160px; }
textarea { min-height: 110px; resize: vertical; }
.row { display: flex; flex-wrap: wrap; gap: 10px; align-items: center; margin-top: 12px; }
label.choice { display: inline-flex; gap: 6px; align-items: center; }
#status { margin-top: 16px; min-height: 1.4em; }
#status.error { color: var(--accent); }
#status.ok { color: var(--ok); }
.profiles { display: flex; flex-wrap: wrap; gap: 10px; }
.profiles button[aria-pressed=true] { border-color: var(--accent); box-shadow: inset 0 0 0 1px var(--accent); }
ul { list-style: none; padding: 0; margin: 12px 0 0; max-height: 60vh; overflow: auto; border-top: 1px solid var(--line); }
li { display: flex; gap: 12px; align-items: center; padding: 8px 4px; border-bottom: 1px solid var(--line); }
li a { color: inherit; text-decoration: none; flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
li a:hover { text-decoration: underline; }
.avatar { width: 32px; height: 32px; border-radius: 50%; background: var(--line); flex: none; display: grid; place-items: center; font-weight: 600; font-size: 14px; overflow: hidden; }
.avatar img { width: 100%; height: 100%; object-fit: cover; }
details summary { cursor: pointer; color: var(--muted); }
</style>
</head>
<body>
<main>
  <h1>OpenTubeX TV</h1>
  <p class="muted" data-t="intro"></p>

  <section id="unlock" hidden>
    <h2 data-t="unlockTitle"></h2>
    <p class="muted" data-t="unlockHelp"></p>
    <form id="unlockForm" class="row">
      <input id="pin" class="short" type="password" inputmode="numeric" autocomplete="off" maxlength="4" pattern="[0-9]{4}" data-tp="pinLabel">
      <button class="primary" data-t="unlockButton"></button>
    </form>
  </section>

  <div id="app" hidden>
    <section>
      <h2 data-t="profilesTitle"></h2>
      <div id="profiles" class="profiles" role="group"></div>
      <details style="margin-top:16px">
        <summary data-t="editProfiles"></summary>
        <div class="row">
          <input id="profileName" class="short" type="text" maxlength="30" data-tp="nameLabel">
          <input id="profileAvatar" type="text" maxlength="8" style="width:5em" data-tp="avatarLabel">
          <button id="renameProfile" data-t="rename"></button>
          <button id="removeProfile" data-t="removeProfile"></button>
        </div>
        <p class="muted" style="margin-top:8px" data-t="avatarHelp"></p>
        <label class="row"><input id="profileAutoplay" type="checkbox"> <span data-t="autoplayNext"></span></label>
        <label class="row"><input id="profileWatchedLast" type="checkbox"> <span data-t="watchedLast"></span></label>
        <div class="row">
          <input id="newProfileName" class="short" type="text" maxlength="30" data-tp="newNameLabel">
          <select id="newProfileKind" data-tp="kindLabel">
            <option value="child" data-t="kindChild"></option>
            <option value="adult" data-t="kindAdult"></option>
          </select>
          <button id="addProfile" data-t="addProfile"></button>
        </div>
      </details>
    </section>

    <section>
      <h2 data-t="importTitle"></h2>
      <p class="muted" data-t="importHelp"></p>
      <input id="file" type="file" accept=".csv,.json,.opml,.xml,.db,.txt">
      <div class="row">
        <label class="choice"><input type="radio" name="mode" value="merge" checked> <span data-t="merge"></span></label>
        <label class="choice"><input type="radio" name="mode" value="replace"> <span data-t="replace"></span></label>
      </div>
      <div class="row"><button id="importFile" class="primary" data-t="importButton"></button></div>
      <details style="margin-top:16px">
        <summary data-t="takeoutHow"></summary>
        <p class="muted" style="margin-top:8px" data-t="takeoutSteps"></p>
      </details>
    </section>

    <section>
      <h2 data-t="addTitle"></h2>
      <p class="muted" data-t="addHelp"></p>
      <textarea id="links" placeholder="https://www.youtube.com/@channel&#10;https://www.youtube.com/channel/UC…"></textarea>
      <div class="row"><button id="addLinks" class="primary" data-t="addButton"></button></div>
    </section>

    <section>
      <h2 data-t="storageTitle"></h2>
      <p class="muted" data-t="storageHelp"></p>
      <div class="row">
        <input id="storageLocation" class="short" type="text" placeholder="smb://server/share/OpenTubeX" data-tp="storageLabel">
        <button id="saveStorage" data-t="saveStorage"></button>
      </div>
      <p id="storageStatus" class="muted" style="margin-top:8px"></p>
    </section>

    <section>
      <h2 data-t="helperTitle"></h2>
      <p class="muted" data-t="helperHelp"></p>
      <div class="row">
        <input id="helperAddress" class="short" type="text" placeholder="http://192.168.1.10:8282" data-tp="helperAddressLabel">
        <input id="helperKey" class="short" type="password" autocomplete="off" data-tp="helperKeyLabel">
        <button id="saveHelper" data-t="saveHelper"></button>
      </div>
      <p id="helperStatus" class="muted" style="margin-top:8px"></p>
    </section>

    <section>
      <h2><span data-t="listTitle"></span> (<span id="count">0</span>)</h2>
      <input id="filter" type="search" data-tp="filter">
      <div class="row">
        <button id="removeSelected" disabled data-t="remove"></button>
        <button id="refresh" data-t="refreshFeed"></button>
        <button id="export" data-t="export"></button>
      </div>
      <ul id="list"></ul>
    </section>
  </div>

  <div id="status" role="status" aria-live="polite"></div>
</main>
<script>
const strings = {
  en: {
    intro: "Manage the profiles and subscriptions on your Apple TV. Changes appear in the app right away.",
    unlockTitle: "Enter the PIN", unlockHelp: "Use the PIN of an adult profile on the Apple TV.", pinLabel: "4-digit PIN", unlockButton: "Unlock",
    profilesTitle: "Profile", editProfiles: "Add, rename or remove profiles", nameLabel: "Profile name", rename: "Rename",
    removeProfile: "Remove profile", newNameLabel: "New profile name", kindLabel: "Profile type", kindChild: "Child: only its subscriptions",
    kindAdult: "Adult: everything, with a PIN", addProfile: "Add profile", child: "child", adult: "adult",
    autoplayNext: "Autoplay the channel's next video when one ends",
    watchedLast: "Move watched videos to the end of Subscriptions",
    avatarLabel: "Emoji", avatarHelp: "A picture in the avatars folder of the network storage, named after the profile (for example Name.jpg), replaces the emoji.",
    storageTitle: "Network storage", storageHelp: "Keep profiles, subscriptions and history in a shared folder (opened as a guest), so they survive reinstalling and other Apple TVs can use them. Leave empty to keep them only on this Apple TV.",
    storageLabel: "Shared folder", saveStorage: "Save",
    helperTitle: "Video helper", helperHelp: "Without a helper, YouTube stops videos made for kids, and some others, after about a minute. The OpenTubeX video helper add-on for Home Assistant (in the tvos/homeassistant folder of OpenTubeX) fixes that. Enter its address and the key from its log. Leave the address empty to turn it off.",
    helperAddressLabel: "Helper address", helperKeyLabel: "Key (leave empty to keep the saved one)", saveHelper: "Save and test",
    helperOff: "Off: videos made for kids stop after about a minute.", helperChecking: "Testing…", helperWorking: d => `Working, tested ${d}.`, helperFailed: e => `Not working: ${e} Videos play without it until it works again.`,
    storageOff: "Off: everything stays on this Apple TV.", storageSyncing: "Syncing…", storageSynced: d => `Synced ${d}.`, storageFailed: e => `Can't reach the folder: ${e}. The Apple TV uses its own copy until it can.`,
    importTitle: "Import a file",
    importHelp: "A YouTube Takeout subscriptions.csv, an OPML file, or a subscriptions export from OpenTubeX, FreeTube or NewPipe.",
    merge: "Add to the subscriptions", replace: "Replace the subscriptions",
    importButton: "Import", takeoutHow: "How do I get my YouTube subscriptions?",
    takeoutSteps: "Open takeout.google.com, select only “YouTube and YouTube Music”, and download the archive. The file is in YouTube and YouTube Music › subscriptions › subscriptions.csv.",
    addTitle: "Add channels", addHelp: "Paste channel links, @handles or channel IDs, one per line.",
    addButton: "Add", listTitle: "Subscriptions", filter: "Filter channels", remove: "Remove selected",
    refreshFeed: "Refresh feed", export: "Export", working: "Working… links with @handles take a moment to look up.",
    chooseFile: "Choose a file first.", noLinks: "Paste at least one link.",
    done: (a, r, u) => `Added ${a} channel(s).` + (r ? ` Removed ${r}.` : "") + (u.length ? ` Couldn't find: ${u.join(", ")}` : ""),
    removed: n => `Removed ${n} channel(s).`, refreshing: "The feed is refreshing on the Apple TV.",
    confirmReplace: p => `Replace all subscriptions of ${p} with this file?`, confirmRemove: n => `Remove ${n} channel(s)?`,
    confirmRemoveProfile: p => `Remove the profile ${p} with its subscriptions and history?`,
    failed: "Something went wrong: "
  },
  pl: {
    intro: "Zarządzaj profilami i subskrypcjami na Apple TV. Zmiany od razu pojawiają się w aplikacji.",
    unlockTitle: "Wpisz PIN", unlockHelp: "Użyj PIN-u profilu dorosłego z Apple TV.", pinLabel: "4-cyfrowy PIN", unlockButton: "Odblokuj",
    profilesTitle: "Profil", editProfiles: "Dodaj, zmień nazwę lub usuń profil", nameLabel: "Nazwa profilu", rename: "Zmień nazwę",
    removeProfile: "Usuń profil", newNameLabel: "Nazwa nowego profilu", kindLabel: "Rodzaj profilu", kindChild: "Dziecko: tylko jego subskrypcje",
    kindAdult: "Dorosły: wszystko, z PIN-em", addProfile: "Dodaj profil", child: "dziecko", adult: "dorosły",
    autoplayNext: "Autoodtwarzanie kolejnego filmu z kanału po zakończeniu",
    watchedLast: "Przenoś obejrzane filmy na koniec Subskrypcji",
    avatarLabel: "Emoji", avatarHelp: "Zdjęcie w folderze avatars na dysku sieciowym, nazwane jak profil (np. Imię.jpg), zastępuje emoji.",
    storageTitle: "Dysk sieciowy", storageHelp: "Trzymaj profile, subskrypcje i historię we wspólnym folderze (dostęp jako gość), żeby przetrwały reinstalację i były dostępne na innych Apple TV. Zostaw puste, żeby trzymać je tylko na tym Apple TV.",
    storageLabel: "Wspólny folder", saveStorage: "Zapisz",
    helperTitle: "Pomocnik wideo", helperHelp: "Bez pomocnika YouTube zatrzymuje filmy dla dzieci i niektóre inne po około minucie. Naprawia to dodatek OpenTubeX video helper do Home Assistanta (w folderze tvos/homeassistant w OpenTubeX). Wpisz jego adres i klucz z jego logu. Zostaw adres pusty, żeby go wyłączyć.",
    helperAddressLabel: "Adres pomocnika", helperKeyLabel: "Klucz (zostaw puste, żeby zachować zapisany)", saveHelper: "Zapisz i przetestuj",
    helperOff: "Wyłączony: filmy dla dzieci zatrzymują się po około minucie.", helperChecking: "Testowanie…", helperWorking: d => `Działa, przetestowano ${d}.`, helperFailed: e => `Nie działa: ${e} Do czasu naprawy filmy grają bez niego.`,
    storageOff: "Wyłączony: wszystko zostaje na tym Apple TV.", storageSyncing: "Synchronizacja…", storageSynced: d => `Zsynchronizowano ${d}.`, storageFailed: e => `Brak dostępu do folderu: ${e}. Apple TV używa własnej kopii, dopóki dysk nie wróci.`,
    importTitle: "Importuj plik",
    importHelp: "Plik subscriptions.csv z Google Takeout, plik OPML albo eksport subskrypcji z OpenTubeX, FreeTube lub NewPipe.",
    merge: "Dodaj do subskrypcji", replace: "Zastąp subskrypcje",
    importButton: "Importuj", takeoutHow: "Jak pobrać subskrypcje z YouTube?",
    takeoutSteps: "Otwórz takeout.google.com, zaznacz tylko „YouTube i YouTube Music” i pobierz archiwum. Plik jest w YouTube i YouTube Music › subskrypcje › subscriptions.csv.",
    addTitle: "Dodaj kanały", addHelp: "Wklej linki do kanałów, @handle albo identyfikatory kanałów, po jednym w wierszu.",
    addButton: "Dodaj", listTitle: "Subskrypcje", filter: "Filtruj kanały", remove: "Usuń zaznaczone",
    refreshFeed: "Odśwież feed", export: "Eksportuj", working: "Pracuję… wyszukanie kanałów po @handle chwilę trwa.",
    chooseFile: "Najpierw wybierz plik.", noLinks: "Wklej co najmniej jeden link.",
    done: (a, r, u) => `Dodano kanały: ${a}.` + (r ? ` Usunięto: ${r}.` : "") + (u.length ? ` Nie znaleziono: ${u.join(", ")}` : ""),
    removed: n => `Usunięto kanały: ${n}.`, refreshing: "Feed odświeża się na Apple TV.",
    confirmReplace: p => `Zastąpić wszystkie subskrypcje profilu ${p} zawartością tego pliku?`, confirmRemove: n => `Usunąć kanały: ${n}?`,
    confirmRemoveProfile: p => `Usunąć profil ${p} razem z jego subskrypcjami i historią?`,
    failed: "Coś poszło nie tak: "
  }
};
const lang = (navigator.language || "en").toLowerCase().startsWith("pl") ? "pl" : "en";
const t = strings[lang];
document.documentElement.lang = lang;
document.querySelectorAll("[data-t]").forEach(el => { el.textContent = t[el.dataset.t]; });
document.querySelectorAll("[data-tp]").forEach(el => { el.placeholder = t[el.dataset.tp]; el.setAttribute("aria-label", t[el.dataset.tp]); });

const $ = id => document.getElementById(id);
let pin = "";
let profiles = [];
let profileId = null;
let subscriptions = [];
const selected = new Set();

function setStatus(text, kind) {
  const el = $("status");
  el.textContent = text;
  el.className = kind || "";
}

async function request(method, path, body, contentType) {
  const headers = { "X-OpenTubeX-TV": "1" };
  if (pin) headers["X-OpenTubeX-PIN"] = pin;
  if (body !== undefined) headers["Content-Type"] = contentType || "application/octet-stream";
  const response = await fetch(path, { method, headers, body });
  if (response.status === 401) { showUnlock(); throw new Error(t.unlockHelp); }
  return response;
}

async function call(path, body, contentType, method) {
  const response = await request(method || "POST", path, body, contentType);
  const data = await response.json();
  if (!response.ok) throw new Error(data.error || response.status);
  return data;
}

const withProfile = path => path + (path.includes("?") ? "&" : "?") + "profile=" + encodeURIComponent(profileId);
const currentProfile = () => profiles.find(p => p.id === profileId);

function showUnlock() {
  $("unlock").hidden = false;
  $("app").hidden = true;
  $("pin").focus();
}

function renderProfiles() {
  const box = $("profiles");
  box.replaceChildren();
  for (const profile of profiles) {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = `${profile.avatar ? profile.avatar + " " : ""}${profile.name} · ${t[profile.kind]} · ${profile.subscriptions}`;
    button.setAttribute("aria-pressed", String(profile.id === profileId));
    button.addEventListener("click", () => selectProfile(profile.id));
    box.append(button);
  }
  $("profileName").value = currentProfile()?.name || "";
  $("profileAvatar").value = currentProfile()?.avatar || "";
  $("profileAutoplay").checked = !!currentProfile()?.autoplayNext;
  $("profileWatchedLast").checked = !!currentProfile()?.watchedLast;
}

$("profileAutoplay").addEventListener("change", guarded(async () => {
  profiles = (await call("/api/profiles/update", JSON.stringify({ id: profileId, autoplayNext: $("profileAutoplay").checked }), "application/json")).profiles;
  renderProfiles();
}));

$("profileWatchedLast").addEventListener("change", guarded(async () => {
  profiles = (await call("/api/profiles/update", JSON.stringify({ id: profileId, watchedLast: $("profileWatchedLast").checked }), "application/json")).profiles;
  renderProfiles();
}));

function renderHelper(helper) {
  $("helperAddress").value = helper.address;
  $("helperKey").value = "";
  const text = { off: t.helperOff, checking: t.helperChecking,
    working: t.helperWorking(new Date(helper.checked || Date.now()).toLocaleString(lang)),
    failed: t.helperFailed(helper.error) }[helper.status];
  $("helperStatus").textContent = text || "";
}

function renderStorage(storage) {
  $("storageLocation").value = storage.location;
  const text = { off: t.storageOff, syncing: t.storageSyncing,
    synced: t.storageSynced(new Date(storage.synced || Date.now()).toLocaleString(lang)),
    failed: t.storageFailed(storage.error) }[storage.status];
  $("storageStatus").textContent = text || "";
}

async function loadProfiles() {
  profiles = (await call("/api/profiles", undefined, undefined, "GET")).profiles;
  if (!profiles.some(p => p.id === profileId)) profileId = profiles[0]?.id || null;
  renderProfiles();
}

async function selectProfile(id) {
  profileId = id;
  selected.clear();
  $("removeSelected").disabled = true;
  renderProfiles();
  subscriptions = (await call(withProfile("/api/subscriptions"), undefined, undefined, "GET")).subscriptions;
  render();
}

function render() {
  const query = $("filter").value.trim().toLowerCase();
  const list = $("list");
  list.replaceChildren();
  $("count").textContent = subscriptions.length;
  for (const channel of subscriptions) {
    if (query && !channel.name.toLowerCase().includes(query)) continue;
    const li = document.createElement("li");
    const box = document.createElement("input");
    box.type = "checkbox";
    box.checked = selected.has(channel.id);
    box.setAttribute("aria-label", channel.name);
    box.addEventListener("change", () => {
      box.checked ? selected.add(channel.id) : selected.delete(channel.id);
      $("removeSelected").disabled = selected.size === 0;
    });
    const avatar = document.createElement("span");
    avatar.className = "avatar";
    avatar.setAttribute("aria-hidden", "true");
    if (channel.thumbnail) {
      const img = document.createElement("img");
      img.src = channel.thumbnail;
      img.alt = "";
      avatar.append(img);
    } else {
      avatar.textContent = (channel.name[0] || "?").toUpperCase();
    }
    const link = document.createElement("a");
    link.href = channel.url;
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    link.textContent = channel.name;
    li.append(box, avatar, link);
    list.append(li);
  }
}

async function start() {
  $("unlock").hidden = true;
  $("app").hidden = false;
  await loadProfiles();
  renderStorage(await call("/api/storage", undefined, undefined, "GET"));
  renderHelper(await call("/api/helper", undefined, undefined, "GET"));
  if (profileId) await selectProfile(profileId);
}

$("saveHelper").addEventListener("click", guarded(async () => {
  $("helperStatus").textContent = t.helperChecking;
  renderHelper(await call("/api/helper", JSON.stringify({ address: $("helperAddress").value.trim(), key: $("helperKey").value.trim() }), "application/json"));
}));

$("saveStorage").addEventListener("click", guarded(async () => {
  $("storageStatus").textContent = t.storageSyncing;
  renderStorage(await call("/api/storage", JSON.stringify({ location: $("storageLocation").value.trim() }), "application/json"));
  await loadProfiles();
  if (profileId) await selectProfile(profileId);
}));

async function applyResult(result) {
  subscriptions = result.subscriptions;
  selected.clear();
  $("removeSelected").disabled = true;
  render();
  await loadProfiles();
  setStatus(t.done(result.added, result.removed, result.unresolved || []), "ok");
}

function guarded(action) {
  return async event => {
    try { await action(event); } catch (error) { setStatus(t.failed + error.message, "error"); }
  };
}

$("unlockForm").addEventListener("submit", guarded(async event => {
  event.preventDefault();
  pin = $("pin").value.trim();
  $("pin").value = "";
  await start();
  setStatus("");
}));

$("importFile").addEventListener("click", guarded(async () => {
  const file = $("file").files[0];
  if (!file) return setStatus(t.chooseFile, "error");
  const mode = document.querySelector("input[name=mode]:checked").value;
  if (mode === "replace" && !confirm(t.confirmReplace(currentProfile().name))) return;
  $("importFile").disabled = true;
  setStatus(t.working);
  try {
    await applyResult(await call(withProfile("/api/import?mode=" + mode), await file.arrayBuffer()));
  } finally {
    $("importFile").disabled = false;
  }
}));

$("addLinks").addEventListener("click", guarded(async () => {
  const text = $("links").value.trim();
  if (!text) return setStatus(t.noLinks, "error");
  $("addLinks").disabled = true;
  setStatus(t.working);
  try {
    await applyResult(await call(withProfile("/api/import?mode=merge"), text, "text/plain; charset=utf-8"));
    $("links").value = "";
  } finally {
    $("addLinks").disabled = false;
  }
}));

$("removeSelected").addEventListener("click", guarded(async () => {
  const ids = [...selected];
  if (!ids.length || !confirm(t.confirmRemove(ids.length))) return;
  subscriptions = (await call(withProfile("/api/remove"), JSON.stringify({ ids }), "application/json")).subscriptions;
  selected.clear();
  $("removeSelected").disabled = true;
  render();
  await loadProfiles();
  setStatus(t.removed(ids.length), "ok");
}));

$("refresh").addEventListener("click", guarded(async () => {
  await call(withProfile("/api/refresh"), "");
  setStatus(t.refreshing, "ok");
}));

$("export").addEventListener("click", guarded(async () => {
  const response = await request("GET", withProfile("/api/export"));
  const url = URL.createObjectURL(await response.blob());
  const link = document.createElement("a");
  link.href = url;
  link.download = `opentubex-tv-${currentProfile().name}.json`;
  link.click();
  URL.revokeObjectURL(url);
}));

$("renameProfile").addEventListener("click", guarded(async () => {
  const name = $("profileName").value.trim();
  if (!name) return;
  const avatar = $("profileAvatar").value.trim();
  profiles = (await call("/api/profiles/update", JSON.stringify({ id: profileId, name, avatar }), "application/json")).profiles;
  renderProfiles();
}));

$("removeProfile").addEventListener("click", guarded(async () => {
  if (!confirm(t.confirmRemoveProfile(currentProfile().name))) return;
  profiles = (await call("/api/profiles/remove", JSON.stringify({ id: profileId }), "application/json")).profiles;
  profileId = profiles[0]?.id || null;
  if (profileId) await selectProfile(profileId);
}));

$("addProfile").addEventListener("click", guarded(async () => {
  const name = $("newProfileName").value.trim();
  if (!name) return;
  profiles = (await call("/api/profiles/add", JSON.stringify({ name, kind: $("newProfileKind").value }), "application/json")).profiles;
  $("newProfileName").value = "";
  await selectProfile(profiles[profiles.length - 1].id);
}));

$("filter").addEventListener("input", render);

guarded(async () => {
  const status = await call("/api/status", undefined, undefined, "GET");
  if (status.protected) showUnlock(); else await start();
})();
</script>
</body>
</html>
"""#
}
