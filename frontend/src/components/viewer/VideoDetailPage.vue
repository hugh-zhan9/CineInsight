<template>
  <section class="page-content viewer-detail" data-test="viewer-detail">
    <!-- 观看侧整页详情（D-UI-05，详细设计「整页详情」）：详情展示与常用动作；复杂资料编辑在管理侧抽屉。
         注释放在根元素里面：放在外面开发模式会变成多根片段，宿主的 v-show 与 $el 都会失效。 -->
    <nav class="viewer-detail__nav">
      <button type="button" class="btn btn--secondary btn--sm" data-test="detail-back" @click="$emit('back')"><AppIcon name="chevron-left" /> 返回</button>
    </nav>

    <RecapBackdrop v-if="loading && !details" size="small" data-test="detail-loading">
      <div class="recap-hero__body"><p class="recap-hero__meta">正在读取视频详情…</p></div>
    </RecapBackdrop>
    <AppBanner v-else-if="error && !details" tone="danger" :title="error" data-test="detail-error">
      <template #actions>
        <button type="button" class="btn btn--secondary btn--sm" data-test="detail-retry" @click="load">重试</button>
        <button type="button" class="btn btn--secondary btn--sm" data-test="detail-go-library" @click="$emit('navigate', 'videos')">去片库</button>
      </template>
    </AppBanner>

    <template v-else-if="details">
      <!-- 背景区：背景图或画面帧轮播；「在应用内播放」时播放器就地展开在这里。 -->
      <RecapBackdrop :key="`detail-${video.id}`" :frames="backdrop.frames" :fallback="backdrop.fallback" data-test="detail-backdrop">
        <div :class="['viewer-detail__hero', { 'viewer-detail__hero--playing': playerOpen }]">
          <div v-if="playerOpen" class="viewer-detail__player" data-test="detail-player">
            <InlineVideoPlayer
              :ref="setPlayer"
              :video-id="Number(video.id)"
              :session="session"
              :start-time-ms="playerStart.startTimeMs"
              :resume-position-seconds="playerStart.resumePositionSeconds"
              :bookmark-range="bookmarkRange"
              :autoplay="!bookmarkSourceMismatch"
              :duration-seconds="Number(video.duration) || 0"
              @watch-progress="saveWatchProgress"
              @playback-started="$emit('playback-started', $event)"
              @preview-externally="previewExternally"
              @preview-session-stale="reloadSession(true)"
              @bookmark-range-end="bookmarkRangeFinished = true"
            >
              <template #ending="{ ending, replay, retire }"><PlaybackEndScreen :ending="ending" :replay="replay" :retire="retire" /></template>
            </InlineVideoPlayer>
            <!-- 播放代理的提示与失败（抽屉放在技术信息区块，这里跟在播放器下面）；外部预览模式下可以直接生成代理。 -->
            <!-- 书签解析之后原片变了：播放器不套用任何起播位置，也不自动开始；与抽屉同一句提示。 -->
            <p v-if="bookmarkSourceMismatch" class="viewer-detail__error" role="alert" data-test="detail-bookmark-changed">原片在打开预览前已改变，请重新核对时间位置，未套用旧位置。</p>
            <div v-if="notesProxyNotice || notesProxyError || canCreateProxy || bookmarkRangeFinished" class="viewer-detail__player-notes">
              <p v-if="notesProxyNotice" data-test="detail-proxy-notice">{{ notesProxyNotice }}</p>
              <p v-if="notesProxyError" class="viewer-detail__error" role="alert" data-test="detail-proxy-error">{{ notesProxyError }}</p>
              <button v-if="canCreateProxy" type="button" class="btn btn--secondary btn--sm" data-test="detail-proxy-create" :disabled="proxyBusy || proxyPending" @click="player.createPlaybackProxy()">{{ proxyCreateLabel }}</button>
              <span v-if="bookmarkRangeFinished" class="viewer-detail__range-end" data-test="detail-bookmark-range-end">
                已到书签区间末尾
                <button type="button" class="btn btn--secondary btn--sm" @click="continueBookmarkPlayback">继续整片</button>
              </span>
            </div>
          </div>
          <span v-else class="viewer-detail__poster">
            <img v-if="!posterFailed" :src="posterURL" alt="" data-test="detail-poster" @error="posterFailed = true" />
            <RecapIcon v-else name="plays" />
          </span>
          <!-- 大图区的文字层（D-UD-06 HeroHeader）：标题沿用 h2，原名写在 meta 行。 -->
          <HeroHeader class="recap-hero__body viewer-detail__body" :title="title" :meta="originalTitle" :heading-level="2" title-data-test="detail-title" meta-data-test="detail-original-title">
            <p v-if="facts.length" class="recap-hero__meta viewer-detail__facts">
              <span v-for="fact in facts" :key="fact.key" :data-test="`detail-fact-${fact.key}`">{{ fact.text }}</span>
            </p>
            <div class="viewer-detail__tags">
              <TagPill
                v-for="tag in tags"
                :key="tag.id"
                clickable
                class="viewer-detail__tag"
                :label="tag.name"
                :style="{ backgroundColor: tagColor(tag.color) }"
                :title="`在片库里看「${tag.name}」`"
                :data-test="`detail-tag-${tag.id}`"
                @click="$emit('open-tag', Number(tag.id))"
              />
              <DetailTagPicker :video-id="Number(video.id)" :tags="tags" @added="tagAdded" @created="$emit('reload-tags')" />
            </div>
            <!-- 动作：播放与抽屉「播放」同一调用（PlayVideo，记一次正式播放）；收藏、已看、评分点了即存。 -->
            <div class="recap-hero__actions" data-test="detail-actions">
              <button type="button" class="btn btn--primary" data-test="detail-play" :disabled="actionBusy === 'play'" @click="playExternally"><AppIcon name="play" /> {{ actionBusy === 'play' ? '启动中…' : '播放' }}</button>
              <button type="button" class="btn btn--secondary" data-test="detail-inline-play" @click="toggleInlinePlayer">{{ playerOpen ? '收起播放器' : '在应用内播放' }}</button>
              <QueueActionButton :video-ids="[Number(video.id)]" label="加入待播" size="md" />
              <button type="button" :class="['btn', 'btn--secondary', { 'viewer-detail__toggle--on': video.is_favorite }]" :aria-pressed="!!video.is_favorite" data-test="detail-favorite" :disabled="!!actionBusy" @click="toggleState('favorite')">{{ video.is_favorite ? '已收藏' : '收藏' }}</button>
              <button type="button" :class="['btn', 'btn--secondary', { 'viewer-detail__toggle--on': video.is_watched }]" :aria-pressed="!!video.is_watched" data-test="detail-watched" :disabled="!!actionBusy" @click="toggleState('watched')">{{ video.is_watched ? '已看过' : '标记已看' }}</button>
            </div>
            <RatingStars :value="rating" :disabled="ratingSaving" @rate="saveRating" />
            <div class="recap-hero__actions viewer-detail__more">
              <button type="button" class="btn btn--secondary btn--sm" data-test="detail-quote-card" :disabled="quoteCardLoading" @click="openQuoteCard">台词卡</button>
              <button type="button" class="btn btn--secondary btn--sm" data-test="detail-find-similar" @click="findSimilarScenes">找相似画面</button>
              <button type="button" class="btn btn--secondary btn--sm" data-test="detail-edit" @click="$emit('edit-in-manage', Number(video.id))">编辑资料</button>
              <button type="button" class="btn btn--danger btn--sm" data-test="detail-delete" :disabled="!!actionBusy" @click="requestDelete">从片库移除…</button>
              <!-- 管理入口定位当前文件，避免同名结果；详情也可直接添加标签与移除视频。 -->
              <button type="button" class="btn btn--secondary btn--sm" data-test="detail-manage" title="在片库管理中定位当前视频" @click="openInManageList">片库管理</button>
            </div>
            <p v-if="actionError" class="viewer-detail__error" role="alert" data-test="detail-action-error">{{ actionError }}</p>
          </HeroHeader>
        </div>
      </RecapBackdrop>
      <section v-if="description" class="recap-section" data-test="detail-description">
        <header class="recap-section__head"><h3><RecapIcon name="diary" /> 简介</h3></header>
        <p class="viewer-detail__description">{{ description }}</p>
      </section>

      <section v-if="people.length" class="recap-section" data-test="detail-people">
        <header class="recap-section__head"><h3><RecapIcon name="person" /> 演职人员</h3><small>{{ people.length }} 人</small></header>
        <div class="recap-people">
          <button v-for="item in people" :key="item.person.id" type="button" class="btn-plain recap-person" :data-test="`detail-person-${item.person.id}`" @click="openEntity('person', item.person.id, item.person.display_name)">
            <span class="recap-person__avatar"><img v-if="item.avatar_url" :src="item.avatar_url" alt="" loading="lazy" /><b v-else>{{ initial(item.person.display_name) }}</b></span>
            <strong>{{ item.person.display_name }}</strong><small>{{ item.active_video_count }} 部</small>
          </button>
        </div>
      </section>

      <VideoContentAnalysisPanel
        ref="contentAnalysisPanel"
        class="recap-section"
        :key="`analysis-${video.id}`"
        :video-id="Number(video.id)"
        layout="page"
        @seek="playChapter"
        @open-settings="$emit('open-settings', $event)"
        @generate-chapters="triggerVisualChapterFromAnalysis"
        @analysis-changed="handleAnalysisChanged"
        @tags-changed="handleInlineTagsChanged"
        @run-command="(id, label) => $emit('run-command', id, label)"
      />

      <ChapterPanel
        ref="chapterPanel"
        :key="`chapters-${video.id}`"
        :video-id="video.id"
        @seek="playChapter"
        @subtitle-tools="openChapterSubtitles"
        @settings="$emit('chapter-settings')"
        @analysis-settings="$emit('open-settings', 'ai-analysis')"
        @request-analysis="openAnalysisPrepare"
      />

      <VideoAskPanel
        ref="videoAskPanel"
        class="recap-section"
        :key="`ask-${video.id}`"
        :video-id="Number(video.id)"
        layout="page"
        @seek="playChapter"
        @open-settings="$emit('open-settings', $event)"
        @request-analysis="openAnalysisPrepare"
        @subtitle-tools="openChapterSubtitles"
        @bookmark-saved="bookmarkRefreshKey += 1"
      />

      <!-- 片段书签沿用 BookmarkPanel（标题、搜索与分页都在它里面）；「记下当前位置」只在应用内播放时可用。 -->
      <section class="recap-section" data-test="detail-bookmarks">
        <BookmarkPanel :key="`${video.id}-${bookmarkRefreshKey}`" :video="video" :session="playerOpen ? session : null" :current-position="currentPositionSeconds" @open-bookmark="openBookmark" @open-video="openBookmarkVideo" />
      </section>

      <!-- 推荐（2026-10-27）：同目录、同标签由 GetVideoRecommendations 算，同人物沿用 GetPersonDetail 的
           「同一批人物的其他作品」。三条按 同目录 → 同标签 → 同人物 排，后一条不再重复前一条已经给出的片。 -->
      <section v-if="recommendationVisible" class="recap-section" data-test="detail-recommendations">
        <header class="recap-section__head"><h3><RecapIcon name="spark" /> 推荐</h3><small>根据所在文件夹、标签与人物</small></header>
        <p v-for="message in recommendationErrors" :key="message" class="viewer-detail__error" role="alert" data-test="detail-recommendations-error">{{ message }}</p>
        <p v-if="recommendationLoading && !recommendationRails.length" class="recap-muted">正在读取…</p>
        <div v-for="rail in recommendationRails" :key="rail.key" class="viewer-detail__rail" :data-test="`detail-recommend-${rail.key}`">
          <header class="viewer-detail__rail-head">
            <h4>{{ rail.title }}</h4>
            <small>{{ rail.hint }}</small>
          </header>
          <MediaRail class="recap-strip">
            <RecapMediaCard
              v-for="item in rail.items"
              :key="item.video.id"
              class="recap-strip__item"
              :id="Number(item.video.id)"
              :title="videoTitle(item.video)"
              :subtitle="item.reason"
              data-test="detail-recommend-item"
              @open="openVideo(item.video.id)"
            />
          </MediaRail>
        </div>
      </section>
      <!-- 不在任何版本组里的片没有这一节；读取中也不先占一个空节。 -->
      <section v-if="versionBlock.error || versionMembers.length" class="recap-section" data-test="detail-versions">
        <header class="recap-section__head"><h3><RecapIcon name="videos" /> 版本</h3><small v-if="versionMembers.length">{{ versionMembers.length }} 个版本，第一个是主版本</small></header>
        <p v-if="versionBlock.error" class="viewer-detail__error" role="alert" data-test="detail-versions-error">{{ versionBlock.error }}</p>
        <div v-if="versionMembers.length" class="viewer-detail__rows">
          <article v-for="member in versionMembers" :key="member.video_id" class="recap-panel viewer-detail__row" :data-test="`detail-version-${member.video_id}`">
            <div class="viewer-detail__row-copy">
              <strong>{{ versionTitle(member) }}</strong>
              <small>{{ versionFacts(member) }}</small>
            </div>
            <span v-if="Number(member.video_id) === Number(video.id)" class="viewer-detail__current">当前</span>
            <template v-else>
              <button type="button" class="btn btn--secondary btn--sm" :data-test="`detail-version-compare-${member.video_id}`" @click="compareVersion(member.video_id)">对比画质</button>
              <button type="button" class="btn btn--secondary btn--sm" :data-test="`detail-version-open-${member.video_id}`" :disabled="member.is_stale" @click="openVideo(member.video_id)">打开</button>
            </template>
          </article>
        </div>
      </section>

      <section v-if="collectionItems.length" class="recap-section" data-test="detail-collections">
        <header class="recap-section__head"><h3><RecapIcon name="collection" /> 所属作品集</h3></header>
        <div class="viewer-detail__rows">
          <article v-for="item in collectionItems" :key="item.id" class="recap-panel viewer-detail__collection" :data-test="`detail-collection-${item.id}`">
            <div class="viewer-detail__row-copy">
              <button type="button" class="btn-link viewer-detail__link" :data-test="`detail-collection-open-${item.id}`" @click="openEntity('collection', item.id, item.name)">{{ item.name }}</button>
              <small v-if="item.state === 'loading'">正在读取…</small>
              <small v-else-if="item.state === 'error'" class="viewer-detail__error" role="alert">{{ item.error }}</small>
              <small v-else-if="item.position" :data-test="`detail-collection-position-${item.id}`">第 {{ item.position }} 部 · 共 {{ item.total }} 部{{ item.next ? '' : ' · 已是最后一部' }}</small>
              <small v-else>共 {{ item.total }} 部</small>
            </div>
            <RecapMediaCard
              v-if="item.next"
              :id="Number(item.next.id)"
              :title="videoTitle(item.next)"
              subtitle="下一部"
              :data-test="`detail-collection-next-${item.id}`"
              @open="openVideo(item.next.id)"
            />
          </article>
        </div>
      </section>

      <section v-if="record.length" class="recap-section" data-test="detail-history">
        <header class="recap-section__head"><h3><RecapIcon name="clock" /> 看过的记录</h3></header>
        <div class="viewer-detail__stats">
          <StatTile v-for="tile in record" :key="tile.key" :value="tile.value" :unit="tile.unit" :label="tile.label" :data-test="`detail-history-${tile.key}`">
            <template #icon><RecapIcon :name="tile.icon" /></template>
          </StatTile>
        </div>
      </section>
    </template>
    <QuoteCardDialog v-if="quoteCard" v-bind="quoteCard" @close="quoteCard = null" />
  </section>
