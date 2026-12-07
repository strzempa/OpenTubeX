// Household profiles on Android TV: the profiles the fork's Apple TV app keeps
// on network storage (an SMB share), with the same subscriptions and watch
// history on both. Each household profile is a separate profile here with its
// own settings. Adults may have a PIN, children only watch the channels they
// are subscribed to, and Guest uses this device's shared profile when the
// storage has no profiles or can't be reached.
import { reactive } from 'vue'
import { registerPlugin } from '@capacitor/core'

import { MAIN_PROFILE_ID } from '../../../constants'
import i18n from '../../i18n/index'
import { showToast } from '../utils'
import {
  HISTORY_LIMIT, appProfileId, isHouseholdProfileId, mergeHistory, mergeIds, readLibraryFile, readProfileFile,
  toAppChannel, toAppHistoryRecord, toStorageChannel, toStorageHistoryEntry, verifyPin, writeLibraryFile,
} from './libraryFile'

const NetworkStorage = process.env.IS_CAPACITOR && !process.env.IS_IOS ? registerPlugin('NetworkStorage') : null

const LOCATION_KEY = 'opentubex.household.location'
const PROFILES_KEY = 'opentubex.household.profiles'
const BASES_KEY = 'opentubex.household.bases'
const LOCKOUT_KEY = 'opentubex.household.lockedUntil'
const FAVORITES_KEY = 'opentubex.household.favorites'
/** Changes are batched, as playback saves its progress every few seconds. */
const PUSH_DELAY_MS = 20_000
/** Picks up what the Apple TV changed while this profile stays open. */
const PULL_INTERVAL_MS = 5 * 60_000
const MAXIMUM_FAILED_ATTEMPTS = 5
const LOCKOUT_MS = 5 * 60_000
export const GUEST = '.guest'

const CHILD_SETTINGS = {
  // Search finds only the profile's channels (`/childsearch`), without YouTube's suggestions.
  hideSearchBar: false,
  enableSearchSuggestions: false,
  hideUnsubscribeButton: true,
  showFamilyFriendlyOnly: true,
  hideChannelShorts: true,
  hideSubscriptionsShorts: true,
  hideComments: true,
  hideRecommendedVideos: true,
  hideLiveChat: true,
  landingPage: 'subscriptions',
  // The Apple TV app's tabs for children: Subscriptions, Favorites, Channels, History
  navigationItems: ['subscriptions', 'userplaylists', 'subscribedchannels', 'history'],
}

/** Pages a child may open; a channel only when subscribed to it. */
const CHILD_PATHS = [/^\/subscriptions(\/|$)/, /^\/subscribedchannels(\/|$)/, /^\/history(\/|$)/, /^\/userplaylists(\/|$)/,
  /^\/playlist\//, /^\/watch\//, /^\/childsearch\//]

export const household = reactive({
  /** Whether this device shows household profiles: the Android app in the TV layout. */
  available: false,
  location: '',
  /** 'idle' | 'loading' | 'ready' | 'offline' */
  status: 'idle',
  error: '',
  /** @type {{ name: string, kind: 'adult' | 'child', avatar: string | null, pin: { salt: string, hash: string } | null }[]} */
  profiles: [],
  pickerOpen: false,
  /** The household profile in use, GUEST, or null before one is chosen. */
  current: null,
  syncing: false,
  lastSync: 0,
  /** The open profile's favorite channels from the Apple TV app, shown first in Subscriptions */
  favorites: /** @type {string[]} */ ([]),
})

let store = null
let navigation = null
let allowedProfileId = null
let switching = false
let failedAttempts = 0
let pendingPush = null
let pullTimer = null
let syncQueue = Promise.resolve()
let applyingRemote = false

function readJson(key, fallback) {
  try {
    const value = JSON.parse(localStorage.getItem(key) ?? 'null')
    return value ?? fallback
  } catch {
    return fallback
  }
}

function writeJson(key, value) {
  try {
    localStorage.setItem(key, JSON.stringify(value))
  } catch (error) {
    console.error(error)
  }
}

export function currentProfile() {
  return household.profiles.find(profile => profile.name === household.current) ?? null
}

export function isChildActive() {
  return currentProfile()?.kind === 'child'
}

// MARK: Network storage

export function setLocation(text) {
  const value = (text ?? '').trim()
  if (value !== '' && !/^smb:\/\/[^/\s]+\/[^\s]+/i.test(value)) return false
  household.location = value
  if (value === '') localStorage.removeItem(LOCATION_KEY)
  else localStorage.setItem(LOCATION_KEY, value)
  return true
}

/** Reads the profile folders, or falls back to the copy from the last time the storage was reached. */
export async function loadProfiles() {
  if (!NetworkStorage || household.location === '') {
    household.profiles = []
    household.status = 'ready'
    return
  }
  household.status = 'loading'
  household.error = ''
  try {
    const location = household.location
    const { entries } = await NetworkStorage.entries({ location, path: '' })
    const names = entries.filter(entry => entry.isFolder).map(entry => entry.name)
    const profiles = []
    for (const name of names) {
      const file = await NetworkStorage.read({ location, path: `${name}/profile.json` })
      let settings = null
      if (file.exists) {
        try {
          settings = JSON.parse(file.data)
        } catch {}
      }
      profiles.push(readProfileFile(name, settings))
    }
    profiles.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }))
    household.profiles = profiles
    household.status = 'ready'
    writeJson(PROFILES_KEY, profiles)
  } catch (error) {
    console.error('Household profiles: storage unreachable', error)
    household.error = String(error?.message ?? error)
    household.profiles = readJson(PROFILES_KEY, [])
    household.status = 'offline'
  }
}

