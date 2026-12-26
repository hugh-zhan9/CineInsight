<template>
  <DialogShell
    v-if="visible"
    title="AI 标签管理"
    size="lg"
    :class="['ai-tag-review-modal', { 'ai-tag-review-modal--wide': qualityEnabled }]"
    data-test="ai-tag-review-dialog"
    @close="$emit('close')"
  >
      <div class="ai-tag-review-header">
        <div>
          <!-- 分页之后 candidates 是"已加载的"，不是总数：总数取后端汇总（META-08），
               还有下一页时再单独说已加载了多少。 -->
          <p class="help-text" data-test="ai-review-counts">AI 标签待审 {{ pendingCandidateTotal }} 条<span v-if="candidateCursor">（已加载 {{ candidates.length }} 条）</span>，视频同源待审 {{ pendingSameSourceCount }} 条<span v-if="reviewSection === 'tags' && hasActiveFilter">，当前筛选 {{ filteredCandidates.length }} 条标签</span>。</p>
          <p v-if="summary && !summary.config_available" class="ai-tag-warning">AI 配置不可用，后台分析已暂停。</p>
        </div>
      </div>

      <!-- 原型 A6：两个页签合并成主从布局——待审在左，质量评估作为右侧
           352px 常驻只读面板。判断一条候选值不值得批准时，命中率就在旁边。 -->
      <div :class="['ai-review-split', { 'ai-review-split--with-quality': qualityEnabled }]">
        <div class="ai-review-main">
        <!-- 三个待审工作台（D-UD-06 AppTabs）：条数写全（后端汇总的总数，META-08），不截成 99+。
             页签下面整块是当前工作台的面板（role=tabpanel，与页签的 aria-controls / id 互相指向）。 -->
        <AppTabs v-model="reviewSection" class="ai-review-type-tabs" :tabs="reviewTabs" id-prefix="ai-review" aria-label="待审工作台类型" />
        <div :id="`ai-review-panel-${reviewSection}`" class="ai-review-panel" role="tabpanel" :aria-labelledby="`ai-review-tab-${reviewSection}`">

        <!-- 人物候选自带说明与刷新（它的数据与 AI 标签候选不是同一批），
             所以这一行工具条只属于另外两个页签。 -->
        <div v-if="reviewSection !== 'face'" class="ai-tag-review-actions">
          <input
            v-if="reviewSection === 'tags'"
            v-model="reviewSearch"
            type="search"
            class="search-input ai-tag-review-search"
            placeholder="搜索视频、路径、候选标签"
          />
          <p v-else class="same-source-help">同源判断只提供证据；确认后可「去清理」决定删哪一个，删除后会退出当前待审列表。</p>
          <button type="button" class="btn btn--secondary" @click="loadCandidates" :disabled="loading">刷新</button>
        </div>

        <!-- 同源「删除 A / 删除 B」走带结果码的删除（D-PC04）：删完给整批撤销条，撤销后重取两类待审。 -->
        <TrashUndoBanner ref="sameSourceTrashUndo" kind="video" :after-restore="afterSameSourceRestore" />

        <!-- 批量审阅（D-PC29 / META-11）：结构化筛选叠加关键词；「批准筛选结果」只交出
             已加载且命中筛选的候选 ID；「按标签整批批准」才走服务端筛选，并先预览数量。 -->
        <div v-if="reviewSection === 'tags'" class="ai-tag-review-batch-bar" data-test="ai-review-batch-bar">
          <select v-model="filterConfidence" class="select-input ai-tag-review-filter" aria-label="按置信度筛选" data-test="ai-review-filter-confidence">
            <option value="">全部置信度</option>
            <option value="high">仅高置信</option>
            <option value="medium">仅中置信</option>
          </select>
          <select v-model.number="filterTagID" class="select-input ai-tag-review-filter" aria-label="按候选标签筛选" data-test="ai-review-filter-tag">
            <option :value="0">全部候选标签</option>
            <option v-for="option in tagOptions" :key="option.id" :value="option.id">{{ option.name }}</option>
          </select>
          <select v-model="filterNamespace" class="select-input ai-tag-review-filter" aria-label="按分类维度筛选" data-test="ai-review-filter-namespace">
            <option value="">全部维度</option>
            <option v-for="ns in namespaceOptions" :key="ns" :value="ns">{{ ns }}</option>
          </select>
          <select v-model="filterCandidateKind" class="select-input ai-tag-review-filter" aria-label="按候选类型筛选" data-test="ai-review-filter-kind">
            <option value="">全部类型</option>
            <option value="existing_tag">匹配已有标签</option>
            <option value="structured_facet">结构化新标签建议</option>
          </select>
          <select v-model="sortMode" class="select-input ai-tag-review-filter" aria-label="组内排序方式" data-test="ai-review-sort-mode">
            <option value="confidence">按置信度</option>
            <option value="namespace">按分类维度分组</option>
          </select>
          <button
            type="button"
            class="btn btn--primary btn--sm"
            data-test="ai-approve-filtered"
            :disabled="!filteredApprovableIDs.length || reviewBatchBusy || reviewRefreshCount > 0"
            title="先统计数量，再批准已加载的筛选结果"
            @click="approveFilteredResults"
          >批准已加载结果（{{ filteredApprovableIDs.length }}）…</button>
          <button
            type="button"
            class="btn btn--secondary btn--sm"
            data-test="ai-approve-by-tag"
            :disabled="reviewBatchBusy || reviewRefreshCount > 0"
            title="先统计数量，再批准当前全部筛选结果，包括未加载的候选"
            @click="approveByTag"
          >批准全部筛选结果…</button>
          <span class="help-text ai-tag-review-batch-hint">手动添加标签只会让同一标签的候选退出待审，不会作废这个视频的其他候选；新标签建议不会加入一键批量批准。</span>
        </div>

        <AIReviewBatchControls ref="reviewBatch" kind="video" :visible="visible && reviewSection === 'tags'" :query="candidateQuery" @busy="reviewBatchBusy = $event" @outcomes="applyBatchOutcomes" @settled="batchSettled" />

        <p v-if="notice && reviewSection !== 'face'" class="ai-tag-review-notice" role="status" data-test="ai-review-notice">{{ notice }}</p>
        <p v-if="contextError && reviewSection !== 'face'" class="ai-tag-review-error" role="alert">{{ contextError }}</p>
        <p v-if="error && reviewSection !== 'face'" class="ai-tag-review-error" role="alert">{{ error }}<span v-if="candidates.length">；保留上次已加载的结果。</span></p>
        <p v-if="loading && candidates.length && reviewSection === 'tags'" class="help-text" role="status">正在查询全部待审候选…</p>

        <div class="ai-review-workbench-content" data-test="ai-review-scroll-area">
          <!-- 人物候选面板自己管加载与报错，不受 AI 标签候选那一次请求的成败影响。 -->
          <FaceClusterReviewPanel v-if="reviewSection === 'face'" />
          <div v-else-if="loading && !candidates.length" class="ai-tag-review-empty" role="status">加载中…</div>
          <div v-else-if="error && !candidates.length" class="ai-tag-review-empty">候选未能加载，请重试。</div>
          <template v-else-if="reviewSection === 'same-source'">
            <section v-if="sameSourceRelations.length" class="same-source-review-section">
              <div v-for="relation in sameSourceRelations" :key="relation.id" class="same-source-row">
                <div class="same-source-main">
                  <div class="same-source-pair">
                    <article class="same-source-video-card">
                      <div :class="['same-source-thumbnail', { 'same-source-thumbnail--failed': thumbnailFailed(relation.video_a_id) }]">
                        <img
                          v-if="!thumbnailFailed(relation.video_a_id)"
                          :src="thumbnailURL(relation.video_a_id)"
                          :alt="`${relation.video_a?.name || `视频 ${relation.video_a_id}`} 缩略图`"
                          loading="lazy"
                          @error="markThumbnailFailed(relation.video_a_id)"
                        />
                        <AppIcon v-else name="play" :size="24" />
                      </div>
                      <div class="same-source-video-title"><span>A</span><strong :title="relation.video_a?.name || ''">{{ relation.video_a?.name || `视频 ${relation.video_a_id}` }}</strong></div>
                      <p v-if="formatMediaMeta(relation.video_a).length" class="same-source-meta" data-test="same-source-meta">{{ formatMediaMeta(relation.video_a).join(' · ') }}</p>
                      <p class="same-source-path" :title="relation.video_a?.path || ''">{{ relation.video_a?.path || '原始路径不可用' }}</p>
                    </article>
                    <span class="same-source-link" aria-hidden="true">↔</span>
                    <article class="same-source-video-card">
                      <div :class="['same-source-thumbnail', { 'same-source-thumbnail--failed': thumbnailFailed(relation.video_b_id) }]">
                        <img
                          v-if="!thumbnailFailed(relation.video_b_id)"
                          :src="thumbnailURL(relation.video_b_id)"
                          :alt="`${relation.video_b?.name || `视频 ${relation.video_b_id}`} 缩略图`"
                          loading="lazy"
                          @error="markThumbnailFailed(relation.video_b_id)"
                        />
                        <AppIcon v-else name="play" :size="24" />
                      </div>
                      <div class="same-source-video-title"><span>B</span><strong :title="relation.video_b?.name || ''">{{ relation.video_b?.name || `视频 ${relation.video_b_id}` }}</strong></div>
                      <p v-if="formatMediaMeta(relation.video_b).length" class="same-source-meta" data-test="same-source-meta">{{ formatMediaMeta(relation.video_b).join(' · ') }}</p>
                      <p class="same-source-path" :title="relation.video_b?.path || ''">{{ relation.video_b?.path || '原始路径不可用' }}</p>
                    </article>
                  </div>
                  <div class="same-source-evidence">
                    <span class="ai-confidence ai-confidence--high">高置信</span>
                    <p v-if="relation.reasoning" class="ai-candidate-reason">{{ relation.reasoning }}</p>
                  </div>
                </div>
                <div class="ai-candidate-actions">
                  <button type="button" class="btn btn--secondary btn--sm" title="同时打开两个视频" @click="previewSameSource(relation)" :disabled="processingIds.includes(`same-source-preview-${relation.id}`)">预览</button>
                  <button type="button" class="btn btn--danger btn--sm" title="磁盘上的原文件保留，记录可在回收站中恢复" @click="openSameSourceDelete(relation, 'a')" :disabled="processingIds.includes(`same-source-delete-${relation.video_a_id}`)">从片库移除 A</button>
                  <button type="button" class="btn btn--danger btn--sm" title="磁盘上的原文件保留，记录可在回收站中恢复" @click="openSameSourceDelete(relation, 'b')" :disabled="processingIds.includes(`same-source-delete-${relation.video_b_id}`)">从片库移除 B</button>
                  <!-- D-PC27：确认同源之后卡片留下，给出「去清理」——清理中心会把这一对标为
                       「已确认同源」，用户只需决定删哪一个。 -->
                  <template v-if="relation.confirmed">
                    <span class="same-source-confirmed-badge" :data-test="`same-source-confirmed-${relation.id}`">已确认同源</span>
                    <button type="button" class="btn btn--primary btn--sm" :data-test="`same-source-go-cleanup-${relation.id}`" @click="goToCleanup(relation)">去清理</button>
                  </template>
                  <template v-else>
                    <button type="button" class="btn btn--primary btn--sm" @click="confirmSameSource(relation)" :disabled="processingIds.includes(`same-source-${relation.id}`)">确认同源</button>
                    <button type="button" class="btn btn--secondary btn--sm" @click="rejectSameSource(relation)" :disabled="processingIds.includes(`same-source-${relation.id}`)">不是同源</button>
                  </template>
                </div>
              </div>
            </section>
            <div v-else-if="contextLoading" class="ai-tag-review-empty" role="status">正在加载视频同源关系…</div>
            <div v-else-if="contextError" class="ai-tag-review-empty">同源列表未能加载，请重试。</div>
            <div v-else class="ai-tag-review-empty">暂无待处理的视频同源关系</div>
          </template>
          <template v-else>
            <!-- 还有下一页时不能说"暂无"：那只是当页被处理空了。 -->
            <div v-if="groups.length === 0 && !candidateCursor" class="ai-tag-review-empty">{{ hasActiveFilter ? '没有匹配的待审 AI 标签' : '暂无待审 AI 标签' }}</div>
            <ReviewCandidateWindow v-if="groups.length" class="ai-tag-review-list" :groups="groups" kind="video" :query-key="candidateQueryKey" :sort-mode="sortMode" :active="visible && reviewSection === 'tags'" scroll-owner-selector=".ai-review-workbench-content">
              <template #header="{ group }">
              <section class="ai-video-group">
                <div class="ai-video-title">
                  <!-- 光看文件名判断不了一条标签候选对不对，缩略图是最便宜的证据。
                       复用同源审阅那一套：/preview/thumbnail 路由 + 本地失败占位。 -->
                  <div :class="['ai-video-thumbnail', { 'ai-video-thumbnail--failed': thumbnailFailed(group.videoId) }]">
                    <img
                      v-if="!thumbnailFailed(group.videoId)"
                      :src="thumbnailURL(group.videoId)"
                      :alt="`${group.videoName} 缩略图`"
                      loading="lazy"
                      @error="markThumbnailFailed(group.videoId)"
                    />
                    <AppIcon v-else name="play" :size="20" />
                  </div>
                  <!-- 标题列自己占满剩余宽度，动作按钮另起一行：五个按钮和缩略图
                       挤在同一行时，标题会被压到一个字一行。 -->
                  <div class="ai-video-name">
                    <div class="ai-video-name-row">
                      <span class="ai-video-name-text" :title="group.videoName">{{ group.videoName }}</span>
                      <span v-if="group.videoDeleted" class="ai-video-deleted-badge">已删除</span>
                      <AppBadge
                        v-if="group.analysisReused"
                        tone="accent"
                        data-test="ai-review-reused-analysis"
                        title="本轮打标复用了该视频的内容分析时间线与摘要，未重复抽帧调用视觉模型"
                      >已复用内容分析</AppBadge>
                    </div>
                    <div v-if="formatMediaMeta(group.video).length" class="ai-video-meta" data-test="ai-video-meta">
                      <span v-for="part in formatMediaMeta(group.video)" :key="part">{{ part }}</span>
                    </div>
                    <div v-if="group.videoPath" class="ai-video-path" :title="group.videoPath">{{ group.videoPath }}</div>
                  </div>
                </div>
                <div class="ai-video-actions">
                  <button
                    type="button"
                    class="btn btn--primary btn--sm"
                    :data-test="`ai-approve-group-${group.videoId}`"
                    :disabled="group.videoDeleted || !approvableCandidateIDs(group.candidates).length || reviewBatchBusy || reviewRefreshCount > 0"
                    @click="approveGroup(group)"
                  >批准本组全部</button>
                  <button type="button" class="btn btn--secondary btn--sm" @click="previewVideo(group.videoId)" :disabled="group.videoDeleted || processingIds.includes(`preview-${group.videoId}`)">预览视频</button>
                  <button type="button" class="btn btn--secondary btn--sm" @click="openRenameDialog(group)" :disabled="group.videoDeleted || processingIds.includes(`rename-${group.videoId}`)">重命名</button>
                  <button type="button" class="btn btn--secondary btn--sm" @click="openManualTagDialog(group)" :disabled="group.videoDeleted">手动添加标签</button>
                  <button type="button" class="btn btn--secondary btn--sm" @click="rejectVideoGroup(group)" :disabled="processingIds.includes(`reject-video-${group.videoId}`)">全部拒绝</button>
                  <button type="button" class="btn btn--secondary btn--sm" @click="retryVideo(group.videoId)" :disabled="group.videoDeleted || processingIds.includes(group.videoId)">重新分析</button>
                  <button
                    v-if="!group.videoDeleted && group.analysisReused"
                    type="button"
                    class="btn btn--secondary btn--sm"
                    data-test="ai-review-open-summary"
                    @click="openSummaryDialog(group)"
                  >内容摘要</button>
                </div>
                <div class="ai-video-existing-tags">
                  <span class="ai-video-existing-tags-label">已有标签</span>
                  <div v-if="group.videoTags.length" class="ai-video-existing-tag-list">
                    <span
                      v-for="tag in group.videoTags"
                      :key="tag.id"
                      class="tag-badge ai-video-existing-tag"
                      :style="{ backgroundColor: tagBgColor(tag.color) }"
                    >
                      {{ tag.name }}
                    </span>
                  </div>
                  <span v-else class="ai-video-no-tags">暂无</span>
                </div>

              </section>
              </template>
              <template #candidate="{ candidate }">
                <div class="ai-candidate-row">
                  <div class="ai-candidate-main">
                    <span
                      class="ai-confidence"
                      :class="confidenceMeta(candidate.confidence).className"
                      :data-confidence="candidate.confidence"
                    >
                      {{ confidenceMeta(candidate.confidence).label }}
                    </span>
                    <span class="ai-candidate-namespace" data-test="ai-candidate-namespace">{{ candidateNamespace(candidate) }}</span>
                    <span class="ai-candidate-name">{{ candidate.suggested_name }}</span>
                    <span v-if="candidate.matched_tag" class="ai-match-note">匹配已有：{{ candidate.matched_tag.namespace ? `${candidate.matched_tag.namespace} / ` : '' }}{{ candidate.matched_tag.name }}</span>
                    <AppBadge
                      v-else-if="isUnmatchedStructuredFacet(candidate)"
                      tone="neutral"
                      class="ai-candidate-new-tag-badge"
                      data-test="ai-candidate-new-tag-badge"
                    >新标签建议 · {{ candidate.suggested_namespace || '未分类' }}</AppBadge>
                    <span v-else class="ai-match-note">新标签候选</span>
                    <p v-if="candidate.reasoning" class="ai-candidate-reason">{{ candidate.reasoning }}</p>
                    <div v-if="evidenceTimestampsMS(candidate).length" class="ai-candidate-evidence" data-test="ai-candidate-evidence">
                      <span class="ai-candidate-evidence-label">证据时间</span>
                      <template v-for="ms in evidenceTimestampsMS(candidate)" :key="ms">
                        <span
                          v-if="candidate.video_deleted"
                          class="ai-evidence-chip ai-evidence-chip--disabled"
                          data-test="ai-candidate-evidence-chip"
                          aria-disabled="true"
                        >{{ formatAnalysisTimestamp(ms) }}</span>
                        <button
                          v-else
                          type="button"
                          class="btn btn--ghost btn--sm ai-evidence-chip"
                          :class="{ 'ai-evidence-chip--active': isEvidencePreviewPinned(candidate.video_id, ms) }"
                          data-test="ai-candidate-evidence-chip"
                          @mouseenter="onEvidenceMouseEnter($event, candidate, ms)"
                          @mouseleave="onEvidenceMouseLeave"
                          @click="onEvidenceClick($event, candidate, ms)"
                        >{{ formatAnalysisTimestamp(ms) }}</button>
                      </template>
                    </div>
                  </div>
                  <div class="ai-candidate-actions">
                    <button
                      v-if="isUnmatchedStructuredFacet(candidate)"
                      type="button"
                      class="btn btn--primary btn--sm"
                      data-test="ai-approve-create-tag"
                      :disabled="candidate.video_deleted || isLowConfidenceCandidate(candidate) || processingIds.includes(candidate.id)"
                      @click="openPromoteFacetDialog(candidate)"
                    >采纳并建标签…</button>
                    <button
                      v-else
                      type="button"
                      class="btn btn--primary"
                      @click="approve(candidate)"
                      :disabled="candidate.video_deleted || processingIds.includes(candidate.id)"
                    >批准</button>
                    <button
                      type="button"
                      class="btn btn--secondary"
                      :class="{ 'btn--sm': isUnmatchedStructuredFacet(candidate) }"
                      @click="reject(candidate)"
                      :disabled="processingIds.includes(candidate.id)"
                    >拒绝</button>
                  </div>
                </div>
              </template>
            </ReviewCandidateWindow>
            <div v-if="candidateCursor" class="ai-review-load-more">
              <button
                type="button"
                class="btn btn--secondary btn--sm"
                data-test="ai-candidate-load-more"
                :disabled="loadingMore || loading"
                @click="loadMoreCandidates()"
              >{{ loadingMore ? '加载中…' : '加载更多候选' }}</button>
              <span>已加载 {{ candidates.length }} 条，还有更多</span>
            </div>
          </template>
        </div>
        </div>
        </div>

        <aside v-if="qualityEnabled" class="ai-review-quality" data-test="ai-quality-tab">
          <h4 class="ai-review-quality-title">质量评估</h4>
          <AIQualityPanel :tags="tags" />
        </aside>
      </div>

      <!-- 重命名是表单，用叠在上面的对话框（Esc 只关这一层）；「全部拒绝」与「从片库移除」走统一确认框（D-UD-07 第 2 级）。 -->
      <DialogShell v-if="renameConfirm.show" title="重命名视频" size="sm" class="ai-confirm-dialog" data-test="ai-rename-dialog" @close="cancelRenameDialog">
        <input
          v-model="renameConfirm.newName"
          type="text"
          class="text-input ai-tag-rename-input"
          placeholder="输入新文件名"
          aria-label="新文件名"
          data-test="ai-rename-input"
          @keyup.enter="renameConfirmVideo"
          ref="renameInput"
        />
        <p class="ai-confirm-note">扩展名会自动保留（{{ renameConfirm.ext }}）</p>
        <p class="ai-confirm-video">{{ renameConfirm.videoName }}</p>
        <template #footer>
          <button type="button" class="btn btn--secondary" @click="cancelRenameDialog">取消</button>
          <button type="button" class="btn btn--primary" data-test="ai-rename-confirm" @click="renameConfirmVideo" :disabled="processingIds.includes(`rename-${renameConfirm.videoId}`)">重命名</button>
        </template>
      </DialogShell>

      <DialogShell
        v-if="promoteFacetDialog.show"
        title="采纳并创建标签"
        size="sm"
        class="ai-promote-facet-dialog"
        data-test="ai-promote-facet-dialog"
        :busy="Boolean(promoteFacetDialog.candidate && processingIds.includes(promoteFacetDialog.candidate.id))"
        @close="closePromoteFacetDialog"
      >
        <p class="ai-confirm-note">确认标签名称与所属分类；创建后会同步关联到当前视频，并将同库同名待审建议自动绑定到此标签。</p>
        <div class="ai-promote-facet-field">
          <label for="ai-promote-facet-name">标签名称</label>
          <input
            id="ai-promote-facet-name"
            ref="promoteFacetNameInput"
            v-model="promoteFacetDialog.overrideName"
            type="text"
            class="text-input"
            maxlength="32"
            placeholder="输入标签名"
            data-test="ai-promote-facet-name"
            @keyup.enter="confirmPromoteFacet"
          />
        </div>
        <div class="ai-promote-facet-field">
          <label for="ai-promote-facet-namespace">分类维度</label>
          <select
            id="ai-promote-facet-namespace"
            v-model="promoteFacetDialog.overrideNamespace"
            class="select-input"
            data-test="ai-promote-facet-namespace"
          >
            <option v-if="!promoteFacetDialog.candidate?.suggested_namespace" value="">未分类</option>
            <option v-for="ns in promoteNamespaceOptions" :key="ns" :value="ns">{{ ns }}</option>
          </select>
          <p class="help-text">不允许选择「人物」或「自动」系统分类。</p>
        </div>
        <p v-if="promoteFacetDialog.error" class="ai-tag-review-error" role="alert" data-test="ai-promote-facet-error">{{ promoteFacetDialog.error }}</p>
        <template #footer>
          <button type="button" class="btn btn--secondary" @click="closePromoteFacetDialog">取消</button>
          <button
            type="button"
            class="btn btn--primary"
            data-test="ai-promote-facet-confirm"
            :disabled="Boolean(promoteFacetDialog.candidate && processingIds.includes(promoteFacetDialog.candidate.id))"
            @click="confirmPromoteFacet"
          >采纳并建标签</button>
        </template>
      </DialogShell>

      <DialogShell
        v-if="summaryDialog.show"
        :title="summaryDialogTitle"
        size="md"
        class="ai-summary-dialog"
        data-test="ai-review-summary-dialog"
        @close="closeSummaryDialog"
      >
        <p v-if="summaryDialog.loading" class="help-text" role="status">正在加载内容摘要…</p>
        <p v-else-if="summaryDialog.error" class="ai-tag-review-error" role="alert">{{ summaryDialog.error }}</p>
        <div v-else-if="summaryDialog.analysis" class="ai-summary-content">
          <p v-if="summaryDialog.analysis.one_line_summary" class="ai-summary-oneline" data-test="ai-summary-oneline">{{ summaryDialog.analysis.one_line_summary }}</p>
          <p v-if="summaryDialog.analysis.full_summary" class="ai-summary-full" data-test="ai-summary-full">{{ summaryDialog.analysis.full_summary }}</p>
          <section v-if="summaryHighlights.length" class="ai-summary-highlights" data-test="ai-summary-highlights">
            <h4 class="ai-summary-highlights-title">高能看点</h4>
            <ul class="ai-summary-highlight-list">
              <li v-for="(item, idx) in summaryHighlights" :key="`${item.start_ms}-${idx}`" class="ai-summary-highlight-item">
                <span class="ai-summary-highlight-time">{{ formatAnalysisTimestamp(item.start_ms) }}</span>
                <div class="ai-summary-highlight-body">
                  <strong v-if="item.title">{{ item.title }}</strong>
                  <p v-if="item.highlight_reason || item.description">{{ item.highlight_reason || item.description }}</p>
                </div>
              </li>
            </ul>
          </section>
          <p v-if="!summaryDialog.analysis.one_line_summary && !summaryDialog.analysis.full_summary && !summaryHighlights.length" class="help-text">当前内容分析暂无可展示的摘要文本。</p>
        </div>
        <p v-else class="help-text">暂无可展示的内容摘要。</p>
        <template #footer>
          <button type="button" class="btn btn--secondary" @click="closeSummaryDialog">关闭</button>
        </template>
      </DialogShell>

      <AddTagDialog
        :visible="manualTagDialog.show"
        :video="manualTagDialog.video"
        :tags="tags"
        @close="closeManualTagDialog"
        @tag-added="handleManualTagAdded"
      />

      <Teleport to="body">
        <div
          v-if="evidencePreview"
          class="ai-evidence-preview-popover"
          data-test="ai-evidence-preview-popover"
          :style="{ top: `${evidencePreview.top}px`, left: `${evidencePreview.left}px` }"
          role="dialog"
          aria-label="证据时间帧预览"
        >
          <div class="ai-evidence-preview-popover__frame">
            <img
              v-if="evidencePreview.imageUrl && !evidencePreview.failed"
              :src="evidencePreview.imageUrl"
              :alt="`${evidencePreview.videoName} ${formatAnalysisTimestamp(evidencePreview.ms)} 证据帧`"
            />
            <span v-else-if="evidencePreview.loading" role="status">正在加载帧预览…</span>
            <span v-else>帧预览暂不可用</span>
          </div>
          <div class="ai-evidence-preview-popover__meta">
            <span>{{ formatAnalysisTimestamp(evidencePreview.ms) }}</span>
            <button
              v-if="evidencePreview.pinned"
              type="button"
              class="btn btn--secondary btn--sm"
              data-test="ai-evidence-open-video"
              :disabled="processingIds.includes(`preview-${evidencePreview.videoId}`)"
              @click="previewVideo(evidencePreview.videoId)"
            >打开视频预览</button>
            <button
              v-if="evidencePreview.pinned"
              type="button"
              class="btn-icon btn--sm"
              aria-label="关闭帧预览"
              data-test="ai-evidence-close-popover"
              @click="closeEvidencePreview"
            ><AppIcon name="close" :size="16" /></button>
          </div>
        </div>
      </Teleport>
  </DialogShell>