</template>

<script>
import { GetVerifiedPreviewSession } from '../../../wailsjs/go/app/App';
import PlaybackEndScreen from '../player/PlaybackEndScreen.vue';
import MediaRail from '../ui/MediaRail.vue';
import DetailTagPicker from './DetailTagPicker.vue';
import { playVideoAfterProgress as PlayVideo, saveVideoWatchProgress as UpdateVideoWatchProgress, waitForVideoWatchProgress } from '../../utils/watchProgress.js';
// 观看侧整页详情（D-UI-05、D-UI-06、D-UI-08；详细设计「整页详情」）。
// 数据：GetVideoDetails 一次取齐（含 artwork.has_poster/has_fanart、人物、作品集、标签）；
//   推荐 = 同目录 / 同标签（GetVideoRecommendations）与同人物（本片人物在抽屉人物详情里的作品，GetPersonDetail）；
//   版本 = 片库页同一份 version_groups 汇总（SearchLibraryVideoPage 按本片路径精确筛选并打开合并版本）；
//   作品集的下一部 = GetCollectionDetail 的成员顺序；书签沿用 BookmarkPanel。各块各自加载、各自失败，没有内容的块不显示。
// 内嵌播放：InlineVideoPlayer 受控模式（会话归本页，BookmarkPanel 记位置也要它）；带 startAtMs 进来时自动在应用内起播。
// 返回、推荐、标签、人物与作品集都只发事件，页面切换与返回栈归 App（D-UI-07、D-UI-10）。
import {
  GetCollectionDetail, GetPersonDetail, GetPlaybackSession, GetSubtitleSegments, GetVideoDetails, GetVideoRecommendations,
  PreviewExternally, SearchLibraryVideoPage, SetVideoFavorite, SetVideoWatched, UpdateVideoRating, } from '../../../wailsjs/go/app/App';
