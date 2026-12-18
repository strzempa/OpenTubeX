<template>
  <span
    v-if="label"
    class="homeMediaDuration"
    :class="{ live: isLive }"
  >{{ label }}</span>
</template>

<script setup>
import { computed } from 'vue'
import { useI18n } from 'vue-i18n'

import { formatDurationAsTimestamp } from '../../helpers/utils'

const props = defineProps({
  /** A video from history, the subscription feed, recommendations or the watch queue */
  video: {
    type: Object,
    required: true,
  },
})

const { t } = useI18n()

const isLive = computed(() => props.video.liveNow === true || props.video.isLive === true)

// Lists give the length in seconds, or as text ("12:34") where they had only that. Feeds without it (RSS)
// and upcoming premieres show nothing.
const label = computed(() => {
  if (isLive.value) return t('Video.Live')
  if (props.video.isUpcoming === true || props.video.premiereDate) return ''
  const { lengthSeconds } = props.video
  if (typeof lengthSeconds === 'string' && /^\d+(:\d{2})+$/.test(lengthSeconds)) return lengthSeconds
  const seconds = Number(lengthSeconds)
  if (lengthSeconds === '' || lengthSeconds == null || !Number.isFinite(seconds) || seconds <= 0) return ''
  return formatDurationAsTimestamp(seconds)
})
</script>

<style scoped>
.homeMediaDuration {
  position: absolute;
  inset-block-end: 6px;
  inset-inline-end: 4px;
  padding-block: 1px;
  padding-inline: 4px;
  border-radius: var(--shape-corner-small);
  background-color: var(--thumbnail-badge-bg-color);
  backdrop-filter: var(--thumbnail-badge-blur);
  color: var(--primary-text-color);
  font-size: 12px;
  font-variant-numeric: tabular-nums;
  line-height: 1.3;
  pointer-events: none;
}

/* The same red as the live badge on list videos */
.homeMediaDuration.live {
  background-color: #f22;
  color: #fff;
}
</style>