</template>

<script>
import { ApproveAITagCandidate, ApproveStructuredFacetCandidate, ConfirmSameSourceRelation, GetAIReviewCandidates, GetAITaggingStatusSummary, ListAITagCandidatePage, SearchAITagCandidatePage, ListSameSourceRelations, MarkSameSourceRelationRead, PreviewExternally, RejectAITagCandidate, RejectAITagCandidatesByVideo, RejectSameSourceRelation, RenameVideo, RetryAITagging } from '../../wailsjs/go/app/App';
import AddTagDialog from './AddTagDialog.vue';
import AIReviewBatchControls from './AIReviewBatchControls.vue';
import ReviewCandidateWindow from './ReviewCandidateWindow.vue';
import AIQualityPanel from './AIQualityPanel.vue';
import FaceClusterReviewPanel from './FaceClusterReviewPanel.vue';
import AppBadge from './ui/AppBadge.vue';
import AppIcon from './ui/AppIcon.vue';
import AppTabs from './ui/AppTabs.vue';
import DialogShell from './ui/DialogShell.vue';
import TrashUndoBanner from './video-list/TrashUndoBanner.vue';
import { appendCandidates, applyReviewCandidateRefresh, reviewOutcomeCandidateIDs, approvableCandidateIDs, buildNamespaceOptions, candidateNamespace, candidateTagOptions, confidenceMeta, createRejectVideoConfirm, evidenceTimestampsMS, filterCandidatesByAttributes, filterCandidatesForReview, groupCandidatesByVideo, isForbiddenFacetNamespace, isUnmatchedStructuredFacet, removeCandidateById, removeCandidatesAfterApproval, removeCandidatesByMedia, removeCandidatesForManualTags, UNCLASSIFIED_NAMESPACE } from '../utils/aiTagReview.js';
import { formatMediaMeta } from '../utils/mediaDetails.js';
import { confirmAction } from '../utils/feedback.js';
import { formatAnalysisTimestamp, formatContentAnalysisError, STRUCTURED_FACET_NAMESPACES, videoAnalysisAPI } from '../utils/videoAnalysisAPI.js';
import { createThumbnailReader } from '../utils/videoThumbnail.js';

