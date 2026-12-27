<template>
  <aside class="preview-drawer" role="dialog" aria-modal="false" aria-label="媒体详情抽屉">
    <div class="preview-drawer__header glass-drawer-header">
      <div class="preview-drawer__heading">
        <button v-if="canGoBack" type="button" class="btn btn--ghost btn--sm" @click="requestGoBack"><AppIcon name="chevron-left" :size="16" />返回</button>
        <div>
          <p class="preview-drawer__eyebrow">{{ entryLabel }}</p>
          <h3>{{ entryTitle }}</h3>
        </div>
      </div>
      <button type="button" class="btn-icon preview-drawer__close" aria-label="关闭" data-test="preview-drawer-close" @click="requestClose"><AppIcon name="close" :size="20" /></button>
    </div>

    <div class="preview-drawer__body">
      <div v-if="loading" class="preview-drawer__loading" aria-busy="true" aria-label="正在读取本地详情">
        <SkeletonBlock shape="card" :lines="3" />
        <SkeletonBlock :lines="4" />
      </div>
      <AppBanner v-else-if="error" tone="danger" class="detail-error" role="alert" :title="error">
        <template #actions><button type="button" class="btn btn--secondary btn--sm" @click="loadCurrentEntry">重试</button></template>
      </AppBanner>

      <template v-else-if="currentEntry?.type === 'video' && details">
        <!-- 动作条（D-PC47、PLAY-14）：播放、收藏、点赞、已看与星级评分都在抽屉顶部，不必只靠快捷键。
             评分点一下即保存（UpdateVideoRating），不经「保存作品信息」。 -->
        <section v-if="actionVideo" class="detail-section drawer-action-bar" data-test="drawer-action-bar" aria-label="常用操作">
          <div class="drawer-action-bar__buttons">
            <button type="button" class="btn btn--primary btn--sm" data-test="drawer-action-play" :disabled="actionBusy === 'play'" @click="playFromDrawer"><AppIcon name="play" :size="16" />{{ actionBusy === 'play' ? '启动中…' : '播放' }}</button>
            <button type="button" class="btn btn--secondary btn--sm drawer-toggle" :aria-pressed="!!actionVideo.is_favorite" data-test="drawer-action-favorite" :disabled="!!actionBusy" @click="toggleVideoState('favorite')"><AppIcon name="heart" :size="16" />{{ actionVideo.is_favorite ? '已收藏' : '收藏' }}</button>
            <button type="button" class="btn btn--secondary btn--sm drawer-toggle" :aria-pressed="!!actionVideo.is_liked" data-test="drawer-action-like" :disabled="!!actionBusy" @click="toggleVideoState('liked')">点赞</button>
            <button type="button" class="btn btn--secondary btn--sm drawer-toggle" :aria-pressed="!!actionVideo.is_watched" data-test="drawer-action-watched" :disabled="!!actionBusy" @click="toggleVideoState('watched')"><AppIcon name="check" :size="16" />已看</button>
          </div>
          <div class="drawer-stars" role="group" aria-label="个人评分，0 到 10，支持 0.5 分" data-test="drawer-stars">
            <span v-for="star in 10" :key="star" :class="['drawer-star', `drawer-star--${starFill(star)}`]">
              <button type="button" class="btn-icon drawer-star__half drawer-star__half--left" :aria-label="`评 ${star - 0.5} 分`" :aria-pressed="ratingValue === star - 0.5" :data-test="`drawer-star-${star - 0.5}`" :disabled="ratingSaving" @click="rateFromStars(star - 0.5)"></button>
              <button type="button" class="btn-icon drawer-star__half drawer-star__half--right" :aria-label="`评 ${star} 分`" :aria-pressed="ratingValue === star" :data-test="`drawer-star-${star}`" :disabled="ratingSaving" @click="rateFromStars(star)"></button>
            </span>
            <span class="drawer-stars__value" data-test="drawer-stars-value">{{ ratingValue === null ? '未评分' : `${ratingValue.toFixed(1)} / 10` }}</span>
            <button v-if="ratingValue !== null" type="button" class="btn btn--ghost btn--sm" data-test="drawer-stars-clear" :disabled="ratingSaving" @click="rateFromStars(null)">清除</button>
          </div>
          <p v-if="actionError" class="detail-error-text" role="alert" data-test="drawer-action-error">{{ actionError }}</p>
          <WallpaperButton kind="video" :media-id="Number(actionVideo.id)" />
        </section>

        <!-- 内嵌播放器（D-UI-11）：会话归宿主或抽屉（受控），起播、进度上报、有效观看、书签区间、代理回退都在组件里。 -->
        <section class="detail-section detail-section--player">
          <InlineVideoPlayer
            :ref="setPlayer"
            :video-id="Number(currentEntry.id)"
            :session="currentSession"
            :start-time-ms="playerStart.startTimeMs"
            :resume-position-seconds="playerStart.resumePositionSeconds"
            :bookmark-range="bookmarkRequest"
            :duration-seconds="Number(details.video.duration) || 0"
            @watch-progress="$emit('watch-progress', $event)"
            @preview-externally="$emit('preview-externally', details.video)"
            @preview-session-stale="handlePlayerSessionStale"
            @bookmark-range-end="bookmarkRangeFinished = true"
          >
              <template #ending="{ ending, replay, retire }"><PlaybackEndScreen :ending="ending" :replay="replay" :retire="retire" @selected="$emit('close')" /></template>
            </InlineVideoPlayer>
        </section>

        <QueueActionButton :video-ids="[details.video.id]" />
        <p v-if="bookmarkSourceMismatch" role="alert" data-test="bookmark-preview-changed">原片在打开预览前已改变，请重新核对书签，未套用旧位置。</p>
        <div v-if="bookmarkRangeFinished" class="detail-action-row detail-action-row--notice" data-test="bookmark-range-finished"><span>已到书签区间末尾</span><button type="button" class="btn btn--secondary btn--sm" @click="continueBookmarkPlayback">继续整片</button></div>
        <details class="detail-section" @toggle="bookmarkPanelOpen = $event.target.open">
          <summary>片段书签与笔记</summary>
          <BookmarkPanel v-if="bookmarkPanelOpen" :key="`${details.video.id}-${bookmarkRefreshKey}`" :video="details.video" :session="currentSession" :current-position="bookmarkCurrentPosition" :page-active="pageActive" @open-bookmark="applyBookmarkResolution" @open-video="previewCurrentBookmarkVideo" />
        </details>

        <section class="detail-section">
          <div class="detail-section__heading"><h4>作品信息</h4><span class="detail-readonly-hint">文件名不会被修改</span></div>
          <label class="detail-field">显示标题<input v-model="draft.displayTitle" maxlength="255" /></label>
          <label class="detail-field">原始标题<input v-model="draft.originalTitle" maxlength="255" /></label>
          <!-- D-MC-01：年份随「保存作品信息」整体保存，留空为未知。 -->
          <label class="detail-field">年份<input v-model.trim="draft.year" type="text" inputmode="numeric" maxlength="4" placeholder="未知" data-test="detail-year-input" /></label>
          <label class="detail-field">简介<textarea v-model="draft.description" maxlength="65536" rows="5"></textarea></label>
          <label class="detail-field">个人评分
            <span class="detail-rating-input">
              <input v-model.trim="draft.personalRating" type="text" inputmode="decimal" maxlength="4" placeholder="未评分" aria-label="个人评分，0 到 10，支持 0.5 分" data-test="detail-rating-input" :disabled="ratingSaving" @change="saveRatingNow" />
              <span aria-hidden="true">/ 10</span>
            </span>
            <!-- D-PC47：评分改完即保存（UpdateVideoRating），不必等「保存作品信息」。 -->
            <small>输入 0–10，支持半分；留空表示未评分。改完即保存</small>
            <small v-if="ratingError" class="detail-error-text" role="alert" data-test="detail-rating-error">{{ ratingError }}</small>
          </label>
          <p class="detail-secondary">原文件：{{ details.video.name }}</p>
          <div class="detail-inline-actions">
            <button type="button" class="btn btn--primary" data-test="drawer-save-details" :disabled="saving" @click="saveVideoDetails">{{ saving ? '保存中…' : '保存作品信息' }}</button>
            <button type="button" class="btn btn--secondary" @click="$emit('open-local-metadata', details.video)">导入本地资料</button>
			<button type="button" class="btn btn--secondary" @click="$emit('export-local-metadata', details.video)">写出 NFO</button>
			<button type="button" class="btn btn--secondary" @click="$emit('enhance', details.video)">视频超分</button>
			<button type="button" class="btn btn--secondary" @click="$emit('find-similar', details.video)">找相似</button>
			<!-- 以图搜片（2026-10-12）：用当前播放位置的画面到场景检索里找相似的段。 -->
			<button type="button" class="btn btn--secondary" data-test="drawer-find-similar-scenes" @click="findSimilarScenes">找相似画面</button>
			<!-- 台词卡（2026-10-12）：当前播放位置的画面 + 这一刻的字幕（同名 .srt 里正在显示的那条，没有就留空让人自己填）。 -->
			<button type="button" class="btn btn--secondary" data-test="drawer-quote-card" :disabled="quoteCardLoading" @click="openQuoteCard">台词卡</button>
          </div>
        </section>

        <section class="detail-section">
          <!-- 与标签分类「人物」、人物页同一个叫法（META-02）。 -->
          <div class="detail-section__heading"><h4>人物</h4><span>{{ draft.personIDs.length + pendingPeople.length }} 人</span></div>
          <div class="entity-chip-list">
            <button v-for="item in selectedPeople" :key="item.person.id" type="button" class="btn btn--secondary btn--sm entity-chip" @click="openPerson(item.person.id)">
              <img v-if="item.avatar_url" :src="item.avatar_url" alt="" />
              <span>{{ item.person.display_name }}</span>
              <span class="entity-chip__remove" title="移除" :data-test="`drawer-person-remove-${item.person.id}`" @click.stop="removePerson(item)"><AppIcon name="close" :size="16" /></span>
            </button>
            <!-- 「新建并加入」只在本地暂存（D-PC32 / META-05），点「保存作品信息」时才新建人物并关联。 -->
            <span v-for="pending in pendingPeople" :key="pending.key" class="entity-chip entity-chip--pending" :data-test="`drawer-pending-person-${pending.key}`">
              <span>{{ pending.displayName }}</span>
              <small>保存后新建</small>
              <button type="button" class="btn-icon btn--sm entity-chip__remove" :aria-label="`移除 ${pending.displayName}`" title="移除" @click="removePendingPerson(pending.key)"><AppIcon name="close" :size="16" /></button>
            </span>
          </div>
          <div class="detail-inline-form">
            <input v-model="personKeyword" placeholder="搜索人物姓名" @input="searchPeople" />
            <button type="button" class="btn btn--secondary" @click="searchPeople">搜索</button>
          </div>
          <div v-if="personCandidates.length" class="candidate-list">
            <button v-for="item in personCandidates" :key="item.person.id" type="button" class="btn btn--ghost candidate-list__item" @click="togglePerson(item.person.id, true)">
              <span>{{ item.person.display_name }}</span><small>{{ item.person.original_name || '无原始姓名' }} · {{ item.active_video_count }} 部作品</small>
            </button>
          </div>
          <details class="detail-create-box">
            <summary>明确新建人物（允许同名）</summary>
            <!-- 展开内容必须自己是布局容器：details 的内容在 WebKit 里走 shadow slot，
                 在 details 上写 display:grid 只作用到 summary 和整块内容之间，
                 内容里的这几个控件不是网格项，间距管不到它们。 -->
            <div class="detail-create-box__fields">
              <input v-model="newPerson.displayName" placeholder="显示姓名" maxlength="200" />
              <input v-model="newPerson.originalName" placeholder="原始姓名（可空）" maxlength="200" />
              <button type="button" class="btn btn--secondary" data-test="drawer-person-stage" :disabled="creatingPerson || !newPerson.displayName.trim()" @click="createAndSelectPerson">新建并加入</button>
              <small class="detail-create-box__hint">点「保存作品信息」时才会真正新建并关联；不保存就不会留下空人物。</small>
            </div>
          </details>
        </section>

        <section class="detail-section">
          <div class="detail-section__heading"><h4>作品集</h4><span>可多选</span></div>
          <div class="detail-inline-form">
            <input v-model="collectionKeyword" placeholder="搜索作品集名称或简介" @keyup.enter="searchCollections(true)" />
            <button type="button" class="btn btn--secondary" :disabled="collectionSearching" @click="searchCollections(true)">搜索</button>
          </div>
          <label v-for="item in collectionCandidates" :key="item.collection.id" class="selection-row">
            <input type="checkbox" :checked="draft.collectionIDs.includes(item.collection.id)" @change="toggleCollection(item.collection.id, $event.target.checked)" />
            <button type="button" class="btn-link" @click.prevent="openCollection(item.collection.id)">{{ item.collection.name }}</button>
            <small>{{ item.active_video_count }} 部</small>
          </label>
          <button v-if="collectionHasMore" type="button" class="btn btn--secondary btn--sm detail-more" :disabled="collectionSearching" @click="searchCollections(false)">加载更多作品集</button>
        </section>

        <section class="detail-section">
          <VideoContentAnalysisPanel
            ref="contentAnalysisPanel"
            :key="`drawer-analysis-${details.video.id}`"
            :video-id="Number(details.video.id)"
            layout="drawer"
            :page-active="pageActive"
            @seek="seekFromAnalysis"
            @open-settings="$emit('open-settings', $event)"
            @generate-chapters="openDrawerVisualChapters"
            @tags-changed="handleInlineTagsChanged"
            @run-command="handleInlineRunCommand"
          />
        </section>

        <details class="detail-section detail-chapters-box" data-test="drawer-chapters-fold" :open="chaptersPanelOpen" @toggle="chaptersPanelOpen = $event.target.open">
          <summary>章节与自动分段</summary>
          <div class="detail-chapters-box__fields">
            <ChapterPanel
              v-if="chaptersPanelOpen"
              ref="chapterPanel"
              compact
              :key="`drawer-chapters-${details.video.id}`"
              :video-id="Number(details.video.id)"
              :page-active="pageActive"
              @seek="seekFromAnalysis"
              @subtitle-tools="$emit('subtitle-tools', { videoID: Number($event || details.video.id) })"
              @settings="$emit('open-settings', 'ai-tags')"
              @analysis-settings="$emit('open-settings', 'ai-analysis')"
              @request-analysis="openDrawerAnalysisPrepare"
            />
          </div>
        </details>

        <details class="detail-section detail-ask-box" data-test="drawer-video-qa-fold" :open="qaPanelOpen" @toggle="qaPanelOpen = $event.target.open">
          <summary>问这部片（AI 问答）</summary>
          <div class="detail-ask-box__fields">
            <VideoAskPanel
              v-if="qaPanelOpen"
              :key="`drawer-ask-${details.video.id}`"
              :video-id="Number(details.video.id)"
              layout="drawer"
              :page-active="pageActive"
              @seek="seekFromAnalysis"
              @open-settings="$emit('open-settings', $event)"
              @request-analysis="openDrawerAnalysisPrepare"
              @subtitle-tools="$emit('subtitle-tools', { videoID: Number($event || details.video.id) })"
              @bookmark-saved="bookmarkRefreshKey += 1"
            />
          </div>
        </details>

        <section class="detail-section">
          <div class="detail-section__heading">
            <h4>技术信息</h4>
            <button type="button" class="btn btn--secondary btn--sm" :disabled="refreshingTechnical" @click="refreshTechnical">{{ refreshingTechnical ? '刷新中…' : '刷新' }}</button>
          </div>
          <p class="technical-status" :class="`technical-status--${details.technical_status?.state}`">{{ technicalStatusLabel }}</p>
          <p v-if="technicalError || details.technical_metadata?.last_error" class="detail-error-text">最近错误：{{ technicalError || details.technical_metadata.last_error }}</p>

          <!-- 播放代理（D-004、D-006）：mkv/avi 这类容器在应用内播不了，
               生成一份 mp4 代理之后预览与手机端自动改用它，源文件不动。
               排队与进度来自 playback-proxy-state（D-PC26）：这一项完成后自动重取预览会话、切到内嵌播放。 -->
          <div class="proxy-block" data-test="preview-proxy-block">
            <p class="proxy-block__status" data-test="preview-proxy-status">{{ proxyStatusText }}</p>
            <p v-if="proxyNotice" class="proxy-block__status" data-test="preview-proxy-notice">{{ proxyNotice }}</p>
            <p v-if="proxyError" class="detail-error-text" data-test="preview-proxy-error">{{ proxyError }}</p>
            <div class="detail-action-row">
              <button
                type="button"
                class="btn btn--secondary btn--sm"
                data-test="preview-proxy-create"
                :disabled="proxyBusy || proxyPending"
                @click="createPlaybackProxy"
              >{{ proxyCreateLabel }}</button>
              <button
                v-if="playbackProxy"
                type="button"
                class="btn btn--danger btn--sm"
                data-test="preview-proxy-delete"
                :disabled="proxyBusy || proxyPending"
                @click="deletePlaybackProxy"
              >删除此代理</button>
            </div>
          </div>
          <dl class="technical-grid">
            <dt>容器</dt><dd>{{ details.technical_metadata?.format_long_name || details.technical_metadata?.format_name || '未知' }}</dd>
            <dt>大小</dt><dd>{{ formatBytes(details.video.size) }}</dd>
            <dt>时长</dt><dd>{{ formatDuration(details.video.duration) || '未知' }}</dd>
            <dt>播放</dt><dd data-test="drawer-play-count" title="外部播放器正式播放次数；随机播放与应用内观看见「回顾」">{{ Number(details.video.play_count || 0) }} 次</dd>
            <dt>总码率</dt><dd>{{ formatBitRate(details.technical_metadata?.total_bit_rate) }}</dd>
            <dt>快照时间</dt><dd>{{ formatDateTime(details.technical_metadata?.probed_at) }}</dd>
            <dt>修改时间</dt><dd>{{ formatNanosecondTime(details.technical_metadata?.successful_source_mod_time_ns) }}</dd>
          </dl>
          <article v-for="stream in details.streams || []" :key="stream.stream_index" class="stream-card">
            <strong>{{ streamTypeLabel(stream.stream_type) }} #{{ stream.stream_index }}</strong>
            <span>{{ stream.codec_long_name || stream.codec_name || '未知编码' }}</span>
            <span v-if="stream.stream_type === 'video'">{{ stream.width || '?' }}×{{ stream.height || '?' }} · {{ formatFrameRate(stream.avg_frame_rate, stream.real_frame_rate) }} · {{ stream.pixel_format || '未知像素格式' }}</span>
            <span v-if="stream.stream_type === 'video'">位深 {{ stream.bits_per_raw_sample ?? '未知' }} · HDR {{ stream.is_hdr === null || stream.is_hdr === undefined ? '未知' : (stream.is_hdr ? '是' : '否') }}</span>
            <span v-if="stream.stream_type === 'audio'">{{ stream.channels ?? '未知' }} 声道 · {{ stream.sample_rate ? `${stream.sample_rate} Hz` : '未知采样率' }}</span>
            <span v-if="stream.stream_type !== 'video'">{{ stream.language || '未知语言' }}{{ stream.title ? ` · ${stream.title}` : '' }}{{ stream.is_default ? ' · 默认' : '' }}</span>
          </article>
          <article v-if="details.external_subtitle" class="stream-card">
            <strong>外置字幕</strong><span>{{ details.external_subtitle.path }}</span>
            <span>{{ details.external_subtitle.language }} · {{ details.external_subtitle.segment_count }} 段 · 最后索引 {{ details.external_subtitle.last_segment_index }}</span>
          </article>
          <p v-if="!(details.streams || []).length && !details.external_subtitle" class="detail-empty">尚未读取到流信息。</p>
        </section>
      </template>

      <template v-else-if="currentEntry?.type === 'person' && personDetail">
        <section class="detail-section entity-identity">
          <img v-if="personDetail.person.avatar_url" :src="personDetail.person.avatar_url" :alt="personDetail.person.person.display_name" />
          <div class="entity-avatar-placeholder" v-else>人物</div>
          <label class="detail-field">显示姓名<input v-model="personEdit.displayName" maxlength="200" /></label>
          <label class="detail-field">原始姓名<input v-model="personEdit.originalName" maxlength="200" /></label>
          <div class="detail-action-row">
            <button type="button" class="btn btn--primary" @click="savePerson">保存姓名</button>
            <button type="button" class="btn btn--secondary" @click="replacePersonAvatar" :disabled="avatarSaving">从文件选择头像</button>
            <button type="button" class="btn btn--secondary" :disabled="avatarSaving" @click="avatarPickerOpen = true; avatarError = ''">从图片库选择头像</button>
            <button v-if="personDetail.person.avatar_url?.startsWith('/preview/person-avatar/')" type="button" class="btn btn--secondary" @click="removePersonAvatar" :disabled="avatarSaving">移除头像</button>
          </div>
        </section>
        <p v-if="avatarError" role="alert" class="detail-error-text">{{ avatarError }}</p>
        <section class="detail-section">
          <div class="detail-section__heading"><h4>关联视频（{{ personDetail.person.active_video_count }}）</h4><span>点击卡片查看详情</span></div>
          <div class="related-video-editor">
            <div class="related-video-directory-filter">
              <select v-model="relatedVideoDirectory" class="select-input" aria-label="按文件夹筛选可关联视频" @change="searchRelatedVideos(true)">
                <option value="">全部文件夹</option>
                <option v-if="customRelatedVideoDirectory" :value="customRelatedVideoDirectory">已选：{{ customRelatedVideoDirectory }}</option>
                <option v-for="directory in relatedVideoDirectories" :key="directory.id" :value="directory.path">{{ directory.alias || directory.path }}</option>
              </select>
              <button type="button" class="btn btn--secondary" data-test="related-video-folder-picker" :disabled="relatedVideoSearching" @click="chooseRelatedVideoDirectory">选择子文件夹</button>
            </div>
            <p class="related-video-directory-hint">选择父文件夹会包含其中全部子文件夹的已收录视频。</p>
            <div class="detail-inline-form">
              <input v-model="relatedVideoKeyword" placeholder="搜索标题、文件名或路径" @keyup.enter="searchRelatedVideos(true)" />
              <button type="button" class="btn btn--secondary" :disabled="relatedVideoSearching" @click="searchRelatedVideos(true)">{{ relatedVideoSearching ? '搜索中…' : '搜索视频' }}</button>
            </div>
            <div v-if="availableRelatedVideoCandidates.length" class="related-video-batch-actions">
              <button type="button" class="btn btn--ghost btn--sm" data-test="related-video-select-all" @click="selectAllRelatedVideoCandidates">全选当前结果（{{ availableRelatedVideoCandidates.length }}）</button>
              <button type="button" class="btn btn--primary btn--sm" :disabled="relatedVideoSelection.length === 0 || relatedVideoSearching" @click="addSelectedRelatedVideos">批量关联（{{ relatedVideoSelection.length }}）</button>
            </div>
            <p v-if="relatedVideoError" class="detail-error-text">{{ relatedVideoError }}</p>
            <div v-if="availableRelatedVideoCandidates.length" class="related-video-results">
              <RelatedVideoItem
                v-for="candidate in availableRelatedVideoCandidates"
                :key="candidate.id"
                :video="candidate"
                selectable
                :selected="relatedVideoSelection.includes(Number(candidate.id))"
                @open="openVideo(candidate.id)"
                @select="toggleRelatedVideoSelection(candidate.id, $event)"
              />
            </div>
            <button v-if="relatedVideoHasMore" type="button" class="btn btn--secondary btn--sm detail-more" :disabled="relatedVideoSearching" @click="searchRelatedVideos(false)">{{ relatedVideoSearching ? '加载中…' : '加载更多搜索结果' }}</button>
            <p v-if="relatedVideoSearchPerformed && !relatedVideoSearching && availableRelatedVideoCandidates.length === 0" class="detail-empty">没有可关联的视频。</p>
          </div>
          <div class="related-video-list">
            <RelatedVideoItem
              v-for="related in personDetail.videos || []"
              :key="related.id"
              :video="related"
              :action-label="isRelatedVideoUpdating(related.id) ? '处理中…' : '解除关联'"
              :action-disabled="isRelatedVideoUpdating(related.id)"
              destructive
              @open="openVideo(related.id)"
              @action="removeRelatedVideo(related)"
            >
              <template #actions><button type="button" class="btn btn--danger btn--sm" :disabled="isRelatedVideoUpdating(related.id)" :data-test="`drawer-person-video-delete-${related.id}`" @click="requestPersonMediaDelete('video', related)">从片库移除…</button></template>
            </RelatedVideoItem>
          </div>
          <p v-if="!(personDetail.videos || []).length" class="detail-empty">当前没有活跃关联视频。软删除视频的关系仍会保留。</p>
        </section>
        <section class="detail-section" data-test="person-image-section">
          <div class="detail-section__heading"><h4>关联图片（{{ personDetail.person.active_image_count || 0 }}）</h4><span>与视频分开分页</span></div>
          <p v-if="personImageError" class="detail-error-text">{{ personImageError }}</p>
          <ImageBatchTagControls v-if="personImages.length" :key="currentEntry.id" v-model:selectedIDs="selectedPersonImageIDs" :image-i-ds="personImages.map(image => image.id)" />
          <div v-if="personImages.length" class="person-image-grid">
            <figure v-for="image in personImages" :key="image.id" class="person-image-card">
              <label class="person-image-card__select"><input v-model="selectedPersonImageIDs" type="checkbox" :value="image.id" :aria-label="`选择 ${image.name}`" />选择</label>
              <button type="button" class="btn-link person-image-card__preview" :aria-label="`放大 ${image.name}`" @click="imagePreview = image"><img :src="`/preview/image-thumbnail/${image.id}`" :alt="image.name" loading="lazy" /></button>
              <figcaption :title="image.name">{{ image.name }}</figcaption>
              <button type="button" class="btn btn--secondary btn--sm" :disabled="avatarSaving" :data-test="`person-image-avatar-${image.id}`" @click="setAvatarFromImage(image)">设为头像</button>
              <small v-if="image.size > 0" class="person-image-card__size">{{ formatBytes(image.size) }}</small>
              <button
                type="button"
                class="btn btn--secondary btn--sm"
                :disabled="isPersonImageUpdating(image.id)"
                :data-test="`person-image-remove-${image.id}`"
                @click="removePersonImageRelation(image)"
              >{{ isPersonImageUpdating(image.id) ? '处理中…' : '解除关联' }}</button>
              <button type="button" class="btn btn--danger btn--sm" :disabled="isPersonImageUpdating(image.id)" :data-test="`drawer-person-image-delete-${image.id}`" @click="requestPersonMediaDelete('image', image)">从图片库移除…</button>
            </figure>
          </div>
          <p v-else class="detail-empty">当前没有活跃关联图片。软删除图片的关系仍会保留。</p>
          <button
            v-if="personImageCursor"
            type="button"
            class="btn btn--secondary btn--sm detail-more"
            :disabled="personImagesLoading"
            data-test="person-image-more"
            @click="loadMorePersonImages"
          >{{ personImagesLoading ? '加载中…' : '加载更多关联图片' }}</button>
        </section>
      </template>

      <template v-else-if="currentEntry?.type === 'collection' && collectionDetail">
        <section class="detail-section entity-identity">
          <img v-if="collectionDetail.collection.cover_url" :src="collectionDetail.collection.cover_url" :alt="collectionDetail.collection.collection.name" />
          <div class="entity-avatar-placeholder" v-else>作品集</div>
          <label class="detail-field">名称<input v-model="collectionEdit.name" maxlength="200" /></label>
          <label class="detail-field">简介<textarea v-model="collectionEdit.description" maxlength="4000" rows="4"></textarea></label>
          <div class="detail-action-row">
            <button type="button" class="btn btn--primary" @click="saveCollection">保存</button>
            <button type="button" class="btn btn--secondary" @click="replaceCollectionCover">更换封面</button>
            <button v-if="collectionDetail.collection.cover_url?.startsWith('/preview/collection-cover/')" type="button" class="btn btn--secondary" @click="removeCollectionCover">移除封面</button>
            <button type="button" class="btn btn--danger" data-test="drawer-collection-delete" @click="deleteCollection">删除作品集</button>
          </div>
        </section>
        <section class="detail-section">
          <div class="detail-section__heading"><h4>成员顺序</h4><span>拖拽调整</span></div>
          <div class="related-video-editor">
            <div class="related-video-directory-filter">
              <select v-model="relatedVideoDirectory" class="select-input" aria-label="按文件夹筛选可加入视频" @change="searchRelatedVideos(true)">
                <option value="">全部文件夹</option>
                <option v-if="customRelatedVideoDirectory" :value="customRelatedVideoDirectory">已选：{{ customRelatedVideoDirectory }}</option>
                <option v-for="directory in relatedVideoDirectories" :key="directory.id" :value="directory.path">{{ directory.alias || directory.path }}</option>
              </select>
              <button type="button" class="btn btn--secondary" data-test="related-video-folder-picker" :disabled="relatedVideoSearching" @click="chooseRelatedVideoDirectory">选择子文件夹</button>
            </div>
            <p class="related-video-directory-hint">选择父文件夹会包含其中全部子文件夹的已收录视频。</p>
            <div class="detail-inline-form">
              <input v-model="relatedVideoKeyword" placeholder="搜索标题、文件名或路径" @keyup.enter="searchRelatedVideos(true)" />
              <button type="button" class="btn btn--secondary" :disabled="relatedVideoSearching" @click="searchRelatedVideos(true)">{{ relatedVideoSearching ? '搜索中…' : '搜索视频' }}</button>
            </div>
            <div v-if="availableRelatedVideoCandidates.length" class="related-video-batch-actions">
              <button type="button" class="btn btn--ghost btn--sm" data-test="related-video-select-all" @click="selectAllRelatedVideoCandidates">全选当前结果（{{ availableRelatedVideoCandidates.length }}）</button>
              <button type="button" class="btn btn--primary btn--sm" :disabled="relatedVideoSelection.length === 0 || relatedVideoSearching" @click="addSelectedRelatedVideos">批量加入（{{ relatedVideoSelection.length }}）</button>
            </div>
            <p v-if="relatedVideoError" class="detail-error-text">{{ relatedVideoError }}</p>
            <div v-if="availableRelatedVideoCandidates.length" class="related-video-results">
              <RelatedVideoItem
                v-for="candidate in availableRelatedVideoCandidates"
                :key="candidate.id"
                :video="candidate"
                selectable
                :selected="relatedVideoSelection.includes(Number(candidate.id))"
                @open="openVideo(candidate.id)"
                @select="toggleRelatedVideoSelection(candidate.id, $event)"
              />
            </div>
            <button v-if="relatedVideoHasMore" type="button" class="btn btn--secondary btn--sm detail-more" :disabled="relatedVideoSearching" @click="searchRelatedVideos(false)">{{ relatedVideoSearching ? '加载中…' : '加载更多搜索结果' }}</button>
            <p v-if="relatedVideoSearchPerformed && !relatedVideoSearching && availableRelatedVideoCandidates.length === 0" class="detail-empty">没有可加入的视频。</p>
          </div>
          <QueueActionButton :collection-id="Number(currentEntry.id)" label="整个作品集加入队尾" />
          <div class="related-video-list">
            <RelatedVideoItem
              v-for="(member, index) in collectionDetail.videos || []"
              :key="member.video.id"
              :video="member.video"
              :position-label="`${index + 1}. `"
              :action-label="isRelatedVideoUpdating(member.video.id) ? '处理中…' : '移出'"
              :action-disabled="isRelatedVideoUpdating(member.video.id)"
              destructive
              draggable
              @dragstart="draggedMemberIndex = index"
              @drop="dropCollectionMember(index)"
              @open="openVideo(member.video.id)"
              @action="removeRelatedVideo(member.video)"
            >
              <template #actions>
                <QueueActionButton :collection-id="Number(currentEntry.id)" :start-video-id="Number(member.video.id)" replace label="从本集播放" @started="player?.pause()" />
                <QueueActionButton :collection-id="Number(currentEntry.id)" :start-video-id="Number(member.video.id)" start-after replace label="下一集" @started="player?.pause()" />
              </template>
            </RelatedVideoItem>
          </div>
          <p v-if="!(collectionDetail.videos || []).length" class="detail-empty">作品集尚无视频。</p>
        </section>

      </template>
    </div>
    <ImageLibraryPicker v-if="avatarPickerOpen" :busy="avatarSaving" :action-error="avatarError" @close="avatarPickerOpen = false" @select="setAvatarFromImage" />
    <ImageSourceDialog v-if="imagePreview" :image="imagePreview" allow-unlink allow-delete :busy="isPersonImageUpdating(imagePreview.id)" :action-error="personImageError" @close="imagePreview = null" @unlink="removePersonImageRelation" @delete="requestPersonMediaDelete('image', $event)" />
    <PersonMediaDeleteDialog v-if="personMediaDeleteTarget" :target="personMediaDeleteTarget" @close="personMediaDeleteTarget = null" @deleted="handlePersonMediaDeleted" @restored="handlePersonMediaRestored" />
    <QuoteCardDialog v-if="quoteCard" v-bind="quoteCard" @close="quoteCard = null" />
  </aside>
