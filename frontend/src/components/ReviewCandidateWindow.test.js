import { flushPromises, mount } from '@vue/test-utils';
import { describe, expect, it } from 'vitest';
import ReviewCandidateWindow from './ReviewCandidateWindow.vue';
import VirtualVideoList from './VirtualVideoList.vue';

describe.each(['video', 'image'])('bounded %s review projection', kind => {
  it('keeps all group members available to actions while rendering a bounded candidate window', async () => {
    const items = Array.from({ length: 100000 }, (_, i) => ({ id: i + 1, suggested_name: `候选 ${i + 1}` }));
    const group = { videoId: 7, imageID: 7, videoName: 'same media', name: 'same media', candidates: items, items };
    const host = document.createElement('div');
    host.className = 'review-host';
    document.body.appendChild(host);
    const wrapper = mount(ReviewCandidateWindow, {
      attachTo: host,
      props: { groups: [group], kind, scrollOwnerSelector: '.review-host' },
      slots: { header: '<div>header</div>', candidate: '<div>candidate</div>' }
    });
    try {
      await flushPromises();
      expect(wrapper.vm.rows).toHaveLength(100001);
      expect(wrapper.vm.rows[0].group.items).toHaveLength(100000);
      expect(wrapper.vm.rows.at(-1).id).toBe('candidate:100000');
      expect(wrapper.findAll('[data-virtual-row-id]').length).toBeLessThan(20);
      const list = wrapper.findComponent(VirtualVideoList);
      const index = list.vm.layoutIndex;
      const last = index.window(index.totalHeight - 200, index.totalHeight, 5);
      expect(last.endIndex).toBe(100001);
      expect(last.endIndex - last.startIndex).toBeLessThan(10);
      expect(list.props('scrollOwnerSelector')).toBe('.review-host');
    } finally { wrapper.unmount(); host.remove(); }
  });

  it('preserves header/candidate order and stable IDs when an earlier candidate is removed', async () => {
    const groups = [1, 2].map(id => ({ videoId: id, imageID: id, items: [{ id: id * 10 }, { id: id * 10 + 1 }] }));
    const wrapper = mount(ReviewCandidateWindow, { props: { groups, kind, active: false, scrollOwnerSelector: '.review-host' } });
    try {
      expect(wrapper.vm.rows.map(row => row.id)).toEqual(['group:1', 'candidate:10', 'candidate:11', 'group:2', 'candidate:20', 'candidate:21']);
      await wrapper.setProps({ groups: [{ ...groups[0], items: groups[0].items.slice(1) }, groups[1]] });
      expect(wrapper.vm.rows.map(row => row.id)).toEqual(['group:1', 'candidate:11', 'group:2', 'candidate:20', 'candidate:21']);
    } finally { wrapper.unmount(); }
  });
});

describe('ReviewCandidateWindow namespace grouping & itemVersion', () => {
  it('emits facet separator rows with estimateHeight 32 when sortMode is namespace', async () => {
    const groups = [{
      videoId: 42,
      videoName: 'sample.mp4',
      analysisReused: true,
      candidates: [
        { id: 1, suggested_name: '杂项', suggested_namespace: '', confidence: 'high' },
        { id: 2, suggested_name: '夜景', suggested_namespace: '场景', confidence: 'medium' },
        { id: 3, suggested_name: '海边', suggested_namespace: '场景', confidence: 'high' },
        { id: 4, suggested_name: '纪录片', suggested_namespace: '题材', confidence: 'high' },
      ],
    }];
    const wrapper = mount(ReviewCandidateWindow, {
      props: { groups, kind: 'video', active: true, sortMode: 'namespace', scrollOwnerSelector: '.review-host' },
      slots: { header: '<div>header</div>', candidate: '<div>candidate</div>' },
    });
    try {
      await flushPromises();
      expect(wrapper.vm.rows.map(row => ({ id: row.id, kind: row.kind, namespace: row.namespace }))).toEqual([
        { id: 'group:42', kind: 'header', namespace: undefined },
        { id: 'facet:42:题材', kind: 'facet', namespace: '题材' },
        { id: 'candidate:4', kind: 'candidate', namespace: undefined },
        { id: 'facet:42:场景', kind: 'facet', namespace: '场景' },
        { id: 'candidate:3', kind: 'candidate', namespace: undefined },
        { id: 'candidate:2', kind: 'candidate', namespace: undefined },
        { id: 'facet:42:未分类', kind: 'facet', namespace: '未分类' },
        { id: 'candidate:1', kind: 'candidate', namespace: undefined },
      ]);
      const facetRow = wrapper.vm.rows.find(row => row.kind === 'facet');
      expect(wrapper.vm.estimateHeight(facetRow)).toBe(32);
      expect(wrapper.findAll('[data-test="ai-review-facet-divider"]').map(el => el.text())).toEqual(['题材', '场景', '未分类']);
    } finally { wrapper.unmount(); }
  });

  it('tracks suggested_namespace, candidate_kind, evidence_timestamps_ms, and group.analysisReused in itemVersion', () => {
    const baseGroup = { videoId: 7, videoName: 'a.mp4', analysisReused: false, candidates: [] };
    const baseCandidate = {
      id: 1,
      suggested_name: '夜景',
      suggested_namespace: '场景',
      candidate_kind: 'existing_tag',
      evidence_timestamps_ms: [1000],
      confidence: 'high',
    };
    const wrapper = mount(ReviewCandidateWindow, {
      props: { groups: [{ ...baseGroup, candidates: [baseCandidate] }], kind: 'video', active: false, scrollOwnerSelector: '.review-host' },
    });
    try {
      const headerRowA = { kind: 'header', group: { ...baseGroup, analysisReused: false } };
      const headerRowB = { kind: 'header', group: { ...baseGroup, analysisReused: true } };
      expect(wrapper.vm.itemVersion(headerRowA)).not.toBe(wrapper.vm.itemVersion(headerRowB));

      const candRow = overrides => ({ kind: 'candidate', group: baseGroup, candidate: { ...baseCandidate, ...overrides } });
      const baseVer = wrapper.vm.itemVersion(candRow({}));
      expect(wrapper.vm.itemVersion(candRow({ suggested_namespace: '氛围' }))).not.toBe(baseVer);
      expect(wrapper.vm.itemVersion(candRow({ candidate_kind: 'structured_facet' }))).not.toBe(baseVer);
      expect(wrapper.vm.itemVersion(candRow({ evidence_timestamps_ms: [1000, 2000] }))).not.toBe(baseVer);
    } finally { wrapper.unmount(); }
  });
});