import ChapterPanel from '../ChapterPanel.vue';
import VideoAskPanel from '../VideoAskPanel.vue';
import VideoContentAnalysisPanel from '../VideoContentAnalysisPanel.vue';
import BookmarkPanel from '../BookmarkPanel.vue';
import QueueActionButton from '../QueueActionButton.vue';
import QuoteCardDialog from '../QuoteCardDialog.vue';
import InlineVideoPlayer from '../player/InlineVideoPlayer.vue';
import RecapBackdrop from '../recap/RecapBackdrop.vue';
import RecapIcon from '../recap/RecapIcon.vue';
import RecapMediaCard from '../recap/RecapMediaCard.vue';
import AppBanner from '../ui/AppBanner.vue';
import AppIcon from '../ui/AppIcon.vue';
import HeroHeader from '../ui/HeroHeader.vue';
import StatTile from '../ui/StatTile.vue';
import TagPill from '../ui/TagPill.vue';
import RatingStars from './RatingStars.vue';
import { translateBackendError } from '../../utils/feedback.js';
import { subtitleCueAt } from '../../utils/quoteCard.js';
import { videoArtwork } from '../../utils/recap.js';
import { tagBackgroundColor } from '../../utils/tagColor.js';
import { openVersionCompare } from '../../utils/versionCompare.js';
import { versionMemberFacts, versionMemberTitle } from '../../utils/versionGroups.js';
import { resumePosition } from '../../utils/watchState.js';
import {
  COLLECTION_DETAIL_LIMIT, RELATED_PEOPLE_LIMIT, RELATED_PER_PERSON, collectionProgress, detailBackdrop, detailFacts, detailTitle,
  mergeRelatedVideos, playbackStaleChanges, ratingOf, sharedTagReason, stateChanges, viewingRecord
} from './videoDetail.js';

const STATE_TOGGLES = {
  favorite: { field: 'is_favorite', call: (id, value) => SetVideoFavorite(id, value), failure: '更新收藏状态失败' },
  watched: { field: 'is_watched', call: (id, value) => SetVideoWatched(id, value), failure: '更新观看状态失败' }
};
const WATCH_PROGRESS_ORIGINS = ['resume', 'start', 'jump'];
const emptyBlock = () => ({ loading: false, error: '', items: [] });

function errorText(err) {
  return translateBackendError(err?.message || err);
}

