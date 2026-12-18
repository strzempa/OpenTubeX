<template>
  <div
    ref="homePage"
    class="homePage"
    :aria-busy="!activityReady"
  >
    <!-- The page needs its title for screen readers and the window title, but doesn't show it -->
    <h1 class="visuallyHidden">
      {{ t('Home Page.Home') }}
    </h1>
    <FtCard
      v-if="showsCustomizeButton || customizing"
      class="homeIntro"
    >
      <div
        v-if="showsCustomizeButton"
        class="homeHeading"
      >
        <FtButton
          size="extra-small"
          :label="customizing ? t('Home Page.Done') : t('Home Page.Customize')"
          :icon="customizing ? ['fas', 'check'] : ['fas', 'sliders']"
          :background-color="customizing ? 'var(--primary-color)' : 'var(--secondary-card-bg-color)'"
          :text-color="customizing ? 'var(--text-with-main-color)' : 'var(--primary-text-color)'"
          @click="customizing = !customizing"
        />
      </div>

      <section
        v-if="customizing"
        class="sectionCustomizer"
        :aria-label="t('Home Page.Customize')"
      >
        <p>{{ t('Home Page.Customize description') }}</p>
        <ol class="customizerList">
          <li
            v-for="(section, index) in configurableSections"
            :key="section.id"
            class="customizerItem"
            :data-home-section-id="section.id"
            :class="{ dragging: draggedSectionId === section.id }"
            :style="sectionRowStyle(section.id)"
          >
            <span
              class="dragHandle"
              aria-hidden="true"
              @dragstart.prevent
              @pointerdown="startSectionDrag($event, section.id)"
              @pointermove="moveSectionDrag"
              @pointerup="endSectionDrag"
              @pointercancel="cancelSectionDrag"
              @lostpointercapture="cancelSectionDrag"
            >
              <FtIcon :icon="['fas', 'grip']" />
            </span>
            <FtToggleSwitch
              :label="sectionLabel(section.id)"
              :default-value="section.visible"
              compact
              @change="setSectionVisibility(section.id, $event)"
            />
            <div class="reorderButtons">
              <FtIconButton
                :title="t('Home Page.Move section up', { section: sectionLabel(section.id) })"
                :icon="['fas', 'arrow-up']"
                :disabled="index === 0"
                theme="base-no-default"
                @click="moveSection(section.id, -1)"
              />
              <FtIconButton
                :title="t('Home Page.Move section down', { section: sectionLabel(section.id) })"
                :icon="['fas', 'arrow-down']"
                :disabled="index === configurableSections.length - 1"
                theme="base-no-default"
                @click="moveSection(section.id, 1)"
              />
            </div>
          </li>
        </ol>
        <p
          class="reorderStatus"
          role="status"
          aria-live="polite"
          aria-atomic="true"
        >
          {{ reorderStatus }}
        </p>
      </section>
    </FtCard>

    <FtStatusMessage
      v-if="allSectionsHidden || (activityReady && !hasVisibleActivity)"
      card
      class="emptyState"
      tone="neutral"
      :icon="['fas', 'clapperboard']"
      :message="allSectionsHidden ? t('Home Page.All sections hidden') : t('Home Page.Nothing here yet')"
      :description="allSectionsHidden ? t('Home Page.All sections hidden description') : t('Home Page.Empty description')"
    >
      <!-- A remote can't reach the header's search, nor easily the settings. -->
      <template v-if="tvLayout && !allSectionsHidden">
        <FtButton
          v-if="!store.getters.getHideSearchBar"
          :label="t('Search Bar.Search')"
          :icon="['fas', 'magnifying-glass']"
          @click="openSearch"
        />
        <FtButton
          :label="t('Settings.Data Settings.Import Subscriptions')"
          :icon="['fas', 'import']"
          background-color="var(--secondary-card-bg-color)"
          text-color="var(--primary-text-color)"
          @click="openSubscriptionImport"
        />
      </template>
    </FtStatusMessage>

    <template
      v-for="section in renderedSections"
      :key="section.id"
    >
      <FtCard
        v-if="section.id === 'continueWatching'"
        class="homeSection"
        data-home-section="continueWatching"
      >
        <HomeSectionHeading
          :title="sectionLabel(section.id)"
          :icon="['fas', 'clock-rotate-left']"
          to="/history"
        />
        <HomeShelf
          :items="continueWatching"
          :label="sectionLabel(section.id)"
          :item-min-width="MEDIA_CARD_MIN_WIDTH"
        >
          <template #default="{ items }">
            <ul class="mediaGrid">
              <li
                v-for="video in items"
                :key="video.videoId"
                :class="{ removableMedia: !tvLayout }"
                :data-continue-watching-id="video.videoId"
                :data-home-video-id="video.videoId"
              >
                <RouterLink
                  :to="continueWatchingRoute(video)"
                  :data-tab-title="video.title"
                  @click.capture="activateExistingContinueWatchingTab($event, video)"
                >
                  <span class="mediaThumbnail">
                    <FtRetryImage
                      :src="videoThumbnail(video)"
                      sizes="144px"
                      :class="{ blur: blurThumbnails }"
                      width="160"
                      height="90"
                      loading="lazy"
                    />
                    <HomeMediaDuration :video="video" />
                    <span
                      class="watchProgress"
                      :style="{ inlineSize: watchProgressPercent(video) }"
                      aria-hidden="true"
                    />
                  </span>
                  <span class="mediaDetails">
                    <HomeMediaText
                      :video-id="video.videoId"
                      :title="video.title"
                      :author="video.author"
                      :has-collaborators="video.hasCollaborators"
                    />
                    <HomeMediaStats :video="video" />
                  </span>
                </RouterLink>
                <!-- A remote moves between cards with the arrow keys; an extra stop per card would double the presses. -->
                <FtIconButton
                  v-if="!tvLayout"
                  class="removeMediaButton"
                  :title="t('Display Label', { label: t('Home Page.Remove from Continue watching'), value: video.title })"
                  :icon="['fas', 'xmark']"
                  :size="14"
                  :padding="7"
                  theme="base-no-default"
                  @click="hideContinueWatchingVideo(video)"
                />
              </li>
            </ul>
          </template>
        </HomeShelf>
      </FtCard>

      <FtCard
        v-else-if="section.id === 'recommendations'"
        class="homeSection"
        data-home-section="recommendations"
        :aria-busy="recommendationsLoading"
      >
        <div class="sectionHeading">
          <div class="recommendationHeading">
            <HomeSectionHeading
              :title="sectionLabel(section.id)"
              :icon="['fas', 'thumbs-up']"
            />
            <FtTooltip
              v-if="recommendationsEnabled"
              class="recommendationInfo"
              :tooltip="recommendationDescription"
            />
          </div>
          <div
            v-if="recommendationsEnabled"
            class="recommendationHeaderActions"
          >
            <FtIconButton
              v-if="recommendationsHaveHistory"
              :title="t('KeyboardShortcutPrompt.Refresh')"
              :icon="['fas', 'arrows-rotate']"
              :disabled="recommendationsLoading"
              theme="base-no-default"
              @click="refreshRecommendations"
            />
            <HomeRecommendationOptions
              :exploration="recommendationExploration"
              :hide-saved="recommendationHideSaved"
              @update:exploration="setRecommendationExploration"
              @update:hide-saved="setRecommendationHideSaved"
              @reset="resetRecommendations"
              @disable="setRecommendationsEnabled(false)"
            />
          </div>
        </div>
        <div
          v-if="!recommendationsEnabled"
          class="recommendationIntroduction"
        >
          <p>{{ recommendationDescription }}</p>
          <div class="recommendationIntroductionActions">
            <FtButton
              :label="t('Home Page.Enable recommendations')"
              :icon="['fas', 'power-off']"
              @click="setRecommendationsEnabled(true)"
            />
            <FtButton
              :label="t('Home Page.Keep disabled and hide this section')"
              :icon="['fas', 'eye-slash']"
              background-color="var(--secondary-card-bg-color)"
              text-color="var(--primary-text-color)"
              @click="setSectionVisibility('recommendations', false)"
            />
          </div>
        </div>
        <template v-if="recommendationsEnabled">
          <div
            v-if="recommendationsHaveHistory && recommendationTopics.length > 0"
            class="recommendationTopics"
            role="group"
            :aria-label="t('Home Page.Recommendation topics')"
          >
            <button
              v-for="topic in ['', ...recommendationTopics]"
              :key="topic"
              type="button"
              class="recommendationTopic"
              :aria-pressed="selectedRecommendationTopic === topic"
              @click="selectRecommendationTopic(topic)"
            >
              {{ topic || t('Home Page.Mix') }}
            </button>
          </div>
          <FtStatusMessage
            v-if="!recommendationsHaveHistory"
            role="status"
            tone="neutral"
            :icon="['fas', 'clock-rotate-left']"
            :message="t('Home Page.Recommendations need history')"
          />
          <FtLoader v-else-if="recommendationsLoading && recommendations.length === 0" />
          <FtStatusMessage
            v-else-if="recommendations.length === 0 && recommendationsError"
            role="status"
            :message="t('Home Page.Recommendations unavailable')"
          >
            <FtButton
              :label="t('User Playlists.SinglePlaylistView.Retry')"
              :icon="['fas', 'arrows-rotate']"
              variant="filled"
              theme="primary"
              :disabled="recommendationsLoading"
              @click="refreshRecommendations"
            />
          </FtStatusMessage>
          <FtStatusMessage
            v-else-if="recommendations.length === 0"
            role="status"
            tone="neutral"
            :icon="['fas', 'circle-play']"
            :message="t('Home Page.No recommendations')"
          />
          <HomeShelf
            v-else
            :items="recommendations"
            :label="sectionLabel(section.id)"
            :item-min-width="MEDIA_CARD_MIN_WIDTH"
            :rows="LARGE_MEDIA_ROWS"
            :max-columns="LARGE_MEDIA_COLUMNS"
          >
            <template #default="{ items }">
              <ul class="mediaGrid largeMedia">
                <li
                  v-for="video in items"
                  :key="video.videoId"
                  v-observe-visibility="{
                    callback: (visible, entry) => recordRecommendationImpression(video, visible, entry),
                    intersection: { threshold: 0.6 },
                    throttle: 1000,
                    throttleOptions: { leading: false },
                  }"
                  :class="{ removableMedia: !tvLayout }"
                  :data-home-video-id="video.videoId"
                >
                  <RouterLink
                    :to="`/watch/${video.videoId}`"
                    :data-tab-title="video.title"
                    @click="recordRecommendationClick(video, $event)"
                    @auxclick="recordRecommendationClick(video, $event)"
                  >
                    <span class="mediaThumbnail">
                      <FtRetryImage
                        :src="videoThumbnail(video)"
                        sizes="144px"
                        :class="{ blur: blurThumbnails }"
                        width="160"
                        height="90"
                        loading="lazy"
                      />
                      <HomeMediaDuration :video="video" />
                    </span>
                    <span class="mediaDetails">
                      <HomeMediaText
                        :video-id="video.videoId"
                        :title="video.title"
                        :author="video.author"
                        :has-collaborators="video.hasCollaborators"
                      />
                      <HomeMediaStats :video="video" />
                    </span>
                  </RouterLink>
                  <FtIconButton
                    v-if="!tvLayout"
                    class="removeMediaButton"
                    :title="t('Display Label', { label: t('Home Page.Not interested'), value: video.title })"
                    :icon="['fas', 'xmark']"
                    :size="14"
                    :padding="7"
                    theme="base-no-default"
                    @click="dismissRecommendation(video)"
                  />
                </li>
              </ul>
            </template>
          </HomeShelf>
        </template>
      </FtCard>

      <FtCard
        v-else-if="section.id === 'youtubeRecommendations'"
        class="homeSection"
        data-home-section="youtubeRecommendations"
      >
        <div class="sectionHeading">
          <HomeSectionHeading
            :title="sectionLabel(section.id)"
            :icon="['fab', 'youtube']"
          />
          <HomeYouTubeRecommendationOptions />
        </div>
        <HomeYouTubeRecommendations />
      </FtCard>

      <FtCard
        v-else-if="section.id === 'newSinceLastVisit'"
        class="homeSection"
        data-home-section="newSinceLastVisit"
      >
        <HomeSectionHeading
          :title="sectionLabel(section.id)"
          :icon="['fas', 'fire']"
          :to="newSubscriptionFeedRoute"
        />
        <HomeShelf
          :items="newSubscriptionVideos"
          :label="sectionLabel(section.id)"
          :item-min-width="MEDIA_CARD_MIN_WIDTH"
          :rows="LARGE_MEDIA_ROWS"
          :max-columns="LARGE_MEDIA_COLUMNS"
        >
          <template #default="{ items }">
            <ul class="mediaGrid largeMedia">
              <li
                v-for="item in items"
                :key="item.entry.videoId"
                :class="{ removableMedia: !tvLayout }"
                :data-home-video-id="item.entry.videoId"
              >
                <FtBlockedItem
                  :blocked="isBlurredByBlockLists(item.entry, { useChannelsHidden: false })"
                  :reveal-key="item.entry.videoId"
                >
                  <RouterLink
                    :to="`/watch/${item.entry.videoId}`"
                    :data-tab-title="item.entry.title"
                  >
                    <span class="mediaThumbnail">
                      <FtRetryImage
                        :src="videoThumbnail(item.entry)"
                        sizes="144px"
                        :class="{ blur: blurThumbnails }"
                        width="160"
                        height="90"
                        loading="lazy"
                      />
                      <HomeMediaDuration :video="item.entry" />
                    </span>
                    <span class="mediaDetails">
                      <HomeMediaText
                        :video-id="item.entry.videoId"
                        :title="item.entry.title"
                        :author="item.entry.author"
                        :has-collaborators="item.entry.hasCollaborators"
                      />
                      <HomeMediaStats :video="item.entry" />
                    </span>
                  </RouterLink>
                </FtBlockedItem>
                <FtIconButton
                  v-if="!tvLayout"
                  class="removeMediaButton"
                  :title="t('Display Label', { label: t('Home Page.Remove from Home'), value: item.entry.title })"
                  :icon="['fas', 'xmark']"
                  :size="14"
                  :padding="7"
                  theme="base-no-default"
                  @click="hideNewSubscriptionVideo(item.entry)"
                />
              </li>
            </ul>
          </template>
        </HomeShelf>
      </FtCard>

      <FtCard
        v-else-if="section.id === 'watchQueue'"
        class="homeSection"
        data-home-section="watchQueue"
      >
        <HomeSectionHeading
          :title="sectionLabel(section.id)"
          :icon="['fas', 'bars-progress']"
        />
        <HomeShelf
          :items="watchQueue"
          :label="sectionLabel(section.id)"
        >
          <template #default="{ items }">
            <ul class="mediaGrid">
              <li
                v-for="video in items"
                :key="video.queueItemId"
              >
                <RouterLink
                  :to="video.route ?? `/watch/${video.videoId}`"
                  :data-tab-title="video.title"
                  @click="playQueuedVideo(video, $event)"
                >
                  <span class="mediaThumbnail">
                    <FtRetryImage
                      :src="videoThumbnail(video)"
                      sizes="144px"
                      :class="{ blur: blurThumbnails }"
                      width="160"
                      height="90"
                      loading="lazy"
                    />
                    <HomeMediaDuration :video="video" />
                  </span>
                  <span class="mediaDetails">
                    <HomeMediaText
                      :video-id="video.videoId"
                      :title="video.title"
                      :author="video.author"
                      :has-collaborators="video.hasCollaborators"
                    />
                  </span>
                </RouterLink>
              </li>
            </ul>
          </template>
        </HomeShelf>
      </FtCard>

      <FtCard
        v-else-if="section.id === 'playlists'"
        class="homeSection"
        data-home-section="playlists"
      >
        <HomeSectionHeading
          :title="sectionLabel(section.id)"
          :icon="['far', 'bookmark']"
          to="/userplaylists"
        />
        <HomeShelf
          :items="recentPlaylists"
          :label="sectionLabel(section.id)"
        >
          <template #default="{ items }">
            <ul class="mediaGrid">
              <li
                v-for="playlist in items"
                :key="playlist._id"
              >
                <RouterLink
                  :to="{ path: `/playlist/${playlist._id}`, query: { playlistType: 'user' } }"
                  :data-tab-title="playlist.playlistName"
                >
                  <span class="mediaThumbnail playlistThumbnail">
                    <FtRetryImage
                      :src="playlistThumbnail(playlist)"
                      sizes="144px"
                      :class="{ blur: blurThumbnails }"
                      width="160"
                      height="90"
                      loading="lazy"
                    />
                    <span class="playlistCount">
                      {{ playlist.videos.length }}
                      <FtIcon :icon="['fas', 'list']" />
                    </span>
                  </span>
                  <span class="mediaDetails">
                    <strong
                      dir="auto"
                      :title="playlist.playlistName"
                    >{{ playlist.playlistName }}</strong>
                    <span>{{ t('Global.Counts.Video Count', { count: playlist.videos.length }, playlist.videos.length) }}</span>
                  </span>
                </RouterLink>
              </li>
            </ul>
          </template>
        </HomeShelf>
      </FtCard>

      <FtCard
        v-else-if="section.id === 'recentDownloads'"
        class="homeSection"
        data-home-section="recentDownloads"
      >
        <HomeSectionHeading
          :title="sectionLabel(section.id)"
          :icon="['fas', 'download']"
          view-all-button
          @view-all="openDownloads"
        />
        <HomeShelf
          :items="recentDownloadEntries"
          :label="sectionLabel(section.id)"
          :item-min-width="320"
          :item-gap="10"
        >
          <template #default="{ items }">
            <ul class="activityList">
              <li
                v-for="{ download, route } in items"
                :key="download.id"
                class="recentDownloadItem"
              >
                <component
                  :is="route ? RouterLink : 'button'"
                  class="activityLink"
                  v-bind="route ? { to: route, 'data-tab-title': download.title } : { type: 'button', onClick: openDownloads }"
                >
                  <span class="activityIcon">
                    <FtIcon :icon="['fas', 'download']" />
                  </span>
                  <span class="activityDetails">
                    <strong dir="auto">{{ download.title }}</strong>
                    <span>{{ downloadStatus(download) }}</span>
                  </span>
                </component>
              </li>
            </ul>
          </template>
        </HomeShelf>
      </FtCard>

      <FtCard
        v-else-if="section.id === 'reminders'"
        class="homeSection"
        data-home-section="reminders"
      >
        <HomeSectionHeading
          :title="sectionLabel(section.id)"
          :icon="['fas', 'clock']"
        />
        <HomeShelf
          :items="reminders"
          :label="sectionLabel(section.id)"
          :item-min-width="320"
          :item-gap="10"
        >
          <template #default="{ items }">
            <ul class="activityList">
              <li
                v-for="reminder in items"
                :key="reminder.videoId"
              >
                <span class="activityIcon">
                  <FtIcon :icon="['fas', 'clock']" />
                </span>
                <RouterLink
                  class="activityDetails reminderLink"
                  :to="`/watch/${reminder.videoId}`"
                >
                  <strong dir="auto">{{ reminder.notificationBody }}</strong>
                  <span>{{ formatReminderTime(reminder.startTimestamp) }}</span>
                </RouterLink>
              </li>
            </ul>
          </template>
        </HomeShelf>
      </FtCard>

      <FtCard
        v-else-if="section.id === 'watchStats'"
        class="homeSection"
        data-home-section="watchStats"
      >
        <HomeSectionHeading
          :title="sectionLabel(section.id)"
          :icon="['fas', 'chart-line']"
          to="/stats"
        />
        <div
          class="statsSummary"
          :aria-label="t('Stats.Watch time summary')"
        >
          <div>
            <span>{{ t('Stats.Today') }}</span>
            <strong>{{ formatDuration(todayWatchSeconds) }}</strong>
          </div>
          <div>
            <span>{{ t('Stats.This week') }}</span>
            <strong>{{ formatDuration(currentWeekWatchSeconds) }}</strong>
          </div>
        </div>
      </FtCard>
    </template>
  </div>
