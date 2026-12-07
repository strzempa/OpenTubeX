<template>
  <SubscriptionsTabUi
    ref="tabUi"
    :is-loading="isLoading"
    :video-list="shownVideoList"
    :attempted-fetch="attemptedFetch"
    refresh-tab="videos"
    @refresh="loadVideosForSubscriptionsFromRemote"
  >
    <template
      v-if="favoriteVideos.length > 0"
      #before-list
    >
      <h3 class="feedSection">
        <FtIcon :icon="['fas', 'heart-filled']" />
        {{ sectionTitles.favorites }}
      </h3>
      <FtElementList
        :data="favoriteVideos"
        subscription-feed-type="videos"
        :use-channels-hidden-preference="false"
      />
      <h3 class="feedSection">
        {{ sectionTitles.all }}
      </h3>
    </template>
  </SubscriptionsTabUi>
</template>

<script setup>
import {
  computed,
  onActivated,
  onBeforeUnmount,
  onDeactivated,
  onMounted,
  ref,
  shallowRef,
  toRaw,
  useTemplateRef,
  watch
} from 'vue'
import { useI18n } from 'vue-i18n'

import { FtIcon } from '@opentubex/icons'

import SubscriptionsTabUi from './SubscriptionsTabUi/SubscriptionsTabUi.vue'
import FtElementList from './FtElementList/FtElementList.vue'

import store from '../store/index'

import { useKeepAliveEffectScope } from '../composables/useKeepAliveEffectScope'
import { useRelativeTimeClock } from '../composables/useRelativeTimeClock'
import { useSubscriptionChannelUpdates } from '../composables/useSubscriptionChannelUpdates'
import { getUpcomingPremiereTimestamp } from '../helpers/subscription-entries'
import { getCachedRelativeTimeFormat, getRelativeTimeFromDate } from '../helpers/utils'
import { formatShortDateTime } from '../helpers/dateFormat'
import { refreshSubscriptionFeed } from '../helpers/subscriptionFeedRefresh'
import {
  getSubscriptionsForFeed,
  MAX_INCREMENTAL_SUBSCRIPTION_FEED_ENTRIES
} from '../helpers/subscription-channels'
import { useTabContext } from '../tabs/TabContext'
import { household, isPolish } from '../helpers/householdProfiles'

const { locale, t } = useI18n()
const { isTabPresented } = useTabContext()
const tabUi = useTemplateRef('tabUi')
useKeepAliveEffectScope()

const isLoading = ref(true)
const videoList = shallowRef([])
const attemptedFetch = ref(false)

/** How many of the newest videos from favorite channels show above the rest, as in the Apple TV app */
const FAVORITE_VIDEOS = 8

/** The newest videos of the household profile's favorite channels */
const favoriteVideos = computed(() => {
  const favoriteIds = new Set(household.favorites)
  if (favoriteIds.size === 0) return []
  return videoList.value
    .filter(video => favoriteIds.has(video.authorId) && video.isShort !== true && !video.isUpcoming)
    .slice(0, FAVORITE_VIDEOS)
})

const sectionTitles = computed(() => isPolish()
  ? { favorites: 'Ulubione', all: 'Wszystkie subskrypcje' }
  : { favorites: 'Favorites', all: 'All subscriptions' })

/** Everything else, older favorites included */
const shownVideoList = computed(() => {
  if (favoriteVideos.value.length === 0) return videoList.value
  const shown = new Set(favoriteVideos.value.map(video => video.videoId))
  return videoList.value.filter(video => !shown.has(video.videoId))
})
/** @type {import('vue').Ref<number | null>} */
const lastRemoteRefreshSuccessTimestamp = ref(null)
const dateFormat = computed(() => store.getters.getDateFormat)
const timeFormat = computed(() => store.getters.getTimeFormat)
const now = useRelativeTimeClock()
const premiereUpdateNow = ref(Date.now())
const MAX_TIMEOUT_MS = 2 ** 31 - 1
/** @type {ReturnType<typeof setTimeout> | null} */
let premiereUpdateTimer = null

let alreadyLoadedRemotely = false
let remoteRefreshRunning = false

