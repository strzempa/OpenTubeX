<template>
  <div
    v-if="household.pickerOpen"
    ref="root"
    class="householdPicker"
    role="dialog"
    aria-modal="true"
    :aria-label="text('title')"
  >
    <template v-if="mode === 'profiles'">
      <h1 class="title">
        {{ text('title') }}
      </h1>
      <p
        v-if="household.status === 'loading' && household.profiles.length === 0"
        class="note"
      >
        {{ text('loading') }}
      </p>
      <p
        v-else-if="household.status === 'offline'"
        class="note"
      >
        {{ household.profiles.length > 0 ? text('offlineCached') : text('offline') }}
      </p>
      <div class="cards">
        <button
          v-for="profile in household.profiles"
          :key="profile.name"
          type="button"
          class="card"
          :class="{ current: household.current === profile.name }"
          @click="choose(profile)"
        >
          <span
            class="avatar"
            aria-hidden="true"
          >{{ profile.avatar || profile.name.charAt(0).toUpperCase() }}</span>
          <span class="name">{{ profile.name }}</span>
          <span
            v-if="profile.pin"
            class="badge"
          >{{ PIN_BADGE }}</span>
          <span
            v-else-if="profile.kind === 'child'"
            class="badge"
          >{{ text('child') }}</span>
        </button>
        <button
          v-if="showsGuest"
          type="button"
          class="card"
          :class="{ current: household.current === GUEST }"
          @click="enterGuest"
        >
          <span
            class="avatar"
            aria-hidden="true"
          >{{ GUEST_AVATAR }}</span>
          <span class="name">{{ text('guest') }}</span>
          <span class="badge">{{ text('guestNote') }}</span>
        </button>
      </div>
      <button
        type="button"
        class="storageButton"
        @click="showLocation"
      >
        {{ text('storageButton', { location: household.location || text('notSet') }) }}
      </button>
    </template>

    <template v-else-if="mode === 'pin'">
      <h1 class="title">
        {{ chosen.avatar }} {{ chosen.name }}
      </h1>
      <p class="note">
        {{ pinMessage }}
      </p>
      <div
        class="pinDots"
        aria-hidden="true"
      >
        <span
          v-for="index in 4"
          :key="index"
          class="dot"
          :class="{ filled: pin.length >= index }"
        />
      </div>
      <div class="keypad">
        <button
          v-for="key in KEYS"
          :key="key"
          type="button"
          class="key"
          :aria-label="key === 'back' ? text('erase') : key === 'cancel' ? text('cancel') : key"
          @click="press(key)"
        >
          {{ keyLabel(key) }}
        </button>
      </div>
    </template>

    <template v-else>
      <h1 class="title">
        {{ text('storage') }}
      </h1>
      <p class="note">
        {{ text('storageHint') }}
      </p>
      <input
        v-model="locationDraft"
        class="locationInput"
        type="url"
        inputmode="url"
        autocapitalize="off"
        spellcheck="false"
        :aria-label="text('storage')"
        :placeholder="LOCATION_EXAMPLE"
        @keydown.enter.prevent="saveLocation"
      >
      <p
        v-if="locationError"
        class="note error"
      >
        {{ locationError }}
      </p>
      <div class="row">
        <button
          type="button"
          class="storageButton primary"
          @click="saveLocation"
        >
          {{ text('save') }}
        </button>
        <button
          type="button"
          class="storageButton"
          @click="mode = 'profiles'"
        >
          {{ text('cancel') }}
        </button>
      </div>
    </template>
  </div>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, ref, useTemplateRef, watch } from 'vue'

import {
  GUEST, checkPin, enterGuest, enterProfile, household, isPolish, loadProfiles, setLocation,
} from '../../helpers/householdProfiles/index'

const PIN_BADGE = '🔒 PIN'
const GUEST_AVATAR = '👤'
const LOCATION_EXAMPLE = 'smb://192.168.1.1/share/OpenTubeX'

/** @param {string} key */
function keyLabel(key) {
  return key === 'back' ? '⌫' : key === 'cancel' ? '✕' : key
}

const KEYS = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'cancel', '0', 'back']