</template>

<script setup>
import { FtIcon } from '@opentubex/icons'
import { computed, nextTick, onActivated, onBeforeUnmount, onDeactivated, onMounted, ref, useTemplateRef, watch } from 'vue'
import { ObserveVisibility as vObserveVisibility } from 'vue-observe-visibility'
import { useI18n } from 'vue-i18n'
import { RouterLink } from 'vue-router'

import FtBlockedItem from '../../components/FtBlockedItem/FtBlockedItem.vue'
import { clampOverlayScrollTop } from '../../helpers/overlayScrollbars'
import FtButton from '../../components/FtButton/FtButton.vue'
import FtStatusMessage from '../../components/FtStatusMessage/FtStatusMessage.vue'
import FtCard from '../../components/ft-card/ft-card.vue'
import FtIconButton from '../../components/FtIconButton/FtIconButton.vue'
import FtLoader from '../../components/FtLoader/FtLoader.vue'
import FtRetryImage from '../../components/FtRetryImage.vue'
import FtTooltip from '../../components/FtTooltip/FtTooltip.vue'
import FtToggleSwitch from '../../components/FtToggleSwitch/FtToggleSwitch.vue'
import HomeShelf from './HomeShelf.vue'
import HomeMediaDuration from './HomeMediaDuration.vue'
import HomeMediaStats from './HomeMediaStats.vue'
import HomeMediaText from './HomeMediaText.vue'
import HomeSectionHeading from './HomeSectionHeading.vue'
import HomeYouTubeRecommendations from './HomeYouTubeRecommendations.vue'
import HomeYouTubeRecommendationOptions from './HomeYouTubeRecommendationOptions.vue'
import HomeRecommendationOptions from './HomeRecommendationOptions.vue'