/** @type {import('vue').ComputedRef<boolean>} */
const subscriptionCacheReady = computed(() => store.getters.getSubscriptionCacheReady)

/** @type {import('vue').ComputedRef<boolean>} */
const fetchSubscriptionsAutomatically = computed(() => store.getters.getFetchSubscriptionsAutomatically)

const showScheduledLiveStreamsFirst = computed(() => store.getters.getShowScheduledLiveStreamsFirst)

const activeSubscriptionList = computed(() => (
  getSubscriptionsForFeed(store.getters.getActiveFeedSubscriptions, 'videos')
))

const cacheEntriesForAllActiveProfileChannels = computed(() => {
  const videoCache = store.getters.getVideoCache
  const entries = []

  activeSubscriptionList.value.forEach((channel) => {
    const cacheEntry = videoCache[channel.id]

    if (cacheEntry != null) {
      entries.push(cacheEntry)
    }
  })

  return entries
})

const isLargeCachedFeed = computed(() => {
  let count = 0
  for (const entry of cacheEntriesForAllActiveProfileChannels.value) {
    count += entry.videos?.length ?? 0
    if (count > MAX_INCREMENTAL_SUBSCRIPTION_FEED_ENTRIES) return true
  }
  return false
})

const nextUpcomingPremiereTimestamp = computed(() => {
  if (isTabPresented?.value === false ||
      (store.getters.getSubscriptionFeedRefreshInProgress && isLargeCachedFeed.value)) return null
  // Cache refreshes can introduce a new upcoming premiere while this component
  // remains mounted. Read the timestamp so this scan reruns after each refresh.
  const refreshTimestamp = store.getters.getSubscriptionFeedLastRefreshTimestamp
  const cacheEntries = cacheEntriesForAllActiveProfileChannels.value
  if (!refreshTimestamp && cacheEntries.length === 0) {
    return null
  }

  let nextTimestamp = null

  for (const cacheEntry of cacheEntries) {
    for (const video of toRaw(cacheEntry).videos ?? []) {
      const timestamp = getUpcomingPremiereTimestamp(video)

      if (
        timestamp != null &&
        timestamp > premiereUpdateNow.value &&
        (nextTimestamp == null || timestamp < nextTimestamp)
      ) {
        nextTimestamp = timestamp
      }
    }
  }

  return nextTimestamp
})

watch(nextUpcomingPremiereTimestamp, scheduleNextPremiereUpdate, { immediate: true })

watch(showScheduledLiveStreamsFirst, () => {
  if (subscriptionCacheReady.value) {
    loadVideosFromCacheForAllActiveProfileChannels()
  }
})

function scheduleNextPremiereUpdate(timestamp) {
  if (premiereUpdateTimer !== null) {
    clearTimeout(premiereUpdateTimer)
    premiereUpdateTimer = null
  }

  if (timestamp == null) {
    return
  }

  premiereUpdateTimer = setTimeout(() => {
    premiereUpdateTimer = null
    premiereUpdateNow.value = Date.now()
    loadVideosFromCacheForAllActiveProfileChannels()
    scheduleNextPremiereUpdate(nextUpcomingPremiereTimestamp.value)
  }, Math.min(Math.max(timestamp - Date.now(), 0), MAX_TIMEOUT_MS))
}

function clearPremiereUpdateTimer() {
  if (premiereUpdateTimer !== null) {
    clearTimeout(premiereUpdateTimer)
    premiereUpdateTimer = null
  }
}

onActivated(() => scheduleNextPremiereUpdate(nextUpcomingPremiereTimestamp.value))
onDeactivated(clearPremiereUpdateTimer)
onBeforeUnmount(clearPremiereUpdateTimer)

const videoCacheForAllActiveProfileChannelsPresent = computed(() => {
  // A group can leave no channels for this feed, which has nothing to fetch
  if (activeSubscriptionList.value.length === 0) {
    return true
  }

  if (cacheEntriesForAllActiveProfileChannels.value.length < activeSubscriptionList.value.length) {
    return false
  }

  return cacheEntriesForAllActiveProfileChannels.value.every((cacheEntry) => {
    return cacheEntry.videos != null
  })
})

