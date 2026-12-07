// @ts-check
// The files the fork's Apple TV app keeps for each household profile on
// network storage, and how they map to this app's profiles:
//
//   Name/profile.json   kind ("child" or "adult"), emoji and the adult's PIN hash
//   Name/library.json   subscriptions, watch history, favorite channels and videos
//
// The Apple TV app decodes dates as ISO 8601 without fractional seconds and
// needs `id`, `title` and `isLive` on every video, so whatever is written here
// keeps that shape. Fields this app doesn't use are kept as they are.

/** How many history entries the Apple TV app keeps. */
export const HISTORY_LIMIT = 500

/** The prefix of this app's profile IDs for household profiles. */
export const HOUSEHOLD_PROFILE_PREFIX = 'household-'

/** @param {string} name */
export function appProfileId(name) {
  return HOUSEHOLD_PROFILE_PREFIX + name
}

/** @param {unknown} id */
export function isHouseholdProfileId(id) {
  return typeof id === 'string' && id.startsWith(HOUSEHOLD_PROFILE_PREFIX)
}

/**
 * A date as the Apple TV app writes it.
 * @param {number} milliseconds
 */
export function formatDate(milliseconds) {
  return new Date(milliseconds).toISOString().replace(/\.\d{3}Z$/, 'Z')
}

/**
 * @param {unknown} text
 * @returns {number | null}
 */
export function parseDate(text) {
  if (typeof text !== 'string') return null
  const value = Date.parse(text)
  return Number.isFinite(value) ? value : null
}

/**
 * The profile described by a folder and its `profile.json`. A folder without
 * the file is a child profile, as in the Apple TV app.
 * @param {string} name
 * @param {any} file
 */
export function readProfileFile(name, file) {
  const pin = file?.pin
  return {
    name,
    kind: file?.kind === 'adult' ? 'adult' : 'child',
    avatar: typeof file?.avatar === 'string' && file.avatar.trim() !== '' ? file.avatar.trim() : null,
    pin: pin && typeof pin.salt === 'string' && typeof pin.hash === 'string' ? { salt: pin.salt, hash: pin.hash } : null,
  }
}

/**
 * Checks a PIN against the salted SHA-256 hash the Apple TV app saves.
 * @param {string} pin
 * @param {{ salt: string, hash: string }} stored
 */
export async function verifyPin(pin, stored) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(stored.salt + pin))
  const hex = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, '0')).join('')
  return hex === stored.hash.toLowerCase()
}

/**
 * @param {any} file
 * @returns {{ subscriptions: any[], history: any[], favorites: string[], favoriteVideos: any[], rest: object }}
 */
export function readLibraryFile(file) {
  const list = value => Array.isArray(value) ? value : []
  const { subscriptions, history, favorites, favoriteVideos, ...rest } = file && typeof file === 'object' ? file : {}
  return {
    subscriptions: list(subscriptions).filter(channel => typeof channel?.id === 'string' && typeof channel.name === 'string'),
    history: list(history).filter(entry => typeof entry?.video?.id === 'string' && parseDate(entry.watchedAt) !== null),
    favorites: list(favorites).filter(id => typeof id === 'string'),
    favoriteVideos: list(favoriteVideos).filter(video => typeof video?.id === 'string'),
    rest,
  }
}

/**
 * A library file as the Apple TV app writes it: sorted keys and two-space indentation.
 * @param {object} library
 */
export function writeLibraryFile(library) {
  return JSON.stringify(sortKeys({ version: 1, ...library }), null, 2) + '\n'
}

/** @param {any} value */
function sortKeys(value) {
  if (Array.isArray(value)) return value.map(sortKeys)
  if (value === null || typeof value !== 'object') return value
  return Object.fromEntries(Object.keys(value).sort().map(key => [key, sortKeys(value[key])]))
}

/**
 * A channel on network storage as one of this app's subscriptions.
 * @param {{ id: string, name: string, thumbnail?: string }} channel
 */
export function toAppChannel(channel) {
  return { id: channel.id, name: channel.name, thumbnail: typeof channel.thumbnail === 'string' ? channel.thumbnail : '' }
}