import store from '../../store/index'
import {
  getRecentDownloads,
  normalizeHomeSectionLayout,
} from '../../helpers/homeSections'
import { isBlurredByBlockLists } from '../../helpers/blockedItems'
import { liveReminder, supportsLiveReminders } from '../../helpers/liveReminders'
import { useHomeNewSubscriptionEntries } from '../../helpers/sharedNewSubscriptionFeed'
import { supportsYtDlp } from '../../helpers/ytDlpCapabilities'
import { getExternalMediaHistoryId, isExternalMediaHistoryId } from '../../helpers/externalMediaHistory'
import { isSignedInToYouTube } from '../../helpers/youtube-account-state'
import { showToast } from '../../helpers/utils'
import thumbnailPlaceholder from '../../assets/img/thumbnail_placeholder.svg'
import { formatDateTime } from '../../helpers/dateFormat'
import { useHomeRecommendations } from '../../composables/useHomeRecommendations'
import { useOrderedItemReorder } from '../../composables/useOrderedItemReorder'
import { headerHasHomeCustomizeButton, presentedHomePage } from '../../helpers/homeCustomizer'
import { useTabContext } from '../../tabs/TabContext'
import { moveItemByVisibleOffset } from '../../../orderedItems'

const { locale, t } = useI18n()
const IS_ELECTRON = process.env.IS_ELECTRON
const customizing = ref(false)
// The header has the customize button when it has room for it.
const showsCustomizeButton = computed(() => !headerHasHomeCustomizeButton.value)
const { isTabPresented } = useTabContext()
const homePageControls = { customizing }
let homePageActive = true
function updatePresentedHomePage() {
  if (homePageActive && (isTabPresented?.value ?? true)) {
    presentedHomePage.value = homePageControls
  } else if (presentedHomePage.value === homePageControls) {
    presentedHomePage.value = null
  }
}
watch(() => isTabPresented?.value, updatePresentedHomePage, { immediate: true })
onActivated(() => {
  homePageActive = true
  updatePresentedHomePage()
})
onDeactivated(() => {
  homePageActive = false
  customizing.value = false
  updatePresentedHomePage()
})
onBeforeUnmount(() => {
  homePageActive = false
  updatePresentedHomePage()
})
const activityReady = ref(false)
const revealedSectionCount = ref(0)
let activityFrame = null
const homePage = useTemplateRef('homePage')
const recommendationDescription = computed(() => `${t('Home Page.Recommendations description')} ${t('Home Page.Related discovery privacy')}`)
let homeResizeObserver = null
const reorderStatus = ref('')
const reminders = ref([])
const dateFormat = computed(() => store.getters.getDateFormat)
const timeFormat = computed(() => store.getters.getTimeFormat)
let removeReminderListener = null
let reminderLoadGeneration = 0