</template>

<script>
import PlaybackEndScreen from './player/PlaybackEndScreen.vue';
import { playVideoAfterProgress as PlayVideo } from '../utils/watchProgress.js';
import {
  AddCollectionVideo, AddCollectionVideos, AddPersonVideo, AddPersonVideos, CreatePerson, DeleteCollection, GetAllDirectories, GetCollectionDetail, GetPersonDetail, GetPreviewSession, GetPlaybackSession, GetVideoDetails, ListCollections, ListPeople,
  GetPersonImages, RefreshVideoTechnicalMetadata, RemoveCollectionCover, RemoveCollectionVideo, RemovePersonAvatar, RemovePersonImage, RemovePersonVideo, ReorderCollectionVideos, SearchLibraryVideoPage,
  SelectCollectionCover, SelectDirectory, SelectPersonAvatar, SetCollectionCover, SetPersonAvatar, UpdateCollection, UpdatePerson, UpdateVideoDetails,
  UpdateVideoRating, SetVideoFavorite, SetVideoLiked, SetVideoWatched, GetSubtitleSegments
} from '../../wailsjs/go/app/App';
import { createDetailNavigator, createVideoDetailsDraft, formatBytes, formatFrameRate as formatFrameRateValue, mergeCollectionCandidates, mergePersonCandidates, moveCollectionMember, toggleEntityID, validateRatingDraft, validateYearDraft } from '../utils/mediaDetails.js';
import { resumePosition } from '../utils/watchState.js';
import { findCommand, isCommandEnabled } from '../utils/commandRegistry.js';
import ImageSourceDialog from './ImageSourceDialog.vue';
import WallpaperButton from './WallpaperButton.vue';
import ImageLibraryPicker from './ImageLibraryPicker.vue';
import PersonMediaDeleteDialog from './PersonMediaDeleteDialog.vue';
import BookmarkPanel from './BookmarkPanel.vue';
import QueueActionButton from './QueueActionButton.vue';
import ImageBatchTagControls from './ImageBatchTagControls.vue';
import RelatedVideoItem from './RelatedVideoItem.vue';
import QuoteCardDialog from './QuoteCardDialog.vue';
import InlineVideoPlayer from './player/InlineVideoPlayer.vue';
import AppBanner from './ui/AppBanner.vue';
import AppIcon from './ui/AppIcon.vue';
import SkeletonBlock from './ui/SkeletonBlock.vue';
import { subtitleCueAt } from '../utils/quoteCard.js';
import { shortcutActionForEvent } from '../utils/keyboardShortcuts.js';
import { confirmAction } from '../utils/feedback.js';
import { playbackProxyStrategyLabel } from '../utils/playbackProxy.js';
import ChapterPanel from './ChapterPanel.vue';
import VideoAskPanel from './VideoAskPanel.vue';
import VideoContentAnalysisPanel from './VideoContentAnalysisPanel.vue';

