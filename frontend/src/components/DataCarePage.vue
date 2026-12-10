<template>
  <!-- 数据维护（docs/loopx/design/2026-10-12-data-care，D-DC-01）：失联 · 完整度 · 规则 · 体检。 -->
  <section class="page-content data-care-page">
    <PageHeader title="数据维护" subtitle="找回失联文件、补全元数据、自动整理与数据体检">
      <!-- 页签（D-UD-06 AppTabs），每个页签带 data-care-tab-* 钩子。 -->
      <template #below>
        <AppTabs v-model="tab" :tabs="pageTabs" id-prefix="data-care" aria-label="数据维护内容" />
      </template>
    </PageHeader>
    <!-- 当前页签的面板：role=tabpanel、id 与 aria-labelledby 落在面板组件的根节点上，与页签互相指向。 -->
    <component
      :is="activePanel"
      :id="`data-care-panel-${tab}`"
      :key="tab"
      role="tabpanel"
      :aria-labelledby="`data-care-tab-${tab}`"
      :directories="directories"
      @open-video-id="$emit('open-video-id', $event)"
      @run-command="(id, label) => $emit('run-command', id, label)"
      @videos-changed="$emit('videos-changed', $event)"
      @open-library-missing="$emit('open-library-missing', $event)"
      @navigate="$emit('navigate', $event)"
    />
  </section>
</template>

<script>
import LostMediaPanel from './data-care/LostMediaPanel.vue';
import CompletenessPanel from './data-care/CompletenessPanel.vue';
import AutomationRulesPanel from './data-care/AutomationRulesPanel.vue';
import DataHealthPanel from './data-care/DataHealthPanel.vue';
import AppTabs from './ui/AppTabs.vue';
import PageHeader from './ui/PageHeader.vue';

export const DATA_CARE_TABS = [
  { key: 'lost', label: '失联', panel: 'LostMediaPanel' },
  { key: 'completeness', label: '完整度', panel: 'CompletenessPanel' },
  { key: 'rules', label: '规则', panel: 'AutomationRulesPanel' },
  { key: 'health', label: '体检', panel: 'DataHealthPanel' }
];

export default {
  name: 'DataCarePage',
  components: { AppTabs, LostMediaPanel, CompletenessPanel, AutomationRulesPanel, DataHealthPanel, PageHeader },
  props: {
    // { tab, token }：命令面板「数据维护 · 某页签」带进来；token 变化才切，避免回到页面时被旧请求拉回。
    tabRequest: { type: Object, default: null },
    directories: { type: Array, default: () => [] }
  },
  emits: ['open-video-id', 'run-command', 'videos-changed', 'open-library-missing', 'navigate'],
  data() {
    return { tab: this.validTab(this.tabRequest?.tab) || 'lost', tabs: DATA_CARE_TABS };
  },
  computed: {
    pageTabs() {
      return this.tabs.map(item => ({ key: item.key, label: item.label, dataTest: `data-care-tab-${item.key}` }));
    },
    activePanel() {
      return (DATA_CARE_TABS.find(item => item.key === this.tab) || DATA_CARE_TABS[0]).panel;
    }
  },
  watch: {
    'tabRequest.token'() {
      const tab = this.validTab(this.tabRequest?.tab);
      if (tab) this.tab = tab;
    }
  },
  methods: {
    validTab(tab) {
      return DATA_CARE_TABS.some(item => item.key === tab) ? tab : '';
    }
  }
};
</script>

<style scoped>
.data-care-page { display: grid; gap: var(--space-5); align-content: start; }
.data-care-page > :deep(.ui-page-header) { margin-bottom: 0; }

/* 统一四个子面板内卡片的 Linear / macOS Pro 表面质感与间距节奏 */
.data-care-page :deep(.lost-root),
.data-care-page :deep(.lost-panel),
.data-care-page :deep(.completeness-group),
.data-care-page :deep(.rules-run),
.data-care-page :deep(.rules-row),
.data-care-page :deep(.data-health__check) {
  padding: var(--space-4) 18px;
  border: 1px solid var(--hairline);
  border-radius: var(--radius-lg);
  background: var(--panel-bg);
  box-shadow: var(--shadow-card);
  transition: border-color var(--transition), box-shadow var(--transition);
}

.data-care-page :deep(.rules-row:hover),
.data-care-page :deep(.data-health__check:hover) {
  border-color: var(--border-strong);
}

.data-care-page :deep(.lost-root__head),
.data-care-page :deep(.completeness-group__head) {
  padding-bottom: var(--space-2);
  border-bottom: 1px solid var(--hairline-faint);
}

.data-care-page :deep(.lost-toolbar),
.data-care-page :deep(.completeness-head),
.data-care-page :deep(.rules-head),
.data-care-page :deep(.data-health__head) {
  padding: var(--space-3) var(--space-4);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-lg);
  background: var(--panel-subtle-bg);
}
</style>
