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

interface HarnessStepDef {
  id: string;
  title: string;
  description: string;
  dependsOn: string[];
  requires: string[];
  defaultEnabled: boolean;
}

interface HarnessLoopDef {
  from: string;
  to: string;
}

const HARNESS_CONFIG_URLS = [
  '/k8s/clusters/local/api/v1/namespaces/rancher-harness/services/http:rancher-harness:80/proxy/api/config',
  '/api/v1/namespaces/rancher-harness/services/http:rancher-harness:80/proxy/api/config',
];

const props = defineProps({
  tool: {
    type:    Object as PropType<ToolCall>,
    default: () => ({ toolName: 'show-github-issues' }),
  },
  disabled: {
    type:    Boolean,
    default: false,
  },
});

const emit = defineEmits(['action']);

const stateFilter = ref<'all' | 'open' | 'closed'>('all');
const activeReworkKey = ref<string | null>(null);
const loadingPipeline = ref(false);
const pipelineLoaded = ref(false);
const pipelineSteps = ref<HarnessStepDef[]>([]);
const pipelineLoop = ref<HarnessLoopDef | null>(null);

const reworkNotes = ref('');
const reworkSteps = ref<Record<string, boolean>>({});

const pipelineLayers = computed<HarnessStepDef[][]>(() => {
  const steps = pipelineSteps.value;

  if (!steps.length) {
    return [];
  }

  const byId = new Map(steps.map((s) => [s.id, s]));
  const depthMemo = new Map<string, number>();

  const getDepth = (id: string, visiting = new Set<string>()): number => {
    if (depthMemo.has(id)) {
      return depthMemo.get(id)!;
    }

    if (visiting.has(id)) {
      return 0;
    }

    visiting.add(id);
    const step = byId.get(id);
    const deps = (step?.dependsOn || []).filter((d) => byId.has(d));
    const depth = deps.length ? Math.max(...deps.map((d) => getDepth(d, visiting))) + 1 : 0;

    visiting.delete(id);
    depthMemo.set(id, depth);

    return depth;
  };

  const layers: HarnessStepDef[][] = [];

  steps.forEach((step) => {
    const d = getDepth(step.id);

    if (!layers[d]) {
      layers[d] = [];
    }

    layers[d].push(step);
  });

  return layers.filter((layer) => layer && layer.length > 0);
});

function isLoopStep(stepId: string): boolean {
  return !!pipelineLoop.value && (pipelineLoop.value.from === stepId || pipelineLoop.value.to === stepId);
}

function toggleStep(step: HarnessStepDef) {
  const next = !reworkSteps.value[step.id];

  reworkSteps.value[step.id] = next;

  if (!next) {
    // Transitively disable steps that require this step
    let changed = true;

    while (changed) {
      changed = false;

      for (const s of pipelineSteps.value) {
        if (reworkSteps.value[s.id] && s.requires.some((req) => !reworkSteps.value[req])) {
          reworkSteps.value[s.id] = false;
          changed = true;
        }
      }
    }
  } else {
    // Re-enable any required steps when turning this step back on
    const enableReqs = (s: HarnessStepDef) => {
      s.requires.forEach((reqId) => {
        if (!reworkSteps.value[reqId]) {
          reworkSteps.value[reqId] = true;
          const reqStep = pipelineSteps.value.find((candidate) => candidate.id === reqId);

          if (reqStep) {
            enableReqs(reqStep);
          }
        }
      });
    };

    enableReqs(step);
  }
}

async function loadHarnessPipeline() {
  if (pipelineLoaded.value || loadingPipeline.value) {
    return;
  }

  loadingPipeline.value = true;

  try {
    let data: any = null;

    for (const url of HARNESS_CONFIG_URLS) {
      try {
        const res = await fetch(url);

        if (res.ok) {
          data = await res.json();
          break;
        }
      } catch {
        // Try next URL
      }
    }

    if (data) {
      const agentsByName: Record<string, any> = {};

      if (Array.isArray(data.agents)) {
        data.agents.forEach((a: any) => {
          if (a?.name) {
            agentsByName[a.name] = a;
          }
        });
      }

      const enabledDefaults: Record<string, boolean> = data.enabled || {};

      pipelineSteps.value = Array.isArray(data.steps) ? data.steps.map((s: any) => {
        const id = s.id || s.name || s.agent;
        const agent = agentsByName[s.agent];

        return {
          id,
          title:          s.title || agent?.title || id,
          description:    agent?.description || '',
          dependsOn:      Array.isArray(s.dependsOn) ? s.dependsOn : [],
          requires:       Array.isArray(s.requires) ? s.requires : [],
          defaultEnabled: enabledDefaults[id] !== undefined ? !!enabledDefaults[id] : true,
        };
      }) : [];

      pipelineLoop.value = data.loop?.from && data.loop?.to ? {
        from: data.loop.from,
        to:   data.loop.to,
      } : null;
    }
  } finally {
    loadingPipeline.value = false;
    pipelineLoaded.value = true;
  }
}