const sectionLayout = computed(() => normalizeHomeSectionLayout(store.getters.getHomeSectionLayout))
const sectionLayoutIds = computed(() => sectionLayout.value.map(section => section.id))
const supportedSectionIds = computed(() => new Set(sectionLayout.value
  .map(section => section.id)
  .filter(id => supportsYtDlp || id !== 'recentDownloads')
  .filter(id => (supportsLiveReminders && store.getters.getNotificationMode !== 'off') || id !== 'reminders')
  .filter(id => id !== 'youtubeRecommendations' || isSignedInToYouTube(store.getters))))
const configurableSections = computed(() => (
  sectionLayout.value.filter(section => supportedSectionIds.value.has(section.id))
))
const visibleSections = computed(() => configurableSections.value.filter(section => section.visible))
const allSectionsHidden = computed(() => visibleSections.value.length === 0)
const {
  enabled: recommendationsEnabled,
  hasHistory: recommendationsHaveHistory,
  isLoading: recommendationsLoading,
  hasError: recommendationsError,
  recommendations,
  refresh: refreshRecommendations,
  setEnabled: setRecommendationsEnabled,
  exploration: recommendationExploration,
  setExploration: setRecommendationExploration,
  hideSaved: recommendationHideSaved,
  setHideSaved: setRecommendationHideSaved,
  reset: resetRecommendations,
  feedback: recommendationFeedback,
  recordImpression: recordRecommendationImpression,
  topics: recommendationTopics,
  selectedTopic: selectedRecommendationTopic,
  selectTopic: selectRecommendationTopic,
} = useHomeRecommendations(computed(() => visibleSections.value.some(section => section.id === 'recommendations')))