export default {
  name: 'VideoDetailPage',
  components: { PlaybackEndScreen, DetailTagPicker, MediaRail,
    AppBanner, AppIcon, BookmarkPanel, ChapterPanel, HeroHeader, InlineVideoPlayer, QueueActionButton, QuoteCardDialog, RatingStars, RecapBackdrop, RecapIcon,
    RecapMediaCard, StatTile, TagPill, VideoAskPanel, VideoContentAnalysisPanel
  },
  props: {
    expectedSourceVersion: { type: String, default: '' },
    // 要展示的视频 ID 与可选的起播位置（毫秒，场景检索进来时有）。
    videoId: { type: Number, default: 0 },
    startAtMs: { type: Number, default: null },
    // 从书签定位进来（观看笔记）：{ start_ms, end_ms, source_token }。在应用内从书签起点播、播到区间末尾暂停；
    // source_token 与当前预览会话的源版本不一致时不套用位置（与抽屉的书签入口同一套）。优先于 startAtMs。
    bookmark: { type: Object, default: null }
  },
  // back：返回来源页；open-video(id)：相关推荐、下一部、其他版本，宿主压栈后换成那一部；
  // navigate(pageKey)：去别的页面；edit-in-manage(id)：去片库管理并在抽屉里打开这部片；
  // manage-in-library({ id, keyword, path })：去片库管理，按 ID 定位当前文件；名称与路径只用于显示；
  // open-tag(tagId)：去视频页按这个标签筛选；open-entity({ type: person|collection, id, name })：去人物 / 作品集页
  // （与回顾页同一载荷）；find-similar({ videoID, atMS, title })：去场景检索找相似画面（与抽屉的 find-similar-scenes 同一载荷）；
  // ready：每次挂载只发一次——主详情读到并渲染之后（读取失败、没有视频 ID 也发），宿主据此还原滚动等；
  // video-state-changed({ id, changes })：收藏、已看、评分、进度保存成功，或「播放」失败并标了失效之后，
  // changes 是变了的字段（videoDetail.js 的 STATE_CHANGE_FIELDS / playbackStaleChanges），宿主拿去更新片库行。
  emits: ['chapter-settings', 'open-settings', 'subtitle-tools', 'delete-video', 'reload-tags', 'back', 'open-video', 'navigate', 'edit-in-manage', 'manage-in-library', 'open-tag', 'open-entity', 'find-similar', 'ready', 'video-state-changed', 'playback-started', 'run-command'],
  data() {
    return {
      loading: false, error: '', details: null, posterFailed: false, bookmarkRefreshKey: 0,
      // relatedBlock 是同人物那一条（沿用 GetPersonDetail）；recommendBlock 是同目录 / 同标签（GetVideoRecommendations）。
      relatedBlock: emptyBlock(), recommendBlock: { loading: false, error: '', directory: [], tags: [] },
      versionBlock: { loading: false, error: '', group: null }, collectionStates: {},
      // 内嵌播放：会话归本页（受控）；playerStart 在每次展开时定下来，播放中不再变。
      playerOpen: false, session: null, player: null,
      playerStart: { startTimeMs: null, resumePositionSeconds: 0 },
      bookmarkRange: null, bookmarkRangeFinished: false,
      actionBusy: '', actionError: '', ratingSaving: false,
      quoteCard: null, quoteCardLoading: false
    };
  },
  computed: {
    video() { return this.details?.video || null; },
    title() { return detailTitle(this.details); },
    // 「片库管理」带过去的搜索条件：文件名（`videos.name`，唯一）。用显示标题会在「合并版本」下命中同组的
    // 另一版（组代表取顺序最靠前的匹配成员），而加标签 / 删除是按行上那一部算的；没名字时退回本页片名。
    manageKeyword() { return String(this.video?.name || this.details?.effective_title || '').trim(); },
    originalTitle() {
      const original = String(this.video?.original_title || '').trim();
      return original && original !== this.title ? original : '';
    },
    description() { return String(this.video?.description || '').trim(); },
    backdrop() { return detailBackdrop(this.details); },
    // 海报找不到时服务端回落缩略图（D-UI-12），所以总是请求海报。
    posterURL() { return videoArtwork(Number(this.video?.id || 0), 'poster'); },
    versionMembers() { return this.versionBlock.group?.members || []; },
    facts() { return detailFacts(this.video, this.versionMembers.length); },
    tags() { return (this.video?.tags || []).filter(tag => tag?.id); },
    rating() { return ratingOf(this.video); },
    people() { return this.details?.people || []; },
    record() { return viewingRecord(this.video); },
    // 推荐区块：三条按 同目录 → 同标签 → 同人物 排，后面的条不再重复前面已经给出的片（后端已让同标签不重复同目录；
    // 同人物这一条在读回后按这两条与本片版本组再筛一次）。
    recommendationRails() {
      const directory = (this.recommendBlock.directory || []).map(item => ({ video: item.video, reason: '' }));
      const tags = (this.recommendBlock.tags || []).map(item => ({ video: item.video, reason: sharedTagReason(item.shared_tags) }));
      const shown = new Set([Number(this.video?.id || 0)]);
      for (const item of directory) shown.add(Number(item.video?.id || 0));
      for (const item of tags) shown.add(Number(item.video?.id || 0));
      for (const member of this.versionMembers) shown.add(Number(member.video_id || 0));
      const people = (this.relatedBlock.items || []).filter(item => !shown.has(Number(item.video?.id || 0)));
      return [
        { key: 'directory', title: '同目录', hint: '这个文件夹里的其他片', items: directory },
        { key: 'tags', title: '同标签', hint: '共享标签的片', items: tags },
        { key: 'people', title: '同人物', hint: '同一批人物的其他作品', items: people }
      ].filter(rail => rail.items.length);
    },
    recommendationErrors() { return [this.recommendBlock.error, this.relatedBlock.error].filter(Boolean); },
    recommendationLoading() { return this.recommendBlock.loading || this.relatedBlock.loading; },
    recommendationVisible() {
      return Boolean(this.recommendationLoading || this.recommendationRails.length || this.recommendationErrors.length);
    },
    collectionItems() {
      return (this.details?.collections || []).map(item => {
        const id = Number(item.collection?.id);
        const state = this.collectionStates[id] || {};
        return {
          id, name: item.collection?.name || '未命名作品集',
          state: state.state || 'ready', error: state.error || '',
          total: state.total ?? Number(item.active_video_count || 0), position: state.position || 0, next: state.next || null
        };
      });
    },
    // 播放代理的状态归播放器（D-UI-11），这里只转发来显示；播放器挂上之前给出与它初始状态相同的值。
    proxyBusy() { return !!this.player?.proxyBusy; },
    proxyPending() { return !!this.player?.proxyPending; },
    proxyError() { return this.player?.proxyError || ''; },
    proxyNotice() { return this.player?.proxyNotice || ''; },
    proxyCreateLabel() { return this.player?.proxyCreateLabel ?? '生成播放代理'; },
    // 播放器框里已经在显示代理状态（等自动代理、内嵌报错，2026-10-13）时，框下不再重复同一句。
    notesProxyNotice() { return this.player?.showsProxyState ? '' : this.proxyNotice; },
    notesProxyError() { return this.player?.showsProxyState ? '' : this.proxyError; },
    // 外部预览模式（容器内嵌不了）下给出「生成播放代理」；内嵌报错时播放器自己的报错框里已经有这个按钮。
    canCreateProxy() { return Boolean(this.player) && ['external-preview','native-unavailable'].includes(this.session?.mode); },
    // 与抽屉的 bookmarkSourceMismatch 同一判断：书签带的源版本与本片当前会话的不一致。
    bookmarkSourceMismatch() {
      const range = this.bookmarkRange;
      return Boolean(range && this.session && Number(this.session.video_id) === Number(range.videoID) && this.session.source_version !== range.sourceToken);
    }
  },
  watch: {
    videoId() { this.scrollToTop(); this.load(); },
    // 同一部片又带着新的起播位置进来（再次从场景检索命中）：在应用内从新位置起播。
    startAtMs(value) {
      if (value !== null && value !== undefined && this.details && Number(this.video?.id) === Number(this.videoId)) this.openPlayer({ startTimeMs: value });
    },
    bookmark(value) {
      if (value && this.details && Number(this.video?.id) === Number(this.videoId)) this.playBookmark(value);
    }
  },
  mounted() {
    this.scrollToTop();
    this.load();
  },
  beforeUnmount() {
    this._disposed = true;
    this.closePlayer();
    this._loadToken = (this._loadToken || 0) + 1;
  },
  methods: {
    tagColor: tagBackgroundColor,
    versionFacts: versionMemberFacts,
    videoTitle(video) { return String(video?.display_title || video?.name || '未命名视频'); },
    versionTitle(member) {
      const label = String(member?.label || '').trim();
      const title = versionMemberTitle(member);
      return label ? `${label} · ${title}` : title;
    },
    initial(name) { return String(name || '?').trim().slice(0, 1) || '?'; },
    isCurrentLoad(token) { return token === this._loadToken; },
    // 换一部片时回到顶部；来源页的滚动位置由 App 记、App 还原（D-UI-10）。滚动容器是顶栏下方唯一的 .main-view。
    scrollToTop() {
      const owner = this.$el?.closest?.('.main-view');
      if (owner) owner.scrollTop = 0;
    },
    // ===== 取数 =====
    // 详情一次取齐；其余各块拿到详情后并行取，晚到的旧响应（已经换了片）丢掉。
    async load() {
      const id = Number(this.videoId);
      const token = (this._loadToken = (this._loadToken || 0) + 1);
      this.closePlayer();
      Object.assign(this, {
        details: null, error: '', posterFailed: false, actionBusy: '', actionError: '', ratingSaving: false, quoteCard: null,
        relatedBlock: emptyBlock(), recommendBlock: { loading: false, error: '', directory: [], tags: [] },
        versionBlock: { loading: false, error: '', group: null }, collectionStates: {}
      });
      if (!id) { this.loading = false; this.emitReady(token); return; }
      this.loading = true;
      let details = null;
      try {
        details = await GetVideoDetails(id);
      } catch (err) {
        if (this.isCurrentLoad(token)) { this.loading = false; this.error = `读取视频详情失败：${errorText(err)}`; this.emitReady(token); }
        return;
      }
      if (!this.isCurrentLoad(token)) return;
      this.loading = false;
      this.details = details;
      this.loadRecommendations(details, token);
      this.loadRelated(details, token);
      this.loadVersions(details, token);
      this.loadCollections(details, token);
      // 书签定位、场景检索带着时刻进来：直接在应用内从那一刻起播（书签还要播到区间末尾暂停）。
      if (this.bookmark) this.playBookmark(this.bookmark);
      else if (this.startAtMs !== null && this.startAtMs !== undefined) this.openPlayer({ startTimeMs: this.startAtMs });
      this.emitReady(token);
    },
    async refreshExternalState() {
      const id = Number(this.videoId || 0);
      if (!id || !this.details || this._disposed) return;
      const seq = (this._externalRefreshSeq = (this._externalRefreshSeq || 0) + 1);
      try {
        const fresh = await GetVideoDetails(id);
        if (fresh?.video && Number(this.videoId) === id && !this._disposed && seq === this._externalRefreshSeq) {
          this.details = fresh;
        }
      } catch {
        // A background refresh failure should leave the current viewer untouched.
      }
    },
    handleInlineTagsChanged() {
      this.refreshExternalState();
      this.$emit('reload-tags');
    },
    // ready 每次挂载只发一次，等这一轮渲染完（宿主拿到的是已经有内容的页面）；被更新的读取取代时不发。
    emitReady(token) {
      if (this._readyEmitted) return;
      this.$nextTick(() => {
        if (this._readyEmitted || !this.isCurrentLoad(token)) return;
        this._readyEmitted = true;
        this.$emit('ready');
      });
    },
    // 同目录 / 同标签（后端算好，两组的候选已排除本片与版本组成员）；同人物一条在 loadRelated 里取。
    async loadRecommendations(details, token) {
      const videoID = Number(details.video?.id || 0);
      if (!videoID) return;
      const sequence = this._recommendSeq = (this._recommendSeq || 0) + 1;
      this.recommendBlock = { loading: true, error: '', directory: [], tags: [] };
      try {
        const result = await GetVideoRecommendations(videoID);
        if (!this.isCurrentLoad(token) || sequence !== this._recommendSeq) return;
        this.recommendBlock = {
          loading: false, error: '',
          directory: result?.directory || [], tags: result?.tags || []
        };
      } catch (err) {
        if (this.isCurrentLoad(token) && sequence === this._recommendSeq) this.recommendBlock = { loading: false, error: `读取推荐失败：${errorText(err)}`, directory: [], tags: [] };
      }
    },
    async loadRelated(details, token) {
      const people = (details.people || []).slice(0, RELATED_PEOPLE_LIMIT);
      if (!people.length) return;
      this.relatedBlock = { loading: true, error: '', items: [] };
      const results = await Promise.allSettled(people.map(item => GetPersonDetail(Number(item.person.id), 0, RELATED_PER_PERSON)));
      if (!this.isCurrentLoad(token)) return;
      const groups = results.map((result, index) => (result.status === 'fulfilled'
        ? { name: people[index].person.display_name, videos: result.value?.videos || [] } : null)).filter(Boolean);
      const failed = results.find(result => result.status === 'rejected');
      this.relatedBlock = {
        loading: false,
        error: failed ? `读取同人物推荐失败：${errorText(failed.reason)}` : '',
        items: mergeRelatedVideos(groups, details.video.id)
      };
    },
    // 版本组汇总与片库页同一份（version_groups）：按本片路径精确筛选（path_prefix 等于文件路径只命中它自己）
    // 并打开合并版本，本片就是这一页唯一的代表，汇总里带全部活跃成员。不在组里时没有这一节。
    async loadVersions(details, token) {
      const path = String(details.video.path || '');
      if (!path) return;
      this.versionBlock = { loading: true, error: '', group: null };
      try {
        const page = await SearchLibraryVideoPage({ filter: { path_prefix: path, collapse_versions: true }, limit: 1 });
        if (!this.isCurrentLoad(token)) return;
        const group = page?.version_groups?.[String(details.video.id)] || null;
        this.versionBlock = { loading: false, error: '', group: Number(group?.member_count) >= 2 ? group : null };
      } catch (err) {
        if (this.isCurrentLoad(token)) this.versionBlock = { loading: false, error: `读取版本失败：${errorText(err)}`, group: null };
      }
    },
    // 所属作品集：名字来自详情，第几部与下一部来自各自的成员顺序（只读前几个作品集）。
    loadCollections(details, token) {
      const ids = (details.collections || []).map(item => Number(item.collection?.id)).filter(Boolean).slice(0, COLLECTION_DETAIL_LIMIT);
      this.collectionStates = Object.fromEntries(ids.map(id => [id, { state: 'loading' }]));
      return Promise.all(ids.map(async id => {
        let patch;
        try {
          patch = { state: 'ready', ...collectionProgress(await GetCollectionDetail(id), details.video.id) };
        } catch (err) {
          patch = { state: 'error', error: `读取作品集失败：${errorText(err)}` };
        }
        if (this.isCurrentLoad(token)) this.collectionStates = { ...this.collectionStates, [id]: patch };
      }));
    },
    // ===== 内嵌播放（InlineVideoPlayer，D-UI-11）=====
    setPlayer(player) { this.player = player; },
    // 展开播放器：普通播放等保存完成后重读断点；指定时刻沿用字幕/书签入口。
    async openPlayer({ startTimeMs = null, bookmarkRange = null } = {}) {
      if (!this.video) return;
      this.playerStart = {
        startTimeMs: startTimeMs === null || startTimeMs === undefined ? null : Number(startTimeMs),
        resumePositionSeconds: resumePosition(this.video)
      };
      this.bookmarkRange = bookmarkRange;
      this.bookmarkRangeFinished = false;
      if (this.playerOpen) return;
      this.playerOpen = true;
      const request = this._playerRequest = (this._playerRequest || 0) + 1;
      const videoID = Number(this.video.id);
      // 普通续播以此刻的库内进度为准：外部播放可能已更新断点，上一轮关闭也可能还在保存。
      if (startTimeMs == null && !bookmarkRange) {
        try {
          await waitForVideoWatchProgress(videoID);
          if (request !== this._playerRequest) return;
          const latest = await GetVideoDetails(videoID);
          if (request !== this._playerRequest) return;
          if (!latest?.video) throw new Error('视频已不在片库中');
          this.mergeVideo(videoID, stateChanges('progress', latest.video));
          this.playerStart = { startTimeMs: null, resumePositionSeconds: resumePosition(latest.video) };
        } catch (err) {
          if (request === this._playerRequest) {
            this.closePlayer();
            this.actionError = `读取最新观看进度失败：${errorText(err)}`;
          }
          return;
        }
      }
      if (request === this._playerRequest) this.reloadSession(false);
    },
    closePlayer() {
      this.player?.pauseAndReportProgress();
      this._playerRequest = (this._playerRequest || 0) + 1;
      this._sessionToken = (this._sessionToken || 0) + 1;
      this.playerOpen = false; this.session = null; this.player = null;
      this.bookmarkRange = null; this.bookmarkRangeFinished = false;
    },
    toggleInlinePlayer() {
      if (this.playerOpen) this.closePlayer();
      else this.openPlayer();
    },
    // 会话归本页：第一次取不到时给出与播放器自取时同样的失败说明；代理增删后的重取失败保留原会话，只提示。
    async reloadSession(refresh) {
      const videoID = Number(this.video?.id || 0);
      const token = (this._sessionToken = (this._sessionToken || 0) + 1);
      if (!videoID) return;
      if (!refresh) this.session = null;
      try {
        const session = await (this.expectedSourceVersion ? GetVerifiedPreviewSession(videoID, this.expectedSourceVersion) : GetPlaybackSession(videoID));
        if (token === this._sessionToken) this.session = session;
      } catch (err) {
        if (token !== this._sessionToken) return;
        if (refresh) this.actionError = '刷新预览会话失败，请稍后重试。';
        else this.session = { video_id: videoID, mode: 'unsupported', reason_code: 'preview_failed', reason_message: '准备预览失败，请稍后重试。' };
      }
    },
    // 进度上报（D-PC42 的 5 参契约）：时长只在播放器读得到时带上，origin 用播放器给的起播来源。按顺序串行写。
    saveWatchProgress(progress) {
      const videoID = Number(progress?.videoID || 0);
      if (!videoID) return;
      const origin = WATCH_PROGRESS_ORIGINS.includes(progress?.origin) ? progress.origin : 'resume';
      const reported = Number(progress?.durationSeconds);
      const duration = Number.isFinite(reported) && reported > 0 ? reported : 0;
      const pending = UpdateVideoWatchProgress(videoID, Number(progress?.positionSeconds || 0), duration, !!progress?.completed, origin);
      const save = async () => {
        const updated = await pending;
        this.mergeVideo(videoID, updated);
        if (updated) this.emitStateChange(videoID, stateChanges('progress', updated));
      };
      this._progressChain = (this._progressChain || Promise.resolve()).then(save)
        .catch(err => { this.actionError = `保存观看进度失败：${errorText(err)}`; return false; });
      return this._progressChain;
    },
    async previewExternally() {
      const videoID = Number(this.video?.id || 0);
      if (!videoID) return;
      try { await PreviewExternally(videoID); } catch (err) { this.actionError = `外部预览失败：${errorText(err)}`; }
    },
    // 书签「定位 / 核对原片」：在应用内从书签起点播，播到区间末尾暂停（D-UI-11 的书签区间）。
    playChapter(result) { if(Number(result?.video_id)!==Number(this.video?.id)||!result.source_version)return;this.playBookmark({start_ms:result.start_ms,end_ms:null,source_token:result.source_version}); },
    openChapterSubtitles(id) { this.$emit('subtitle-tools',{videoID:id,kind:'edit'}); },
    openAnalysisPrepare() { this.$refs.contentAnalysisPanel?.openPrepareDialog?.(); },
    triggerVisualChapterFromAnalysis() { this.$refs.chapterPanel?.prepareVisualFromAnalysis?.(); },
    handleAnalysisChanged() { this.$refs.videoAskPanel?.loadPrepare?.(); },
    openBookmark(result) {
      if (result?.status !== 'ready' || Number(result.video?.id) !== Number(this.video?.id)) return;
      this.playBookmark({ ...result.bookmark, source_token: result.source_token });
    },
    // bookmark：{ start_ms, end_ms, source_token }。区间与抽屉的书签入口同一形状（VideoListPage.openBookmark），
    // 每次都是新的 requestID，同一条书签再点一次也会重新定位。
    playBookmark(bookmark) {
      const videoID = Number(this.video?.id || 0);
      if (!videoID || !bookmark) return;
      this._bookmarkSeq = (this._bookmarkSeq || 0) + 1;
      const range = { videoID, startMS: Number(bookmark.start_ms) || 0, endMS: bookmark.end_ms ?? null, sourceToken: bookmark.source_token, requestID: `detail:${this._bookmarkSeq}` };
      this.openPlayer({ startTimeMs: range.startMS, bookmarkRange: range });
    },
    // 书签编辑里「打开当前原片核对」：是这一部就重开内嵌播放（重取会话），别的片交给宿主。
    openBookmarkVideo(video) {
      const id = Number(video?.id || 0);
      if (!id) return;
      if (id !== Number(this.video?.id)) { this.openVideo(id); return; }
      this.closePlayer();
      this.openPlayer();
    },
    continueBookmarkPlayback() {
      this.bookmarkRangeFinished = false;
      Promise.resolve(this.player?.play()).catch(err => { this.actionError = `继续播放失败：${errorText(err)}`; });
    },
    // 当前位置（秒）：播放器开着读播放器，否则用进来时指定的时刻或续播断点（抽屉里播放器定位后的同一个位置）。
    currentPositionSeconds() {
      if (this.playerOpen && this.player) return Number(this.player.currentTime() || 0);
      if (this.startAtMs !== null && this.startAtMs !== undefined) return Number(this.startAtMs) / 1000;
      return resumePosition(this.video);
    },
    // 已经写进库里的变化，不论页面是否已换到别的片都告诉宿主（片库行要跟着变）。
    emitStateChange(videoID, changes) {
      if (Number(videoID) && changes && Object.keys(changes).length) this.$emit('video-state-changed', { id: Number(videoID), changes });
    },
    // 动作接口回来的整条视频写回详情；状态接口不带标签时沿用已有的，别用 null 盖掉。
    mergeVideo(videoID, updated) {
      if (!updated || !this.details || Number(this.video?.id) !== Number(videoID)) return;
      const video = { ...this.details.video, ...updated };
      if (!Array.isArray(updated.tags)) video.tags = this.details.video.tags;
      this.details = { ...this.details, video };
    },
    tagAdded({ videoId, tag }) {
      if (Number(this.video?.id) === Number(videoId) && !this.tags.some(item => Number(item.id) === Number(tag.id))) {
        this.mergeVideo(videoId, { tags: [...this.tags, tag] });
        this.emitStateChange(videoId, { tags: this.tags });
        this.loadRecommendations(this.details, this._loadToken);
      }
      this.$emit('reload-tags');
    },
    requestDelete() {
      this.player?.pauseAndReportProgress();
      this.$emit('delete-video', { ...this.video });
    },
    // ===== 动作 =====
    // 播放走正式播放（PlayVideo），与抽屉动作条「播放」同一调用；失败原因就地显示（后端文案不含路径）。
    async playExternally() {
      const videoID = Number(this.video?.id || 0);
      if (!videoID || this.actionBusy) return;
      const token = this._loadToken;
      this.actionBusy = 'play'; this.actionError = '';
      try {
        this.player?.pauseAndReportProgress();
        try { await waitForVideoWatchProgress(videoID); } catch (err) {
          this.actionError = `保存观看进度失败：${errorText(err)}`;
          return;
        }
        if (!this.isCurrentLoad(token)) return;
        const result = await PlayVideo(videoID);
        if (result?.dispatch_succeeded) this.$emit('playback-started', videoID);
        // 播放失败并已标失效：片库行改成失效态（与片库页 markPlaybackFailureStale 同一口径）。
        const stale = playbackStaleChanges(result);
        if (stale) this.emitStateChange(videoID, stale);
        if (!this.isCurrentLoad(token)) return;
        if (stale) this.mergeVideo(videoID, stale);
        if (result && result.dispatch_succeeded === false) this.actionError = result.user_message || '播放失败';
        else this.mergeVideo(videoID, result?.video);
      } catch (err) {
        if (this.isCurrentLoad(token)) this.actionError = `播放失败：${errorText(err)}`;
      } finally {
        if (this.actionBusy === 'play') this.actionBusy = '';
      }
    },
    async toggleState(kind) {
      const toggle = STATE_TOGGLES[kind];
      const videoID = Number(this.video?.id || 0);
      if (!toggle || !videoID || this.actionBusy) return;
      const token = this._loadToken;
      const next = !this.video[toggle.field];
      this.actionBusy = kind; this.actionError = '';
      try {
        const updated = (await toggle.call(videoID, next)) || { [toggle.field]: next };
        if (this.isCurrentLoad(token)) this.mergeVideo(videoID, updated);
        this.emitStateChange(videoID, stateChanges(kind, updated));
      } catch (err) {
        if (this.isCurrentLoad(token)) this.actionError = `${toggle.failure}：${errorText(err)}`;
      } finally {
        if (this.actionBusy === kind) this.actionBusy = '';
      }
    },
    // 评分点一下即保存（UpdateVideoRating），null 表示清除；与抽屉的星级同一条路。
    async saveRating(value) {
      const videoID = Number(this.video?.id || 0);
      if (!videoID || this.ratingSaving || value === this.rating) return;
      const token = this._loadToken;
      this.ratingSaving = true; this.actionError = '';
      try {
        const updated = await UpdateVideoRating(videoID, value);
        const changes = { personal_rating: updated?.personal_rating ?? null };
        if (this.isCurrentLoad(token)) this.mergeVideo(videoID, changes);
        this.emitStateChange(videoID, changes);
      } catch (err) {
        if (this.isCurrentLoad(token)) this.actionError = `保存评分失败：${errorText(err)}`;
      } finally {
        if (this.isCurrentLoad(token)) this.ratingSaving = false;
      }
    },
    // 台词卡：当前位置的画面 + 同名 .srt 里这一刻的字幕（与抽屉同一入口）；读不到字幕照样打开，台词留空。
    async openQuoteCard() {
      const videoID = Number(this.video?.id || 0);
      if (!videoID || this.quoteCardLoading) return;
      const atMS = Math.round(this.currentPositionSeconds() * 1000);
      let quote = '';
      this.quoteCardLoading = true;
      try {
        quote = subtitleCueAt(await GetSubtitleSegments(videoID), atMS);
      } catch (_err) {
        quote = '';
      } finally {
        this.quoteCardLoading = false;
      }
      if (Number(this.video?.id) !== videoID) return;
      this.quoteCard = { videoID, atMS, quote, title: this.title };
    },
    findSimilarScenes() {
      const videoID = Number(this.video?.id || 0);
      if (!videoID) return;
      this.$emit('find-similar', { videoID, atMS: Math.round(this.currentPositionSeconds() * 1000), title: this.title });
    },
    // 「对比画质」：本片在左、所选版本在右，交给全局的版本对比播放器。
    compareVersion(videoID) { return openVersionCompare(Number(this.video?.id), Number(videoID)); },
    openVideo(id) {
      const videoID = Number(id || 0);
      if (videoID && videoID !== Number(this.video?.id)) this.$emit('open-video', videoID);
    },
    // 「片库管理」：把这部片的文件名交给宿主，由它切页并让片库页按这个名字搜出来（见 App.openVideoInManageList）。
    openInManageList() {
      const videoID = Number(this.video?.id || 0);
      if (!videoID) return;
      this.$emit('manage-in-library', { id: videoID, keyword: this.manageKeyword, path: this.video.path || '' });
    },
    openEntity(type, id, name) {
      if (Number(id)) this.$emit('open-entity', { type, id: Number(id), name: name || '' });
    }
  }
};
</script>

