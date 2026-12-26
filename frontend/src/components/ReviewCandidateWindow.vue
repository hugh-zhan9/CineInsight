<template>
  <VirtualVideoList
    :items="rows"
    :active="active"
    :query-key="queryKey"
    :layout-key="sortMode"
    :scroll-owner-selector="scrollOwnerSelector"
    :estimate-height="estimateHeight"
    :item-version="itemVersion"
    :overscan="5"
  >
    <template #default="{ item }">
      <slot v-if="item.kind === 'header'" name="header" :group="item.group"></slot>
      <div v-else-if="item.kind === 'facet'" class="review-candidate-window__facet" data-test="ai-review-facet-divider">
        <slot name="facet" :group="item.group" :namespace="item.namespace">
          <span class="review-candidate-window__facet-label">{{ item.namespace }}</span>
        </slot>
      </div>
      <div v-else class="review-candidate-window__candidate">
        <div class="review-candidate-window__context">{{ groupName(item.group) }}</div>
        <slot name="candidate" :group="item.group" :candidate="item.candidate"></slot>
      </div>
    </template>
  </VirtualVideoList>
</template>

<script>
import VirtualVideoList from './VirtualVideoList.vue';
import { candidateNamespace, sortCandidatesByNamespace } from '../utils/aiTagReview.js';

// Projection only: the parent still owns every candidate and group action.
// Individual candidate rows keep a single-media group bounded as well.
export default {
  name: 'ReviewCandidateWindow',
  components: { VirtualVideoList },
  props: {
    groups: { type: Array, default: () => [] },
    kind: { type: String, required: true },
    active: { type: Boolean, default: true },
    queryKey: { type: String, default: '' },
    sortMode: { type: String, default: 'confidence' },
    scrollOwnerSelector: { type: String, required: true }
  },
  computed: {
    rows() {
      const rows = [];
      const groupByNamespace = this.sortMode === 'namespace';
      for (const group of this.groups) {
        const id = this.kind === 'image' ? group.imageID : group.videoId;
        rows.push({ id: `group:${id}`, kind: 'header', group });
        const rawCandidates = group.items || group.candidates || [];
        const candidates = groupByNamespace ? sortCandidatesByNamespace(rawCandidates) : rawCandidates;
        let currentNamespace = null;
        for (const candidate of candidates) {
          if (groupByNamespace) {
            const namespace = candidateNamespace(candidate);
            if (namespace !== currentNamespace) {
              currentNamespace = namespace;
              rows.push({ id: `facet:${id}:${namespace}`, kind: 'facet', group, namespace });
            }
          }
          rows.push({ id: `candidate:${candidate.id}`, kind: 'candidate', group, candidate });
        }
      }
      return rows;
    }
  },
  methods: {
    groupName(group) { return group.name || group.videoName || ''; },
    estimateHeight(row) {
      if (row.kind === 'header') return this.kind === 'image' ? 100 : 210;
      if (row.kind === 'facet') return 32;
      return 112;
    },
    itemVersion(row) {
      if (row.kind === 'header') {
        return JSON.stringify([
          this.groupName(row.group),
          row.group.videoPath,
          row.group.deleted,
          row.group.videoDeleted,
          row.group.videoTags,
          Boolean(row.group.analysisReused),
        ]);
      }
      if (row.kind === 'facet') {
        return JSON.stringify([this.groupName(row.group), row.namespace]);
      }
      return JSON.stringify([
        this.groupName(row.group),
        row.candidate.suggested_name,
        row.candidate.suggested_namespace,
        row.candidate.candidate_kind,
        row.candidate.evidence_timestamps_ms,
        row.candidate.reasoning,
        row.candidate.confidence,
        row.candidate.matched_tag,
      ]);
    }
  }
};
</script>

<style scoped>
.review-candidate-window__facet {
  display: flex;
  align-items: center;
  gap: var(--space-2);
  min-height: 32px;
  padding: var(--space-1) 0;
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-semibold);
}
.review-candidate-window__facet::after {
  content: '';
  flex: 1 1 auto;
  height: 1px;
  background: var(--hairline-soft);
}
.review-candidate-window__facet-label {
  flex: 0 0 auto;
  padding: 2px var(--space-2);
  border-radius: var(--radius-pill);
  background: var(--panel-muted-bg);
  color: var(--text-secondary);
}
.review-candidate-window__candidate { display: flow-root; padding: 4px 0 8px; }
.review-candidate-window__context { color: var(--text-secondary); font-size: var(--fs-caption); overflow-wrap: anywhere; margin-bottom: var(--space-1); }
</style>