const continueWatching = computed(() => store.getters.getContinueWatchingHistory())
const watchQueue = computed(() => store.getters.getWatchQueue)
const recentPlaylists = computed(() => store.getters.getAllPlaylists
  .filter(playlist => playlist.videos.length > 0 || !['favorites', 'watchLater'].includes(playlist._id))
  .toSorted((a, b) => {
    const aTimestamp = a.lastPlayedAt ?? a.lastUpdatedAt ?? a.createdAt ?? 0
    const bTimestamp = b.lastPlayedAt ?? b.lastUpdatedAt ?? b.createdAt ?? 0
    return bTimestamp - aTimestamp
  }))
// Downloads without a playable file open the Downloads window instead.
const recentDownloadEntries = computed(() => getRecentDownloads(store.getters.getYtDlpDownloads)
  .map(download => ({ download, route: downloadRoute(download) })))
const newSubscriptionEntries = useHomeNewSubscriptionEntries()
// Home suggests videos to watch; Shorts, live streams and posts stay in Subscriptions.
// Videos removed from Home with their X stay in Subscriptions.
const hiddenNewSubscriptionIds = computed(() => new Set(store.getters.getHomeHiddenSubscriptionVideoIds))
const newSubscriptionVideos = computed(() => newSubscriptionEntries.value
  .filter(item => item.category === 'videos' && !hiddenNewSubscriptionIds.value.has(item.entry.videoId)))