// The fork's own screen, so its text isn't in the translated locales.
const TEXT = {
  en: {
    title: 'Who\'s watching?',
    loading: 'Loading profiles from network storage…',
    offline: 'Network storage can\'t be reached, so only Guest is available.',
    offlineCached: 'Network storage can\'t be reached. Profiles use the copy on this device until it is back.',
    child: 'Child',
    guest: 'Guest',
    guestNote: 'Only on this device',
    storage: 'Network storage',
    storageButton: 'Network storage: {location}',
    notSet: 'not set',
    storageHint: 'The folder with the profiles of the Apple TV app, for example smb://192.168.1.1/share/OpenTubeX. It is opened as a guest.',
    invalidLocation: 'Enter an smb:// address with a share, for example smb://192.168.1.1/share/OpenTubeX.',
    save: 'Save',
    cancel: 'Cancel',
    erase: 'Erase',
    enterPin: 'Enter the PIN',
    wrongPin: 'Wrong PIN. Attempts left: {count}',
    locked: 'Too many wrong PINs. Try again at {time}.',
  },
  pl: {
    title: 'Kto ogląda?',
    loading: 'Wczytywanie profili z dysku sieciowego…',
    offline: 'Dysk sieciowy jest niedostępny, więc dostępny jest tylko Gość.',
    offlineCached: 'Dysk sieciowy jest niedostępny. Profile korzystają z kopii na tym urządzeniu, dopóki nie wróci.',
    child: 'Dziecko',
    guest: 'Gość',
    guestNote: 'Tylko na tym urządzeniu',
    storage: 'Dysk sieciowy',
    storageButton: 'Dysk sieciowy: {location}',
    notSet: 'nie ustawiono',
    storageHint: 'Folder z profilami aplikacji na Apple TV, na przykład smb://192.168.1.1/udzial/OpenTubeX. Otwierany jako gość.',
    invalidLocation: 'Wpisz adres smb:// z udziałem, na przykład smb://192.168.1.1/udzial/OpenTubeX.',
    save: 'Zapisz',
    cancel: 'Anuluj',
    erase: 'Usuń',
    enterPin: 'Wpisz PIN',
    wrongPin: 'Zły PIN. Pozostałe próby: {count}',
    locked: 'Za dużo błędnych PIN-ów. Spróbuj ponownie o {time}.',
  },
}

/**
 * @param {keyof TEXT.en} key
 * @param {Record<string, string | number>} [values]
 */
function text(key, values = {}) {
  const strings = isPolish() ? TEXT.pl : TEXT.en
  return Object.entries(values).reduce((result, [name, value]) => result.replace(`{${name}}`, String(value)), strings[key])
}

const root = useTemplateRef('root')
const mode = ref('profiles')
/** @type {import('vue').Ref<any>} */
const chosen = ref(null)
const pin = ref('')
const pinMessage = ref('')
const locationDraft = ref('')
const locationError = ref('')
const busy = ref(false)

const showsGuest = computed(() => household.profiles.length === 0 && household.status !== 'loading')

function focusFirst() {
  nextTick(() => {
    const element = root.value?.querySelector('.card.current, .card, .key, .locationInput, button')
    element?.focus()
  })
}

/** Keeps the focus on the picker, which the app moves to its page as it finishes loading. */
function onFocusIn(event) {
  if (root.value && !root.value.contains(event.target)) focusFirst()
}

// The remote's keys reach the picker even before the focus is on it.
function listen(open) {
  const method = open ? 'addEventListener' : 'removeEventListener'
  document[method]('keydown', onKeydown, true)
  document[method]('focusin', onFocusIn, true)
}

watch(() => household.pickerOpen, (open) => {
  listen(open)
  if (!open) return
  mode.value = 'profiles'
  focusFirst()
}, { immediate: true })
onBeforeUnmount(() => listen(false))
watch(mode, focusFirst)
watch(() => household.profiles.length, () => {
  if (mode.value === 'profiles' && !root.value?.contains(document.activeElement)) focusFirst()
})

async function choose(profile) {
  if (busy.value) return
  if (profile.pin) {
    chosen.value = profile
    pin.value = ''
    pinMessage.value = text('enterPin')
    mode.value = 'pin'
    return
  }
  busy.value = true
  try {
    await enterProfile(profile)
  } finally {
    busy.value = false
  }
}

async function press(key) {
  if (busy.value) return
  if (key === 'cancel') {
    mode.value = 'profiles'
    return
  }
  if (key === 'back') {
    pin.value = pin.value.slice(0, -1)
    return
  }
  if (pin.value.length >= 4) return
  pin.value += key
  if (pin.value.length < 4) return
  busy.value = true
  try {
    const result = await checkPin(chosen.value, pin.value)
    if (result.accepted) {
      await enterProfile(chosen.value)
      return
    }
    pin.value = ''
    pinMessage.value = result.lockedUntil
      ? text('locked', { time: new Date(result.lockedUntil).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) })
      : text('wrongPin', { count: result.attemptsLeft ?? 0 })
  } finally {
    busy.value = false
  }
}

function showLocation() {
  locationDraft.value = household.location
  locationError.value = ''
  mode.value = 'location'
}

async function saveLocation() {
  if (!setLocation(locationDraft.value)) {
    locationError.value = text('invalidLocation')
    return
  }
  mode.value = 'profiles'
  await loadProfiles()
  focusFirst()
}

/** Moves the focus to the nearest control in the pressed direction, as a TV remote expects. */
function moveFocus(direction) {
  const controls = [...root.value.querySelectorAll('button, input')]
  const current = document.activeElement
  if (!controls.includes(current)) {
    controls[0]?.focus()
    return
  }
  const from = current.getBoundingClientRect()
  const fromX = from.left + from.width / 2
  const fromY = from.top + from.height / 2
  let best = null
  let bestScore = Infinity
  for (const control of controls) {
    if (control === current) continue
    const rect = control.getBoundingClientRect()
    const dx = rect.left + rect.width / 2 - fromX
    const dy = rect.top + rect.height / 2 - fromY
    const along = { ArrowLeft: -dx, ArrowRight: dx, ArrowUp: -dy, ArrowDown: dy }[direction]
    const across = direction === 'ArrowLeft' || direction === 'ArrowRight' ? Math.abs(dy) : Math.abs(dx)
    if (along <= 1) continue
    const score = along + across * 2
    if (score < bestScore) {
      bestScore = score
      best = control
    }
  }
  best?.focus()
}

