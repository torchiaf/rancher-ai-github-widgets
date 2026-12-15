<script setup lang="ts">
import { computed, ref, type PropType } from 'vue';

interface GitHubLabel {
  name: string;
  color?: string;
}

interface GitHubIssue {
  number: number | string;
  title: string;
  state?: 'open' | 'closed' | string;
  url?: string;
  author?: string;
  labels?: (string | GitHubLabel)[];
  updatedAt?: string;
  repository?: string;
}

interface ToolCall {
  toolName: string;
  input?: {
    title?: string;
    repository?: string;
    issues?: GitHubIssue[] | string;
  };
}

const props = defineProps({
  tool: {
    type:    Object as PropType<ToolCall>,
    default: () => ({ toolName: 'show-github-issues' }),
  },
});

const stateFilter = ref<'all' | 'open' | 'closed'>('all');

function parseIssues(raw: GitHubIssue[] | string | undefined): GitHubIssue[] {
  if (Array.isArray(raw)) {
    return raw;
  }

  if (typeof raw === 'string') {
    const fenced = raw.match(/```(?:json)?\s*([\s\S]*?)```/i);

    try {
      const parsed = JSON.parse((fenced ? fenced[1] : raw).trim());

      return Array.isArray(parsed) ? parsed : [];
    } catch {
      return [];
    }
  }

  return [];
}

function normalizeLabel(label: string | GitHubLabel): GitHubLabel {
  if (typeof label === 'string') {
    return { name: label };
  }

  return {
    name:  label?.name || '',
    color: label?.color,
  };
}

function sanitizeUrl(url?: string): string {
  if (!url) {
    return '';
  }

  try {
    const parsed = new URL(url);

    return parsed.protocol === 'https:' || parsed.protocol === 'http:' ? parsed.toString() : '';
  } catch {
    return '';
  }
}

function formatDate(value?: string): string {
  if (!value) {
    return '';
  }

  const d = new Date(value);

  if (Number.isNaN(d.getTime())) {
    return value;
  }

  return d.toLocaleDateString(undefined, {
    month: 'short',
    day:   'numeric',
  });
}