// MARK: Choosing a profile

export function lockedUntil() {
  const until = Number(localStorage.getItem(LOCKOUT_KEY) ?? 0)
  return until > Date.now() ? until : 0
}

/**
 * @returns {Promise<{ accepted: true } | { accepted: false, attemptsLeft?: number, lockedUntil?: number }>}
 */
export async function checkPin(profile, pin) {
  const until = lockedUntil()
  if (until) return { accepted: false, lockedUntil: until }
  if (!profile.pin || await verifyPin(pin, profile.pin)) {
    failedAttempts = 0
    return { accepted: true }
  }
  failedAttempts++
  if (failedAttempts >= MAXIMUM_FAILED_ATTEMPTS) {
    failedAttempts = 0
    const until = Date.now() + LOCKOUT_MS
    localStorage.setItem(LOCKOUT_KEY, String(until))
    return { accepted: false, lockedUntil: until }
  }
  return { accepted: false, attemptsLeft: MAXIMUM_FAILED_ATTEMPTS - failedAttempts }
}

async function activate(profileId) {
  allowedProfileId = profileId
  switching = true
  try {
    store.commit('setActiveProfile', profileId)
  } finally {
    switching = false
  }
  await store.dispatch('loadDataScope')
}

export async function enterGuest() {
  stopTimers()
  household.current = GUEST
  household.favorites = []
  household.pickerOpen = false
  await activate(MAIN_PROFILE_ID)
}

/** Switches to a household profile whose PIN, if it has one, was checked. */
export async function enterProfile(profile) {
  stopTimers()
  const id = appProfileId(profile.name)
  const icon = profile.avatar ? { type: 'emoji', value: profile.avatar } : undefined
  const existing = store.getters.profileById(id)
  if (!existing) {
    const created = await store.dispatch('createProfile', {
      _id: id,
      name: profile.name,
      separate: true,
      ownSettings: true,
      subscriptions: [],
      ...(icon ? { icon } : {}),
    })
    if (!created) {
      showToast(isPolish() ? 'Nie udało się utworzyć profilu' : 'Could not create the profile')
      return false
    }
  } else if (icon && existing.icon?.value !== icon.value) {
    await store.dispatch('updateProfileDetails', { profileId: id, details: { name: existing.name, bgColor: existing.bgColor, textColor: existing.textColor, icon } })
  }
  household.current = profile.name
  household.favorites = readJson(FAVORITES_KEY, {})[profile.name] ?? []
  household.pickerOpen = false
  await activate(id)
  if (profile.kind === 'child') await applyChildSettings()
  enforceChildPage()
  await syncNow()
  pullTimer = setInterval(() => { syncNow() }, PULL_INTERVAL_MS)
  return true
}

async function applyChildSettings() {
  for (const [key, value] of Object.entries(CHILD_SETTINGS)) {
    const getter = 'get' + key.charAt(0).toUpperCase() + key.slice(1)
    if (store.getters[getter] === undefined || JSON.stringify(store.getters[getter]) === JSON.stringify(value)) continue
    try {
      await store.dispatch('update' + key.charAt(0).toUpperCase() + key.slice(1), value)
    } catch (error) {
      console.error(error)
    }
  }
}