/**
 * One of this app's subscriptions as a channel on network storage. A channel
 * the storage already has keeps its details there.
 * @param {{ id: string, name?: string, thumbnail?: string }} channel
 * @param {Map<string, any>} remoteById
 */
export function toStorageChannel(channel, remoteById) {
  const known = remoteById.get(channel.id)
  if (known) return known
  const result = { id: channel.id, name: channel.name || channel.id }
  if (typeof channel.thumbnail === 'string' && /^https?:\/\//.test(channel.thumbnail)) result.thumbnail = channel.thumbnail
  return result
}

/**
 * Applies the IDs added and removed here since `base` to the storage's list,
 * like the Apple TV app's three-way merge. Without a base (never synced),
 * nothing is known to be removed, so both lists are combined.
 * @param {string[]} local
 * @param {string[] | null} base
 * @param {string[] | null} remote
 */
export function mergeIds(local, base, remote) {
  if (remote === null) return [...local]
  const localIds = new Set(local)
  const baseIds = new Set(base ?? [])
  const removed = base === null ? new Set() : new Set([...baseIds].filter(id => !localIds.has(id)))
  const remoteIds = new Set(remote)
  const added = local.filter(id => (base === null || !baseIds.has(id)) && !remoteIds.has(id))
  return [...remote.filter(id => !removed.has(id)), ...added]
}

/**
 * A history entry on network storage as a record of this app's history.
 * @param {any} entry
 */
export function toAppHistoryRecord(entry) {
  const video = entry.video
  const published = parseDate(video.published)
  /** @type {Record<string, any>} */
  const record = {
    videoId: video.id,
    title: typeof video.title === 'string' ? video.title : '',
    author: typeof video.channelName === 'string' ? video.channelName : '',
    authorId: typeof video.channelId === 'string' ? video.channelId : '',
    lengthSeconds: Number.isFinite(video.duration) ? Math.round(video.duration) : 0,
    watchProgress: Number.isFinite(entry.position) ? Math.max(0, entry.position) : 0,
    timeWatched: parseDate(entry.watchedAt),
    isWatched: true,
    type: 'video',
  }
  if (published !== null) record.published = published
  if (typeof video.viewCountText === 'string') record.viewCountText = video.viewCountText
  if (video.isLive === true) record.liveNow = true
  if (video.isShort === true) record.isShort = true
  return record
}

/**
 * A record of this app's history as an entry on network storage. A video the
 * storage already has keeps its details there.
 * @param {any} record
 * @param {Map<string, any>} remoteVideos
 */
export function toStorageHistoryEntry(record, remoteVideos) {
  const known = remoteVideos.get(record.videoId)
  /** @type {Record<string, any>} */
  const video = known ? { ...known } : { id: record.videoId, title: record.title || record.videoId, isLive: false }
  if (!known) {
    if (record.author) video.channelName = record.author
    if (record.authorId) video.channelId = record.authorId
    if (Number.isFinite(record.lengthSeconds) && record.lengthSeconds > 0) video.duration = record.lengthSeconds
    if (Number.isFinite(record.published)) video.published = formatDate(record.published)
    video.isLive = record.liveNow === true || record.isLive === true
    if (record.isShort === true || record.type === 'short') video.isShort = true
  }
  if (typeof video.isLive !== 'boolean') video.isLive = false
  return {
    video,
    position: Number.isFinite(record.watchProgress) ? record.watchProgress : 0,
    watchedAt: formatDate(record.timeWatched),
  }
}

/**
 * Keeps each video's latest entry, newest first, up to the Apple TV app's limit.
 * @param {any[]} first
 * @param {any[]} second
 */
export function mergeHistory(first, second) {
  /** @param {any} entry */
  const time = entry => parseDate(entry.watchedAt) ?? 0
  /** @type {Map<string, any>} */
  const latest = new Map()
  for (const entry of [...first, ...second]) {
    const existing = latest.get(entry.video.id)
    if (existing && time(existing) >= time(entry)) continue
    latest.set(entry.video.id, entry)
  }
  return [...latest.values()]
    .sort((a, b) => {
      const difference = time(b) - time(a)
      return difference !== 0 ? difference : (a.video.id < b.video.id ? -1 : a.video.id > b.video.id ? 1 : 0)
    })
    .slice(0, HISTORY_LIMIT)
}