function initForm() {
  reworkNotes.value = '';

  const nextSteps: Record<string, boolean> = {};

  pipelineSteps.value.forEach((step) => {
    nextSteps[step.id] = step.defaultEnabled;
  });
  reworkSteps.value = nextSteps;
}

async function toggleRework(key: string) {
  if (props.disabled) {
    return;
  }

  if (activeReworkKey.value === key) {
    activeReworkKey.value = null;

    return;
  }

  activeReworkKey.value = key;
  await loadHarnessPipeline();
  initForm();
}

function submitRework(issue: GitHubIssue) {
  if (props.disabled) {
    return;
  }

  const url = issueUrl(issue);
  const parts: string[] = [
    `Rework ${ url || `#${ issue.number } (${ issue.title })` } using Rancher Harness (startRun).`,
  ];

  if (reworkNotes.value.trim()) {
    parts.push(`Notes / requested changes: ${ reworkNotes.value.trim() }`);
  }

  if (url) {
    parts.push(`Inputs: ${ JSON.stringify({ issue: url }) }`);
  }

  const stepOverrides: Record<string, boolean> = {};

  pipelineSteps.value.forEach((step) => {
    if (reworkSteps.value[step.id] !== undefined && reworkSteps.value[step.id] !== step.defaultEnabled) {
      stepOverrides[step.id] = reworkSteps.value[step.id];
    }
  });

  if (Object.keys(stepOverrides).length) {
    parts.push(`Steps enabled overrides: ${ JSON.stringify(stepOverrides) }`);
  }

  activeReworkKey.value = null;

  emit('action', {
    type:        'select',
    value:       parts.join('\n'),
    summary:     `Rework #${ issue.number } with Rancher Harness`,
    autoConfirm: true,
    agent:       'rancher-harness',
  });
}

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
        class="gh-issue-item"
      >
        <div class="gh-issue-row">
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

          <button
            type="button"
            class="gh-rework-btn"
            :class="{ active: activeReworkKey === `${ issue.number }-${ idx }` }"
            :disabled="props.disabled"
            title="Rework with Rancher Harness"
            data-testid="rancher-ai-github-rework-btn"
            @click="toggleRework(`${ issue.number }-${ idx }`)"
          >
            <i class="icon icon-ai" />
            <span>Rework</span>
          </button>
        </div>

        <div
          v-if="activeReworkKey === `${ issue.number }-${ idx }`"
          class="gh-rework-form"
          data-testid="rancher-ai-github-rework-form"
        >
          <div class="gh-rework-field">
            <label class="gh-rework-label">What should Rancher Harness change?</label>
            <textarea
              v-model="reworkNotes"
              class="gh-rework-textarea"
              rows="2"
              placeholder="Describe the changes, fixes, or review feedback to apply..."
            />
          </div>

          <div
            v-if="pipelineLayers.length"
            class="gh-rework-field"
          >
            <label class="gh-rework-label">Pipeline preview (click a step to disable / enable)</label>
            <div class="gh-pipeline-graph">
              <template
                v-for="(layer, lIdx) in pipelineLayers"
                :key="lIdx"
              >
                <div class="gh-pipeline-stage">
                  <button
                    v-for="step in layer"
                    :key="step.id"
                    type="button"
                    class="gh-pipeline-node"
                    :class="{ disabled: !reworkSteps[step.id] }"
                    :title="step.description ? `${ step.title }: ${ step.description } (click to toggle)` : `${ step.title } (click to toggle)`"
                    @click="toggleStep(step)"
                  >
                    <span
                      class="gh-node-dot"
                      :class="{ off: !reworkSteps[step.id] }"
                    />
                    <span class="gh-node-title">{{ step.title }}</span>
                    <span
                      v-if="isLoopStep(step.id)"
                      class="gh-node-loop"
                      title="Feedback loop step"
                    >↻</span>
                  </button>
                </div>
                <span
                  v-if="lIdx < pipelineLayers.length - 1"
                  class="gh-pipeline-arrow"
                  aria-hidden="true"
                >→</span>
              </template>
            </div>
          </div>

          <div class="gh-rework-actions">
            <button
              type="button"
              class="gh-action-cancel"
              @click="activeReworkKey = null"
            >
              Cancel
            </button>
            <button
              type="button"
              class="gh-action-submit"
              :disabled="props.disabled || loadingPipeline"
              data-testid="rancher-ai-github-rework-submit"
              @click="submitRework(issue)"
            >
              <i class="icon icon-play" />
              <span>Run Harness</span>
            </button>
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
  min-height: 20px;
  height: 20px;
  line-height: 1;
  padding: 0 8px;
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