const lastVideoRefreshTimestamp = computed(() => {
  // Cache is not ready when data is just loaded from remote
  if (lastRemoteRefreshSuccessTimestamp.value) {
    // A later refresh elsewhere, such as an imported closed-app one, completes the feed too
    const timestamp = Math.max(lastRemoteRefreshSuccessTimestamp.value, store.getters.getSubscriptionFeedLastRefreshTimestamp ?? 0)
    return getRelativeTimeFromDate(timestamp, true, true, now.value)
  }

  if (
    !videoCacheForAllActiveProfileChannelsPresent.value ||
     cacheEntriesForAllActiveProfileChannels.value.length === 0
  ) {
    return ''
  }

  // Closed-app refreshes skip unchanged channels, so their cache entries keep
  // the previous fetch time while the completed refresh is newer.
  let latestTimestamp = store.getters.getSubscriptionFeedLastRefreshTimestamp ?? 0
  cacheEntriesForAllActiveProfileChannels.value.forEach((cacheEntry) => {
    const timestamp = cacheEntry.timestamp.getTime()
    // An invalid persisted date compares false instead of hiding valid ones.
    if (timestamp > latestTimestamp) latestTimestamp = timestamp
  })
  if (latestTimestamp === 0) return ''
  return getRelativeTimeFromDate(latestTimestamp, true, true, now.value)
})

const nextVideoAutoRefreshTimestamp = computed(() => {
  const timestamp = store.getters.getSubscriptionFeedNextAutoRefreshTimestamp
  const interval = parseInt(store.getters.getSubscriptionFeedAutoRefreshInterval, 10)

  if (!timestamp || Number.isNaN(interval) || interval <= 0) {
    return ''
  }

  return formatShortDateTime(timestamp, locale.value, dateFormat.value, timeFormat.value)
})

const nextVideoAutoRefreshTooltip = computed(() => {
  const timestamp = store.getters.getSubscriptionFeedNextAutoRefreshTimestamp
  const interval = parseInt(store.getters.getSubscriptionFeedAutoRefreshInterval, 10)

  if (!timestamp || Number.isNaN(interval) || interval <= 0) {
    return ''
  }

  const relativeTime = getRelativeTimeValue(timestamp - now.value)

  return getCachedRelativeTimeFormat(locale.value, 'auto').format(relativeTime.value, relativeTime.unit)
})

const refreshTitle = computed(() => {
  return t('Global.Videos')
})

const hasNewContent = computed(() => tabUi.value?.hasNewContent === true)

/**
 * @param {number} remainingMs
 */
function getRelativeTimeValue(remainingMs) {
  const direction = remainingMs < 0 ? -1 : 1
  const absRemainingSeconds = Math.max(Math.round(Math.abs(remainingMs) / 1000), 0)

  if (absRemainingSeconds < 60) {
    return { value: direction * absRemainingSeconds, unit: 'second' }
  }

  const absRemainingMinutes = Math.round(absRemainingSeconds / 60)
  if (absRemainingMinutes < 60) {
    return { value: direction * absRemainingMinutes, unit: 'minute' }
  }

  return { value: direction * Math.round(absRemainingMinutes / 60), unit: 'hour' }
}

// Watching the channel ids instead of deep watching the subscription list,
// avoids traversing every channel object on unrelated changes
// and firing on channel name/thumbnail updates
watch(() => activeSubscriptionList.value.map((channel) => channel.id).join(','), () => {
  lastRemoteRefreshSuccessTimestamp.value = null
  isLoading.value = true
  loadVideosFromCacheSometimes()
})

watch(
  [
    () => store.getters.getSubscriptionFeedLastRefreshTimestamp,
    () => store.getters.getSubscriptionSeenVideos
  ],
  () => {
    if (subscriptionCacheReady.value) {
      loadVideosFromCacheForAllActiveProfileChannels()
    }
  }
)

if (!subscriptionCacheReady.value) {
  watch(subscriptionCacheReady, () => {
    if (!alreadyLoadedRemotely) {
      loadVideosFromCacheSometimes()
    } else if (!remoteRefreshRunning) {
      // The automatic refresh ended before the cache loaded, for example
      // when the startup load failed and was retried
      loadVideosFromCacheForAllActiveProfileChannels()
    }
  })
}