export default {
  name: 'AITagReviewDialog',
  components: { ReviewCandidateWindow, AIReviewBatchControls, AddTagDialog, AIQualityPanel, AppBadge, AppIcon, AppTabs, DialogShell, FaceClusterReviewPanel, TrashUndoBanner },
  props: {
    visible: { type: Boolean, default: false },
    tags: { type: Array, default: () => [] },
    qualityEnabled: { type: Boolean, default: true },
  },
  // open-cleanup（P-035 新增）：确认同源后点「去清理」，载荷 { relationId, videoIds: [a, b] }；
  // 宿主页负责关掉本弹窗、打开清理中心并定位这一对。
  emits: ['close', 'changed', 'open-cleanup'],
  data() {
    return {
      candidates: [],
      // 结构化筛选（D-PC29）：与关键词叠加，「批准筛选结果」按叠加后的已加载候选批准。
      reviewBatchBusy: false,
      reviewRefreshQueue: Promise.resolve(),
      reviewRefreshCount: 0,
      filterConfidence: '',
      filterTagID: 0,
      filterNamespace: '',
      filterCandidateKind: '',
      sortMode: 'confidence',
      // 批量批准结果、手动加标签之后的说明。与 error 分开：error 会把整个列表换成报错。
      notice: '',
      // 候选按 id 游标分页：candidateCursor 非 0 表示后端还有下一页。
      candidateCursor: 0,
      loadingMore: false,
      // 两次"回到第一页"竞速时，用 token 保证只有最后一次的结果落到界面上
      // （在途的翻页请求由 loadMoreCandidates 自己按游标判定，见那里的注释）。
      candidateLoadToken: 0,
      contextLoadToken: 0,
      contextLoading: false,
      contextError: '',
      pendingMore: null,
      searchTimer: null,
      requestedQueryKey: '',
      loadedQueryKey: '',
      loadedQuery: { keyword: '', confidence: '', tag_id: 0, suggested_namespace: '', candidate_kind: '' },
      reviewSection: 'tags',
      sameSourceRelations: [],
      summary: null,
      loading: false,
      error: '',
      reviewSearch: '',
      processingIds: [],
      thumbnailFailures: {},
      manualTagDialog: { show: false, video: null },
      rejectConfirm: { show: false, videoId: 0, videoName: '', count: 0, candidateIds: [] },
      renameConfirm: { show: false, videoId: 0, videoName: '', videoPath: '', newName: '', ext: '(无)' },
      sameSourceDeleteConfirm: { show: false, relationId: 0, side: 'a', videoId: 0, videoName: '', videoPath: '' },
      promoteFacetDialog: { show: false, candidate: null, overrideName: '', overrideNamespace: '', error: '' },
      summaryDialog: { show: false, videoId: 0, videoName: '', loading: false, error: '', analysis: null },
      summaryLoadToken: 0,
      evidencePreview: null,
      evidenceHoverTimer: null,
    };
  },
  computed: {
    candidateQuery() {
      return {
        media_id: 0,
        keyword: String(this.reviewSearch || '').trim(),
        confidence: this.filterConfidence,
        tag_id: Number(this.filterTagID) || 0,
        suggested_namespace: this.filterNamespace,
        candidate_kind: this.filterCandidateKind,
        status: 'pending',
      };
    },
    candidateQueryKey() {
      return JSON.stringify({ ...this.candidateQuery, keyword: this.candidateQuery.keyword.toLowerCase() });
    },
    filteredCandidates() {
      const structured = filterCandidatesByAttributes(this.candidates, {
        confidence: this.loadedQuery.confidence,
        tagId: this.loadedQuery.tag_id,
        namespace: this.loadedQuery.suggested_namespace,
        candidateKind: this.loadedQuery.candidate_kind,
      });
      return filterCandidatesForReview(structured, this.loadedQuery.keyword);
    },
    groups() {
      return groupCandidatesByVideo(this.filteredCandidates, { sortMode: this.sortMode });
    },
    hasActiveFilter() {
      return Boolean(
        String(this.reviewSearch || '').trim()
        || this.filterConfidence
        || this.filterTagID
        || this.filterNamespace
        || this.filterCandidateKind
      );
    },
    // 已加载范围以当前成功查询为准；新筛选尚未加载时不可使用旧列表。
    filteredApprovableIDs() {
      return this.loadedQueryKey === this.candidateQueryKey ? approvableCandidateIDs(this.filteredCandidates) : [];
    },
    namespaceOptions() {
      return buildNamespaceOptions(this.tags, STRUCTURED_FACET_NAMESPACES);
    },
    promoteNamespaceOptions() {
      const current = String(this.promoteFacetDialog.candidate?.suggested_namespace || '').trim();
      const extra = current && !isForbiddenFacetNamespace(current) ? [current] : [];
      return buildNamespaceOptions(this.tags, STRUCTURED_FACET_NAMESPACES, extra)
        .filter(ns => ns !== UNCLASSIFIED_NAMESPACE);
    },
    summaryDialogTitle() {
      return this.summaryDialog.videoName ? `内容摘要 · ${this.summaryDialog.videoName}` : '内容摘要';
    },
    summaryHighlights() {
      const list = Array.isArray(this.summaryDialog.analysis?.highlights) ? this.summaryDialog.analysis.highlights : [];
      return list.slice(0, 5);
    },
    tagOptions() {
      const options = new Map(candidateTagOptions(this.candidates).map(tag => [Number(tag.id), tag]));
      for (const tag of this.tags) if (Number(tag?.id)) options.set(Number(tag.id), { id: Number(tag.id), name: tag.name });
      return [...options.values()].sort((a, b) => a.name.localeCompare(b.name));
    },
    // 待审总数取后端汇总（META-08）；汇总还没回来时退回已加载条数。
    reviewTabs() {
      return [
        { key: 'tags', label: 'AI 标签待审', count: String(this.pendingCandidateTotal), dataTest: 'ai-candidate-review-tab' },
        { key: 'same-source', label: '视频同源待审', count: String(this.pendingSameSourceCount), dataTest: 'same-source-review-tab' },
        { key: 'face', label: '人物候选', dataTest: 'face-cluster-review-tab' }
      ];
    },
    pendingCandidateTotal() {
      if (typeof this.summary?.pending === 'number') return this.summary.pending;
      return `${this.candidates.length}${this.candidateCursor ? '+' : ''}`;
    },
    // 确认过的同源留在列表里等「去清理」，但已经不算待审了。
    pendingSameSourceCount() {
      if (this.contextLoading) return '加载中';
      if (this.contextError) return '未知';
      return this.sameSourceRelations.filter(relation => !relation.confirmed).length;
    },
  },
  watch: {
    candidateQueryKey(value) {
      if (!this.visible || value === this.requestedQueryKey) return;
      clearTimeout(this.searchTimer);
      // 输入时立即作废旧响应，不等待防抖定时器启动下一次请求。
      ++this.candidateLoadToken;
      this.pendingMore = null;
      this.loadingMore = false;
      this.searchTimer = setTimeout(() => this.loadCandidates({ queryOnly: true }), 200);
    },
    // 同源「已读」的时机（D-PC27）：用户真的切到同源页签才算看过，打开弹窗不算。
    reviewSection(value) {
      if (value !== 'tags') this.closeEvidencePreview();
      if (value === 'same-source') this.markSameSourceRead();
    },
    visible(value) {
      if (value) {
        // 弹窗是常驻挂载的：不在每次打开时清掉，缩略图一次失败就会占位到重启应用。
        this.thumbnailFailures = {};
        this.reviewSection = 'tags';
        this.reviewSearch = '';
        this.filterConfidence = '';
        this.filterTagID = 0;
        this.filterNamespace = '';
        this.filterCandidateKind = '';
        this.sortMode = 'confidence';
        this.notice = '';
        this.closePromoteFacetDialog();
        this.closeSummaryDialog();
        this.closeEvidencePreview();
        this.loadCandidates();
      } else {
        this.stopCandidateRequests();
        this.closePromoteFacetDialog();
        this.closeSummaryDialog();
        this.closeEvidencePreview();
      }
    },
  },
  beforeUnmount() {
    this.stopCandidateRequests();
    this.closeSummaryDialog();
    this.closeEvidencePreview();
  },
  methods: {
    confidenceMeta,
    formatMediaMeta,
    approvableCandidateIDs,
    candidateNamespace,
    isUnmatchedStructuredFacet,
    evidenceTimestampsMS,
    formatAnalysisTimestamp,
    isLowConfidenceCandidate(candidate) {
      return String(candidate?.confidence || '').toLowerCase() === 'low';
    },
    isEvidencePreviewPinned(videoId, ms) {
      return Boolean(this.evidencePreview?.pinned && this.evidencePreview.videoId === Number(videoId) && this.evidencePreview.ms === Number(ms));
    },
    ensureEvidenceReader() {
      if (this._evidenceReader) return this._evidenceReader;
      this._evidenceReader = createThumbnailReader(
        (imageUrl, atMs) => {
          if (!this.evidencePreview || this.evidencePreview.ms !== atMs) return;
          this.evidencePreview = { ...this.evidencePreview, loading: false, failed: false, imageUrl };
        },
        () => {
          if (!this.evidencePreview) return;
          this.evidencePreview = { ...this.evidencePreview, loading: false, failed: true, imageUrl: '' };
        },
        undefined,
        { width: 320 }
      );
      return this._evidenceReader;
    },
    evidencePopoverPosition(target) {
      const width = 272;
      const height = 212;
      const margin = 12;
      const rect = target?.getBoundingClientRect?.();
      const vw = typeof window !== 'undefined' ? window.innerWidth || 1280 : 1280;
      const vh = typeof window !== 'undefined' ? window.innerHeight || 800 : 800;
      if (!rect || (rect.width === 0 && rect.height === 0 && rect.top === 0 && rect.left === 0)) {
        return { top: margin, left: margin };
      }
      const left = Math.min(Math.max(margin, rect.left), Math.max(margin, vw - width - margin));
      const belowTop = rect.bottom + 8;
      const top = belowTop + height <= vh - margin
        ? belowTop
        : Math.max(margin, rect.top - height - 8);
      return { top: Math.round(top), left: Math.round(left) };
    },
    openEvidencePreview(candidate, ms, pos, pinned) {
      const videoId = Number(candidate?.video_id || 0);
      if (!videoId || candidate?.video_deleted) return;
      const numericMS = Number(ms);
      const sameTarget = this.evidencePreview
        && this.evidencePreview.videoId === videoId
        && this.evidencePreview.ms === numericMS;
      if (sameTarget) {
        this.evidencePreview = { ...this.evidencePreview, pinned: Boolean(pinned), top: pos.top, left: pos.left };
        return;
      }
      this._evidenceReader?.cancel();
      this.evidencePreview = {
        videoId,
        videoName: candidate?.video?.name || `视频 #${videoId}`,
        ms: numericMS,
        pinned: Boolean(pinned),
        loading: true,
        failed: false,
        imageUrl: '',
        top: pos.top,
        left: pos.left,
      };
      this.ensureEvidenceReader().request(videoId, numericMS, { width: 320 });
    },
    onEvidenceMouseEnter(event, candidate, ms) {
      if (candidate?.video_deleted || this.evidencePreview?.pinned) return;
      clearTimeout(this.evidenceHoverTimer);
      const pos = this.evidencePopoverPosition(event?.currentTarget);
      this.evidenceHoverTimer = setTimeout(() => {
        this.evidenceHoverTimer = null;
        if (!this.visible || this.evidencePreview?.pinned) return;
        this.openEvidencePreview(candidate, ms, pos, false);
      }, 180);
    },
    onEvidenceMouseLeave() {
      clearTimeout(this.evidenceHoverTimer);
      this.evidenceHoverTimer = null;
      if (this.evidencePreview && !this.evidencePreview.pinned) {
        this.closeEvidencePreview();
      }
    },
    onEvidenceClick(event, candidate, ms) {
      if (candidate?.video_deleted) return;
      clearTimeout(this.evidenceHoverTimer);
      this.evidenceHoverTimer = null;
      if (this.isEvidencePreviewPinned(candidate.video_id, ms)) {
        this.closeEvidencePreview();
        return;
      }
      const pos = this.evidencePopoverPosition(event?.currentTarget);
      this.openEvidencePreview(candidate, ms, pos, true);
    },
    closeEvidencePreview() {
      clearTimeout(this.evidenceHoverTimer);
      this.evidenceHoverTimer = null;
      this._evidenceReader?.cancel();
      this.evidencePreview = null;
    },
    openPromoteFacetDialog(candidate) {
      if (!candidate || candidate.video_deleted) return;
      const suggestedNS = String(candidate.suggested_namespace || '').trim();
      const initialNS = isForbiddenFacetNamespace(suggestedNS) ? STRUCTURED_FACET_NAMESPACES[0] : suggestedNS;
      this.promoteFacetDialog = {
        show: true,
        candidate,
        overrideName: String(candidate.suggested_name || '').trim(),
        overrideNamespace: initialNS,
        error: '',
      };
      this.$nextTick(() => {
        this.$refs.promoteFacetNameInput?.focus?.();
      });
    },
    closePromoteFacetDialog() {
      this.promoteFacetDialog = { show: false, candidate: null, overrideName: '', overrideNamespace: '', error: '' };
    },
    validatePromoteFacet(name, namespace) {
      if (!name) return '标签名不能为空。';
      if ([...name].length > 32) return '标签名不能超过 32 个字符。';
      if (name.includes('/') || name.includes('\\')) return '标签名不能包含 / 或 \\。';
      if (isForbiddenFacetNamespace(namespace)) return '不能选择「人物」或「自动」作为结构化标签分类。';
      return '';
    },
    async confirmPromoteFacet() {
      const candidate = this.promoteFacetDialog.candidate;
      if (!candidate) return;
      const overrideName = String(this.promoteFacetDialog.overrideName || '').trim();
      const overrideNamespace = String(this.promoteFacetDialog.overrideNamespace || '').trim();
      const validationError = this.validatePromoteFacet(overrideName, overrideNamespace);
      if (validationError) {
        this.promoteFacetDialog.error = validationError;
        return;
      }
      const processingKey = candidate.id;
      if (this.processingIds.includes(processingKey)) return;
      this.processingIds = [...this.processingIds, processingKey];
      this.promoteFacetDialog.error = '';
      this.error = '';
      this.notice = '';
      try {
        const approved = await ApproveStructuredFacetCandidate({
          candidate_id: Number(candidate.id),
          override_name: overrideName,
          override_namespace: overrideNamespace,
        });
        this.candidates = removeCandidatesAfterApproval(this.candidates, candidate, approved, 'video_id');
        this.closePromoteFacetDialog();
        this.notice = `已采纳并创建标签「${approved?.suggested_name || overrideName}」，当前列表已刷新。`;
        this.$emit('changed');
        if (this.visible) {
          await this.loadCandidates({ silent: true, queryOnly: true });
          this.refreshSummary();
        }
      } catch (err) {
        if (this.isStaleCandidateError(err)) {
          this.closePromoteFacetDialog();
          await this.loadCandidates({ silent: true });
          this.error = '这条候选已被处理或已过期，列表已刷新。';
        } else {
          this.promoteFacetDialog.error = String(err?.message || err || '采纳并创建标签失败');
        }
      } finally {
        this.processingIds = this.processingIds.filter(item => item !== processingKey);
      }
    },
    async openSummaryDialog(group) {
      if (!group?.videoId || group.videoDeleted) return;
      const token = ++this.summaryLoadToken;
      this.summaryDialog = {
        show: true,
        videoId: group.videoId,
        videoName: group.videoName || `视频 #${group.videoId}`,
        loading: true,
        error: '',
        analysis: null,
      };
      try {
        const analysis = await videoAnalysisAPI.getAnalysis(group.videoId);
        if (token !== this.summaryLoadToken || !this.summaryDialog.show) return;
        this.summaryDialog.analysis = analysis || null;
      } catch (err) {
        if (token !== this.summaryLoadToken || !this.summaryDialog.show) return;
        this.summaryDialog.error = formatContentAnalysisError(err, '加载内容摘要失败');
      } finally {
        if (token === this.summaryLoadToken) this.summaryDialog.loading = false;
      }
    },
    closeSummaryDialog() {
      ++this.summaryLoadToken;
      this.summaryDialog = { show: false, videoId: 0, videoName: '', loading: false, error: '', analysis: null };
    },
    thumbnailURL(videoId) {
      return `/preview/thumbnail/${videoId}`;
    },
    thumbnailFailed(videoId) {
      return !!this.thumbnailFailures[videoId];
    },
    markThumbnailFailed(videoId) {
      this.thumbnailFailures = { ...this.thumbnailFailures, [videoId]: true };
    },
    stopCandidateRequests() {
      clearTimeout(this.searchTimer);
      ++this.candidateLoadToken;
      ++this.contextLoadToken;
      this.pendingMore = null;
      this.loadingMore = false;
    },
    candidatePageRequest(query, cursor = 0, limit = 0) {
      return query.keyword || query.confidence || query.tag_id || query.suggested_namespace || query.candidate_kind
        ? SearchAITagCandidatePage({ ...query, cursor_id: cursor, limit })
        : ListAITagCandidatePage(0, '', 'pending', cursor, limit);
    },
    async loadReviewContext() {
      const token = ++this.contextLoadToken;
      this.contextLoading = true;
      this.contextError = '';
      try {
        const [summary, relations] = await Promise.all([GetAITaggingStatusSummary(), ListSameSourceRelations('detected', false)]);
        if (token !== this.contextLoadToken) return;
        this.summary = summary;
        this.sameSourceRelations = Array.isArray(relations) ? relations : [];
        if (this.reviewSection === 'same-source') await this.markSameSourceRead();
      } catch (err) {
        if (token === this.contextLoadToken) this.contextError = '加载待审汇总与同源列表失败: ' + err;
      } finally {
        if (token === this.contextLoadToken) this.contextLoading = false;
      }
    },
    async loadCandidates(options = {}) {
      clearTimeout(this.searchTimer);
      const silent = !!options.silent;
      const token = ++this.candidateLoadToken;
      const query = { ...this.candidateQuery };
      const key = this.candidateQueryKey;
      this.requestedQueryKey = key;
      if (!silent) this.loading = true;
      this.error = '';
      // 汇总与同源属于弹窗会话，关键词只替换候选请求，不能使它们失效。
      const contextRequest = options.queryOnly ? null : this.loadReviewContext();
      try {
        const candidatePage = await this.candidatePageRequest(query);
        if (token !== this.candidateLoadToken || key !== this.candidateQueryKey) return;
        // 这是"回到第一页"，不是追加：刷新、重命名、手动加标签等需要重新取数的
        // 动作都走这里，已经翻出来的后续页会被丢掉（换取的是列表与库一致）。
        this.candidates = Array.isArray(candidatePage?.items) ? candidatePage.items : [];
        this.candidateCursor = Number(candidatePage?.next_id || 0);
        this.loadedQuery = query;
        this.loadedQueryKey = key;
      } catch (err) {
        if (token !== this.candidateLoadToken) return;
        this.error = '加载 AI 标签候选失败: ' + err;
      } finally {
        if (token === this.candidateLoadToken) this.loading = false;
        await contextRequest;
      }
    },
    // D-PC27：同源「全部标已读」只在用户切到同源页签时做；打开弹窗、停在标签页签都不算。
    async markSameSourceRead() {
      const unread = this.sameSourceRelations.filter(relation => relation.is_unread);
      if (!unread.length) return;
      try {
        await Promise.all(unread.map(relation => MarkSameSourceRelationRead(relation.id)));
        const readIDs = new Set(unread.map(relation => Number(relation.id)));
        this.sameSourceRelations = this.sameSourceRelations.map(relation => (readIDs.has(Number(relation.id)) ? { ...relation, is_unread: false } : relation));
        if (this.summary) this.summary.same_source_unread = 0;
        this.$emit('changed');
      } catch (err) {
        this.error = '标记同源已读失败: ' + err;
      }
    },
    // 局部移除之后刷新汇总里的待审总数；读不到就保留上一次的数字（它只是个计数）。
    async refreshSummary() {
      try {
        const summary = await GetAITaggingStatusSummary();
        if (summary) this.summary = summary;
      } catch (err) {
        console.warn('刷新 AI 标签汇总失败:', err);
      }
    },
    // 取下一页并追加。筛选身份与游标都必须仍对应当前已加载数据。
    // 用请求自身的身份（发出时的游标）判断结果还能不能用，而不是 loadCandidates 里那个
    // 自增计数器：在一次（可能是静默的）重新加载在途时点"加载更多"，计数器已经是新值，
    // 旧游标的结果会被当成当前结果追加——列表跳过中间一整段候选，游标还越过了它们。
    // 反过来，重新加载后列表末尾仍停在同一个游标时，这一页正好接得上，照常追加。
    async loadMoreCandidates(limit = 0) {
      if (!this.candidateCursor || this.loadingMore || this.loadedQueryKey !== this.candidateQueryKey) return false;
      const cursor = this.candidateCursor;
      const key = this.candidateQueryKey;
      this.loadingMore = true;
      this.error = '';
      const request = this.candidatePageRequest({ ...this.candidateQuery }, cursor, limit);
      this.pendingMore = request;
      try {
        const page = await request;
        if (this.candidateCursor !== cursor || key !== this.candidateQueryKey || this.pendingMore !== request) return false;
        this.candidates = appendCandidates(this.candidates, page?.items);
        this.candidateCursor = Number(page?.next_id || 0);
        return true;
      } catch (err) {
        if (this.candidateCursor === cursor && key === this.candidateQueryKey && this.pendingMore === request) this.error = '加载更多 AI 标签候选失败: ' + err;
        return false;
      } finally {
        if (this.pendingMore === request) { this.pendingMore = null; this.loadingMore = false; }
      }
    },
    // 局部移除后如果当页空了但后端还有下一页，直接补上，否则用户会看到
    // 一个"空列表 + 加载更多"的假空态。
    async fillEmptyCandidatePage() {
      if (this.filteredCandidates.length || !this.candidateCursor) return;
      await this.loadMoreCandidates();
    },
    async approve(candidate) {
      await this.withProcessing(candidate.id, async () => {
        const item = await ApproveAITagCandidate(candidate.id);
        // 后端同时作废同视频同标签的其他候选：按同一规则局部移除，不再整表重拉
        // （重拉会把已翻出来的页丢掉）。同视频其他标签的候选保留（META-06）。
        this.candidates = removeCandidatesAfterApproval(this.candidates, candidate, item, 'video_id');
        this.$emit('changed');
        this.refreshSummary();
        await this.fillEmptyCandidatePage();
      });
    },
    async reject(candidate) {
      await this.withProcessing(candidate.id, async () => {
        await RejectAITagCandidate(candidate.id);
        this.candidates = removeCandidateById(this.candidates, candidate.id);
        this.refreshSummary();
        await this.fillEmptyCandidatePage();
      });
    },
    applyBatchOutcomes(outcomes) {
      const token = this.candidateLoadToken;
      this.reviewRefreshCount++;
      this.reviewRefreshQueue = this.reviewRefreshQueue.then(async () => {
        if (token !== this.candidateLoadToken) return;
        await this.refreshBatchOutcomes(outcomes);
      }).finally(() => { this.reviewRefreshCount--; });
      return this.reviewRefreshQueue;
    },
    async refreshBatchOutcomes(outcomes) {
      const ids = reviewOutcomeCandidateIDs(this.candidates, outcomes);
      const token = this.candidateLoadToken;
      const key = this.loadedQueryKey;
      for (let offset = 0; offset < ids.length; offset += 200) {
        const pageIDs = ids.slice(offset, offset + 200);
        const selected = new Set(pageIDs);
        const snapshot = this.candidates.filter(item => selected.has(Number(item.id)));
        try {
          const result = await GetAIReviewCandidates('video', pageIDs);
          if (token !== this.candidateLoadToken || key !== this.loadedQueryKey) return;
          if (!Array.isArray(result?.video_items)) throw new Error('候选核对结果无效');
          this.candidates = applyReviewCandidateRefresh(this.candidates, snapshot, result.video_items);
        } catch (err) { if (token === this.candidateLoadToken && key === this.loadedQueryKey) this.error = '核对候选当前状态失败，请刷新：' + err; return; }
      }
      await this.fillEmptyCandidatePage();
    },
    async batchSettled() {
      await this.reviewRefreshQueue;
      this.$emit('changed');
      this.refreshSummary();
      await this.fillEmptyCandidatePage();
    },
    approveGroup(group) {
      return this.$refs.reviewBatch?.previewLoaded(approvableCandidateIDs(group?.candidates), group?.videoName);
    },
    approveFilteredResults() {
      return this.$refs.reviewBatch?.previewLoaded([...this.filteredApprovableIDs]);
    },
    approveByTag() {
      return this.$refs.reviewBatch?.previewFiltered();
    },
    async rejectSameSource(relation) {
      await this.withProcessing(`same-source-${relation.id}`, async () => {
        await RejectSameSourceRelation(relation.id);
        this.sameSourceRelations = this.sameSourceRelations.filter(item => Number(item.id) !== Number(relation.id));
        this.$emit('changed');
      });
    },
    async confirmSameSource(relation) {
      await this.withProcessing(`same-source-${relation.id}`, async () => {
        await ConfirmSameSourceRelation(relation.id);
        // 卡片留下并换成「已确认同源 · 去清理」：确认本身不删任何东西，下一步是决定删哪个。
        this.sameSourceRelations = this.sameSourceRelations.map(item => (Number(item.id) === Number(relation.id) ? { ...item, confirmed: true, is_unread: false } : item));
        this.$emit('changed');
      });
    },
    goToCleanup(relation) {
      if (!relation?.id) return;
      this.$emit('open-cleanup', {
        relationId: Number(relation.id),
        videoIds: [Number(relation.video_a_id), Number(relation.video_b_id)]
      });
    },
    // 全部拒绝（D-UD-07 第 2 级）：统一确认框写清范围——后端按视频拒绝全部待审候选，不只是已加载的这几条。
    async rejectVideoGroup(group) {
      const confirmState = createRejectVideoConfirm(group);
      if (!confirmState) return;
      const confirmed = await confirmAction({
        level: 'confirm',
        title: '确认全部拒绝',
        message: `将拒绝「${confirmState.videoName}」下全部待审 AI 标签候选（当前已加载 ${confirmState.count} 个）。`,
        confirmText: '全部拒绝',
        danger: true
      });
      if (!confirmed) return;
      this.rejectConfirm = confirmState;
      await this.confirmRejectVideoGroup();
    },
    cancelRejectVideoGroup() {
      this.rejectConfirm = { show: false, videoId: 0, videoName: '', count: 0, candidateIds: [] };
    },
    async confirmRejectVideoGroup() {
      const videoId = this.rejectConfirm.videoId;
      if (!videoId) return;
      const candidateIds = [...this.rejectConfirm.candidateIds];
      await this.withProcessing(`reject-video-${videoId}`, async () => {
        await RejectAITagCandidatesByVideo(videoId);
        const rejectedIds = new Set(candidateIds);
        this.candidates = this.candidates.filter(candidate => !rejectedIds.has(Number(candidate.id)));
        this.cancelRejectVideoGroup();
        this.$emit('changed');
        this.refreshSummary();
        await this.fillEmptyCandidatePage();
      });
    },
    async retryVideo(videoId) {
      await this.withProcessing(videoId, async () => {
        await RetryAITagging(videoId);
        // RetryVideo 把这个视频的待审候选全部置 superseded，局部移除就够，
        // 不必回到第一页；新一轮候选要等后台分析跑完才出现。
        this.candidates = removeCandidatesByMedia(this.candidates, 'video_id', videoId);
        this.refreshSummary();
        await this.fillEmptyCandidatePage();
      });
    },
    async previewVideo(videoId) {
      await this.withProcessing(`preview-${videoId}`, async () => {
        await PreviewExternally(videoId);
      });
    },
    async previewSameSource(relation) {
      if (!relation || relation.video_a_deleted || relation.video_b_deleted) return;
      await this.withProcessing(`same-source-preview-${relation.id}`, async () => {
        await Promise.all([
          PreviewExternally(relation.video_a_id),
          PreviewExternally(relation.video_b_id),
        ]);
      });
    },
    // 从片库移除（D-UD-07 第 2 级、D-UD-08）：只删记录、原文件保留，统一确认框写清是哪一条与影响。
    async openSameSourceDelete(relation, side) {
      const normalizedSide = side === 'b' ? 'b' : 'a';
      const video = normalizedSide === 'a' ? relation?.video_a : relation?.video_b;
      const videoId = Number(video?.id || (normalizedSide === 'a' ? relation?.video_a_id : relation?.video_b_id) || 0);
      if (!relation?.id || !videoId) return;
      const state = {
        show: true,
        relationId: Number(relation.id),
        side: normalizedSide,
        videoId,
        videoName: video?.name || `视频 ${videoId}`,
        videoPath: video?.path || '',
        videoMeta: formatMediaMeta(video).join(' · '),
      };
      const confirmed = await confirmAction({
        level: 'confirm',
        title: `从片库移除视频 ${normalizedSide.toUpperCase()}`,
        message: `将从片库移除 1 条视频记录：「${state.videoName}」${state.videoMeta ? `（${state.videoMeta}）` : ''}，${state.videoPath || '原始路径不可用'}。`,
        impact: '磁盘上的原文件会保留；记录可在回收站中恢复。',
        confirmText: '从片库移除',
        danger: true
      });
      if (!confirmed) return;
      this.sameSourceDeleteConfirm = state;
      await this.confirmSameSourceDelete();
    },
    cancelSameSourceDelete() {
      this.sameSourceDeleteConfirm = { show: false, relationId: 0, side: 'a', videoId: 0, videoName: '', videoPath: '' };
    },
    async confirmSameSourceDelete() {
      const videoId = Number(this.sameSourceDeleteConfirm.videoId || 0);
      if (!videoId) return;
      const banner = this.$refs.sameSourceTrashUndo;
      await this.withProcessing(`same-source-delete-${videoId}`, async () => {
        // 只删记录（原文件保留）：与确认框的说明一致；只删记录不会遇到「不支持废纸篓」。
        const outcome = await banner.runDelete({ ids: [videoId], deleteFile: false, names: { [videoId]: this.sameSourceDeleteConfirm.videoName } });
        if (!outcome.removedIDs.includes(videoId)) {
          const failure = outcome.failures.find(item => item.id === videoId);
          throw new Error(`删除失败：${failure?.text || '记录保持原样'}`);
        }
        this.sameSourceRelations = this.sameSourceRelations.filter(relation => Number(relation.video_a_id) !== videoId && Number(relation.video_b_id) !== videoId);
        this.cancelSameSourceDelete();
        banner.showDeleteNotice(outcome, { reportFailures: false });
        await this.loadCandidates({ silent: true });
        this.$emit('changed');
      });
    },
    // 撤销（或从回收站恢复）之后，被删的那条回到库里，同源关系与候选都要重取。
    async afterSameSourceRestore() {
      await this.loadCandidates({ silent: true });
      this.$emit('changed');
    },
    openManualTagDialog(group) {
      if (!group?.videoId || group.videoDeleted) return;
      this.manualTagDialog = {
        show: true,
        video: {
          ...(group.video || {}),
          id: group.videoId,
          name: group.videoName,
          path: group.videoPath,
          tags: group.videoTags,
        },
      };
    },
    closeManualTagDialog() {
      this.manualTagDialog = { show: false, video: null };
    },
    // 手动加标签之后（META-06）：后端把同视频、同标签的待审候选置 superseded（原因「已手动
    // 添加」），这里按 (video_id, tag_id) 同一口径局部移除，并把新标签补到这个视频的「已有标签」上。
    // 同视频其他标签的候选保留，不再回到第一页重拉。
    async handleManualTagAdded(payload = {}) {
      const videoId = Number(payload?.videoIds?.[0] || this.manualTagDialog.video?.id || 0);
      const tagIds = (Array.isArray(payload?.tagIds) ? payload.tagIds : []).map(Number).filter(Boolean);
      if (videoId && tagIds.length) {
        const before = this.candidates.length;
        this.candidates = removeCandidatesForManualTags(this.candidates, videoId, tagIds);
        const removed = before - this.candidates.length;
        const added = Array.isArray(payload?.tags) ? payload.tags : [];
        this.candidates = this.candidates.map(candidate => {
          if (Number(candidate.video_id) !== videoId) return candidate;
          const existing = Array.isArray(candidate.video?.tags) ? candidate.video.tags : [];
          const known = new Set(existing.map(tag => Number(tag?.id)));
          return { ...candidate, video: { ...(candidate.video || {}), tags: [...existing, ...added.filter(tag => !known.has(Number(tag?.id)))] } };
        });
        this.notice = removed
          ? `已手动添加标签；同一标签的 ${removed} 条候选已退出待审，这个视频的其他候选保留。`
          : '已手动添加标签；这个视频的其他候选保留，可以继续审阅。';
        this.refreshSummary();
        await this.fillEmptyCandidatePage();
      }
      this.$emit('changed');
    },
    tagBgColor(hex) {
      if (!hex || !hex.startsWith('#')) return hex;
      // 标签色压到 35% 不透明（与原先按 rgba 算的一样），用 color-mix 免得在样式里写颜色函数。
      return `color-mix(in srgb, ${hex} 35%, transparent)`;
    },
    openRenameDialog(group) {
      if (!group?.videoId) return;
      const name = group.videoName || '';
      const dotIndex = name.lastIndexOf('.');
      const ext = dotIndex > 0 ? name.substring(dotIndex) : '';
      const baseName = ext ? name.slice(0, -ext.length) : name;
      this.renameConfirm = {
        show: true,
        videoId: group.videoId,
        videoName: name,
        videoPath: group.videoPath || '',
        newName: baseName,
        ext: ext || '(无)',
      };
      this.$nextTick(() => {
        if (this.$refs.renameInput) this.$refs.renameInput.focus();
      });
    },
    cancelRenameDialog() {
      this.renameConfirm = { show: false, videoId: 0, videoName: '', videoPath: '', newName: '', ext: '(无)' };
    },
    async renameConfirmVideo() {
      const { videoId, videoName, videoPath, newName, ext } = this.renameConfirm;
      const trimmedName = String(newName || '').trim();
      if (!videoId || !trimmedName) return;
      await this.withProcessing(`rename-${videoId}`, async () => {
        await RenameVideo(videoId, trimmedName);
        const finalName = trimmedName + (ext !== '(无)' ? ext : '');
        const finalPath = this.renamedPath(videoPath, videoName, finalName);
        this.candidates = this.candidates.map(candidate => {
          if (Number(candidate.video_id) !== Number(videoId)) return candidate;
          return {
            ...candidate,
            video: {
              ...(candidate.video || {}),
              id: videoId,
              name: finalName,
              path: finalPath,
            },
          };
        });
        this.cancelRenameDialog();
        this.$emit('changed');
      });
    },
    renamedPath(path, oldName, newName) {
      if (!path) return '';
      if (oldName && path.endsWith(oldName)) {
        return path.slice(0, -oldName.length) + newName;
      }
      const separatorIndex = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
      if (separatorIndex >= 0) {
        return path.slice(0, separatorIndex + 1) + newName;
      }
      return newName;
    },
    async withProcessing(id, action) {
      if (this.processingIds.includes(id)) return;
      this.processingIds = [...this.processingIds, id];
      this.error = '';
      this.notice = '';
      try {
        await action();
      } catch (err) {
        if (this.isStaleCandidateError(err)) {
          await this.loadCandidates({ silent: true });
          this.error = '这条候选已被处理或已过期，列表已刷新。';
        } else {
          this.error = String(err);
        }
      } finally {
        this.processingIds = this.processingIds.filter(item => item !== id);
      }
    },
    isStaleCandidateError(err) {
      const message = String(err?.message || err || '').toLowerCase();
      return message.includes('candidate is not pending') || message.includes('candidate is no longer pending');
    },
  },
};
</script>

