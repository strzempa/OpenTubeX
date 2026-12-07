<template>
  <FtCard class="card">
    <h2 class="pageTitle">
      <FtIcon
        :icon="['fas', 'magnifying-glass']"
        class="headingIcon"
      />
      {{ query }}
    </h2>
    <p class="scope">
      <FtIcon :icon="['fas', 'shield-halved']" />
      {{ text.scope }}
    </p>
    <FtLoader v-if="isLoading" />
    <FtStatusMessage
      v-else-if="results.length === 0"
      tone="neutral"
      :icon="['fas', 'magnifying-glass']"
      :message="text.empty"
    />
    <FtElementList
      v-else
      :data="results"
      :use-channels-hidden-preference="false"
    />
  </FtCard>
</template>

<script setup>
import { FtIcon } from '@opentubex/icons'
import { computed, onBeforeUnmount, ref, shallowRef, watch } from 'vue'
import { useRoute } from 'vue-router'

import FtCard from '../../components/ft-card/ft-card.vue'
import FtElementList from '../../components/FtElementList/FtElementList.vue'
import FtLoader from '../../components/FtLoader/FtLoader.vue'
import FtStatusMessage from '../../components/FtStatusMessage/FtStatusMessage.vue'

import store from '../../store'
import { isPolish } from '../../helpers/householdProfiles'
import { searchSubscribedChannels } from '../../helpers/householdProfiles/childSearch'
import { useTabTitle } from '../../tabs/TabContext'

const route = useRoute()
const text = isPolish()
  ? { scope: 'Szukam tylko w kanałach tego profilu', empty: 'Nic nie znaleziono w kanałach tego profilu' }
  : { scope: 'Searching only this profile\'s channels', empty: 'Nothing found in this profile\'s channels' }
const setTabTitle = useTabTitle()

const query = computed(() => String(route.params.query ?? '').trim())
const isLoading = ref(false)
/** @type {import('vue').ShallowRef<object[]>} */
const results = shallowRef([])
/** @type {AbortController | null} */
let controller = null

async function search(text) {
  controller?.abort()
  if (text === '') {
    results.value = []
    return
  }
  const current = new AbortController()
  controller = current
  isLoading.value = true
  setTabTitle?.(text)
  try {
    const found = await searchSubscribedChannels(text, store.getters.getActiveProfile.subscriptions, knownVideos(), current.signal)
    if (current.signal.aborted) return
    // Children see no Shorts, as in the rest of their profile.
    results.value = [...found.channels, ...found.videos.filter(video => video.isShort !== true)]
  } finally {
    if (controller === current) isLoading.value = false
  }
}

/** The feed's videos, newest first, then the profile's history */
function knownVideos() {
  const cache = store.getters.getVideoCache
  const feed = Object.values(cache).flatMap(entry => entry?.videos ?? [])
    .sort((first, second) => (second.published ?? 0) - (first.published ?? 0))
  return [...feed, ...store.getters.getHistoryCacheSorted]
}

// A restored tab opens before the profile and the feed's cache are ready.
watch(
  [query, () => store.getters.getActiveProfile._id, () => store.getters.getSubscriptionCacheReady],
  ([text]) => search(text),
  { immediate: true }
)
onBeforeUnmount(() => controller?.abort())
</script>

<style scoped>
.card {
  box-sizing: border-box;
  inline-size: 100%;
  max-inline-size: 92dvi;
  margin-block: 0 60px;
  margin-inline: auto;
}

.headingIcon {
  color: var(--primary-color);
}

.scope {
  color: var(--tertiary-text-color);
  margin-block: 0 24px;
}
</style>