onMounted(() => {
  loadVideosFromRemoteFirstPerWindowSometimes()
})

function loadVideosFromRemoteFirstPerWindowSometimes() {
  if (
    !fetchSubscriptionsAutomatically.value ||
    // Only auto fetch once per window
    store.getters.getSubscriptionForVideosFirstAutoFetchRun
  ) {
    loadVideosFromCacheSometimes()
    return
  }

  alreadyLoadedRemotely = true
  loadVideosForSubscriptionsFromRemote(true)
  store.commit('setSubscriptionForVideosFirstAutoFetchRun')
}

function loadVideosFromCacheSometimes() {
  // Can only load reliably when cache ready
  if (!subscriptionCacheReady.value) { return }

  // This method is called on view visible
  if (videoCacheForAllActiveProfileChannelsPresent.value) {
    attemptedFetch.value = true
    loadVideosFromCacheForAllActiveProfileChannels()
    return
  }

  if (fetchSubscriptionsAutomatically.value) {
    // `isLoading.value = false` is called inside `loadVideosForSubscriptionsFromRemote` when needed
    loadVideosForSubscriptionsFromRemote(true)
    return
  }

  // Auto fetch disabled, show the cache that is available for the profile
  attemptedFetch.value = false
  loadVideosFromCacheForAllActiveProfileChannels()
}

function loadVideosFromCacheForAllActiveProfileChannels() {
  const feed = store.getters.getSubscriptionVideosFeed
  const now = Date.now()
  const nextPremiere = feed.nextPremiereTimestamp
  if (feed.processedAt > now || (nextPremiere !== null && nextPremiere <= now)) {
    store.commit('invalidateSubscriptionVideosFeed')
  }
  videoList.value = store.getters.getSubscriptionVideosFeed.videos
  isLoading.value = false
}

// Large cached feeds publish refreshed channels in batches because each
// update rebuilds and sorts every cached entry.
useSubscriptionChannelUpdates('videos', () => {
  if (subscriptionCacheReady.value) {
    loadVideosFromCacheForAllActiveProfileChannels()
  }
}, () => isLargeCachedFeed.value)

/**
 * @param {boolean} [automatic] Leaves out channels fetched moments ago
 */
async function loadVideosForSubscriptionsFromRemote(automatic = false) {
  remoteRefreshRunning = true
  const wasShowingCache = !isLoading.value && videoList.value.length > 0
  isLoading.value = true
  attemptedFetch.value = true

  // Show cached entries before fetching if the list is not already rendered.
  if (!wasShowingCache && subscriptionCacheReady.value && cacheEntriesForAllActiveProfileChannels.value.length > 0) {
    loadVideosFromCacheForAllActiveProfileChannels()
  }

  let refreshedVideos = null
  try {
    refreshedVideos = await refreshSubscriptionFeed('videos', {
      t,
      automatic
    })
    if (refreshedVideos !== null) {
      if (isTabPresented?.value !== false) {
        loadVideosFromCacheForAllActiveProfileChannels()
      }
      lastRemoteRefreshSuccessTimestamp.value = store.getters.getSubscriptionFeedLastRefreshTimestamp
    }
  } finally {
    // A refresh that was cancelled, never ran, or failed loads nothing, but a
    // retried cache load waited for it
    if (refreshedVideos === null && subscriptionCacheReady.value) {
      loadVideosFromCacheForAllActiveProfileChannels()
    }
    remoteRefreshRunning = false
    isLoading.value = false
  }
}

defineExpose({
  refresh: loadVideosForSubscriptionsFromRemote,
  isLoading,
  lastRefreshTimestamp: lastVideoRefreshTimestamp,
  nextAutoRefreshTimestamp: nextVideoAutoRefreshTimestamp,
  nextAutoRefreshTooltip: nextVideoAutoRefreshTooltip,
  refreshTitle,
  hasNewContent
})
</script>

<style scoped>
.feedSection {
  display: flex;
  align-items: center;
  gap: 10px;
  margin-block: 8px 12px;
}

.feedSection svg {
  color: var(--primary-color);
}
</style>