export function openPicker() {
  household.pickerOpen = true
  loadProfiles()
}

function stopTimers() {
  clearTimeout(pendingPush)
  pendingPush = null
  clearInterval(pullTimer)
  pullTimer = null
}

// MARK: Sync

function bases() {
  return readJson(BASES_KEY, {})
}

/** Syncs the open household profile with its folder, one sync at a time. */
export function syncNow() {
  clearTimeout(pendingPush)
  pendingPush = null
  syncQueue = syncQueue.catch(() => {}).then(() => syncCurrent())
  return syncQueue
}

function schedulePush() {
  if (applyingRemote || !currentProfile() || !NetworkStorage) return
  clearTimeout(pendingPush)
  pendingPush = setTimeout(() => { syncNow() }, PUSH_DELAY_MS)
}

async function syncCurrent() {
  const profile = currentProfile()
  if (!profile || !NetworkStorage || household.location === '') return
  const id = appProfileId(profile.name)
  const location = household.location
  const path = `${profile.name}/library.json`
  household.syncing = true
  try {
    const file = await NetworkStorage.read({ location, path })
    let remote = null
    if (file.exists) {
      try {
        remote = readLibraryFile(JSON.parse(file.data))
      } catch (error) {
        // A file the Apple TV app couldn't read either; leave it for a person to fix.
        console.error('Household profiles: unreadable library file', error)
        return
      }
    }
    const appProfile = store.getters.profileById(id)
    if (!appProfile || household.current !== profile.name) return
    if (remote) {
      household.favorites = remote.favorites
      writeJson(FAVORITES_KEY, { ...readJson(FAVORITES_KEY, {}), [profile.name]: remote.favorites })
    }

    const remoteById = new Map((remote?.subscriptions ?? []).map(channel => [channel.id, channel]))
    const localById = new Map(appProfile.subscriptions.map(channel => [channel.id, channel]))
    const base = bases()[profile.name]?.subscriptionIds ?? null
    const mergedIds = mergeIds(appProfile.subscriptions.map(channel => channel.id), base, remote ? [...remoteById.keys()] : null)

    // History is only loaded while its profile is open; otherwise the storage's stays as it is.
    let history = remote?.history ?? []
    applyingRemote = true
    try {
      const localIds = appProfile.subscriptions.map(channel => channel.id)
      if (JSON.stringify(localIds) !== JSON.stringify(mergedIds)) {
        const subscriptions = mergedIds.map(channelId => localById.get(channelId) ?? toAppChannel(remoteById.get(channelId)))
        const saved = await store.dispatch('updateProfileSubscriptionsFromSync', { profileId: id, subscriptions, previous: appProfile.subscriptions })
        // Changed meanwhile: the next sync merges again.
        if (!saved) return schedulePush()
      }

      if (store.getters.getActiveDataScope === id) {
        const localById = store.getters.getHistoryCacheById
        const arrivals = (remote?.history ?? []).map(toAppHistoryRecord).filter(record => {
          const known = localById[record.videoId]
          return !known || !(known.timeWatched >= record.timeWatched)
        })
        if (arrivals.length > 0) await store.dispatch('mergeHistoryBackup', arrivals)
        const remoteVideos = new Map((remote?.history ?? []).map(entry => [entry.video.id, entry.video]))
        const local = store.getters.getHistoryCacheSorted
          .filter(record => Number.isFinite(record.timeWatched) && typeof record.videoId === 'string')
          .slice(0, HISTORY_LIMIT)
          .map(record => toStorageHistoryEntry(record, remoteVideos))
        history = mergeHistory(local, remote?.history ?? [])
      }
    } finally {
      applyingRemote = false
    }

    const subscriptions = mergedIds.map(channelId => toStorageChannel(localById.get(channelId) ?? remoteById.get(channelId), remoteById))
    const next = {
      ...(remote?.rest ?? {}),
      subscriptions,
      history,
      favorites: remote?.favorites ?? [],
      favoriteVideos: remote?.favoriteVideos ?? [],
    }
    const before = remote
      ? writeLibraryFile({ ...remote.rest, subscriptions: [...remoteById.values()], history: remote.history, favorites: remote.favorites, favoriteVideos: remote.favoriteVideos })
      : null
    const after = writeLibraryFile(next)
    if (before !== after) await NetworkStorage.write({ location, path, data: after })
    writeJson(BASES_KEY, { ...bases(), [profile.name]: { subscriptionIds: mergedIds } })
    household.lastSync = Date.now()
    household.error = ''
  } catch (error) {
    console.error('Household profiles: sync failed', error)
    household.error = String(error?.message ?? error)
  } finally {
    household.syncing = false
  }
}