const newSubscriptionFeedRoute = Object.freeze({
  path: '/subscriptions',
  query: { tab: 'new' },
})
const watchSecondsByDate = computed(() => store.getters.getWatchSecondsByDate)
const todayWatchSeconds = computed(() => watchSecondsByDate.value[toDateKey(new Date())] ?? 0)
const statsWeekStartsOn = computed(() => Number(store.getters.getStatsWeekStartsOn))
const currentWeekWatchSeconds = computed(() => {
  const weekStart = toDateKey(startOfWeek(new Date()))
  return Object.entries(watchSecondsByDate.value).reduce((total, [date, seconds]) => {
    return date >= weekStart ? total + seconds : total
  }, 0)
})
const hasWatchStats = computed(() => Object.values(watchSecondsByDate.value)
  .some(seconds => seconds > 0))
const watchStatsAvailable = computed(() => (
  store.getters.getRememberHistory && store.getters.getEnableWatchStats
))
const blurThumbnails = computed(() => store.getters.getBlurThumbnails)
const thumbnailPreference = computed(() => store.getters.getThumbnailPreference)
const thumbnailOrigin = computed(() => store.getters.getBackendPreference === 'invidious'
  ? store.getters.getCurrentInvidiousInstanceUrl
  : 'https://i.ytimg.com')

const sectionDefinitions = computed(() => ({
  recommendations: {
    label: t('Home Page.Recommended for you'),
    hasContent: true,
  },
  youtubeRecommendations: {
    label: t('YouTube Account.Recommendations'),
    hasContent: true,
  },
  continueWatching: {
    label: t('Home Page.Continue watching'),
    get hasContent() { return continueWatching.value.length > 0 },
  },
  newSinceLastVisit: {
    label: t('Home Page.New since last visit'),
    get hasContent() { return store.getters.getShowNewSubscriptionFeed && newSubscriptionVideos.value.length > 0 },
  },
  watchQueue: {
    label: t('Home Page.Watch queue'),
    get hasContent() { return watchQueue.value.length > 0 },
  },
  playlists: {
    label: t('Home Page.Recent playlists'),
    get hasContent() { return recentPlaylists.value.length > 0 },
  },
  recentDownloads: {
    label: t('Home Page.Recent downloads'),
    get hasContent() { return recentDownloadEntries.value.length > 0 },
  },
  reminders: {
    label: t('Home Page.Upcoming reminders'),
    get hasContent() { return reminders.value.length > 0 },
  },
  watchStats: {
    label: t('Home Page.Watch statistics'),
    get hasContent() { return watchStatsAvailable.value && hasWatchStats.value },
  },
}))

const renderedSections = computed(() => {
  const sections = activityReady.value
    ? visibleSections.value
    : visibleSections.value.slice(0, revealedSectionCount.value)
  return sections.filter(section => sectionDefinitions.value[section.id].hasContent)
})
const hasVisibleActivity = computed(() => renderedSections.value.some(section => (
  section.id !== 'recommendations' || recommendations.value.length > 0
)))
const sectionLabel = sectionId => sectionDefinitions.value[sectionId]?.label ?? sectionId

function videoThumbnail(video) {
  if (thumbnailPreference.value === 'hidden') { return thumbnailPlaceholder }

  const storedVideo = store.getters.getHistoryCacheById[video.videoId]
  return video.thumbnailUrl || video.thumbnail ||
    storedVideo?.thumbnailUrl || storedVideo?.thumbnail ||
    (isExternalMediaHistoryId(video.videoId) ? thumbnailPlaceholder : `${thumbnailOrigin.value}/vi/${video.videoId}/maxresdefault.jpg`)
}

function playlistThumbnail(playlist) {
  if (thumbnailPreference.value === 'hidden') return thumbnailPlaceholder
  if (playlist.customThumbnail) return playlist.customThumbnail
  return playlist.videos.length > 0
    ? videoThumbnail(playlist.videos[0])
    : thumbnailPlaceholder
}

function watchProgressPercent(video) {
  const progress = Number(video.watchProgress)
  const duration = Number(video.lengthSeconds)
  if (!Number.isFinite(progress) || !Number.isFinite(duration) || duration <= 0) {
    return '0%'
  }

  return `${Math.min(100, Math.max(0, progress / duration * 100))}%`
}

const tvLayout = computed(() => store.getters.getTvLayout)

function openSearch() {
  window.dispatchEvent(new Event('opentubex:focus-search'))
}

function openSubscriptionImport() {
  store.commit('setSettingsWindowSection', 'data')
  store.dispatch('showSettingsWindow')
}

