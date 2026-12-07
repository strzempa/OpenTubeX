import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import test from 'node:test'

import {
  appProfileId, formatDate, isHouseholdProfileId, mergeHistory, mergeIds, readLibraryFile, readProfileFile,
  toAppHistoryRecord, toStorageChannel, toStorageHistoryEntry, verifyPin, writeLibraryFile,
} from '../../src/renderer/helpers/householdProfiles/libraryFile.js'

const entry = (id, watchedAt, extra = {}) => ({
  video: { id, title: `Video ${id}`, channelId: 'UC1', channelName: 'Channel', duration: 600, isLive: false, published: '2026-12-05T08:00:00Z' },
  position: 30,
  watchedAt,
  ...extra,
})

test('household profiles get IDs of their own', () => {
  assert.equal(appProfileId('Mia'), 'household-Mia')
  assert.equal(isHouseholdProfileId('household-Mia'), true)
  assert.equal(isHouseholdProfileId('allChannels'), false)
})

test('dates are written as the Apple TV app decodes them, without fractions of a second', () => {
  assert.equal(formatDate(Date.UTC(2026, 11, 6, 18, 26, 53, 512)), '2026-12-06T18:26:53Z')
})

test('a folder without profile.json is a child profile, as on the Apple TV', () => {
  assert.deepEqual(readProfileFile('Mia', null), { name: 'Mia', kind: 'child', avatar: null, pin: null })
  assert.deepEqual(readProfileFile('Dom', { kind: 'adult', avatar: '🏠', pin: { salt: 's', hash: 'h' } }),
    { name: 'Dom', kind: 'adult', avatar: '🏠', pin: { salt: 's', hash: 'h' } })
})

test('PINs are checked against the salted SHA-256 hash the Apple TV app saves', async () => {
  const salt = 'C7A1D0F2-1111-2222-3333-444455556666'
  const hash = createHash('sha256').update(salt + '1234').digest('hex')
  assert.equal(await verifyPin('1234', { salt, hash }), true)
  assert.equal(await verifyPin('4321', { salt, hash }), false)
})

test('the three-way merge keeps changes from both sides', () => {
  // Added here: d. Removed here: b. Added on the Apple TV: e. Removed there: c.
  assert.deepEqual(mergeIds(['a', 'c', 'd'], ['a', 'b', 'c'], ['a', 'b', 'e']), ['a', 'e', 'd'])
  // Never synced: nothing is known to be removed.
  assert.deepEqual(mergeIds(['a', 'x'], null, ['a', 'b']), ['a', 'b', 'x'])
  // No file yet: this device's list becomes the file.
  assert.deepEqual(mergeIds(['a'], null, null), ['a'])
})

test('history keeps the latest entry of each video, newest first', () => {
  const merged = mergeHistory(
    [entry('a', '2026-12-06T10:00:00Z', { position: 90 }), entry('b', '2026-12-01T10:00:00Z')],
    [entry('a', '2026-12-05T10:00:00Z'), entry('c', '2026-12-04T10:00:00Z')],
  )
  assert.deepEqual(merged.map(item => [item.video.id, item.position]), [['a', 90], ['c', 30], ['b', 30]])
})

test('history entries convert both ways and keep the details the storage has', () => {
  const remote = entry('abc', '2026-12-06T18:26:53Z', { position: 154.39 })
  const record = toAppHistoryRecord(remote)
  assert.equal(record.videoId, 'abc')
  assert.equal(record.authorId, 'UC1')
  assert.equal(record.timeWatched, Date.UTC(2026, 11, 6, 18, 26, 53))
  assert.equal(record.watchProgress, 154.39)

  const back = toStorageHistoryEntry({ ...record, watchProgress: 200 }, new Map([['abc', remote.video]]))
  assert.deepEqual(back, { video: remote.video, position: 200, watchedAt: '2026-12-06T18:26:53Z' })

  const fresh = toStorageHistoryEntry({ videoId: 'new', title: 'New', author: 'A', authorId: 'UC2', lengthSeconds: 61, timeWatched: 0, watchProgress: 5 }, new Map())
  assert.deepEqual(fresh.video, { id: 'new', title: 'New', channelName: 'A', channelId: 'UC2', duration: 61, isLive: false })
})

test('channels the storage already has keep its details', () => {
  const known = { id: 'UC1', name: 'Known', thumbnail: 'https://yt3.googleusercontent.com/x' }
  assert.equal(toStorageChannel({ id: 'UC1', name: 'Renamed here' }, new Map([['UC1', known]])), known)
  assert.deepEqual(toStorageChannel({ id: 'UC2', name: 'New', thumbnail: '' }, new Map()), { id: 'UC2', name: 'New' })
})

test('library files keep fields this app does not use and are written with sorted keys', () => {
  const library = readLibraryFile({ version: 1, subscriptions: [{ id: 'UC1', name: 'A' }, { bad: true }], history: [], favorites: ['UC1'], extra: 'kept' })
  assert.deepEqual(library.subscriptions, [{ id: 'UC1', name: 'A' }])
  assert.deepEqual(library.rest, { version: 1, extra: 'kept' })
  const text = writeLibraryFile({ ...library.rest, subscriptions: library.subscriptions, history: [], favorites: library.favorites, favoriteVideos: [] })
  assert.deepEqual(Object.keys(JSON.parse(text)), ['extra', 'favoriteVideos', 'favorites', 'history', 'subscriptions', 'version'])
})