<style scoped>
:deep(.ai-tag-review-modal) {
  position: relative;
  width: min(760px, calc(100vw - 40px));
  max-width: 760px;
  height: min(720px, calc(100vh - 48px));
  max-height: min(720px, calc(100vh - 48px));
  overflow: hidden;
  overflow-x: hidden;
  display: flex;
  flex-direction: column;
}

/* 右侧常驻质量面板要吃掉 352px，弹窗不加宽的话左侧待审流只剩三百多像素。
   多带一个 .ui-dialog 压过 DialogShell 的尺寸档（lg 760）。 */
:deep(.ai-tag-review-modal--wide.ui-dialog) {
  width: min(1120px, calc(100vw - 40px));
  max-width: 1120px;
}

/* 对话框正文不自己滚：滚动交给待审工作台的内容区（虚拟列表以它为滚动容器）。 */
:deep(.ai-tag-review-modal > .ui-dialog__body) {
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.ai-tag-review-header {
  display: flex;
  justify-content: space-between;
  gap: 16px;
  align-items: flex-start;
  border-bottom: 1px solid var(--border-color);
  padding-bottom: 14px;
  min-width: 0;
}

.ai-tag-review-header > div {
  min-width: 0;
}

.ai-tag-review-actions {
  display: flex;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 0;
  min-width: 0;
}

.ai-review-type-tabs { margin-top: var(--space-3); }

.same-source-help {
  flex: 1;
  margin: 0;
  color: var(--text-muted);
  font-size: var(--fs-caption);
}

.ai-tag-review-batch-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  padding: 0 0 10px;
  min-width: 0;
}