function onKeydown(event) {
  if (!root.value) return
  if (!root.value.contains(document.activeElement)) {
    // The app moved the focus to its page while loading: bring it back. Arrows then
    // move on from there, other keys don't act on the page behind.
    root.value.querySelector('.card.current, .card, .key, .locationInput, button')?.focus()
    if (!event.key.startsWith('Arrow')) {
      event.preventDefault()
      event.stopPropagation()
      return
    }
  }
  if (['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(event.key)) {
    // Inside the address field, left and right move the caret.
    if (event.target instanceof HTMLInputElement && (event.key === 'ArrowLeft' || event.key === 'ArrowRight')) return
    event.preventDefault()
    event.stopPropagation()
    moveFocus(event.key)
    return
  }
  if (mode.value === 'pin' && /^\d$/.test(event.key)) {
    event.preventDefault()
    event.stopPropagation()
    press(event.key)
    return
  }
  if (event.key === 'Escape' || event.key === 'GoBack' || event.key === 'BrowserBack') {
    event.stopPropagation()
    if (mode.value !== 'profiles') {
      event.preventDefault()
      mode.value = 'profiles'
    } else if (household.current !== null) {
      event.preventDefault()
      household.pickerOpen = false
    }
  }
}
</script>

<style scoped>
.householdPicker {
  position: fixed;
  inset: 0;
  z-index: 2147483000;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: safe center;
  gap: 20px;
  overflow-y: auto;
  padding-block: 32px;
  padding-inline: 48px;
  background-color: var(--bg-color);
  color: var(--primary-text-color);
}

.title {
  margin: 0;
  font-size: 3rem;
  font-weight: 700;
}

.note {
  max-inline-size: 60ch;
  margin: 0;
  font-size: 1.25rem;
  text-align: center;
  color: var(--secondary-text-color);
}

.note.error {
  color: var(--accent-color);
}

.cards {
  display: flex;
  flex-wrap: wrap;
  justify-content: center;
  gap: 40px;
}

.card {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 12px;
  inline-size: 220px;
  padding-block: 24px;
  padding-inline: 12px;
  border: 4px solid transparent;
  border-radius: 28px;
  background-color: var(--card-bg-color);
  color: inherit;
  font: inherit;
  cursor: pointer;
  transition: transform 120ms ease, border-color 120ms ease;
}

.card:focus-visible,
.card:focus,
.card:hover {
  border-color: var(--accent-color);
  outline: none;
  transform: scale(1.08);
}

.avatar {
  display: flex;
  align-items: center;
  justify-content: center;
  inline-size: 140px;
  block-size: 140px;
  border-radius: 50%;
  background-color: var(--side-nav-color);
  font-size: 80px;
  line-height: 1;
}

.name {
  font-size: 1.75rem;
  font-weight: 600;
}

.badge {
  font-size: 1rem;
  color: var(--secondary-text-color);
}

.storageButton {
  padding-block: 12px;
  padding-inline: 24px;
  border: 3px solid transparent;
  border-radius: 999px;
  background-color: var(--card-bg-color);
  color: var(--secondary-text-color);
  font: inherit;
  font-size: 1.1rem;
  cursor: pointer;
}

.storageButton.primary {
  background-color: var(--accent-color);
  color: var(--text-with-accent-color);
}

.storageButton:focus,
.storageButton:hover {
  border-color: var(--accent-color);
  outline: none;
  color: var(--primary-text-color);
}

.pinDots {
  display: flex;
  gap: 20px;
}

.dot {
  inline-size: 24px;
  block-size: 24px;
  border: 3px solid var(--primary-text-color);
  border-radius: 50%;
}

.dot.filled {
  background-color: var(--primary-text-color);
}

.keypad {
  display: grid;
  grid-template-columns: repeat(3, 88px);
  gap: 12px;
}

.key {
  block-size: 60px;
  border: 3px solid transparent;
  border-radius: 16px;
  background-color: var(--card-bg-color);
  color: inherit;
  font: inherit;
  font-size: 1.75rem;
  cursor: pointer;
}

.key:focus,
.key:hover {
  border-color: var(--accent-color);
  outline: none;
}

.locationInput {
  inline-size: min(720px, 90vi);
  padding-block: 16px;
  padding-inline: 20px;
  border: 3px solid var(--secondary-text-color);
  border-radius: 16px;
  background-color: var(--card-bg-color);
  color: inherit;
  font-size: 1.4rem;
}

.locationInput:focus {
  border-color: var(--accent-color);
  outline: none;
}

.row {
  display: flex;
  gap: 20px;
}
</style>