<style scoped>
.viewer-detail {
  display: grid;
  gap: var(--space-6);
  align-content: start;
  padding-bottom: var(--space-7);
}
.viewer-detail__nav { display: flex; align-items: center; gap: 12px; }
.viewer-detail__error { margin: 0; color: var(--danger-text); font-size: var(--fs-secondary); }
.viewer-detail__hero { display: grid; grid-template-columns: minmax(150px, 220px) minmax(0, 1fr); gap: 8px 32px; align-items: end; padding: 36px 0 0 44px; }
.viewer-detail__hero--playing { grid-template-columns: minmax(0, 1fr); padding: 24px 24px 0; }
.viewer-detail__poster {
  display: grid;
  place-items: center;
  align-self: end;
  aspect-ratio: 2 / 3;
  margin-bottom: 36px;
  overflow: hidden;
  border-radius: var(--radius-lg);
  background: var(--player-bg);
  color: var(--recap-hero-muted);
  font-size: var(--fs-display);
  box-shadow: inset 0 0 0 1px var(--cinema-card-ring), var(--cinema-hero-glow);
}
.viewer-detail__poster img { width: 100%; height: 100%; object-fit: cover; }
.viewer-detail__body { padding-left: 0; }
.viewer-detail__hero--playing .viewer-detail__body { padding: 8px 16px 28px; max-width: none; }
.viewer-detail__player { display: grid; gap: 10px; width: 100%; max-width: 1100px; justify-self: center; }
/* 播放器的占位与报错框原本放在浅色抽屉里：落在深色背景区上时给它一层面板底色，两种主题下都看得清。 */
.viewer-detail__player :deep(.preview-drawer__placeholder) { border-color: var(--hairline); background: var(--panel-bg); color: var(--text-secondary); }
.viewer-detail__player-notes { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 12px; color: var(--recap-hero-muted); font-size: var(--fs-secondary); }
.viewer-detail__player-notes p { margin: 0; }
.viewer-detail__range-end { display: inline-flex; align-items: center; gap: 8px; }
.viewer-detail__facts { display: flex; flex-wrap: wrap; gap: 4px 14px; font-variant-numeric: tabular-nums; }
.viewer-detail__tags { display: flex; flex-wrap: wrap; gap: 6px; }
/* 标签是 TagPill，落在大图压暗层上：两主题都用白字与压暗层上的描边（与回顾页大图里的芯片同一套 --recap-hero-*），
   有颜色的标签再叠一层它自己的半透明底色（:style）。 */