.ai-tag-review-filter {
  flex: 0 1 160px;
  min-width: 120px;
}

.ai-tag-review-batch-hint {
  flex: 1 1 100%;
  margin: 0;
}

.ai-tag-review-notice {
  margin: 0 0 10px;
  padding: 8px 10px;
  border: 1px solid var(--accent-border);
  border-radius: 8px;
  background: var(--accent-soft);
  color: var(--text-primary);
  font-size: var(--fs-caption);
  line-height: 1.5;
}

.same-source-confirmed-badge {
  display: inline-flex;
  align-items: center;
  padding: 0 8px;
  border-radius: 6px;
  background: var(--accent-soft);
  color: var(--accent-text);
  font-size: var(--fs-caption);
  font-weight: 700;
}

.ai-review-split {
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  flex: 1 1 auto;
  min-height: 0;
}

.ai-review-split--with-quality { grid-template-columns: minmax(0, 1fr) 352px; }

.ai-review-main { display: flex; flex-direction: column; min-width: 0; min-height: 0; }
/* 面板接着排成纵向：滚动仍交给里面的 .ai-review-workbench-content。 */
.ai-review-panel { display: flex; flex: 1 1 auto; flex-direction: column; min-width: 0; min-height: 0; }

.ai-review-quality {
  min-width: 0;
  overflow-y: auto;
  padding: 0 4px 0 16px;
  margin-left: 16px;
  border-left: 1px solid var(--hairline-soft);
  background: var(--panel-subtle-bg);
}

