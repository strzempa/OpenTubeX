<template>
  <div
    v-if="status.available"
    class="forkUpdate"
    :class="{ readyToRestart }"
  >
    <!-- The commit this app runs and the newest one on the fork, with when each was made.
         A newer commit turns them into a red button that builds it, or installs a finished build. -->
    <component
      :is="updateAvailable ? 'button' : 'div'"
      class="forkUpdateCommits"
      :class="{ updateAvailable }"
      :type="updateAvailable ? 'button' : undefined"
      :disabled="updateAvailable && status.running ? true : undefined"
      :title="commitsTitle"
      @click="updateAvailable && runUpdate()"
    >
      <span
        v-for="row in commitRows"
        :key="row.label"
        class="forkUpdateCommitRow"
      >
        <span class="forkUpdateCommitLabel">{{ row.label }}</span>
        <span class="forkUpdateCommit">{{ shortCommit(row.commit) || '—' }}</span>
        <span v-if="row.date">{{ ` · ${row.date}` }}</span>
      </span>
    </component>
    <FtIconButton
      :title="buttonTitle"
      :icon="status.running ? ['fas', 'arrows-rotate'] : ['fab', 'github']"
      :spin="status.running"
      :theme="null"
      :size="20"
      force-dropdown
      dropdown-portal
      animated-dropdown
      dropdown-position-x="left"
      dropdown-class="forkUpdateDropdown"
      @dropdown-open="refresh"
    >
      <div class="forkUpdatePanel">
        <p class="forkUpdateBuild">
          <span>{{ text('Running build') }}</span>
          <a
            v-if="commitUrl(buildCommit)"
            :href="commitUrl(buildCommit)"
            :title="buildCommit"
          >{{ shortCommit(buildCommit) }}</a>
          <span v-else>{{ shortCommit(buildCommit) || text('Unknown commit') }}</span>
        </p>
        <p
          class="forkUpdateStatus"
          role="status"
        >
          <strong v-if="statusText">{{ statusText }}</strong>
          <span
            v-if="status.message"
            class="forkUpdateLog"
          >{{ status.message }}</span>
        </p>
        <FtButton
          v-if="readyToRestart && !status.running"
          :label="text('Restart to install')"
          :icon="['fas', 'power-off']"
          @click="installAndRestart"
        />
        <FtButton
          :label="text('Get the newest commit and build')"
          :icon="['fas', 'download']"
          :disabled="status.running"
          background-color="var(--secondary-card-bg-color)"
          text-color="var(--primary-text-color)"
          @click="start"
        />
      </div>
    </FtIconButton>
  </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'

import FtButton from '../FtButton/FtButton.vue'
import FtIconButton from '../FtIconButton/FtIconButton.vue'

const { locale } = useI18n()

// Only forks set up with _scripts/macos-auto-update show this, so its text isn't in the translated locales.
const TEXT = {
  en: {
    'Running build': 'Running build',
    'Unknown commit': 'unknown commit',
    Building: 'Getting the newest commit and building it…',
    Failed: 'The build failed. See ~/Library/Logs/opentubex-update.log.',
    Ready: 'Build {commit} is ready.',
    'Restart to install': 'Restart and install',
    'Get the newest commit and build': 'Get the newest commit and build',
    Build: 'Build',
    Newest: 'Newest'
  },
  pl: {
    'Running build': 'Uruchomiony build',
    'Unknown commit': 'nieznany commit',
    Building: 'Pobieram najnowszy commit i buduję aplikację…',
    Failed: 'Budowanie się nie udało. Szczegóły są w ~/Library/Logs/opentubex-update.log.',
    Ready: 'Build {commit} jest gotowy.',
    'Restart to install': 'Uruchom ponownie i zainstaluj',
    'Get the newest commit and build': 'Pobierz najnowszy commit i zbuduj',
    Build: 'Build',
    Newest: 'Najnowszy'
  }
}

/**
 * @param {keyof TEXT.en} key
 * @param {{ commit?: string }} [values]
 */
function text(key, values = {}) {
  const strings = locale.value.split('-')[0] === 'pl' ? TEXT.pl : TEXT.en
  return strings[key].replace('{commit}', values.commit ?? '')
}

// The commit this app was built from, which the updater checks out before building
const buildCommit = process.env.BUILD_COMMIT ?? ''
const buildCommitDate = process.env.BUILD_COMMIT_DATE ?? ''
const forkUpdate = process.env.IS_ELECTRON ? window.ftElectron?.forkUpdate : undefined

const status = ref({ available: false })

const pendingCommit = computed(() => {
  const { stagedCommit, installedCommit } = status.value
  if (stagedCommit && stagedCommit !== buildCommit) return stagedCommit
  // Installed while the app was open, by the daily run
  if (installedCommit && buildCommit && installedCommit !== buildCommit) return installedCommit
  return ''
})
const readyToRestart = computed(() => pendingCommit.value !== '')