.viewer-detail__tags .viewer-detail__tag { border-color: var(--recap-hero-chip-border); background-color: var(--recap-hero-chip); color: var(--recap-hero-fg); }
.viewer-detail__tags .viewer-detail__tag:hover { border-color: var(--recap-hero-muted); background-color: color-mix(in srgb, var(--recap-hero-fg) 24%, transparent); color: var(--recap-hero-fg); }
.viewer-detail__toggle--on { border-color: var(--accent-color); color: var(--accent-text); }
.viewer-detail__more { margin-top: 0; }
.viewer-detail__description { max-width: 860px; margin: 0; color: var(--text-secondary); line-height: 1.75; white-space: pre-line; }
.viewer-detail__rows { display: grid; gap: 10px; }
/* 推荐区块里的一条（同目录 / 同标签 / 同人物）：小标题 + 横向卡片条，标题字号比区块标题小一级。 */
.viewer-detail__rail { display: grid; gap: 8px; }
.viewer-detail__rail-head { display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 10px; }
.viewer-detail__rail-head h4 { margin: 0; font-size: var(--fs-body); font-weight: var(--fw-bold); }
.viewer-detail__rail-head small { color: var(--text-muted); font-size: var(--fs-caption); }
.viewer-detail__row { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; padding: 12px 16px; }
.viewer-detail__row-copy { display: grid; flex: 1; gap: 4px; min-width: 0; }
.viewer-detail__row-copy strong { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.viewer-detail__row-copy small { color: var(--text-muted); font-size: var(--fs-caption); }
.viewer-detail__current { color: var(--accent-text); font-size: var(--fs-caption); font-weight: var(--fw-semibold); }
.viewer-detail__collection { display: grid; grid-template-columns: minmax(0, 1fr) minmax(160px, 200px); align-items: center; gap: 16px; padding: 14px 18px; }
/* 作品集名是文字链接（.btn-link），比普通链接字大一号、加粗，好认出是这一块的标题。 */
.viewer-detail__link { justify-self: start; font-size: var(--fs-body); font-weight: var(--fw-bold); }
.viewer-detail__stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(170px, 1fr)); gap: 14px; }
@media (max-width: 900px) {
  .viewer-detail__hero { grid-template-columns: minmax(0, 1fr); padding: 24px 24px 0; }
  .viewer-detail__poster { display: none; }
  .viewer-detail__collection { grid-template-columns: minmax(0, 1fr); }
}
</style>