.ai-review-quality-title {
  margin: 14px 0 0;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
  font-weight: 700;
}

@media (max-width: 960px) {
  /* 窄屏放不下并排：质量面板落到待审流下面。两行按 fr 分高度，待审流始终占大头，
     不让质量面板的内容高度把待审流压到只剩一行。（应用窗口最小 1024px，这里
     只是兜底。） */
  .ai-review-split--with-quality { grid-template-columns: minmax(0, 1fr); grid-template-rows: minmax(0, 1.6fr) minmax(0, 1fr); }
  .ai-review-quality { padding-left: 0; margin-left: 0; border-left: 0; border-top: 1px solid var(--hairline-soft); }
}

.ai-review-workbench-content {
  flex: 1 1 auto;
  min-height: 0;
  overflow-x: hidden;
  overflow-y: auto;
  padding-right: 4px;
  overscroll-behavior: contain;
}

.ai-tag-review-search {
  flex: 1 1 auto;
  min-width: 180px;
}

.ai-tag-review-list {
  overflow-y: visible;
  overflow-x: hidden;
  padding-right: 4px;
  min-width: 0;
}

.same-source-review-section {
  margin-bottom: 16px;
  padding: 14px;
  border: 1px solid color-mix(in srgb, var(--accent-color) 28%, transparent);
  border-radius: var(--radius-md);
  background: color-mix(in srgb, var(--accent-color) 7%, var(--panel-bg));
}