// 动作条的三个状态开关：字段名、绑定与失败时的说法。
const VIDEO_STATE_TOGGLES = {
  favorite: { field: 'is_favorite', call: (id, value) => SetVideoFavorite(id, value), failure: '更新收藏状态失败' },
  liked: { field: 'is_liked', call: (id, value) => SetVideoLiked(id, value), failure: '更新点赞状态失败' },
  watched: { field: 'is_watched', call: (id, value) => SetVideoWatched(id, value), failure: '更新观看状态失败' }
};

const sameIDSet = (a, b) => {
  const left = [...new Set((a || []).map(Number))].sort((x, y) => x - y);
  const right = [...new Set((b || []).map(Number))].sort((x, y) => x - y);
  return left.length === right.length && left.every((value, index) => value === right[index]);
};

export default {
  name: 'PreviewDrawer',
  components: { PlaybackEndScreen, QueueActionButton, BookmarkPanel, ChapterPanel, VideoAskPanel, VideoContentAnalysisPanel, ImageLibraryPicker, RelatedVideoItem, ImageSourceDialog, ImageBatchTagControls, PersonMediaDeleteDialog, WallpaperButton, QuoteCardDialog, InlineVideoPlayer, AppBanner, AppIcon, SkeletonBlock },
  props: {
    // 宿主的 @media-restored（见 handlePersonMediaRestored）。声明成 prop 而不是放进 emits：从「最近操作」撤销人物媒体删除时
    // 抽屉可能早已关掉，Vue 会丢掉已卸下组件的 $emit，拿着宿主传进来的这个监听才能照样通知到宿主。宿主写法不变。
    onMediaRestored: { type: Function, default: null },
    video: { type: Object, default: null },
    initialEntity: { type: Object, default: null },
    session: { type: Object, default: null },
    startTimeMs: { type: Number, default: null },
    bookmarkPosition: { type: Object, default: null },
    resumePositionSeconds: { type: Number, default: 0 },
    pageActive: { type: Boolean, default: true }
  },
  // watch-progress 载荷：{ videoID, positionSeconds, completed, origin: resume|start|jump, durationSeconds（未知为 0）}（D-PC42）。
  // media-restored：人物媒体删除后被撤销或从回收站恢复，载荷 { kind, ids }，宿主据此重读列表。
  // playback-attempted：动作条「播放」的 PlaybackAttemptResult，宿主可按自己的列表口径处理失效与重定位。
  emits: ['close', 'preview-externally', 'watch-progress', 'details-updated', 'collection-deleted', 'person-deleted', 'relations-updated', 'media-deleted', 'open-local-metadata', 'export-local-metadata', 'enhance', 'find-similar', 'find-similar-scenes', 'shortcut', 'preview-session-stale', 'playback-attempted', 'subtitle-tools', 'open-settings', 'run-command'],
  data() {
    return {
      selectedPersonImageIDs: [], imagePreview: null, avatarPickerOpen: false, avatarSaving: false, avatarError: '',
      personMediaDeleteTarget: null,
      // 台词卡：{ videoID, atMS, quote, title }，为空表示弹窗关着；quoteCardLoading 是读当前字幕条目的那一下。
      quoteCard: null, quoteCardLoading: false,
      navigator: null, currentEntry: null, canGoBack: false,
      loading: false, error: '', saving: false, refreshingTechnical: false,
      details: null, nestedSession: null, technicalError: '', draft: { displayTitle: '', originalTitle: '', description: '', year: '', personalRating: '', personIDs: [], collectionIDs: [] },
      personKeyword: '', personCandidates: [], creatingPerson: false, collectionKeyword: '', collectionCandidates: [], collectionCursorName: '', collectionCursorID: 0, collectionHasMore: false, collectionSearching: false, newPerson: { displayName: '', originalName: '' },
      // 「新建并加入」暂存的人物（D-PC32）：保存作品信息时才 CreatePerson 并关联；换条目、不保存就丢弃。
      pendingPeople: [], ratingSaving: false, ratingError: '',
      personDetail: null, personEdit: { displayName: '', originalName: '' },
      // 图片区块与视频区块各自分页、不混排（D-021）：首页来自 GetPersonDetail，
      // 后续页走 GetPersonImages。
      personImages: [], personImageCursor: 0, personImagesLoading: false, personImageUpdatingIDs: [], personImageError: '',
      collectionDetail: null, collectionEdit: { name: '', description: '' }, draggedMemberIndex: -1,
      relatedVideoKeyword: '', relatedVideoDirectory: '', relatedVideoDirectories: [], relatedVideoCandidates: [], relatedVideoSelection: [], relatedVideoCursor: null, relatedVideoHasMore: false, relatedVideoSearching: false, relatedVideoSearchPerformed: false, relatedVideoUpdatingIDs: [], relatedVideoError: '',
      bookmarkPanelOpen: false, bookmarkRequest: null, bookmarkRangeFinished: false, bookmarkRefreshKey: 0,
      chaptersPanelOpen: false, qaPanelOpen: false,
      // 当前视频条目的内嵌播放器实例（InlineVideoPlayer，D-UI-11）。经函数 ref 存进 data，
      // 下面转发它状态的计算属性才会在它挂载、换会话时跟着更新（$refs 不是响应式的）。
      player: null,
      actionBusy: '', actionError: ''
    };
  },
  computed: {
    bookmarkSourceMismatch() {
      return !!(this.bookmarkRequest && this.currentSession && Number(this.currentEntry?.id) === Number(this.bookmarkRequest.videoID) && this.currentSession.source_version !== this.bookmarkRequest.sourceToken);
    },
    readyBookmark() {
      const request = this.bookmarkRequest;
      return request && this.currentEntry?.type === 'video' && Number(this.currentEntry.id) === Number(request.videoID) && Number(this.currentSession?.video_id) === Number(request.videoID) && this.currentSession?.source_version === request.sourceToken ? request : null;
    },
    currentSession() {
      if (this.currentEntry?.type !== 'video') return null;
      return Number(this.currentEntry.id) === Number(this.video?.id) ? this.session : this.nestedSession;
    },
    entryLabel() { return { video: '视频详情', person: '人物详情', collection: '作品集详情' }[this.currentEntry?.type] || '本地媒体详情'; },
    entryTitle() {
      if (this.currentEntry?.type === 'video') return this.details?.effective_title || this.video?.display_title || this.video?.name || '视频详情';
      if (this.currentEntry?.type === 'person') return this.personDetail?.person?.person?.display_name || '人物详情';
      return this.collectionDetail?.collection?.collection?.name || '作品集详情';
    },
    selectedPeople() {
      const byID = new Map([...(this.details?.people || []), ...this.personCandidates].map(item => [Number(item?.person?.id), item]));
      return this.draft.personIDs.map(id => byID.get(Number(id))).filter(Boolean);
    },
    // 视频条目上有没有还没保存的修改：作品信息、人物、作品集，以及暂存待新建的人物。
    hasUnsavedVideoDraft() {
      if (this.currentEntry?.type !== 'video' || !this.details) return false;
      if (this.pendingPeople.length) return true;
      const saved = createVideoDetailsDraft(this.details);
      const draft = this.draft;
      return saved.displayTitle !== draft.displayTitle
        || saved.originalTitle !== draft.originalTitle
        || saved.description !== draft.description
        || String(saved.year) !== String(draft.year ?? '')
        || String(saved.personalRating) !== String(draft.personalRating ?? '')
        || !sameIDSet(saved.personIDs, draft.personIDs)
        || !sameIDSet(saved.collectionIDs, draft.collectionIDs);
    },
    // 人物 / 作品集条目上改了还没保存的文字（姓名、名称、简介）：离开前同样要提醒（D-UD-13）。
    hasUnsavedEntityDraft() {
      if (this.currentEntry?.type === 'person' && this.personDetail) {
        const person = this.personDetail.person?.person || {};
        return (person.display_name || '') !== this.personEdit.displayName || (person.original_name || '') !== this.personEdit.originalName;
      }
      if (this.currentEntry?.type === 'collection' && this.collectionDetail) {
        const collection = this.collectionDetail.collection?.collection || {};
        return (collection.name || '') !== this.collectionEdit.name || (collection.description || '') !== this.collectionEdit.description;
      }
      return false;
    },
    relatedVideoIDs() {
      if (this.currentEntry?.type === 'person') return (this.personDetail?.videos || []).map(video => Number(video.id));
      if (this.currentEntry?.type === 'collection') return (this.collectionDetail?.videos || []).map(item => Number(item.video?.id));
      return [];
    },
    availableRelatedVideoCandidates() {
      const related = new Set(this.relatedVideoIDs);
      return this.relatedVideoCandidates.filter(video => !related.has(Number(video.id)));
    },
    customRelatedVideoDirectory() {
      const selected = String(this.relatedVideoDirectory || '').trim();
      if (!selected || this.relatedVideoDirectories.some(directory => directory.path === selected)) return '';
      return selected;
    },
    technicalStatusLabel() {
      const state = this.details?.technical_status?.state;
      return { unprobed: '尚未读取', current: '快照与当前文件一致', stale: '文件已变化，快照可能过期', error: '最近读取失败' }[state] || '状态未知';
    },
    // 会话里带 proxy 就说明这次内嵌播放走的是代理（后端 D-004 标注），
    // 这里直说出来——否则用户会以为应用能直接播 mkv。
    playingThroughProxy() {
      return Boolean(this.currentSession?.proxy);
    },
    // 动作条读的状态：根条目以宿主传入的行为准（快捷键在宿主那边改了收藏 / 已看，这里要跟着变），
    // 嵌套条目只有抽屉自己读到的详情。
    actionVideo() {
      const base = this.currentEntry?.type === 'video' ? this.details?.video : null;
      if (!base) return null;
      const live = Number(this.video?.id) === Number(base.id) ? this.video : null;
      if (!live) return base;
      return {
        ...base,
        is_favorite: live.is_favorite ?? base.is_favorite,
        is_liked: live.is_liked ?? base.is_liked,
        is_watched: live.is_watched ?? base.is_watched
      };
    },
    ratingValue() {
      const rating = this.details?.video?.personal_rating;
      if (rating === null || rating === undefined || rating === '') return null;
      const value = Number(rating);
      return Number.isFinite(value) ? value : null;
    },
    // ===== 内嵌播放器（InlineVideoPlayer，D-UI-11）=====
    // 交给播放器的起播参数：根条目带宿主给的指定时间（书签就绪时用书签起点）与宿主算好的续播位置，
    // 嵌套条目没有指定时间，只按 watchState 续播（PLAY-10）。与 playbackStartOptions 同一份输入。
    playerStart() {
      const options = this.playbackStartOptions();
      const isRoot = Number(options.entryID) > 0 && Number(options.entryID) === Number(options.rootVideoID);
      return isRoot
        ? { startTimeMs: options.explicitStartTimeMs, resumePositionSeconds: options.rootResumePositionSeconds }
        : { startTimeMs: null, resumePositionSeconds: options.nestedResumePositionSeconds };
    },
    // 播放代理的状态归播放器（无法内嵌时它自己生成代理并切回内嵌），技术信息区块读这里、点这里。
    // 播放器挂上之前（同一轮渲染里）给出与它初始状态相同的值。
    playbackProxy() { return this.player?.playbackProxy ?? null; },
    proxyBusy() { return !!this.player?.proxyBusy; },
    proxyError() { return this.player?.proxyError || ''; },
    proxyNotice() { return this.player?.proxyNotice || ''; },
    proxyTracking() { return this.player?.proxyTracking ?? null; },
    proxyPending() { return !!this.player?.proxyPending; },
    proxyProgressText() { return this.player?.proxyProgressText || ''; },
    proxyCreateLabel() { return this.player?.proxyCreateLabel ?? '生成播放代理'; },
    // 抽屉既有测试与原生回放夹具（scripts/viewing-notes-webkit）按这些名字检查播放行为，转发到播放器（D-UI-11：抽取后测试不改）。
    seekPreview() { return this.player?.seekPreview ?? null; },
    bookmarkRangeActive() { return !!this.player?.bookmarkRangeActive; },
    _viewSession() { return this.player?.viewSession ?? null; },
    proxyStatusText() {
      if (this.proxyPending) return `${this.proxyProgressText}。完成后会自动切到内嵌播放。`;
      if (this.playingThroughProxy) {
        const proxy = this.currentSession.proxy;
        return `当前正经播放代理播放（${playbackProxyStrategyLabel(proxy.strategy)}，${this.formatBytes(proxy.size)}）。`;
      }
      const row = this.playbackProxy;
      if (!row) return '尚未生成播放代理。源文件能不能在应用内直接播，取决于它的容器格式。';
      if (row.status === 'failed') {
        return `上次生成失败：${row.last_error || '原因未记录'}`;
      }
      return `已有播放代理（${playbackProxyStrategyLabel(row.strategy)}，${this.formatBytes(row.output_size)}）。`;
    }
  },
  watch: {
    bookmarkPosition: { immediate: true, handler(request) { this.setBookmarkRequest(request); } },
    currentEntry(entry) {
      if (this.bookmarkRequest && (entry?.type !== 'video' || Number(entry.id) !== Number(this.bookmarkRequest.videoID))) this.setBookmarkRequest(null);
    },
    'video.id'() { if (!this.initialEntity) this.resetRootEntry(); },
    initialEntity: { deep: true, handler() { if (this.initialEntity) this.resetRootEntry(); } }
  },
  mounted() {
    this.loadRelatedVideoDirectories(); this.resetRootEntry(); window.addEventListener('keydown', this.handleReviewShortcut);
  },
  beforeUnmount() {
    this.disposed = true;
    // 播放器卸载时自己补报最后一次进度、清空媒体元素并退订代理事件。
    window.removeEventListener('keydown', this.handleReviewShortcut);
  },
  methods: {
    bookmarkCurrentPosition() { return Number(this.player?.currentTime() || 0); },
    setPlayer(player) { this.player = player; },
    handlePlayerSessionStale(videoID) { return this.reloadPreviewSessionForProxy(videoID, this._entryLoadToken); },
    handleSeekPointerMove(event) { this.player?.handleSeekPointerMove(event); },
    videoCardTitle(video) { return String(video.display_title || '').trim() || video.name || ''; },
    findSimilarScenes() {
      const video = this.details?.video;
      if (!video?.id) return;
      this.$emit('find-similar-scenes', { videoID: video.id, atMS: Math.round(this.bookmarkCurrentPosition() * 1000), title: this.videoCardTitle(video) });
    },
    // 台词卡：先记下当前播放位置，再到同名 .srt 里找这一刻正在显示的那条字幕。
    // 没有字幕文件、读不出来或这一刻没有字幕都照样打开，台词留空让人自己填；等字幕期间换了条目就不打开。
    async openQuoteCard() {
      const video = this.details?.video;
      if (!video?.id || this.quoteCardLoading) return;
      const atMS = Math.round(this.bookmarkCurrentPosition() * 1000);
      let quote = '';
      this.quoteCardLoading = true;
      try {
        quote = subtitleCueAt(await GetSubtitleSegments(video.id), atMS);
      } catch (_err) {
        quote = '';
      } finally {
        this.quoteCardLoading = false;
      }
      if (this.details?.video?.id !== video.id) return;
      this.quoteCard = { videoID: Number(video.id), atMS, quote, title: this.videoCardTitle(video) };
    },
    // 定位、区间末尾暂停与「中途换书签按 jump 上报」归播放器（bookmark-range 换了它自己处理），这里只记请求与末尾提示。
    setBookmarkRequest(request) {
      this.bookmarkRequest = request ? { ...request } : null; this.bookmarkRangeFinished = false;
    },
    applyBookmarkResolution(result) {
      if (result?.status !== 'ready' || Number(result.video?.id) !== Number(this.currentEntry?.id)) return;
      this._localBookmarkRequestID = (this._localBookmarkRequestID || 0) + 1;
      this.setBookmarkRequest({ videoID: result.video.id, startMS: result.bookmark.start_ms, endMS: result.bookmark.end_ms, sourceToken: result.source_token, requestID: `local:${this._localBookmarkRequestID}` });
    },
    seekFromAnalysis(resolved) {
      if (!resolved || Number(resolved.video_id) !== Number(this.details?.video?.id) || !resolved.source_version) return;
      this.applyBookmarkResolution({
        status: 'ready',
        video: this.details.video,
        bookmark: { start_ms: resolved.start_ms, end_ms: null },
        source_token: resolved.source_version
      });
      this.player?.scrollIntoView?.({ block: 'center' });
    },
    openDrawerAnalysisPrepare() {
      this.$refs.contentAnalysisPanel?.openPrepareDialog?.();
    },
    async openDrawerVisualChapters() {
      this.chaptersPanelOpen = true;
      await this.$nextTick();
      this.$refs.chapterPanel?.prepareVisualFromAnalysis?.();
    },
    async handleInlineTagsChanged() {
      const videoID = Number(this.details?.video?.id || 0);
      if (!videoID) return;
      const entryToken = this._entryLoadToken;
      try {
        const fresh = await GetVideoDetails(videoID);
        if (this._entryLoadToken === entryToken && fresh?.video) {
          this.details = fresh;
          this.$emit('details-updated', fresh);
        }
      } catch (_) {}
    },
    async handleInlineRunCommand(commandID, label) {
      if (typeof this.$.vnode.props?.onRunCommand === 'function') {
        this.$emit('close');
        this.$emit('run-command', commandID, label);
        return;
      }
      const command = findCommand(commandID);
      if (command && isCommandEnabled(command)) {
        this.$emit('close');
        await command.run();
      }
    },
    async previewCurrentBookmarkVideo() {
      this.setBookmarkRequest(null);
      const videoID = Number(this.currentEntry?.id);
      if (this.currentEntry?.type !== 'video' || !videoID) return;
      await this.reloadPreviewSessionForProxy(videoID, this._entryLoadToken);
      this.player?.scrollIntoView({ block: 'center' });
    },
    // 「继续整片」只在播到区间末尾之后出现，那时播放器已经停用了这段区间，直接接着播。
    continueBookmarkPlayback() {
      this.bookmarkRangeFinished = false;
      Promise.resolve(this.player?.play()).catch(err => { this.actionError = `继续播放失败：${err}`; });
    },
    requestPersonMediaDelete(kind, media) {
      if (this.currentEntry?.type !== 'person') return;
      this.imagePreview = null;
      this.personMediaDeleteTarget = { kind, media, personID: Number(this.currentEntry.id) };
    },
    handlePersonMediaDeleted(target, notify = true) {
      const id = Number(target.media.id);
      if (this.isCurrentEntity('person', target.personID) && this.personDetail) {
        this._entryLoadToken = Symbol('media-deleted'); this.loading = false; this.personImagesLoading = false;
        if (target.kind === 'video') {
          this._relatedVideoSearchToken = Symbol('media-deleted'); this.relatedVideoSearching = false;
          this.personDetail.videos = (this.personDetail.videos || []).filter(item => Number(item.id) !== id);
          this.relatedVideoCandidates = this.relatedVideoCandidates.filter(item => Number(item.id) !== id);
          this.relatedVideoSelection = this.relatedVideoSelection.filter(value => Number(value) !== id);
        } else {
          this.personImages = this.personImages.filter(item => Number(item.id) !== id);
          this.selectedPersonImageIDs = this.selectedPersonImageIDs.filter(value => Number(value) !== id);
          if (Number(this.imagePreview?.id) === id) this.imagePreview = null;
        }
        const field = target.kind === 'video' ? 'active_video_count' : 'active_image_count';
        this.personDetail.person[field] = Math.max(0, Number(this.personDetail.person[field] || 0) - 1);
        if (target.kind === 'image' && !this.personImages.length && this.personImageCursor) this.loadMorePersonImages();
      }
      if (notify) this.$emit('media-deleted', target);
    },
    // 删除被撤销、或从撤销条打开的回收站里恢复了（PersonMediaDeleteDialog 的 restored）：恢复的媒体回到人物名下，
    // 当前停在人物详情就整页重读（视频、图片与计数一起），并告诉宿主刷新它自己的列表。
    async handlePersonMediaRestored(payload, notify = true) {
      const restored = { kind: payload?.kind || '', ids: [...(payload?.ids || [])] };
      // 抽屉已关（卸下）：$emit 送不到，直接调宿主的同一个监听；抽屉自己不必再重读。
      if (this.disposed) {
        if (notify) this.onMediaRestored?.(restored);
        return;
      }
      if (notify) this.$emit('media-restored', restored);
      if (this.currentEntry?.type === 'person') await this.loadCurrentEntry();
    },
	handleReviewShortcut(event) {
	  if (!this.pageActive) return;
	  if (this.currentEntry?.type !== 'video') return;
	  if (document.querySelector('[role="dialog"]:not(.preview-drawer)')) return;
	  const action = shortcutActionForEvent(event);
	  if (!action) return;
	  event.preventDefault();
	  this.$emit('shortcut', { action, video: this.details?.video || this.video });
	},
    async loadRelatedVideoDirectories() {
      try { this.relatedVideoDirectories = await GetAllDirectories() || []; }
      catch (err) { this.relatedVideoDirectories = []; }
    },
    async chooseRelatedVideoDirectory() {
      try {
        const directory = await SelectDirectory();
        if (!directory) return;
        this.relatedVideoDirectory = directory;
        await this.searchRelatedVideos(true);
      } catch (err) {
        this.relatedVideoError = '选择文件夹失败：' + err;
      }
    },
    resetRootEntry() {
      const root = this.initialEntity?.type && this.initialEntity?.id
        ? { type: this.initialEntity.type, id: Number(this.initialEntity.id) }
        : (this.video?.id ? { type: 'video', id: Number(this.video.id) } : null);
      if (!root) return;
      this.resetRelatedVideoEditor(); this.navigator = createDetailNavigator(root); this.currentEntry = root; this.canGoBack = false; this.loadCurrentEntry();
    },
    async loadCurrentEntry() {
      this.imagePreview = null; this.selectedPersonImageIDs = []; this.avatarPickerOpen = false; this.avatarError = '';
      this.pendingPeople = []; this.ratingError = ''; this.ratingSaving = false;
      if (!this.currentEntry) return;
      const entry = { ...this.currentEntry };
      const requestToken = Symbol('detail-entry');
      this._entryLoadToken = requestToken;
      this.loading = true; this.error = '';
      try {
        if (entry.type === 'video') {
          const [details, nestedSession, collections] = await Promise.all([
            GetVideoDetails(entry.id),
            Number(entry.id) === Number(this.video?.id) ? null : GetPreviewSession(entry.id),
            ListCollections('', '', 0, 50)
          ]);
          if (this._entryLoadToken !== requestToken) return;
          this.details = details;
          this.technicalError = '';
          this.nestedSession = nestedSession;
          // 播放代理状态与队列排位由这一条目新挂上的播放器自己读（InlineVideoPlayer）。
          this.actionBusy = ''; this.actionError = '';
          this.draft = createVideoDetailsDraft(details);
          this._personSearchToken = Symbol('person-search'); this.personCandidates = [...(details.people || [])];
          this.collectionKeyword = ''; this._collectionSearchToken = Symbol('collection-search'); this.collectionSearching = false;
          this.collectionCandidates = mergeCollectionCandidates(details.collections, collections, this.draft.collectionIDs);
          this.updateCollectionCursor(collections || []);
        } else if (entry.type === 'person') {
          const personDetail = await this.loadCompletePersonDetail(entry.id, requestToken);
          if (this._entryLoadToken !== requestToken) return;
          this.personDetail = personDetail;
          this.personEdit = { displayName: personDetail.person.person.display_name || '', originalName: personDetail.person.person.original_name || '' };
          this.personImages = personDetail.images || [];
          this.personImageCursor = Number(personDetail.next_image_id || 0);
          this.personImagesLoading = false; this.personImageUpdatingIDs = []; this.personImageError = '';
        } else {
          const collectionDetail = await GetCollectionDetail(entry.id);
          if (this._entryLoadToken !== requestToken) return;
          this.collectionDetail = collectionDetail;
          this.collectionEdit = { name: collectionDetail.collection.collection.name || '', description: collectionDetail.collection.collection.description || '' };
        }
      } catch (err) { if (this._entryLoadToken === requestToken) this.error = String(err); }
      finally { if (this._entryLoadToken === requestToken) this.loading = false; }
    },
    async loadCompletePersonDetail(personID, requestToken) {
      let detail = await GetPersonDetail(personID, 0, 200);
      while (detail.next_video_id && this._entryLoadToken === requestToken) {
        const page = await GetPersonDetail(personID, detail.next_video_id, 200);
        detail = { ...detail, videos: [...(detail.videos || []), ...(page.videos || [])], next_video_id: page.next_video_id };
      }
      return detail;
    },
    // 离开有未保存修改的条目前确认（D-PC32、D-UD-13）：关闭抽屉、返回、跳到别的条目都会丢掉草稿。
    // 视频条目看作品信息、人物与作品集；人物与作品集条目看姓名、名称与简介。评分与开关是即存的，不在此列。
    async confirmDiscardVideoDraft() {
      if (this.hasUnsavedVideoDraft) {
        return confirmAction({ title: '放弃未保存的修改', message: '作品信息、人物或作品集还有未保存的修改，离开后会丢失。确定放弃吗？', confirmText: '放弃修改', danger: true });
      }
      if (this.hasUnsavedEntityDraft) {
        const fields = this.currentEntry?.type === 'person' ? '姓名' : '名称或简介';
        return confirmAction({ title: '放弃未保存的修改', message: `${fields}还有未保存的修改，离开后会丢失。确定放弃吗？`, confirmText: '放弃修改', danger: true });
      }
      return true;
    },
    async requestClose() { if (await this.confirmDiscardVideoDraft()) this.$emit('close'); },
    async requestGoBack() { if (await this.confirmDiscardVideoDraft()) await this.goBack(); },
    async navigate(entry) {
      if (!await this.confirmDiscardVideoDraft()) return;
      this.resetRelatedVideoEditor(); this.navigator.push(entry); this.currentEntry = this.navigator.current(); this.canGoBack = this.navigator.canGoBack(); await this.loadCurrentEntry();
    },
    async goBack() { this.resetRelatedVideoEditor(); this.currentEntry = this.navigator.back(); this.canGoBack = this.navigator.canGoBack(); await this.loadCurrentEntry(); },
    openPerson(id) { return this.navigate({ type: 'person', id }); },
    openCollection(id) { return this.navigate({ type: 'collection', id }); },
    openVideo(id) { return this.navigate({ type: 'video', id }); },
    isCurrentVideoRequest(videoID, entryToken) {
      return this._entryLoadToken === entryToken && this.currentEntry?.type === 'video' && Number(this.currentEntry.id) === Number(videoID);
    },
    async saveVideoDetails() {
      // 暂存的人物正在新建：再点一次保存不能再建一遍。
      if (this.creatingPerson) return;
      this.saving = true; this.error = '';
      const videoID = this.details.video.id; const entryToken = this._entryLoadToken; const operationToken = Symbol('video-save');
      this._videoSaveToken = operationToken;
      // 草稿在任何 await 之前取快照：新建人物期间用户可能已经切到别的条目。
      const draft = { ...this.draft, personIDs: [...this.draft.personIDs], collectionIDs: [...this.draft.collectionIDs] };
      const pending = [...this.pendingPeople];
      try {
        const personalRating = validateRatingDraft(draft.personalRating);
        const year = validateYearDraft(draft.year);
        const createdIDs = await this.createPendingPeople(pending, videoID, entryToken);
        const updatedDetails = await UpdateVideoDetails({
          video_id: videoID, display_title: draft.displayTitle, original_title: draft.originalTitle,
          description: draft.description, year,
          personal_rating: personalRating, person_ids: [...new Set([...draft.personIDs, ...createdIDs])], collection_ids: draft.collectionIDs
        });
        this.$emit('details-updated', updatedDetails);
        if (this.isCurrentVideoRequest(videoID, entryToken)) {
          this.details = updatedDetails; this.draft = createVideoDetailsDraft(updatedDetails);
        }
      } catch (err) { if (this.isCurrentVideoRequest(videoID, entryToken)) this.error = String(err); }
      finally { if (this._videoSaveToken === operationToken) this.saving = false; }
    },
    async searchPeople() {
      const requestToken = Symbol('person-search'); this._personSearchToken = requestToken; const keyword = this.personKeyword;
      try {
        const results = await ListPeople(keyword, '', 0, 20);
        if (this._personSearchToken === requestToken) this.personCandidates = mergePersonCandidates(this.personCandidates, results, this.draft.personIDs);
      } catch (err) { if (this._personSearchToken === requestToken) this.error = String(err); }
    },
    togglePerson(id, force) { this.draft.personIDs = toggleEntityID(this.draft.personIDs, id, force); },
    // 移除已保存的人物关系前，若它是该人物最后一个活跃媒体，复用「最后一条关系」确认（D-PC32 / META-05）：
    // 保存时后端会顺手删掉已无任何关系的人物。本次才搜出来、还没保存过的人物移除不需要确认。
    async removePerson(item) {
      const id = Number(item?.person?.id);
      if (!id) return;
      const saved = (this.details?.people || []).find(person => Number(person?.person?.id) === id);
      const activeRelations = Number(saved?.active_video_count || 0) + Number(saved?.active_image_count || 0);
      if (saved && activeRelations <= 1 && !await confirmAction({
        title: '移除人物',
        message: `这是「${item.person.display_name || `人物 #${id}`}」最后一个活跃关联媒体。若没有软删除媒体保留的关系，保存后人物也会被删除，确定移除吗？`,
        confirmText: '移除',
        danger: true
      })) return;
      this.togglePerson(id, false);
    },
    removePendingPerson(key) { this.pendingPeople = this.pendingPeople.filter(item => item.key !== key); },
    toggleCollection(id, force) { this.draft.collectionIDs = toggleEntityID(this.draft.collectionIDs, id, force); },
    resetRelatedVideoEditor() {
      this._relatedVideoSearchToken = Symbol('related-video-search');
      this.relatedVideoKeyword = ''; this.relatedVideoDirectory = ''; this.relatedVideoCandidates = []; this.relatedVideoSelection = []; this.relatedVideoCursor = null; this.relatedVideoHasMore = false; this.relatedVideoSearching = false;
      this.relatedVideoSearchPerformed = false; this.relatedVideoUpdatingIDs = []; this.relatedVideoError = '';
    },
    async searchRelatedVideos(reset = true) {
      if (!['person', 'collection'].includes(this.currentEntry?.type)) return;
      if (!reset && (!this.relatedVideoHasMore || this.relatedVideoSearching)) return;
      const requestToken = reset ? Symbol('related-video-search') : this._relatedVideoSearchToken;
      this._relatedVideoSearchToken = requestToken;
      this.relatedVideoSearching = true; this.relatedVideoError = '';
      try {
        const request = {
          filter: {
            search_mode: 'file', keyword: this.relatedVideoKeyword, path_prefix: this.relatedVideoDirectory, smart_view: '', tag_ids: [],
            min_size: 0, max_size: 0, min_height: 0, max_height: 0,
            min_rating: null, max_rating: null, sort_mode: 'balanced'
          },
          limit: 30
        };
        if (!reset && this.relatedVideoCursor) request.cursor = this.relatedVideoCursor;
        const page = await SearchLibraryVideoPage(request);
        if (this._relatedVideoSearchToken !== requestToken) return;
        const incoming = page?.videos || [];
        const combined = reset ? incoming : [...this.relatedVideoCandidates, ...incoming];
        this.relatedVideoCandidates = [...new Map(combined.map(video => [Number(video.id), video])).values()];
        this.relatedVideoCursor = page?.next_cursor || null;
        this.relatedVideoHasMore = !!page?.next_cursor;
        if (reset) this.relatedVideoSelection = [];
        this.relatedVideoSearchPerformed = true;
      } catch (err) {
        if (this._relatedVideoSearchToken === requestToken) this.relatedVideoError = `搜索视频失败：${err}`;
      } finally {
        if (this._relatedVideoSearchToken === requestToken) this.relatedVideoSearching = false;
      }
    },
    toggleRelatedVideoSelection(videoID, selected) {
      const id = Number(videoID);
      this.relatedVideoSelection = selected
        ? [...new Set([...this.relatedVideoSelection, id])]
        : this.relatedVideoSelection.filter(item => Number(item) !== id);
    },
    selectAllRelatedVideoCandidates() {
      this.relatedVideoSelection = [...new Set([
        ...this.relatedVideoSelection,
        ...this.availableRelatedVideoCandidates.map(video => Number(video.id))
      ])];
    },
    async addSelectedRelatedVideos() {
      const type = this.currentEntry?.type; const entityID = Number(this.currentEntry?.id);
      const videoIDs = [...new Set(this.relatedVideoSelection.map(Number).filter(id => id > 0 && !this.relatedVideoIDs.includes(id)))];
      if (!entityID || videoIDs.length === 0 || !['person', 'collection'].includes(type)) return;
      this.relatedVideoUpdatingIDs = [...new Set([...this.relatedVideoUpdatingIDs, ...videoIDs])]; this.relatedVideoError = '';
      try {
        if (type === 'person') await AddPersonVideos(entityID, videoIDs);
        else await AddCollectionVideos(entityID, videoIDs);
        this.relatedVideoSelection = [];
        this.$emit('relations-updated', { type, id: entityID });
        if (this.isCurrentEntity(type, entityID)) await this.loadCurrentEntry();
      } catch (err) { if (this.isCurrentEntity(type, entityID)) this.relatedVideoError = `批量关联视频失败：${err}`; }
      finally { this.relatedVideoUpdatingIDs = this.relatedVideoUpdatingIDs.filter(id => !videoIDs.includes(Number(id))); }
    },
    isRelatedVideoUpdating(videoID) { return this.relatedVideoUpdatingIDs.includes(Number(videoID)); },
    isCurrentEntity(type, entityID) { return this.currentEntry?.type === type && Number(this.currentEntry?.id) === Number(entityID); },
    setRelatedVideoUpdating(videoID, updating) {
      const id = Number(videoID);
      this.relatedVideoUpdatingIDs = updating
        ? [...new Set([...this.relatedVideoUpdatingIDs, id])]
        : this.relatedVideoUpdatingIDs.filter(item => item !== id);
    },
    async addRelatedVideo(video) {
      const type = this.currentEntry?.type; const entityID = Number(this.currentEntry?.id); const videoID = Number(video?.id);
      if (!entityID || !videoID || this.isRelatedVideoUpdating(videoID) || !['person', 'collection'].includes(type)) return;
      this.setRelatedVideoUpdating(videoID, true); this.relatedVideoError = '';
      try {
        if (type === 'person') await AddPersonVideo(entityID, videoID);
        else await AddCollectionVideo(entityID, videoID);
        this.$emit('relations-updated', { type, id: entityID });
        if (this.isCurrentEntity(type, entityID)) await this.loadCurrentEntry();
      } catch (err) { if (this.isCurrentEntity(type, entityID)) this.relatedVideoError = `关联视频失败：${err}`; }
      finally { this.setRelatedVideoUpdating(videoID, false); }
    },
    async removeRelatedVideo(video) {
      const type = this.currentEntry?.type; const entityID = Number(this.currentEntry?.id); const videoID = Number(video?.id);
      if (!entityID || !videoID || this.isRelatedVideoUpdating(videoID) || !['person', 'collection'].includes(type)) return;
      // 最后关系判定跨视频与图片（D-015）：还有图片关系时解除视频关系不会删人物，
      // 那种情况下不该吓唬用户。
      if (type === 'person' && this.isPersonFinalRelation({ videoDelta: 1 }) && !await confirmAction({ title: '解除关联', message: '这是该人物最后一个活跃关联媒体。若没有软删除媒体保留的关系，解除后人物也会被删除，确定继续吗？', confirmText: '解除', danger: true })) return;
      this.setRelatedVideoUpdating(videoID, true); this.relatedVideoError = '';
      try {
        if (type === 'person') {
          const personDeleted = await RemovePersonVideo(entityID, videoID);
          if (personDeleted) {
            this.$emit('person-deleted', entityID);
            if (this.isCurrentEntity(type, entityID)) {
              if (this.canGoBack) await this.goBack(); else this.$emit('close');
            }
            return;
          }
        } else {
          await RemoveCollectionVideo(entityID, videoID);
        }
        this.$emit('relations-updated', { type, id: entityID });
        if (this.isCurrentEntity(type, entityID)) await this.loadCurrentEntry();
      } catch (err) { if (this.isCurrentEntity(type, entityID)) this.relatedVideoError = `解除视频关联失败：${err}`; }
      finally { this.setRelatedVideoUpdating(videoID, false); }
    },
    // 这一次解除会不会解掉人物的最后一条关系：videoDelta / imageDelta 指出本次
    // 解除的是哪一侧的一条关系。两侧活跃计数都归零才算最后一条。
    isPersonFinalRelation({ videoDelta = 0, imageDelta = 0 } = {}) {
      const videos = Number(this.personDetail?.person?.active_video_count || 0) - videoDelta;
      const images = Number(this.personDetail?.person?.active_image_count || 0) - imageDelta;
      return videos <= 0 && images <= 0;
    },
    isPersonImageUpdating(imageID) { return this.personImageUpdatingIDs.includes(Number(imageID)); },
    async loadMorePersonImages() {
      const personID = Number(this.currentEntry?.id);
      if (this.currentEntry?.type !== 'person' || !personID || !this.personImageCursor || this.personImagesLoading) return;
      const cursor = this.personImageCursor;
      const requestToken = this._entryLoadToken;
      this.personImagesLoading = true; this.personImageError = '';
      try {
        const page = await GetPersonImages(personID, cursor, 200);
        if (this._entryLoadToken !== requestToken || !this.isCurrentEntity('person', personID)) return;
        this.personImages = [...this.personImages, ...(page?.images || [])];
        this.personImageCursor = Number(page?.next_image_id || 0);
      } catch (err) {
        if (this.isCurrentEntity('person', personID)) this.personImageError = `加载关联图片失败：${err}`;
      } finally {
        if (this._entryLoadToken === requestToken) this.personImagesLoading = false;
      }
    },
    async removePersonImageRelation(image) {
      const personID = Number(this.currentEntry?.id); const imageID = Number(image?.id);
      if (this.currentEntry?.type !== 'person' || !personID || !imageID || this.isPersonImageUpdating(imageID)) return;
      if (this.isPersonFinalRelation({ imageDelta: 1 }) && !await confirmAction({ title: '解除关联', message: '这是该人物最后一个活跃关联媒体。若没有软删除媒体保留的关系，解除后人物也会被删除，确定继续吗？', confirmText: '解除', danger: true })) return;
      this.personImageUpdatingIDs = [...new Set([...this.personImageUpdatingIDs, imageID])]; this.personImageError = '';
      try {
        const personDeleted = await RemovePersonImage(personID, imageID);
        if (this.isCurrentEntity('person', personID)) this.imagePreview = null;
        if (personDeleted) {
          this.$emit('person-deleted', personID);
          if (this.isCurrentEntity('person', personID)) {
            if (this.canGoBack) await this.goBack(); else this.$emit('close');
          }
          return;
        }
        this.$emit('relations-updated', { type: 'person', id: personID });
        if (this.isCurrentEntity('person', personID)) await this.loadCurrentEntry();
      } catch (err) {
        if (this.isCurrentEntity('person', personID)) this.personImageError = `解除图片关联失败：${err}`;
      } finally {
        this.personImageUpdatingIDs = this.personImageUpdatingIDs.filter(item => item !== imageID);
      }
    },
    updateCollectionCursor(page) {
      const last = page[page.length - 1];
      this.collectionCursorName = last?.cursor_name || '';
      this.collectionCursorID = Number(last?.collection?.id || 0);
      this.collectionHasMore = page.length === 50;
    },
    async searchCollections(reset) {
      if (this.collectionSearching && !reset) return;
      const requestToken = reset ? Symbol('collection-search') : (this._collectionSearchToken || Symbol('collection-search'));
      this._collectionSearchToken = requestToken; this.collectionSearching = true;
      const cursorName = reset ? '' : this.collectionCursorName; const cursorID = reset ? 0 : this.collectionCursorID;
      try {
        const page = await ListCollections(this.collectionKeyword, cursorName, cursorID, 50) || [];
        if (this._collectionSearchToken !== requestToken) return;
        const incoming = reset ? page : [...this.collectionCandidates, ...page];
        this.collectionCandidates = mergeCollectionCandidates(this.collectionCandidates, incoming, this.draft.collectionIDs);
        this.updateCollectionCursor(page);
      } catch (err) { if (this._collectionSearchToken === requestToken) this.error = String(err); }
      finally { if (this._collectionSearchToken === requestToken) this.collectionSearching = false; }
    },
    // 「新建并加入」（D-PC32）：只在本地暂存姓名，保存作品信息时才调用 CreatePerson。
    // 以前点一下就写库，不保存直接关抽屉会留下一个没有任何关系、又删不掉的人物（META-05）。
    createAndSelectPerson() {
      const displayName = this.newPerson.displayName.trim();
      if (!displayName || this.currentEntry?.type !== 'video') return;
      this._pendingPersonSeq = (this._pendingPersonSeq || 0) + 1;
      this.pendingPeople = [...this.pendingPeople, { key: this._pendingPersonSeq, displayName, originalName: this.newPerson.originalName.trim() }];
      this.newPerson = { displayName: '', originalName: '' };
    },
    // 保存时逐个新建暂存的人物。建好一个就把它转成正式候选并选中：后面的步骤失败时，重试不会再建一遍。
    async createPendingPeople(pending, videoID, entryToken) {
      if (!pending.length) return [];
      this.creatingPerson = true;
      const ids = [];
      try {
        for (const item of pending) {
          const person = await CreatePerson(item.displayName, item.originalName);
          ids.push(Number(person.id));
          if (this.isCurrentVideoRequest(videoID, entryToken)) {
            this.pendingPeople = this.pendingPeople.filter(entry => entry.key !== item.key);
            this.personCandidates = [{ person, avatar_url: '', active_video_count: 0, active_image_count: 0 }, ...this.personCandidates];
            this.togglePerson(person.id, true);
          }
        }
        return ids;
      } finally {
        this.creatingPerson = false;
      }
    },
    // 评分即时保存（D-PC47）：输入框失焦或回车即调 UpdateVideoRating，不经「保存作品信息」。
    async saveRatingNow() {
      if (this.currentEntry?.type !== 'video' || !this.details?.video) return;
      const videoID = Number(this.details.video.id); const entryToken = this._entryLoadToken;
      let rating;
      try { rating = validateRatingDraft(this.draft.personalRating); }
      catch (err) { this.ratingError = err?.message || String(err); return; }
      this.ratingError = '';
      const current = this.details.video.personal_rating ?? null;
      if (rating === current) return;
      this.ratingSaving = true;
      try {
        const updated = await UpdateVideoRating(videoID, rating);
        if (!this.isCurrentVideoRequest(videoID, entryToken)) return;
        const value = updated?.personal_rating ?? null;
        this.details = { ...this.details, video: { ...this.details.video, personal_rating: value } };
        this.draft.personalRating = value === null ? '' : String(value);
        this.$emit('details-updated', this.details);
      } catch (err) {
        if (this.isCurrentVideoRequest(videoID, entryToken)) this.ratingError = `保存评分失败：${err}`;
      } finally {
        if (this.isCurrentVideoRequest(videoID, entryToken)) this.ratingSaving = false;
      }
    },
    // ===== 动作条（D-PC47、PLAY-14）=====
    starFill(star) {
      const value = this.ratingValue;
      if (value === null) return 'empty';
      if (value >= star) return 'full';
      return value >= star - 0.5 ? 'half' : 'empty';
    },
    // 星级点一下即保存：与评分输入框同一条路（saveRatingNow → UpdateVideoRating），null 表示清除。
    rateFromStars(value) {
      if (this.ratingSaving) return;
      this.draft.personalRating = value === null ? '' : String(value);
      return this.saveRatingNow();
    },
    // 收藏 / 点赞 / 已看：直接调对应绑定，拿回的整条视频写回详情，并按「作品信息已更新」通知宿主刷新那一行。
    async toggleVideoState(kind) {
      const toggle = VIDEO_STATE_TOGGLES[kind];
      const current = this.actionVideo;
      if (!toggle || !current || this.actionBusy) return;
      const videoID = Number(current.id); const entryToken = this._entryLoadToken;
      this.actionBusy = kind; this.actionError = '';
      try {
        const updated = await toggle.call(videoID, !current[toggle.field]);
        if (!this.isCurrentVideoRequest(videoID, entryToken)) return;
        // 状态接口没带 tags 时沿用已有的标签，别用 null 盖掉。
        const video = { ...this.details.video, ...(updated || { [toggle.field]: !current[toggle.field] }) };
        if (!Array.isArray(updated?.tags)) video.tags = this.details.video.tags;
        this.details = { ...this.details, video };
        this.$emit('details-updated', this.details);
      } catch (err) {
        if (this.isCurrentVideoRequest(videoID, entryToken)) this.actionError = `${toggle.failure}：${err}`;
      } finally {
        if (this.actionBusy === kind) this.actionBusy = '';
      }
    },
    // 播放走正式播放（PlayVideo），永远打开源文件。失败原因就地显示（后端文案不含路径），
    // 整个结果交给宿主，由它按自己的列表口径处理失效与重定位。
    async playFromDrawer() {
      const current = this.actionVideo;
      if (!current || this.actionBusy) return;
      const videoID = Number(current.id); const entryToken = this._entryLoadToken;
      this.actionBusy = 'play'; this.actionError = '';
      try {
        this.player?.pauseAndReportProgress();
        const result = await PlayVideo(videoID);
        this.$emit('playback-attempted', result);
        if (result && result.dispatch_succeeded === false && this.isCurrentVideoRequest(videoID, entryToken)) {
          this.actionError = result.user_message || '播放失败';
        }
      } catch (err) {
        if (this.isCurrentVideoRequest(videoID, entryToken)) this.actionError = `播放失败：${err}`;
      } finally {
        if (this.actionBusy === 'play') this.actionBusy = '';
      }
    },
    async refreshTechnical() {
      this.refreshingTechnical = true; this.technicalError = '';
      const videoID = this.details.video.id; const entryToken = this._entryLoadToken; const operationToken = Symbol('technical-refresh');
      this._technicalRefreshToken = operationToken;
      try {
        const updatedDetails = await RefreshVideoTechnicalMetadata(videoID); this.$emit('details-updated', updatedDetails);
        if (this.isCurrentVideoRequest(videoID, entryToken)) { this.details = updatedDetails; this.draft = createVideoDetailsDraft(updatedDetails); }
      }
      catch (err) {
        if (this.isCurrentVideoRequest(videoID, entryToken)) this.technicalError = String(err);
        try {
          const previousDetails = await GetVideoDetails(videoID);
          if (this.isCurrentVideoRequest(videoID, entryToken)) this.details = previousDetails;
        } catch (reloadErr) {
          if (this.isCurrentVideoRequest(videoID, entryToken)) this.error = `技术信息读取失败：${err}；重新加载旧快照失败：${reloadErr}`;
        }
      }
      finally { if (this._technicalRefreshToken === operationToken) this.refreshingTechnical = false; }
    },
    // ===== 播放代理（D-004、D-006、D-PC26）=====
    // 生成、排队进度、完成后切回内嵌与删除都在播放器里（与「无法内嵌」时的生成入口共用同一份状态），
    // 技术信息区块的按钮转给它。会话要重取时播放器发 preview-session-stale，由下面按根条目 / 嵌套条目处理。
    createPlaybackProxy() { return this.player?.createPlaybackProxy(); },
    deletePlaybackProxy() { return this.player?.deletePlaybackProxy(); },
    // 代理增删之后预览会话的 mode 会变（外部预览 <-> 内嵌），只有嵌套条目
    // 的会话由抽屉自己持有；根条目的会话归片库页，交给它自己刷。
    async reloadPreviewSessionForProxy(videoID, entryToken) {
      if (Number(videoID) === Number(this.video?.id)) {
        this.$emit('preview-session-stale', videoID);
        return;
      }
      try {
        const session = await GetPlaybackSession(videoID);
        if (this.isCurrentVideoRequest(videoID, entryToken)) this.nestedSession = session;
      } catch (err) {
        if (this.isCurrentVideoRequest(videoID, entryToken)) this.proxyError = `刷新预览会话失败：${err}`;
      }
    },
    async savePerson() { try { await UpdatePerson(this.currentEntry.id, this.personEdit.displayName, this.personEdit.originalName); await this.loadCurrentEntry(); } catch (err) { this.error = String(err); } },
    async setAvatarFromImage(image) {
      if (this.avatarSaving || this.currentEntry?.type !== 'person') return;
      const personID = Number(this.currentEntry.id);
      this.avatarSaving = true; this.avatarError = '';
      try {
        if (!image.path) throw new Error('图片路径不可用');
        await SetPersonAvatar(personID, image.path);
        if (this.isCurrentEntity('person', personID)) await this.loadCurrentEntry();
      } catch (err) {
        if (this.isCurrentEntity('person', personID)) this.avatarError = `设置头像失败：${err}`;
      } finally { this.avatarSaving = false; }
    },
    async replacePersonAvatar() { try { const path = await SelectPersonAvatar(); if (path) { await SetPersonAvatar(this.currentEntry.id, path); await this.loadCurrentEntry(); } } catch (err) { this.error = String(err); } },
    async removePersonAvatar() { try { await RemovePersonAvatar(this.currentEntry.id); await this.loadCurrentEntry(); } catch (err) { this.error = String(err); } },
    async saveCollection() { try { await UpdateCollection(this.currentEntry.id, this.collectionEdit.name, this.collectionEdit.description); await this.loadCurrentEntry(); } catch (err) { this.error = String(err); } },
    async replaceCollectionCover() { try { const path = await SelectCollectionCover(); if (path) { await SetCollectionCover(this.currentEntry.id, path); await this.loadCurrentEntry(); } } catch (err) { this.error = String(err); } },
    async removeCollectionCover() { try { await RemoveCollectionCover(this.currentEntry.id); await this.loadCurrentEntry(); } catch (err) { this.error = String(err); } },
    async deleteCollection() {
      // 作品集删除后无法恢复（D-UD-07 第 3 级「不可逆」）：要输入按钮上的文字才能删。
      const name = this.collectionDetail?.collection?.collection?.name || '';
      if (!await confirmAction({
        title: '删除作品集',
        message: `删除作品集${name ? `「${name}」` : ''}？其中的视频不会被删除。`,
        impact: '作品集的成员顺序、封面与简介删除后无法恢复。',
        confirmText: '删除作品集',
        level: 'irreversible'
      })) return;
      try { const id = this.currentEntry.id; await DeleteCollection(id); this.$emit('collection-deleted', id); if (this.canGoBack) await this.goBack(); else this.$emit('close'); }
      catch (err) { this.error = String(err); }
    },
    async dropCollectionMember(index) {
      if (this.draggedMemberIndex < 0) return;
      const previous = this.collectionDetail.videos;
      const moved = moveCollectionMember(previous, this.draggedMemberIndex, index); this.draggedMemberIndex = -1; this.collectionDetail.videos = moved;
      try { await ReorderCollectionVideos(this.currentEntry.id, moved.map(item => item.video.id)); }
      catch (err) { this.collectionDetail.videos = previous; this.error = String(err); }
    },
    // 起播参数：根条目用宿主算好的续播位置；嵌套条目用同一套续播判定（utils/watchState.js，PLAY-10）——
    // 已看片只有「标已看之后又看过」的断点才续播，落进片尾区间的断点从头播。
    playbackStartOptions() {
      return {
        entryID: this.currentEntry?.id,
        rootVideoID: this.video?.id,
        explicitStartTimeMs: this.readyBookmark ? this.readyBookmark.startMS : this.startTimeMs,
        rootResumePositionSeconds: this.resumePositionSeconds,
        nestedResumePositionSeconds: resumePosition(this.details?.video)
      };
    },
    formatBytes,
    formatDuration(seconds) { const value = Number(seconds); if (!value) return ''; const h = Math.floor(value / 3600); const m = Math.floor((value % 3600) / 60); const s = Math.floor(value % 60); return [h, m, s].filter((_, i) => i > 0 || h > 0).map(v => String(v).padStart(2, '0')).join(':'); },
    formatBitRate(value) { const bitrate = Number(value); return Number.isFinite(bitrate) && bitrate > 0 ? `${(bitrate / 1000000).toFixed(2)} Mbps` : '未知'; },
    formatFrameRate(avgFrameRate, realFrameRate) { return formatFrameRateValue(avgFrameRate, realFrameRate); },
    formatDateTime(value) { const date = value ? new Date(value) : null; return date && Number.isFinite(date.getTime()) ? date.toLocaleString() : '未知'; },
    formatNanosecondTime(value) { const nanoseconds = Number(value); if (!Number.isFinite(nanoseconds) || nanoseconds <= 0) return '未知'; return new Date(nanoseconds / 1000000).toLocaleString(); },
    streamTypeLabel(type) { return { video: '视频流', audio: '音轨', subtitle: '内封字幕' }[type] || type; }
  }
};
</script>

