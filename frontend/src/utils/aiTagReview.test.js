import { describe, expect, it } from 'vitest';
import {
  approvableCandidateIDs,
  buildNamespaceOptions,
  candidateKind,
  candidateNamespace,
  evidenceTimestampsMS,
  filterCandidatesByAttributes,
  filterCandidatesForReview,
  groupCandidatesByVideo,
  isApprovableCandidate,
  isForbiddenFacetNamespace,
  isUnmatchedStructuredFacet,
  sortCandidatesByNamespace,
  UNCLASSIFIED_NAMESPACE,
} from './aiTagReview.js';

describe('aiTagReview structured facet helpers', () => {
  it('resolves candidate namespace with suggested_namespace -> matched_tag.namespace -> 未分类 fallback', () => {
    expect(candidateNamespace({ suggested_namespace: ' 场景 ', matched_tag: { namespace: '题材' } })).toBe('场景');
    expect(candidateNamespace({ suggested_namespace: '  ', matched_tag: { namespace: '氛围' } })).toBe('氛围');
    expect(candidateNamespace({ suggested_namespace: '', matched_tag: { namespace: '' } })).toBe(UNCLASSIFIED_NAMESPACE);
    expect(candidateNamespace({})).toBe(UNCLASSIFIED_NAMESPACE);
  });

  it('distinguishes existing_tag vs unmatched structured_facet and excludes unmatched rows from bulk approval', () => {
    const matchedExisting = { id: 1, matched_tag_id: 10, candidate_kind: 'existing_tag', confidence: 'high' };
    const legacyExisting = { id: 2, matched_tag_id: 11, confidence: 'medium' };
    const unmatchedFacet = { id: 3, matched_tag_id: null, candidate_kind: 'structured_facet', confidence: 'high' };
    const boundFacet = { id: 4, matched_tag_id: 12, candidate_kind: 'structured_facet', confidence: 'high' };
    const deletedMatched = { id: 5, matched_tag_id: 13, candidate_kind: 'existing_tag', confidence: 'high', video_deleted: true };
    const lowMatched = { id: 6, matched_tag_id: 14, candidate_kind: 'existing_tag', confidence: 'low' };

    expect(candidateKind(legacyExisting)).toBe('existing_tag');
    expect(candidateKind(unmatchedFacet)).toBe('structured_facet');
    expect(isUnmatchedStructuredFacet(unmatchedFacet)).toBe(true);
    expect(isUnmatchedStructuredFacet(boundFacet)).toBe(false);
    expect(isUnmatchedStructuredFacet(matchedExisting)).toBe(false);

    expect(isApprovableCandidate(matchedExisting)).toBe(true);
    expect(isApprovableCandidate(legacyExisting)).toBe(true);
    expect(isApprovableCandidate(unmatchedFacet)).toBe(false);
    expect(isApprovableCandidate(boundFacet)).toBe(true);
    expect(isApprovableCandidate(deletedMatched)).toBe(false);
    expect(isApprovableCandidate(lowMatched)).toBe(false);
    expect(approvableCandidateIDs([matchedExisting, legacyExisting, unmatchedFacet, boundFacet, deletedMatched, lowMatched])).toEqual([1, 2, 4]);
  });

  it('builds namespace options excluding 人物/自动 and keeping controlled facets first + 未分类 last', () => {
    expect(isForbiddenFacetNamespace('人物')).toBe(true);
    expect(isForbiddenFacetNamespace('自动')).toBe(true);
    expect(isForbiddenFacetNamespace('场景')).toBe(false);

    const options = buildNamespaceOptions([
      { id: 1, name: '张三', namespace: '人物' },
      { id: 2, name: '短视频', namespace: '自动' },
      { id: 3, name: '胶片', namespace: '风格' },
      { id: 4, name: '海边', namespace: '场景' },
      { id: 5, name: '其他', namespace: '' },
    ]);
    expect(options).toEqual(['题材', '场景', '氛围', '人物特征', '内容看点', '画质特征', '风格', '未分类']);
  });

  it('aggregates analysisReused and sorts by namespace when sortMode is namespace', () => {
    const list = [
      { id: 1, video_id: 10, confidence: 'high', suggested_namespace: '', analysis_reused: false, video: { id: 10, name: 'a.mp4' } },
      { id: 2, video_id: 10, confidence: 'medium', suggested_namespace: '场景', analysis_reused: true, video: { id: 10, name: 'a.mp4' } },
      { id: 3, video_id: 10, confidence: 'high', suggested_namespace: '题材', analysis_reused: false, video: { id: 10, name: 'a.mp4' } },
      { id: 4, video_id: 10, confidence: 'high', suggested_namespace: '场景', analysis_reused: false, video: { id: 10, name: 'a.mp4' } },
    ];

    const byConfidence = groupCandidatesByVideo(list);
    expect(byConfidence).toHaveLength(1);
    expect(byConfidence[0].analysisReused).toBe(true);
    expect(byConfidence[0].candidates.map(c => c.id)).toEqual([1, 3, 4, 2]);

    const byNamespace = groupCandidatesByVideo(list, { sortMode: 'namespace' });
    expect(byNamespace[0].analysisReused).toBe(true);
    expect(byNamespace[0].candidates.map(c => c.id)).toEqual([3, 4, 2, 1]);
    expect(sortCandidatesByNamespace(list).map(c => candidateNamespace(c))).toEqual(['题材', '场景', '场景', '未分类']);
  });

  it('filters by namespace, candidateKind, and searches suggested_namespace', () => {
    const list = [
      { id: 1, suggested_name: '夜景', suggested_namespace: '场景', candidate_kind: 'existing_tag', matched_tag_id: 10, confidence: 'high' },
      { id: 2, suggested_name: '航拍', suggested_namespace: '内容看点', candidate_kind: 'structured_facet', matched_tag_id: null, confidence: 'high' },
      { id: 3, suggested_name: '杂项', suggested_namespace: '', candidate_kind: '', matched_tag_id: 12, confidence: 'medium' },
    ];

    expect(filterCandidatesByAttributes(list, { namespace: '内容看点' }).map(c => c.id)).toEqual([2]);
    expect(filterCandidatesByAttributes(list, { namespace: '未分类' }).map(c => c.id)).toEqual([3]);
    expect(filterCandidatesByAttributes(list, { candidateKind: 'structured_facet' }).map(c => c.id)).toEqual([2]);
    expect(filterCandidatesByAttributes(list, { candidateKind: 'existing_tag' }).map(c => c.id)).toEqual([1, 3]);
    expect(filterCandidatesForReview(list, '内容看点').map(c => c.id)).toEqual([2]);
  });

  it('dedupes, validates, and caps evidence timestamps at 5', () => {
    expect(evidenceTimestampsMS({ evidence_timestamps_ms: [-10, 1200, 1200, 'abc', 3500, 5000, 7000, 9000, 11000] }))
      .toEqual([1200, 3500, 5000, 7000, 9000]);
    expect(evidenceTimestampsMS({})).toEqual([]);
  });
});