.same-source-review-section h4 {
  margin: 0 0 10px;
}

/* 一对卡片与五个动作按钮并排时，每张卡只剩一百多像素，路径能竖出七八行；
   动作按钮改成卡片下面独立一行，两张卡分掉整个宽度。 */
.same-source-row {
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 10px 0;
  border-top: 1px solid var(--border-color);
}

.same-source-row .ai-candidate-actions {
  flex-wrap: wrap;
  justify-content: flex-end;
}

.same-source-row:first-of-type {
  border-top: 0;
}

.same-source-main {
  flex: 1 1 auto;
  min-width: 0;
}

.same-source-link {
  align-self: center;
  color: var(--text-secondary);
}

.same-source-pair {
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr);
  align-items: stretch;
  gap: 10px;
}

.same-source-video-card {
  min-width: 0;
  padding: 10px;
  border: 1px solid var(--border-color);
  border-radius: 9px;
  background: var(--control-bg);
}

.same-source-thumbnail {
  display: grid;
  width: 100%;
  aspect-ratio: 16 / 9;
  margin-bottom: 10px;
  place-items: center;
  overflow: hidden;
  border-radius: 8px;
  background: var(--thumb-bg);
  color: var(--thumb-fg);
}

.same-source-thumbnail img {
  width: 100%;
  height: 100%;
  display: block;
  object-fit: cover;
}