function labelStyle(color?: string): Record<string, string> {
  const hex = (color || '').replace(/^#/, '');

  if (!/^[0-9a-fA-F]{6}$/.test(hex)) {
    return {};
  }

  return {
    backgroundColor: `#${ hex }22`,
    borderColor:     `#${ hex }66`,
    color:           `#${ hex }`,
  };
}

const issues = computed<GitHubIssue[]>(() => parseIssues(props.tool?.input?.issues).filter((i) => i && (i.title || i.number !== undefined)));

const repository = computed(() => props.tool?.input?.repository || issues.value[0]?.repository || '');

const repoUrl = computed(() => (repository.value && /^[\w.-]+\/[\w.-]+$/.test(repository.value) ? `https://github.com/${ repository.value }/issues` : ''));

const title = computed(() => props.tool?.input?.title || (repository.value ? `GitHub Issues · ${ repository.value }` : 'GitHub Issues'));

const openCount = computed(() => issues.value.filter((i) => (i.state || 'open').toLowerCase() === 'open').length);
const closedCount = computed(() => issues.value.filter((i) => (i.state || '').toLowerCase() === 'closed').length);
const hasMixedStates = computed(() => openCount.value > 0 && closedCount.value > 0);

const filteredIssues = computed(() => {
  if (stateFilter.value === 'all') {
    return issues.value;
  }

  return issues.value.filter((i) => (i.state || 'open').toLowerCase() === stateFilter.value);
});

function issueUrl(issue: GitHubIssue): string {
  const direct = sanitizeUrl(issue.url);

  if (direct) {
    return direct;
  }

  const repo = issue.repository || repository.value;

  if (repo && /^[\w.-]+\/[\w.-]+$/.test(repo) && issue.number !== undefined) {
    return `https://github.com/${ repo }/issues/${ issue.number }`;
  }

  return '';
}
</script>

<template>
  <div
    v-if="issues.length"
    class="gh-issues-widget"
    data-testid="rancher-ai-github-issues-widget"
  >
    <div class="gh-issues-header">
      <div class="gh-issues-title-group">
        <svg
          class="gh-mark"
          viewBox="0 0 16 16"
          width="16"
          height="16"
          aria-hidden="true"
        >
          <path
            fill="currentColor"
            d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0 0 16 8c0-4.42-3.58-8-8-8Z"
          />
        </svg>
        <a
          v-if="repoUrl"
          :href="repoUrl"
          target="_blank"
          rel="noopener noreferrer"
          class="gh-issues-title"
        >
          {{ title }}
        </a>
        <span
          v-else
          class="gh-issues-title"
        >
          {{ title }}
        </span>
        <span class="gh-issues-count">{{ filteredIssues.length }}</span>
      </div>

      <div
        v-if="hasMixedStates"
        class="gh-issues-filters"
      >
        <button
          type="button"
          class="gh-filter-btn"
          :class="{ active: stateFilter === 'all' }"
          @click="stateFilter = 'all'"
        >
          All ({{ issues.length }})
        </button>
        <button
          type="button"
          class="gh-filter-btn"
          :class="{ active: stateFilter === 'open' }"
          @click="stateFilter = 'open'"
        >
          Open ({{ openCount }})
        </button>
        <button
          type="button"
          class="gh-filter-btn"
          :class="{ active: stateFilter === 'closed' }"
          @click="stateFilter = 'closed'"
        >
          Closed ({{ closedCount }})
        </button>
      </div>
    </div>

    <div class="gh-issues-table">
      <div
        v-for="(issue, idx) in filteredIssues"
        :key="`${ issue.number }-${ idx }`"
        class="gh-issue-row"
      >
        <span
          class="gh-issue-state"
          :class="(issue.state || 'open').toLowerCase() === 'closed' ? 'is-closed' : 'is-open'"
          :title="(issue.state || 'open').toLowerCase() === 'closed' ? 'Closed' : 'Open'"
        >
          <svg
            v-if="(issue.state || 'open').toLowerCase() === 'closed'"
            viewBox="0 0 16 16"
            width="15"
            height="15"
            aria-hidden="true"
          >
            <path
              fill="currentColor"
              d="M11.28 6.78a.75.75 0 0 0-1.06-1.06L7.25 8.69 5.78 7.22a.75.75 0 0 0-1.06 1.06l2 2a.75.75 0 0 0 1.06 0l3.5-3.5ZM16 8A8 8 0 1 1 0 8a8 8 0 0 1 16 0Zm-1.5 0a6.5 6.5 0 1 0-13 0 6.5 6.5 0 0 0 13 0Z"
            />
          </svg>
          <svg
            v-else
            viewBox="0 0 16 16"
            width="15"
            height="15"
            aria-hidden="true"
          >
            <path
              fill="currentColor"
              d="M8 9.5a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3Z"
            />
            <path
              fill="currentColor"
              d="M8 0a8 8 0 1 1 0 16A8 8 0 0 1 8 0ZM1.5 8a6.5 6.5 0 1 0 13 0 6.5 6.5 0 0 0-13 0Z"
            />
          </svg>
        </span>

        <div class="gh-issue-main">
          <div class="gh-issue-headline">
            <a
              v-if="issueUrl(issue)"
              :href="issueUrl(issue)"
              target="_blank"
              rel="noopener noreferrer"
              class="gh-issue-link"
            >
              <span class="gh-issue-number">#{{ issue.number }}</span>
              <span class="gh-issue-title">{{ issue.title }}</span>
              <i class="icon icon-external-link gh-external-icon" />
            </a>
            <span
              v-else
              class="gh-issue-link"
            >
              <span class="gh-issue-number">#{{ issue.number }}</span>
              <span class="gh-issue-title">{{ issue.title }}</span>
            </span>
          </div>

          <div
            v-if="(issue.labels && issue.labels.length) || issue.author || issue.updatedAt"
            class="gh-issue-meta"
          >
            <span
              v-for="(rawLabel, lIdx) in (issue.labels || []).slice(0, 4)"
              :key="lIdx"
              class="gh-issue-label"
              :style="labelStyle(normalizeLabel(rawLabel).color)"
            >
              {{ normalizeLabel(rawLabel).name }}
            </span>
            <span
              v-if="issue.author"
              class="gh-issue-author"
            >
              @{{ issue.author }}
            </span>
            <span
              v-if="issue.updatedAt"
              class="gh-issue-date"
            >
              {{ formatDate(issue.updatedAt) }}
            </span>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped lang="scss">
.gh-issues-widget {
  border: 1px solid var(--border);
  border-radius: 8px;
  background: var(--body-bg);
  overflow: hidden;
  width: 100%;
  min-width: 0;
  max-width: 100%;
  box-sizing: border-box;
}

.gh-issues-header {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 12px;
  border-bottom: 1px solid var(--border);
  background: var(--sortable-table-header-bg, var(--accent-btn));
}

.gh-issues-title-group {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
}

.gh-mark {
  flex: 0 0 auto;
  color: var(--body-text);
}

.gh-issues-title {
  font-weight: 600;
  font-size: 13px;
  color: var(--body-text);
  text-decoration: none;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;

  &:hover {
    color: var(--link);
    text-decoration: underline;
  }
}

.gh-issues-count {
  font-size: 11px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 999px;
  background: var(--border);
  color: var(--body-text);
}

.gh-issues-filters {
  display: flex;
  align-items: center;
  gap: 4px;
}

.gh-filter-btn {
  border: 1px solid var(--border);
  border-radius: 999px;
  background: transparent;
  color: var(--body-text);
  font-size: 11px;
  line-height: 1;
  padding: 3px 8px;
  cursor: pointer;

  &.active {
    border-color: var(--primary);
    color: var(--primary);
    background: color-mix(in srgb, var(--primary) 12%, transparent);
  }
}

.gh-issues-table {
  display: flex;
  flex-direction: column;
}

.gh-issue-row {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  padding: 8px 12px;
  border-bottom: 1px solid var(--border);
  min-width: 0;

  &:last-child {
    border-bottom: none;
  }

  &:hover {
    background: var(--sortable-table-hover-bg, color-mix(in srgb, var(--primary) 6%, transparent));
  }
}

.gh-issue-state {
  flex: 0 0 auto;
  display: inline-flex;
  align-items: center;
  margin-top: 2px;

  &.is-open {
    color: #1a7f37;
  }

  &.is-closed {
    color: #8250df;
  }
}

.gh-issue-main {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
  flex: 1;
}

.gh-issue-headline {
  min-width: 0;
}

.gh-issue-link {
  display: inline-flex;
  align-items: baseline;
  flex-wrap: wrap;
  gap: 4px;
  color: var(--body-text);
  text-decoration: none;
  font-size: 13px;
  line-height: 1.35;
  word-break: break-word;

  &:hover {
    color: var(--link);

    .gh-issue-title {
      text-decoration: underline;
    }
  }
}

.gh-issue-number {
  font-weight: 600;
  color: var(--text-secondary, var(--muted));
  flex: 0 0 auto;
}

.gh-issue-title {
  font-weight: 500;
}

.gh-external-icon {
  font-size: 11px;
  opacity: 0.7;
}

.gh-issue-meta {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--text-secondary, var(--muted));
}

.gh-issue-label {
  display: inline-flex;
  align-items: center;
  padding: 1px 6px;
  border-radius: 999px;
  border: 1px solid var(--border);
  font-size: 10px;
  font-weight: 500;
  line-height: 1.4;
}

.gh-issue-author,
.gh-issue-date {
  white-space: nowrap;
}
</style>
