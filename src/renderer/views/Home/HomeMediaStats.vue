<template>
  <FtInlineMetadata
    v-if="viewCountLabel || publishedLabel"
    class="homeMediaStats"
  >
    <span v-if="viewCountLabel">{{ viewCountLabel }}</span>
    <span v-if="publishedLabel">{{ publishedLabel }}</span>
  </FtInlineMetadata>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'

import FtInlineMetadata from '../../components/FtInlineMetadata/FtInlineMetadata.vue'

import store from '../../store/index'
import { formatNumber, getRelativeTimeFromDate } from '../../helpers/utils'

// The compact cards round exact counts too, so the line fits beside the time.
const COMPACT_COUNT = Object.freeze({ notation: 'compact', maximumSignificantDigits: 3 })

const props = defineProps({
  /** A video from history, the subscription feed or recommendations */
  video: {
    type: Object,
    required: true,
  },
})

const { t } = useI18n()

const viewCountLabel = computed(() => {
  const viewCount = props.video.viewCount
  if (store.getters.getHideVideoViews || viewCount == null || viewCount === '') return ''
  const count = Number(viewCount)
  if (!Number.isFinite(count) || props.video.isUpcoming === true) return ''
  const shorten = store.getters.getShortenViewCounts && count >= 1000
  return t('Global.Counts.View Count', { count: formatNumber(count, shorten ? COMPACT_COUNT : undefined) }, count)
})

const publishedLabel = computed(() => {
  const { published, publishedText } = props.video
  const timestamp = typeof published === 'number' ? published : Date.parse(published ?? '')
  // Scheduled premieres would read as "in 3 hours", which the cards don't announce.
  if (timestamp > 0 && timestamp <= Date.now()) return getRelativeTimeFromDate(timestamp, false)
  return typeof publishedText === 'string' ? publishedText : ''
})
</script>

<style scoped>
.homeMediaStats {
  overflow: hidden;
  color: var(--tertiary-text-color);
  font-size: 0.8rem;
  white-space: nowrap;
  flex-wrap: nowrap;
}

.homeMediaStats > span {
  overflow: hidden;
  text-overflow: ellipsis;
}
</style>