<style scoped>
.person-image-card__preview { display: block; width: 100%; min-width: 0; border: 0; padding: 0; background: transparent; cursor: zoom-in; }
/* 这一排动作按钮原本没有任何样式：靠行内空白撑横向间隙，换行后两行会贴死。 */
.detail-inline-actions {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}

/* 原型 A4：抽屉固定 520px 并排停靠，不再是圆角浮块；
   窗口窄于 1100 改为覆盖式，列表不再收窄（收窄到放不下反而更难用）。 */
.preview-drawer { position: fixed; top: 52px; right: 0; bottom: 0; width: 520px; border-left: 1px solid var(--hairline); border-radius: 0; background: var(--panel-bg); box-shadow: var(--shadow-drawer); display: flex; flex-direction: column; z-index: var(--z-drawer); overflow: hidden; }
@media (max-width: 1100px) { .preview-drawer { width: min(520px, 100vw); } }
.preview-drawer__header { display: flex; justify-content: space-between; align-items: center; gap: var(--space-4); height: 48px; padding: 0 var(--space-2) 0 var(--space-4); border-bottom: 1px solid var(--hairline); background: var(--panel-bg); }
.preview-drawer__heading { display: flex; align-items: center; gap: 10px; min-width: 0; }.preview-drawer__heading > div { min-width: 0; }
.preview-drawer__eyebrow { margin: 0 0 2px; font-size: var(--fs-caption); letter-spacing: .08em; color: var(--text-muted); }.preview-drawer__header h3 { font-size: var(--fs-body); font-weight: var(--fw-semibold); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.preview-drawer__close { flex: none; }
.preview-drawer__body { flex: 1; min-height: 0; overflow-y: auto; padding: 14px var(--space-4); display: grid; grid-auto-rows: max-content; align-content: start; gap: 14px; }
.preview-drawer__loading { display: grid; gap: var(--space-4); padding: var(--space-1) 0; }
.detail-section { padding: 14px; border: 1px solid var(--hairline); border-radius: var(--radius); background: var(--panel-bg); display: grid; gap: var(--space-3); }.detail-section--player { min-height: 220px; padding: 0; overflow: hidden; background: var(--player-bg); }
.detail-section > summary { color: var(--text-primary); font-size: var(--fs-body); font-weight: var(--fw-semibold); cursor: pointer; }
.detail-section__heading { display: flex; justify-content: space-between; gap: 10px; align-items: center; }.detail-section h4 { margin: 0; font-size: var(--fs-section); font-weight: var(--fw-semibold); }.detail-section__heading span,.detail-readonly-hint { font-size: var(--fs-caption); color: var(--text-muted); }
.detail-field { display: grid; gap: 6px; font-size: var(--fs-caption); color: var(--text-secondary); }.detail-field input,.detail-field select,.detail-field textarea,.detail-inline-form input,.detail-create-box input { width: 100%; border: 1px solid var(--border-color); border-radius: var(--radius-sm); padding: 9px 10px; background: var(--control-bg); color: var(--text-primary); font-size: var(--fs-secondary); }
.detail-field input:focus,.detail-field textarea:focus,.detail-inline-form input:focus,.detail-create-box input:focus { border-color: var(--accent-color); outline: none; box-shadow: 0 0 0 3px var(--accent-soft); }
.detail-rating-input { display: grid; grid-template-columns: minmax(0, 1fr) auto; align-items: center; gap: 9px; }.detail-rating-input > span { color: var(--text-muted); font-size: var(--fs-secondary); }.detail-field small { color: var(--text-muted); font-size: var(--fs-caption); font-weight: var(--fw-regular); }
.detail-secondary,.detail-empty { font-size: var(--fs-caption); color: var(--text-muted); word-break: break-all; }.detail-error-text { color: var(--danger-text); }
.entity-chip--pending { border-style: dashed; }.entity-chip--pending small { color: var(--text-muted); font-size: var(--fs-caption); }.detail-create-box__hint { color: var(--text-muted); font-size: var(--fs-caption); }
.entity-chip-list { display: flex; flex-wrap: wrap; gap: var(--space-2); }
.entity-chip { display: inline-flex; align-items: center; gap: 7px; height: 30px; border: 1px solid var(--border-color); border-radius: var(--radius-pill); padding: 0 6px 0 4px; background: var(--control-hover-bg); color: var(--text-primary); font-weight: var(--fw-regular); }
span.entity-chip { padding-left: 10px; }
.entity-chip img { width: 22px; height: 22px; border-radius: 50%; object-fit: cover; }
.entity-chip__remove { display: inline-flex; color: var(--text-muted); }
.entity-chip:hover .entity-chip__remove,.entity-chip__remove:hover { color: var(--danger-text); }
.entity-chip__remove.btn-icon { width: 22px; height: 22px; }
.detail-inline-form,.detail-action-row { display: flex; gap: var(--space-2); flex-wrap: wrap; }.detail-inline-form input { flex: 1; }
.detail-action-row--notice { align-items: center; color: var(--text-secondary); font-size: var(--fs-secondary); }
.candidate-list { display: grid; gap: 6px; }
.candidate-list__item { display: flex; justify-content: space-between; align-items: center; gap: 10px; height: auto; min-height: var(--h-unit); padding: var(--space-2) 10px; border: 1px solid var(--border-color); border-radius: var(--radius-sm); color: var(--text-primary); font-weight: var(--fw-regular); text-align: left; white-space: normal; }
.candidate-list small { color: var(--text-muted); font-size: var(--fs-caption); }
.detail-create-box { display: grid; gap: var(--space-2); }.detail-create-box summary { cursor: pointer; color: var(--accent-text); font-size: var(--fs-secondary); }.detail-create-box__fields { display: grid; gap: var(--space-2); justify-items: start; }.detail-create-box__fields input { width: 100%; }
.detail-chapters-box__fields,.detail-ask-box__fields { display: grid; gap: var(--space-2); margin-top: var(--space-2); }
.detail-more { justify-self: start; }
.related-video-editor { display: grid; gap: 9px; padding-bottom: var(--space-3); border-bottom: 1px solid var(--border-color); }.related-video-results,.related-video-list { display: grid; gap: var(--space-2); }
.related-video-directory-filter { display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: var(--space-2); }.related-video-directory-filter select { min-width: 0; }.related-video-directory-hint { margin: -3px 0 0; color: var(--text-muted); font-size: var(--fs-caption); }
.related-video-batch-actions { display: flex; justify-content: flex-end; align-items: center; gap: var(--space-2); }
.person-image-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(120px, 1fr)); align-items: start; gap: var(--space-2); }
.person-image-card { margin: 0; min-width: 0; display: grid; grid-template-columns: minmax(0, 1fr); gap: 6px; justify-items: stretch; padding: var(--space-2); border: 1px solid var(--hairline); border-radius: var(--radius); background: var(--control-hover-bg); }
.person-image-card img { width: 100%; height: auto; display: block; object-fit: contain; border-radius: var(--radius-sm); background: var(--thumb-bg); }
.person-image-card figcaption { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--text-muted); font-size: var(--fs-caption); }
.person-image-card__select { display: flex; align-items: center; gap: 6px; color: var(--text-secondary); font-size: var(--fs-caption); }
.person-image-card__size { color: var(--text-muted); font-size: var(--fs-caption); font-variant-numeric: tabular-nums; }
.selection-row { display: grid; grid-template-columns: auto 1fr auto; align-items: center; gap: var(--space-2); }.selection-row .btn-link { justify-self: start; text-align: left; }.selection-row small { color: var(--text-muted); font-size: var(--fs-caption); }
.technical-grid { display: grid; grid-template-columns: 90px 1fr; gap: 6px 10px; margin: 0; font-size: var(--fs-caption); }.technical-grid dt { color: var(--text-muted); }.technical-grid dd { margin: 0; word-break: break-word; }.technical-status { margin: 0; font-size: var(--fs-caption); }.technical-status--current { color: var(--success-color); }.technical-status--stale,.technical-status--error { color: var(--warning-strong); }
.proxy-block { display: grid; gap: 6px; margin-top: 10px; padding-top: 10px; border-top: 1px solid var(--border-color); }.proxy-block__status { margin: 0; color: var(--text-secondary); font-size: var(--fs-caption); }
/* 动作条（D-UD-13：开关与评分即存）。收藏 / 点赞 / 已看是开关按钮，按下态看 aria-pressed，三个同一种强调色
   （收藏不用红色：红色是危险操作的颜色），收藏后写「已收藏」，与整页详情一致；星级每颗分左右两半，各是一个按钮。 */
