import { getLocalChannel, parseLocalListVideo } from '../api/local'
import { parseInRequestLanguage } from '../youtube-text'

/** Channels searched at once, as in the Apple TV app */
const CONCURRENT_CHANNEL_SEARCHES = 6
/** Matches kept per channel, so one channel doesn't bury the others */
const RESULTS_PER_CHANNEL = 12

/**
 * @param {string} text
 * @returns {string}
 */
function fold(text) {
  return text.normalize('NFD').replaceAll(/\p{Diacritic}/gu, '').toLocaleLowerCase()
}

/**
 * Searches only the given channels, like the Apple TV app does for children:
 * channel names match locally, and each channel's uploads are searched on YouTube.
 * @param {string} query
 * Many channels no longer offer a search on YouTube, so titles of the videos
 * already loaded for the feed and the history match first.
 * @param {{ id: string, name: string, thumbnail?: string }[]} channels
 * @param {{ videoId: string, title?: string, authorId?: string }[]} knownVideos
 * @param {AbortSignal} signal
 * @returns {Promise<{ channels: object[], videos: object[] }>}
 */
export async function searchSubscribedChannels(query, channels, knownVideos, signal) {
  const needle = fold(query.trim())
  const channelIds = new Set(channels.map(channel => channel.id))
  const words = needle.split(/\s+/).filter(word => word !== '')
  const knownMatches = knownVideos.filter(video => channelIds.has(video.authorId ?? '') &&
    words.every(word => fold(video.title ?? '').includes(word)))
  const matchingChannels = channels
    .filter(channel => fold(channel.name ?? '').includes(needle))
    .map(channel => ({ type: 'channel', dataSource: 'local', id: channel.id, name: channel.name, thumbnail: channel.thumbnail }))

  /** @type {Map<string, object[]>} */
  const results = new Map()
  let next = 0
  async function worker() {
    while (next < channels.length && !signal.aborted) {
      const channel = channels[next++]
      try {
        results.set(channel.id, await searchChannel(channel, query, signal))
      } catch (error) {
        if (!signal.aborted) console.error(`Household profiles: searching ${channel.id} failed`, error)
      }
    }
  }
  await Promise.all(Array.from({ length: Math.min(CONCURRENT_CHANNEL_SEARCHES, channels.length) }, worker))

  // Interleave channels so one channel's many matches don't bury the others.
  const lists = channels.map(channel => results.get(channel.id) ?? []).filter(list => list.length > 0)
  const longest = Math.max(0, ...lists.map(list => list.length))
  const seen = new Set()
  const videos = []
  for (const video of knownMatches) {
    if (!seen.has(video.videoId)) {
      seen.add(video.videoId)
      videos.push(video)
    }
  }
  for (let index = 0; index < longest; index++) {
    for (const list of lists) {
      const video = list[index]
      if (video && !seen.has(video.videoId)) {
        seen.add(video.videoId)
        videos.push(video)
      }
    }
  }
  return { channels: matchingChannels, videos }
}

/**
 * @param {{ id: string, name: string }} channel
 * @param {string} query
 * @param {AbortSignal} signal
 */
async function searchChannel(channel, query, signal) {
  const instance = await getLocalChannel(channel.id, signal)
  if (signal.aborted || !instance?.has_search) return []
  const result = await instance.search(query)
  const contents = result.current_tab?.content?.contents ?? []
  return parseInRequestLanguage(result, () => contents
    .filter(node => node.type === 'ItemSection')
    .flatMap(section => section.contents)
    .filter(item => item.type === 'Video')
    .map(item => parseLocalListVideo(item))
    .filter(video => video != null)
    .slice(0, RESULTS_PER_CHANNEL)
    // Results of a channel search belong to that channel.
    .map(video => ({ ...video, author: video.author || channel.name, authorId: channel.id })))
}
