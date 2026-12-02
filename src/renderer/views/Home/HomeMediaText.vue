<template>
  <strong
    dir="auto"
    :title="shownTitle"
  >{{ shownTitle }}</strong>
  <span dir="auto">{{ shownAuthor }}</span>
</template>

<script setup>
import { computed, ref, watch } from 'vue'

import store from '../../store/index'
import { getCachedOembedInfo, getOembedInfo } from '../../helpers/utils.js'
import { showsOriginalText } from '../../helpers/original-text.js'
import { isOriginalTitleOutdated, noteOriginalTitleShown, reportOriginalTitle } from '../../helpers/originalFeedTitles.js'
import { isCollaborativeVideoAuthor } from '../../helpers/video-collaborators'
import { useIncognitoTab } from '../../tabs/TabContext'

const props = defineProps({
  videoId: {
    type: String,
    default: null,
  },
  /** The title YouTube gave the list, which it may have translated */
  title: {
    type: String,
    default: '',
  },
  author: {
    type: String,
    default: '',
  },
  hasCollaborators: {
    type: Boolean,
    default: null,
  },
})

const isIncognitoTab = useIncognitoTab()

const originalTitle = ref(null)
const originalAuthor = ref(null)
const prefersOriginalText = computed(() => store.getters.getAvoidTranslation === 'entire_app')

const shownTitle = computed(() => originalTitle.value ?? props.title)
const shownAuthor = computed(() => props.author ? originalAuthor.value ?? props.author : props.author)

// Like the other video lists, Home cards show the creator's own title and channel
// name instead of YouTube's translation when the user prefers untranslated text.
watch([() => props.videoId, () => props.title, prefersOriginalText], ([videoId, feedTitle, prefersOriginal], _previous, onCleanup) => {
  originalTitle.value = null
  originalAuthor.value = null
  if (!prefersOriginal || !videoId) return

  let active = true
  onCleanup(() => { active = false })
  const apply = (info, { current = true } = {}) => {
    if (!active || info == null) return
    // oEmbed names only the uploader, so a collaboration keeps its byline.
    if (info.author && !(props.hasCollaborators ?? isCollaborativeVideoAuthor(props.author))) {
      originalAuthor.value = info.author
    }
    const showsOriginal = showsOriginalText(info.title, feedTitle)
    if (showsOriginal instanceof Promise) {
      showsOriginal.then((shows) => {
        if (active && shows) originalTitle.value = info.title
      })
    } else if (showsOriginal) {
      originalTitle.value = info.title
    }
    if (current && feedTitle) {
      noteOriginalTitleShown(info, feedTitle)
      if (store.getters.getEnableVideoMetadataCache && !isIncognitoTab.value) {
        reportOriginalTitle(videoId, feedTitle, info.title, info.fetchedAt)
      }
    }
  }

  const cachedInfo = getCachedOembedInfo(videoId)
  if (cachedInfo !== null && (!feedTitle || !isOriginalTitleOutdated(cachedInfo, feedTitle))) {
    apply(cachedInfo)
  } else {
    // A cached original may predate a rename, so it is looked up again.
    getOembedInfo(videoId, { refresh: cachedInfo !== null }).then((info) => {
      // If that fails, the cached one is still closer to the creator's title than the translation.
      if (info === null) apply(cachedInfo, { current: false })
      else apply(info)
    })
  }
}, { immediate: true })
</script>