.gh-issue-item {
  border-bottom: 1px solid var(--border);

  &:last-child {
    border-bottom: none;
  }
}

.gh-issue-row {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  padding: 8px 12px;
  min-width: 0;

  &:hover {
    background: var(--sortable-table-hover-bg, color-mix(in srgb, var(--primary) 6%, transparent));

    .gh-rework-btn {
      opacity: 1;
      pointer-events: auto;
    }
  }
}

.gh-rework-btn {
  flex: 0 0 auto;
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-height: 22px;
  height: 22px;
  line-height: 1;
  padding: 0 8px;
  border-radius: 999px;
  border: 1px solid var(--secondary-border, var(--primary));
  background: var(--secondary, transparent);
  color: var(--on-secondary, var(--primary));
  font-size: 11px;
  font-weight: 500;
  cursor: pointer;
  opacity: 0;
  pointer-events: none;
  transition: opacity 150ms ease, background-color 150ms ease;

  &:hover:not(:disabled),
  &.active,
  &:focus {
    opacity: 1;
    pointer-events: auto;
    background: color-mix(in srgb, var(--primary) 14%, transparent);
  }

  &:disabled {
    opacity: 0.5;
    cursor: not-allowed;
  }
}

.gh-rework-form {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 10px 12px;
  border-top: 1px dashed var(--border);
  background: var(--input-bg, var(--body-bg));
}

.gh-rework-field {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
}

.gh-rework-label {
  font-size: 11px;
  font-weight: 600;
  color: var(--body-text);
}

.gh-rework-textarea {
  width: 100%;
  box-sizing: border-box;
  padding: 5px 8px;
  border: 1px solid var(--border);
  border-radius: 4px;
  background: var(--body-bg);
  color: var(--body-text);
  font-size: 12px;
  font-family: inherit;
  resize: vertical;
  min-height: 44px;
}

.gh-pipeline-graph {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  padding: 8px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--body-bg);
}

.gh-pipeline-stage {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.gh-pipeline-node {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  min-height: 22px;
  height: 22px;
  line-height: 1;
  padding: 0 8px;
  border-radius: 6px;
  border: 1px solid var(--primary);
  background: color-mix(in srgb, var(--primary) 12%, var(--body-bg));
  color: var(--body-text);
  font-size: 11px;
  font-weight: 500;
  cursor: pointer;
  transition: opacity 150ms ease, border-color 150ms ease, background-color 150ms ease;

  &:hover {
    background: color-mix(in srgb, var(--primary) 20%, var(--body-bg));
  }

  &.disabled {
    border-style: dashed;
    border-color: var(--border);
    background: transparent;
    opacity: 0.55;

    .gh-node-title {
      text-decoration: line-through;
    }
  }
}

.gh-node-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: var(--primary);
  flex: 0 0 auto;

  &.off {
    background: var(--muted, var(--border));
  }
}

.gh-node-title {
  white-space: nowrap;
}

.gh-node-loop {
  font-size: 11px;
  color: var(--primary);
  opacity: 0.85;
}

.gh-pipeline-arrow {
  color: var(--text-secondary, var(--muted));
  font-size: 12px;
  line-height: 1;
  user-select: none;
}

.gh-rework-actions {
  display: flex;
  justify-content: flex-end;
  gap: 6px;
  margin-top: 2px;
}

.gh-action-cancel,
.gh-action-submit {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-height: 22px;
  height: 22px;
  line-height: 1;
  padding: 0 10px;
  border-radius: 4px;
  font-size: 11px;
  font-weight: 500;
  cursor: pointer;
}

.gh-action-cancel {
  border: 1px solid var(--border);
  background: transparent;
  color: var(--body-text);
}

.gh-action-submit {
  border: 1px solid var(--primary);
  background: var(--primary);
  color: var(--primary-text, #fff);

  &:disabled {
    opacity: 0.6;
    cursor: not-allowed;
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