.same-source-thumbnail--failed {
  background: var(--thumb-fallback-bg);
}

.same-source-video-title {
  display: flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
}

.same-source-video-title > span {
  flex: 0 0 auto;
  display: grid;
  place-items: center;
  width: 22px;
  height: 22px;
  border-radius: 6px;
  background: var(--accent-soft);
  color: var(--accent-color);
  font-size: var(--fs-caption);
  font-weight: var(--fw-bold);
}

.same-source-video-title strong {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.same-source-meta {
  margin: 6px 0 0;
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-variant-numeric: tabular-nums;
}

.same-source-path {
  margin: 7px 0 0;
  color: var(--text-muted);
  font-size: var(--fs-caption);
  overflow-wrap: anywhere;
}

/* 卡片里的路径最多两行，全文在 title 里。 */
.same-source-path {
  display: -webkit-box;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  overflow: hidden;
}

.same-source-evidence {
  display: flex;
  align-items: flex-start;
  gap: 2px;
  margin-top: 9px;
}

.same-source-evidence .ai-candidate-reason {
  flex: 1;
  margin-top: 2px;
}

.ai-review-load-more {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 10px;
  padding: 14px 0 4px;
  color: var(--text-muted);
  font-size: var(--fs-caption);
}

.ai-video-group {
  border-top: 1px solid var(--border-color);
  padding: 14px 0;
}

.ai-video-title {
  display: flex;
  align-items: flex-start;
  gap: 12px;
  min-width: 0;
}

.ai-video-name {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
  flex: 1 1 auto;
}

.ai-video-name-row {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}

.ai-video-name-text {
  min-width: 0;
  display: -webkit-box;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  overflow: hidden;
  overflow-wrap: anywhere;
  line-height: 1.35;
  font-weight: 700;
  color: var(--text-primary);
}

.ai-video-meta {
  display: flex;
  flex-wrap: wrap;
  gap: 2px 8px;
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-variant-numeric: tabular-nums;
}

.ai-video-meta span + span::before {
  content: '·';
  margin-right: 8px;
  color: var(--border-strong);
}

.ai-video-thumbnail {
  display: grid;
  flex: 0 0 auto;
  width: 96px;
  aspect-ratio: 16 / 9;
  place-items: center;
  overflow: hidden;
  border-radius: 8px;
  background: var(--thumb-bg);
  color: var(--thumb-fg);
}

.ai-video-thumbnail img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.ai-video-thumbnail--failed {
  background: var(--thumb-fallback-bg);
}

.ai-video-deleted-badge {
  flex: 0 0 auto;
  padding: 2px 6px;
  border: 1px solid var(--danger-border);
  border-radius: 6px;
  background: var(--danger-soft);
  color: var(--danger-color);
  font-size: var(--fs-caption);
  font-weight: 700;
}

.ai-video-actions {
  display: flex;
  gap: 8px;
  flex-wrap: wrap;
  margin-top: 10px;
}

.ai-video-path {
  min-width: 0;
  color: var(--text-muted);
  font-size: var(--fs-caption);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.ai-video-existing-tags {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-top: 10px;
  min-width: 0;
}

.ai-video-existing-tags-label {
  flex: 0 0 auto;
  color: var(--text-muted);
  font-size: var(--fs-caption);
}

.ai-video-existing-tag-list {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  min-width: 0;
}

.ai-video-existing-tag {
  display: inline-flex;
  align-items: center;
  min-height: 24px;
}

.ai-video-no-tags {
  color: var(--text-muted);
  font-size: var(--fs-caption);
}

.ai-candidate-row {
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto;
  align-items: start;
  gap: 14px;
  padding: 12px 0;
  border-top: 1px solid var(--neutral-soft);
  min-width: 0;
}

.ai-candidate-main {
  min-width: 0;
  overflow-wrap: anywhere;
}

.ai-confidence {
  display: inline-flex;
  align-items: center;
  height: 24px;
  padding: 0 8px;
  border-radius: 6px;
  font-size: var(--fs-caption);
  font-weight: 700;
  margin-right: 8px;
}

.ai-confidence--high {
  color: var(--confidence-high-text);
  background: var(--confidence-high-bg);
  border: 1px solid var(--confidence-high-border);
}

.ai-confidence--medium {
  color: var(--confidence-medium-text);
  background: var(--confidence-medium-bg);
  border: 1px solid var(--confidence-medium-border);
}

.ai-confidence--unknown {
  color: var(--text-secondary);
  background: var(--confidence-unknown-bg);
  border: 1px solid var(--confidence-unknown-border);
}

.ai-candidate-name {
  font-weight: 700;
  color: var(--text-primary);
}

.ai-candidate-namespace {
  display: inline-flex;
  align-items: center;
  height: 22px;
  padding: 0 var(--space-2);
  margin-right: var(--space-2);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-pill);
  background: var(--panel-subtle-bg);
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-medium);
  vertical-align: middle;
}

.ai-candidate-new-tag-badge {
  margin-left: var(--space-2);
  border-style: dashed;
  border-color: var(--border-strong);
  vertical-align: middle;
}

.ai-match-note {
  margin-left: 8px;
  color: var(--text-muted);
  font-size: var(--fs-caption);
  overflow-wrap: anywhere;
}

.ai-candidate-reason {
  margin: 8px 0 0;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
  line-height: 1.45;
}

.ai-candidate-evidence {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-1);
  margin-top: var(--space-2);
}

.ai-candidate-evidence-label {
  color: var(--text-muted);
  font-size: var(--fs-caption);
  margin-right: var(--space-1);
}

.ai-evidence-chip {
  font-family: var(--font-mono);
  font-variant-numeric: tabular-nums;
  border-color: var(--border-color);
}

.ai-evidence-chip--active {
  border-color: var(--accent-border);
  background: var(--accent-soft);
  color: var(--accent-text);
}

.ai-evidence-chip--disabled {
  display: inline-flex;
  align-items: center;
  height: var(--h-compact);
  padding: 0 var(--space-2);
  border: 1px solid var(--hairline-soft);
  border-radius: var(--radius-sm);
  color: var(--text-muted);
  font-size: var(--fs-caption);
}

.ai-promote-facet-field {
  display: grid;
  gap: var(--space-1);
  margin-bottom: var(--space-3);
}

.ai-promote-facet-field label {
  font-size: var(--fs-secondary);
  font-weight: var(--fw-semibold);
  color: var(--text-primary);
}

.ai-summary-content {
  display: grid;
  gap: var(--space-3);
}

.ai-summary-oneline {
  margin: 0;
  color: var(--text-primary);
  font-size: var(--fs-body);
  font-weight: var(--fw-semibold);
  line-height: 1.5;
}

.ai-summary-full {
  margin: 0;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
  line-height: 1.6;
  white-space: pre-wrap;
}

.ai-summary-highlights {
  display: grid;
  gap: var(--space-2);
  padding-top: var(--space-2);
  border-top: 1px solid var(--hairline-soft);
}

.ai-summary-highlights-title {
  margin: 0;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
  font-weight: var(--fw-bold);
}

.ai-summary-highlight-list {
  list-style: none;
  display: grid;
  gap: var(--space-2);
  margin: 0;
  padding: 0;
}

.ai-summary-highlight-item {
  display: grid;
  grid-template-columns: auto minmax(0, 1fr);
  gap: var(--space-2);
  align-items: start;
  padding: var(--space-2);
  border: 1px solid var(--hairline-soft);
  border-radius: var(--radius-sm);
  background: var(--panel-subtle-bg);
}

.ai-summary-highlight-time {
  padding: 2px var(--space-2);
  border-radius: var(--radius-sm);
  background: var(--accent-soft);
  color: var(--accent-text);
  font-family: var(--font-mono);
  font-size: var(--fs-caption);
  font-variant-numeric: tabular-nums;
}

.ai-summary-highlight-body {
  display: grid;
  gap: var(--space-1);
  min-width: 0;
}

.ai-summary-highlight-body strong {
  color: var(--text-primary);
  font-size: var(--fs-secondary);
}

.ai-summary-highlight-body p {
  margin: 0;
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  line-height: 1.45;
}

.ai-candidate-actions {
  display: flex;
  gap: 8px;
  flex: 0 0 auto;
  align-items: flex-start;
}

.ai-tag-warning,
.ai-tag-review-error {
  color: var(--danger-color);
}

.ai-tag-review-empty {
  padding: 32px 0;
  text-align: center;
  color: var(--text-muted);
}

.ai-confirm-note {
  margin: 0 0 var(--space-3);
  color: var(--text-secondary);
  line-height: 1.5;
}

.ai-tag-rename-input {
  margin: 8px 0 10px;
}

.ai-confirm-video {
  max-height: 84px;
  overflow: auto;
  padding: 10px;
  border-radius: 6px;
  background: var(--neutral-faint);
  color: var(--text-primary);
  overflow-wrap: anywhere;
}


@media (max-width: 640px) {
  :deep(.ai-tag-review-modal) {
    width: calc(100vw - 24px);
  }

  .ai-tag-review-header,
  .ai-tag-review-actions {
    flex-wrap: wrap;
  }

  .ai-candidate-row {
    grid-template-columns: minmax(0, 1fr);
  }

  .ai-candidate-actions {
    justify-content: flex-start;
  }

  .same-source-pair {
    grid-template-columns: minmax(0, 1fr);
  }

  .same-source-link {
    display: none;
  }
}
</style>