// MARK: Guards

const SYNCED_MUTATIONS = new Set([
  'addChannelToProfiles', 'removeChannelFromProfiles', 'upsertProfileToList', 'upsertToHistoryCache',
  'updateRecordWatchProgressInHistoryCache', 'removeFromHistoryCacheById',
])

function presentedRoute() {
  const tabId = navigation?.getPresentedTabId()
  return tabId ? { tabId, route: store.getters.getTabById(tabId)?.route } : null
}

function childMayOpen(path) {
  if (CHILD_PATHS.some(pattern => pattern.test(path))) return true
  const channel = /^\/channel\/([^/?#]+)/.exec(path)
  return channel !== null && store.getters.getActiveSubscribedChannelIdSet.has(decodeURIComponent(channel[1]))
}

function enforceChildPage() {
  if (!isChildActive()) return
  const presented = presentedRoute()
  const path = presented?.route?.path
  if (!presented || typeof path !== 'string' || childMayOpen(path)) return
  // Searches, such as a tag in a description, search only the child's channels.
  const search = path.match(/^\/search\/([^?]+)/)
  navigation.replace(presented.tabId, search ? `/childsearch/${search[1]}` : '/subscriptions')
}

export function isPolish() {
  const locale = String(i18n.global.locale?.value ?? i18n.global.locale ?? '')
  return locale.split('-')[0] === 'pl'
}

/**
 * Shows the profile picker on start and keeps profile switches, children's
 * pages and network storage in step. Only for the Android app in the TV layout.
 */
export function startHouseholdProfiles({ store: appStore, navigation: tabNavigation }) {
  if (!NetworkStorage || !appStore.getters.getTvLayout) return () => {}
  store = appStore
  navigation = tabNavigation
  household.available = true
  household.location = localStorage.getItem(LOCATION_KEY) ?? ''
  household.profiles = readJson(PROFILES_KEY, [])
  openPicker()

  const stopMutations = store.subscribe(mutation => {
    if (mutation.type === 'setActiveProfile') {
      // Another profile opens through the picker, which asks for its PIN.
      if (!switching && allowedProfileId !== null && mutation.payload !== allowedProfileId) {
        queueMicrotask(() => {
          switching = true
          try {
            store.commit('setActiveProfile', allowedProfileId)
          } finally {
            switching = false
          }
          openPicker()
        })
      }
      return
    }
    // Children get no Settings, like on the Apple TV.
    if (mutation.type === 'setSettingsWindowOpen' && mutation.payload === true && isChildActive()) {
      queueMicrotask(() => store.dispatch('hideSettingsWindow'))
      return
    }
    if (SYNCED_MUTATIONS.has(mutation.type)) schedulePush()
  })

  const stopActions = store.subscribeAction({
    after: (action) => {
      if (action.type !== 'updateHistory' || !isChildActive()) return
      const channelId = action.payload?.authorId
      if (!channelId || store.getters.getActiveSubscribedChannelIdSet.has(channelId)) return
      // Autoplay or a link led outside the child's channels.
      store.dispatch('removeFromHistory', action.payload.videoId)
      const presented = presentedRoute()
      if (presented) navigation.replace(presented.tabId, '/subscriptions')
      showToast(isPolish() ? 'Ten kanał nie jest w subskrypcjach tego profilu' : 'This channel isn\'t in this profile\'s subscriptions')
    },
  })

  const stopRoutes = store.watch(() => presentedRoute()?.route?.path, enforceChildPage)

  const flush = () => {
    if (document.visibilityState === 'hidden' && pendingPush !== null) syncNow()
  }
  document.addEventListener('visibilitychange', flush)

  return () => {
    stopTimers()
    stopMutations()
    stopActions()
    stopRoutes()
    document.removeEventListener('visibilitychange', flush)
  }
}

export { isHouseholdProfileId }