.drawer-action-bar { gap: 10px; }
.drawer-action-bar__buttons { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-2); }
.drawer-toggle[aria-pressed="true"] { border-color: var(--accent-border); background: var(--accent-soft); color: var(--accent-text); font-weight: var(--fw-semibold); }
.drawer-stars { display: flex; flex-wrap: wrap; align-items: center; gap: 2px; }
.drawer-star { position: relative; display: inline-block; width: 20px; height: 20px; flex: none; }
/* 字形占满 20px 的格子，左半格正好盖住半颗星。 */
.drawer-star::before,.drawer-star::after { content: '★'; position: absolute; inset: 0; font-size: var(--fs-title); line-height: 20px; text-align: left; pointer-events: none; }
.drawer-star::before { color: var(--border-strong); }
.drawer-star::after { width: 0; overflow: hidden; color: var(--accent-color); }
.drawer-star--half::after { width: 50%; }
.drawer-star--full::after { width: 100%; }
/* 半颗星的透明按钮：取 .btn-icon 的焦点框与禁用态，尺寸、底色由这里定（悬停不出底色，免得盖住星）。 */
.drawer-star__half.btn-icon { position: absolute; top: 0; bottom: 0; width: 50%; height: auto; z-index: 1; border: 0; border-radius: 0; padding: 0; background: transparent; cursor: pointer; }
.drawer-star__half.btn-icon:hover:not(:disabled) { background: transparent; }
.drawer-star__half--left { left: 0; }.drawer-star__half--right { right: 0; }
.drawer-star__half.btn-icon:disabled { cursor: progress; opacity: 1; }
.drawer-star__half:focus-visible { outline: 2px solid var(--accent-color); outline-offset: 1px; border-radius: 3px; }
.drawer-stars__value { margin: 0 6px 0 var(--space-2); color: var(--text-secondary); font-size: var(--fs-caption); font-variant-numeric: tabular-nums; }
.stream-card { display: grid; gap: var(--space-1); padding: 10px; border-radius: var(--radius-sm); background: var(--control-hover-bg); font-size: var(--fs-caption); }.stream-card span { color: var(--text-secondary); word-break: break-word; }
.entity-identity > img,.entity-avatar-placeholder { width: 96px; height: 96px; object-fit: cover; border-radius: var(--radius-lg); }.entity-avatar-placeholder { display: grid; place-items: center; background: var(--control-hover-bg); color: var(--text-muted); }
@media (max-width: 900px) { .preview-drawer { width: 100vw; right: 0; bottom: 0; top: 70px; min-width: 0; border-radius: var(--radius-lg) var(--radius-lg) 0 0; } }
</style>