function playQueuedVideo(video, event) {
  if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) {
    return
  }

  store.commit('removeVideoFromWatchQueue', video.queueItemId)
  store.commit('setPlayedQueueVideoId', video.videoId)
}

function continueWatchingRoute(video) {
  return isExternalMediaHistoryId(video.videoId)
    ? { path: '/external-media', query: { url: video.videoId } }
    : `/watch/${video.videoId}`
}

function activateExistingContinueWatchingTab(event, video) {
  if (
    !(IS_ELECTRON || (process.env.IS_CAPACITOR && store.getters.getTabsEnabled)) ||
    event.button !== 0 ||
    event.ctrlKey ||
    event.metaKey ||
    event.shiftKey ||
    event.altKey
  ) {
    return
  }

  const external = isExternalMediaHistoryId(video.videoId)
  const videoTab = store.getters.getTabs.find(tab => tab.isActivatable && (external
    ? tab.route.path === '/external-media' && getExternalMediaHistoryId(tab.route.query?.url) === video.videoId
    : tab.route.path === `/watch/${video.videoId}`))
  if (videoTab == null) { return }

  event.preventDefault()
  store.dispatch('activateTab', videoTab.id)
}

function setSectionVisibility(sectionId, visible) {
  const updated = sectionLayout.value.map(section => (
    section.id === sectionId ? { ...section, visible } : section
  ))
  store.dispatch('updateHomeSectionLayout', updated)
}

function updateSectionOrder(ids) {
  const sectionsById = new Map(sectionLayout.value.map(section => [section.id, section]))
  return store.dispatch('updateHomeSectionLayout', ids.map(id => sectionsById.get(id)))
}

function announceSectionMoved(sectionId, position) {
  reorderStatus.value = t('Home Page.Section moved', {
    section: sectionLabel(sectionId),
    position: position + 1,
    total: configurableSections.value.length,
  })
}

function moveSection(sectionId, offset) {
  const visibleIds = configurableSections.value.map(section => section.id)
  const reordered = moveItemByVisibleOffset(sectionLayoutIds.value, visibleIds, sectionId, offset)
  if (reordered === sectionLayoutIds.value) return

  updateSectionOrder(reordered)
  announceSectionMoved(sectionId, visibleIds.indexOf(sectionId) + offset)
}

const {
  draggedItemId: draggedSectionId,
  rowStyle: sectionRowStyle,
  startPointerDrag: startSectionDrag,
  movePointerDrag: moveSectionDrag,
  endPointerDrag: endSectionDrag,
  cancelPointerDrag: cancelSectionDrag,
} = useOrderedItemReorder({
  items: sectionLayoutIds,
  rowSelector: '.customizerItem',
  itemIdAttribute: 'data-home-section-id',
  updateItems: updateSectionOrder,
  announceMoved: announceSectionMoved,
})

function toDateKey(date) {
  return [
    date.getFullYear(),
    String(date.getMonth() + 1).padStart(2, '0'),
    String(date.getDate()).padStart(2, '0'),
  ].join('-')
}

function startOfWeek(date) {
  const result = new Date(date)
  const daysSinceStart = (result.getDay() - statsWeekStartsOn.value + 7) % 7
  result.setDate(result.getDate() - daysSinceStart)
  result.setHours(0, 0, 0, 0)
  return result
}

function formatDuration(seconds) {
  if (seconds < 60) {
    return seconds > 0 ? t('Stats.Less than a minute') : t('Stats.Minutes', { minutes: 0 })
  }

  const totalMinutes = Math.round(seconds / 60)
  const hours = Math.floor(totalMinutes / 60)
  const minutes = totalMinutes % 60
  if (hours === 0) { return t('Stats.Minutes', { minutes }) }
  if (minutes === 0) { return t('Stats.Hours', { hours }) }
  return t('Stats.Hours and minutes', { hours, minutes })
}

function downloadStatus(download) {
  switch (download.status) {
    case 'queued': return t('Downloads.Queued')
    case 'paused': return t('Downloads.Paused')
    case 'pausing': return t('Downloads.Pausing')
    case 'preparing': return t('Downloads.Preparing')
    case 'downloading': return t('Downloads.Downloading')
    case 'processing': return t('Downloads.Processing')
    default: return t('Downloads.Download Complete')
  }
}

function downloadRoute(download) {
  const firstFile = download.files?.find(file => file.available !== false)
  if (!['video', 'audio'].includes(download.mode) || firstFile?.videoId == null) {
    return null
  }

  const query = { downloadId: String(download.id) }
  if (download.playlistId) {
    query.playlistId = download.playlistId
  } else if (download.playlistKey) {
    query.playlistId = download.playlistKey
    query.playlistType = 'user'
  }

  return { path: `/watch/${firstFile.videoId}`, query }
}

function openDownloads() {
  store.dispatch('showSettingsWindow', 'downloads')
}

function formatReminderTime(timestamp) {
  return formatDateTime(
    timestamp,
    locale.value,
    dateFormat.value,
    { dateStyle: 'medium' },
    { timeStyle: 'short' },
    timeFormat.value
  )
}

async function loadReminders() {
  const generation = ++reminderLoadGeneration
  try {
    const records = await liveReminder.list()
    if (generation === reminderLoadGeneration) {
      reminders.value = records
    }
  } catch (error) {
    console.warn('Could not load live reminders', error)
  }
}