const statusText = computed(() => {
  if (status.value.running) return text('Building')
  if (status.value.failed) return text('Failed')
  if (readyToRestart.value) return text('Ready', { commit: shortCommit(pendingCommit.value) })
  return ''
})

const buttonTitle = computed(() => {
  const build = `${text('Running build')} ${shortCommit(buildCommit)}`
  return statusText.value ? `${build} · ${statusText.value}` : build
})

const commitRows = computed(() => [
  { label: text('Build'), commit: buildCommit, date: formatCommitDate(buildCommitDate) },
  {
    label: text('Newest'),
    commit: status.value.latestCommit ?? '',
    date: formatCommitDate(status.value.latestCommitDate ?? '')
  }
])

// The fork has a commit this app wasn't built from, or a finished build waits to be installed
const updateAvailable = computed(() => {
  const latestCommit = status.value.latestCommit ?? ''
  return readyToRestart.value || (latestCommit !== '' && buildCommit !== '' && latestCommit !== buildCommit)
})

const commitsTitle = computed(() => {
  if (!updateAvailable.value) return ''
  if (status.value.running) return text('Building')
  return readyToRestart.value ? text('Restart to install') : text('Get the newest commit and build')
})

function runUpdate() {
  if (readyToRestart.value) {
    installAndRestart()
  } else {
    start()
  }
}

/** @param {string} isoDate */
function formatCommitDate(isoDate) {
  const date = new Date(isoDate)
  if (!isoDate || Number.isNaN(date.getTime())) return ''
  return date.toLocaleString(locale.value, { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })
}

/** @param {string} commit */
function shortCommit(commit) {
  return commit.slice(0, 7)
}

/** @param {string} commit */
function commitUrl(commit) {
  return commit && status.value.repositoryUrl ? `${status.value.repositoryUrl}/commit/${commit}` : ''
}

async function refresh() {
  if (forkUpdate) status.value = await forkUpdate.getStatus()
}

async function start() {
  status.value = await forkUpdate.start()
}

function installAndRestart() {
  forkUpdate.installAndRestart()
}

// The run reports only when it ends, so its progress is read from its log meanwhile.
let pollTimer = null
watch(() => status.value.running, (running) => {
  clearInterval(pollTimer)
  pollTimer = running ? setInterval(refresh, 2000) : null
})

let removeListener = null
onMounted(() => {
  if (!forkUpdate) return
  removeListener = forkUpdate.onStatusChanged((newStatus) => { status.value = newStatus })
  refresh()
})

onBeforeUnmount(() => {
  clearInterval(pollTimer)
  removeListener?.()
})
</script>

<style scoped>
.forkUpdate {
  display: flex;
  align-items: center;
  gap: 6px;
}

.forkUpdate.readyToRestart :deep(.iconButton) {
  color: var(--primary-color);
}

.forkUpdateCommits {
  display: grid;
  margin: 0;
  padding-block: 2px;
  padding-inline: 8px;
  border: 1px solid transparent;
  border-radius: 8px;
  background: none;
  color: var(--secondary-text-color);
  font: inherit;
  font-size: 11px;
  line-height: 1.3;
  text-align: start;
  white-space: nowrap;
}

.forkUpdateCommits.updateAvailable {
  border-color: var(--destructive-color);
  background-color: color-mix(in srgb, var(--destructive-color) 14%, transparent);
  color: var(--destructive-color);
  cursor: pointer;
}

.forkUpdateCommits.updateAvailable:disabled {
  cursor: progress;
  opacity: 0.7;
}

.forkUpdateCommits.updateAvailable:focus-visible {
  outline: 2px solid var(--destructive-color);
  outline-offset: 2px;
}

.forkUpdateCommits.updateAvailable:hover:not(:disabled) {
  background-color: color-mix(in srgb, var(--destructive-color) 24%, transparent);
}

.forkUpdateCommitRow {
  display: flex;
  gap: 4px;
}

.forkUpdateCommitLabel {
  min-inline-size: 5.5em;
  text-align: end;
}

.forkUpdateCommit {
  font-family: monospace;
}

/* Narrow headers need the room for search */
@media (width < 1100px) {
  .forkUpdateCommits {
    display: none;
  }
}
</style>

<style>
.iconDropdown.forkUpdateDropdown {
  inline-size: min(340px, calc(100vi - 16px));
  user-select: text;
}

.forkUpdatePanel {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding-block: 14px;
  padding-inline: 16px;
}

.forkUpdatePanel p {
  margin: 0;
}

.forkUpdateBuild {
  display: flex;
  gap: 6px;
  font-weight: 600;
}

.forkUpdateBuild a {
  color: var(--primary-color);
  font-family: monospace;
}

.forkUpdateStatus {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.forkUpdateStatus:empty {
  display: none;
}

.forkUpdateLog {
  color: var(--secondary-text-color);
  font-size: 0.85em;
  overflow-wrap: anywhere;
}

.forkUpdatePanel .btn {
  margin: 0;
}
</style>