watch(
  () => visibleSections.value.some(section => section.id === 'reminders'),
  (visible) => {
    removeReminderListener?.()
    removeReminderListener = null
    reminderLoadGeneration++

    if (!supportsLiveReminders || !visible) {
      reminders.value = []
      return
    }

    loadReminders()
    removeReminderListener = liveReminder.onUpdated(() => loadReminders())
  },
  { immediate: true }
)

function recordRecommendationClick(video, event) {
  if (event.button > 1) return
  recommendationFeedback(video, 'click')
}

// Wide enough for the thumbnail and two lines of title beside it
const MEDIA_CARD_MIN_WIDTH = 300
// New videos and recommendations show fewer, bigger cards, three rows of at most four.
const LARGE_MEDIA_ROWS = 3
const LARGE_MEDIA_COLUMNS = 4
// Keep the lists bounded; older removals fall out of history and the feed long before this.
const MAX_HIDDEN_HOME_VIDEOS = 1000

/** Adds a video ID to a hidden list setting, or removes it again for Undo. */
function hiddenIdsUpdate(videoId, hide) {
  return hiddenIds => {
    if (hiddenIds.includes(videoId) === hide) return hiddenIds
    return hide ? [...hiddenIds, videoId].slice(-MAX_HIDDEN_HOME_VIDEOS) : hiddenIds.filter(id => id !== videoId)
  }
}

/**
 * Removes a card from a Home shelf, with Undo.
 * Focus moves to the card that takes its place, so keyboard users stay in the shelf.
 * @param {object} options
 * @param {string} options.sectionId
 * @param {string[]} options.videoIds the shelf's video IDs before the removal
 * @param {string} options.videoId
 * @param {() => Promise<boolean>} options.remove
 * @param {() => unknown} options.undo
 * @param {string} options.message
 */
async function removeHomeVideo({ sectionId, videoIds, videoId, remove, undo, message }) {
  const index = videoIds.indexOf(videoId)
  const focusTarget = videoIds[index + 1] ?? videoIds[index - 1]
  const saved = remove()

  await nextTick()
  const section = homePage.value?.querySelector(`[data-home-section="${sectionId}"]`)
  const target = focusTarget != null
    ? section?.querySelector(`[data-home-video-id="${CSS.escape(focusTarget)}"] a`)
    : null
  // The last card leaves no shelf behind, so fall back to the page.
  ;(target ?? homePage.value?.querySelector('.homeIntro button, .homeSection a, .homeSection button'))?.focus()

  if (!await saved) return
  showToast({
    message,
    time: 5000,
    icon: ['fas', 'xmark'],
    buttons: [{
      label: t('Undo'),
      icon: ['fas', 'arrow-rotate-left'],
      primary: true,
      action: undo,
    }],
  })
}

/** Removes a video from Continue watching for good. */
function hideContinueWatchingVideo(video) {
  const { videoId } = video
  return removeHomeVideo({
    sectionId: 'continueWatching',
    videoIds: continueWatching.value.map(entry => entry.videoId),
    videoId,
    remove: () => store.dispatch('updateContinueWatchingHiddenVideoIds', hiddenIdsUpdate(videoId, true)),
    undo: () => store.dispatch('updateContinueWatchingHiddenVideoIds', hiddenIdsUpdate(videoId, false)),
    message: t('Home Page.Removed from Continue watching'),
  })
}

/** Removes a new subscription video from Home; Subscriptions still lists it. */
function hideNewSubscriptionVideo(video) {
  const { videoId } = video
  return removeHomeVideo({
    sectionId: 'newSinceLastVisit',
    videoIds: newSubscriptionVideos.value.map(item => item.entry.videoId),
    videoId,
    remove: () => store.dispatch('updateHomeHiddenSubscriptionVideoIds', hiddenIdsUpdate(videoId, true)),
    undo: () => store.dispatch('updateHomeHiddenSubscriptionVideoIds', hiddenIdsUpdate(videoId, false)),
    message: t('Home Page.Removed from Home'),
  })
}

/** Hides a recommendation and keeps it out of later feeds. */
function dismissRecommendation(video) {
  return removeHomeVideo({
    sectionId: 'recommendations',
    videoIds: recommendations.value.map(entry => entry.videoId),
    videoId: video.videoId,
    remove: () => recommendationFeedback(video, 'dismiss'),
    undo: () => recommendationFeedback(video, 'clearFeedback'),
    message: t('Home Page.Will not recommend again'),
  })
}

onMounted(() => {
  // Paint the heading first, then mount one shelf per frame. Gathering data
  // and laying out every shelf together stalls slower renderers even when the
  // recommendation work yields. Completed pages update normally afterward.
  const revealSection = () => {
    revealedSectionCount.value++
    if (revealedSectionCount.value < visibleSections.value.length) {
      activityFrame = requestAnimationFrame(revealSection)
    } else {
      activityReady.value = true
    }
  }
  activityFrame = requestAnimationFrame(() => {
    activityFrame = requestAnimationFrame(revealSection)
  })
  // Grid/list switches, feedback and refresh can all shorten the page.
  homeResizeObserver = new ResizeObserver(() => {
    if (!homePage.value?.getClientRects().length) return
    const content = homePage.value.closest('.app > .routerView')
    if (content) clampOverlayScrollTop(document.body, content)
  })
  homeResizeObserver.observe(homePage.value)
})

onBeforeUnmount(() => {
  cancelAnimationFrame(activityFrame)
  homeResizeObserver?.disconnect()
  reminderLoadGeneration++
  removeReminderListener?.()
})
</script>

<style scoped src="./Home.css" />
