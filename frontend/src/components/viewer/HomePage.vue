<template>
  <section class="page-content viewer-home" data-test="viewer-home">
    <CapabilitySetupPrompt :active="pageActive" @open="$emit('open-setup')" />
    <!-- 观看首页（D-UI-04）：各区块并行取数、各自加载与失败；没有数据的区块不显示。
         大图区的文字层就是本页的页头（D-UD-06 HeroHeader）；标题沿用 h2。 -->
    <RecapBackdrop v-if="hero.state === 'ready'" :key="hero.key" :frames="hero.frames" :fallback="hero.fallback" data-test="home-hero" @mouseleave="updateTonightHero" @focusout="$nextTick(updateTonightHero)">
      <div class="recap-hero__body">
        <HeroHeader :title="hero.title" :meta="hero.meta" :heading-level="2" title-data-test="home-hero-title" meta-data-test="home-hero-meta">
          <template #eyebrow><RecapIcon :name="hero.icon" /> {{ hero.eyebrow }}</template>
          <template #actions>
            <button type="button" class="btn btn--primary" data-test="home-hero-open" @click="hero.from === 'tonight' ? openTonightVideo(hero.video) : openVideo(hero.video)"><AppIcon name="play" /> 打开详情</button>
          </template>
        </HeroHeader>
      </div>
    </RecapBackdrop>
    <RecapBackdrop v-else-if="hero.state === 'pending'" size="small" data-test="home-hero-loading">
      <div class="recap-hero__body"><p class="recap-hero__meta">正在挑一部…</p></div>
    </RecapBackdrop>
    <RecapBackdrop v-else-if="hero.state === 'guide'" size="small" data-test="home-guide">
      <div class="recap-hero__body">
        <HeroHeader quiet title="还没有可以接着看或推荐的视频" meta="先添加扫描目录把视频收进片库，或者直接去片库里挑一部。" :heading-level="2">
          <template #actions>
            <button type="button" class="btn btn--primary" data-test="home-guide-scan" @click="$emit('navigate', 'settings')">去添加扫描目录</button>
            <button type="button" class="btn btn--secondary" data-test="home-guide-library" @click="$emit('navigate', 'videos')">去片库</button>
          </template>
        </HeroHeader>
      </div>
    </RecapBackdrop>

    <section v-if="blockVisible(continueBlock)" class="recap-section" data-test="home-continue">
      <header class="recap-section__head"><h3><RecapIcon name="play" /> 继续观看</h3><small>从上次停下的地方接着看</small>
        <button v-if="continueBlock.more" type="button" class="btn btn--secondary btn--sm viewer-home__reroll" data-test="home-continue-all" @click="$emit('navigate', 'videos', { watch: 'continue_watching' })">查看全部 <AppIcon name="arrow" /></button>
      </header>
      <p v-if="continueBlock.error" class="viewer-home__error" role="alert" data-test="home-continue-error">{{ continueBlock.error }}</p>
      <div v-else-if="skeletonVisible(continueBlock)" class="viewer-home__skeletons" aria-busy="true" data-test="home-continue-loading">
        <SkeletonBlock v-for="n in 4" :key="n" shape="card" :lines="2" />
      </div>
      <MediaRail v-if="continueBlock.items.length" class="recap-strip">
        <RecapMediaCard
          v-for="video in continueBlock.items"
          :key="video.id"
          class="recap-strip__item"
          :id="video.id"
          :title="videoTitle(video)"
          :subtitle="progressText(video)"
          :progress="progressRatio(video)"
          @open="openVideo(video)"
        />
      </MediaRail>
    </section>

    <!-- 追到哪了（D-P2-02、D-P2-07）：作品集看到第几部，卡片与「视频」页同一套（collectionProgressCard），点开进下一部的整页详情。 -->
    <section v-if="blockVisible(progressBlock, progressCards)" class="recap-section" data-test="home-progress">
      <header class="recap-section__head"><h3><RecapIcon name="collection" /> 追到哪了</h3><small>作品集看到第几部，点开接着看下一部</small>
        <button v-if="progressBlock.more" type="button" class="btn btn--secondary btn--sm viewer-home__reroll" data-test="home-progress-all" @click="viewAll = 'progress'">查看全部 <AppIcon name="arrow" /></button>
      </header>
      <AppBanner v-if="progressBlock.error" tone="danger" :title="progressBlock.error" data-test="home-progress-error">
        <template #actions><button type="button" class="btn btn--secondary btn--sm" data-test="home-progress-retry" @click="loadProgress">重试</button></template>
      </AppBanner>
      <div v-else-if="skeletonVisible(progressBlock, progressCards)" class="viewer-home__posters" aria-busy="true" data-test="home-progress-loading">
        <SkeletonBlock v-for="n in 6" :key="n" shape="poster" :lines="2" />
      </div>
      <div v-if="progressCards.length" class="viewer-home__posters">
        <RecapMediaCard
          v-for="card in progressCards"
          :key="card.key"
          variant="poster"
          :id="card.videoID"
          :cover="card.cover"
          :title="card.title"
          :subtitle="card.subtitle"
          :badge="card.badge"
          data-test="home-progress-item"
          @open="openVideo({ id: card.videoID })"
        />
      </div>
    </section>

    <section v-if="blockVisible(tonightBlock)" class="recap-section" data-test="home-tonight">
      <header class="recap-section__head">
        <h3><RecapIcon name="spark" /> 今晚看什么</h3>
        <button type="button" class="btn btn--secondary btn--sm" data-test="home-discover" @click="$emit('navigate', 'discover')">发现更多</button>
        <small>和随机播放同一套均衡抽取，播放越少越容易被抽到</small>
        <button type="button" class="btn btn--secondary btn--sm viewer-home__reroll" :disabled="tonightBlock.loading" data-test="home-tonight-reroll" @click="rerollTonight"><AppIcon name="refresh" /> {{ tonightBlock.loading ? '正在抽…' : '换一批' }}</button>
      </header>
      <p v-if="tonightBlock.error" class="viewer-home__error" role="alert" data-test="home-tonight-error">{{ tonightBlock.error }}</p>
      <div v-else-if="skeletonVisible(tonightBlock)" class="viewer-home__skeletons" aria-busy="true" data-test="home-tonight-loading">
        <SkeletonBlock v-for="n in 3" :key="n" shape="card" :lines="2" />
      </div>
      <p v-else-if="tonightBlock.notice" class="recap-muted" role="status" data-test="home-tonight-notice">{{ tonightBlock.notice }}</p>
      <div v-if="tonightBlock.items.length" class="viewer-home__tonight">
        <RecapMediaCard
          v-for="item in tonightBlock.items"
          :key="item.video.id"
          :id="item.video.id"
          :title="videoTitle(item.video)"
          :subtitle="(item.reasons || []).join(' · ')"
          data-test="home-tonight-item"
          :data-discovery-id="item.video.id"
          @open="openTonightVideo(item.video)"
        />
      </div>
    </section>

    <section v-if="blockVisible(recentBlock)" class="recap-section" data-test="home-recent">
      <header class="recap-section__head"><h3><RecapIcon name="videos" /> 最近添加</h3><small>最近 30 天收进片库的视频</small>
        <button v-if="recentBlock.more" type="button" class="btn btn--secondary btn--sm viewer-home__reroll" data-test="home-recent-all" @click="$emit('navigate', 'videos', { watch: 'recently_added' })">查看全部 <AppIcon name="arrow" /></button>
      </header>
      <p v-if="recentBlock.error" class="viewer-home__error" role="alert" data-test="home-recent-error">{{ recentBlock.error }}</p>
      <div v-else-if="skeletonVisible(recentBlock)" class="viewer-home__posters" aria-busy="true" data-test="home-recent-loading">
        <SkeletonBlock v-for="n in 7" :key="n" shape="poster" :lines="1" />
      </div>
      <div v-if="recentBlock.items.length" class="viewer-home__posters">
        <RecapMediaCard
          v-for="video in recentBlock.items"
          :key="video.id"
          variant="poster"
          :id="video.id"
          :cover="posterURL(video.id)"
          :title="videoTitle(video)"
          data-test="home-recent-item"
          @open="openVideo(video)"
        />
      </div>
    </section>

    <!-- 想看的片片库里已有（D-P2-03、D-P2-07）：想看条目已关联到片库、代表视频还没看过；「播放」进那部片的整页详情。 -->
    <section v-if="blockVisible(watchlistBlock)" class="recap-section" data-test="home-watchlist">
      <header class="recap-section__head"><h3><RecapIcon name="star" /> 想看的片片库里已有</h3><small>想看片单里已经在片库的，还没看过</small>
        <button v-if="watchlistBlock.more" type="button" class="btn btn--secondary btn--sm viewer-home__reroll" data-test="home-watchlist-all" @click="viewAll = 'watchlist'">查看全部 <AppIcon name="arrow" /></button>
      </header>
      <AppBanner v-if="watchlistBlock.error" tone="danger" :title="watchlistBlock.error" data-test="home-watchlist-error">
        <template #actions><button type="button" class="btn btn--secondary btn--sm" data-test="home-watchlist-retry" @click="loadWatchlist">重试</button></template>
      </AppBanner>
      <div v-else-if="skeletonVisible(watchlistBlock)" class="viewer-home__posters" aria-busy="true" data-test="home-watchlist-loading">
        <SkeletonBlock v-for="n in 6" :key="n" shape="poster" :lines="2" />
      </div>
      <div v-if="watchlistBlock.items.length" class="viewer-home__posters">
        <div v-for="item in watchlistBlock.items" :key="item.entry_id" class="viewer-home__wish" data-test="home-watchlist-item">
          <RecapMediaCard
            variant="poster"
            :id="Number(item.video_id)"
            :cover="watchlistPoster(item)"
            :title="item.entry_title || item.video_title || '未命名'"
            :subtitle="watchlistSubtitle(item)"
            @open="openVideo({ id: item.video_id })"
          />
          <button type="button" class="btn btn--secondary btn--sm" data-test="home-watchlist-play" @click="openVideo({ id: item.video_id })"><AppIcon name="play" /> 播放</button>
        </div>
      </div>
    </section>

    <section v-if="blockVisible(recapBlock, topPeople)" class="recap-section" data-test="home-people">
      <header class="recap-section__head"><h3><RecapIcon name="person" /> 本月常看的人物</h3><small>按本月播放次数</small></header>
      <p v-if="recapBlock.error" class="viewer-home__error" role="alert" data-test="home-people-error">{{ recapBlock.error }}</p>
      <SkeletonBlock v-else-if="skeletonVisible(recapBlock, topPeople)" class="viewer-home__skeleton-lines" :lines="2" data-test="home-people-loading" />
      <div v-if="topPeople.length" class="recap-people">
        <button
          v-for="item in topPeople"
          :key="item.entity.id"
          type="button"
          class="btn-plain recap-person"
          :title="`${item.weight} 次播放 · ${item.videos} 部`"
          data-test="home-person"
          @click="openPerson(item.entity)"
        >
          <span class="recap-person__avatar"><img v-if="item.entity.image_url" :src="item.entity.image_url" alt="" loading="lazy" /><b v-else>{{ initial(item.entity.name) }}</b></span>
          <strong>{{ item.entity.name }}</strong><small>{{ item.weight }} 次</small>
        </button>
      </div>
    </section>

    <section v-if="blockVisible(recapBlock, highlight ? [highlight] : [])" class="recap-section" data-test="home-highlight">
      <header class="recap-section__head">
        <h3><RecapIcon name="heart" /> 本月回顾亮点</h3>
        <small v-if="highlight">{{ highlight.label }}{{ highlight.inProgress ? '（进行中）' : '' }}</small>
        <button type="button" class="btn btn--secondary btn--sm viewer-home__reroll" data-test="home-open-recap" @click="$emit('navigate', 'recap')">看完整回顾 <AppIcon name="arrow" /></button>
      </header>
      <p v-if="recapBlock.error" class="viewer-home__error" role="alert" data-test="home-highlight-error">{{ recapBlock.error }}</p>
      <SkeletonBlock v-else-if="skeletonVisible(recapBlock, highlight ? [highlight] : [])" class="viewer-home__skeleton-lines" :lines="3" data-test="home-highlight-loading" />
      <div v-if="highlight" :class="['viewer-home__highlight', { 'viewer-home__highlight--solo': !highlight.favorite }]">
        <RecapMediaCard
          v-if="highlight.favorite"
          class="viewer-home__favorite"
          :id="highlight.favorite.video.id"
          :title="highlight.favorite.video.title || '已删除的视频'"
          :subtitle="`本月最爱 · 看了 ${highlight.favorite.count} 次`"
          :available="highlight.favorite.video.available"
          data-test="home-highlight-favorite"
          @open="openVideo(highlight.favorite.video)"
        />
        <div class="viewer-home__stats">
          <StatTile v-for="stat in highlight.stats" :key="stat.key" size="lg" :unit="stat.unit" :label="stat.label" :data-test="`home-highlight-${stat.key}`">
            <template #icon><RecapIcon :name="stat.icon" /></template>
            <template #value><RecapCountUp :value="stat.value" /></template>
          </StatTile>
        </div>
      </div>
    </section>
    <ViewAllDialog v-if="viewAllDialog" :key="viewAll" v-bind="viewAllDialog" @close="viewAll = ''" @open-video="openFromViewAll" />
  </section>
</template>

<script>
import { createDiscoverySession, fetchDiscoveryBatch, observeDiscoveryExposure } from '../../utils/discoverySession.js';
import MediaRail from '../ui/MediaRail.vue';
// 观看首页（D-UI-04，详细设计「观看首页」）：一期只用现有接口——
//   继续观看 ListContinueWatchingWithFilter({}, '', 0, 10)；今晚看什么 SuggestTonightVideos(默认条件, 9)；
//   最近添加 SearchLibraryVideoPage 的 recently_added 智能视图（14 部，海报走 /preview/video-artwork）；
//   （有「查看全部」的几块都多取一条判断有没有放全，见 homeTake。）
//   本月常看的人物与本月回顾亮点共用一次 GetRecap（本月）。
// 每块各自的代次，晚到的旧响应丢掉；一块失败只在那一块写一行。卡片点开发 open-video（宿主进整页详情）。
// 大图的背景：有背景图（详情里的 has_fanart）用背景图，否则用画面帧；减少动态效果由 RecapBackdrop 处理。
import {
  GetRecap, GetVideoDetails, ListCollectionProgress, ListCollectionProgressPage, ListContinueWatchingWithFilter, ListWatchlistInLibrary,
  ListWatchlistInLibraryPage, SearchLibraryVideoPage, SuggestTonightVideos
} from '../../../wailsjs/go/main/App';
import RecapBackdrop from '../recap/RecapBackdrop.vue';
import RecapCountUp from '../recap/RecapCountUp.vue';
import RecapIcon from '../recap/RecapIcon.vue';
import RecapMediaCard from '../recap/RecapMediaCard.vue';
import AppBanner from '../ui/AppBanner.vue';
import CapabilitySetupPrompt from '../CapabilitySetupPrompt.vue';
import AppIcon from '../ui/AppIcon.vue';
import HeroHeader from '../ui/HeroHeader.vue';
import SkeletonBlock from '../ui/SkeletonBlock.vue';
import StatTile from '../ui/StatTile.vue';
import { translateBackendError } from '../../utils/feedback.js';
import { formatDuration } from '../../utils/mediaDetails.js';
import { DEFAULT_RANDOM_CONDITIONS, randomConditionFields } from '../../utils/randomPlayback.js';
import { currentCursor, heroFrameURLs, recapRequest, videoArtwork, videoThumbnail } from '../../utils/recap.js';
import { collectionProgressCard } from './VideoBrowsePage.vue';
import ViewAllDialog from './ViewAllDialog.vue';

export const HOME_CONTINUE_LIMIT = 10;
export const HOME_TONIGHT_LIMIT = 9;
export const HOME_RECENT_LIMIT = 14;
export const HOME_PEOPLE_LIMIT = 8;
// 二期两栏（D-P2-07）：追到哪了 ListCollectionProgress({ continue_only, limit })；想看已在库 ListWatchlistInLibrary(limit)。
export const HOME_PROGRESS_LIMIT = 12;
export const HOME_WATCHLIST_LIMIT = 12;
// 「查看全部」（2026-10-14）：各块多取一条，取到了就说明没放全，标题右边给「查看全部」——继续观看、最近添加去「视频」页的
// 同一个视图（{ watch: 'continue_watching' | 'recently_added' }），追到哪了、想看已在库开 ViewAllDialog 按页取全。
export function homeTake(list, limit) {
  const items = Array.isArray(list) ? list : [];
  return { items: items.slice(0, limit), more: items.length > limit };
}

// 想看条目自己有海报就用它，否则用片库那部片的海报（服务端没有海报时回落缩略图）。
export function homeWatchlistPoster(item) {
  return item?.has_poster ? `/preview/watchlist-poster/${Number(item.entry_id)}` : videoArtwork(Number(item?.video_id), 'poster');
}

export function homeWatchlistSubtitle(item) {
  const year = Number(item?.year || 0);
  return [year > 0 ? String(year) : '', item?.origin === 'auto' ? '自动匹配' : ''].filter(Boolean).join(' · ');
}

// 「查看全部」弹窗里想看已在库的一张卡（与区块同一套海报、片名、副标题）。
export function homeWatchlistCard(item) {
  const videoID = Number(item?.video_id || 0);
  if (!videoID) return null;
  return {
    key: Number(item.entry_id), videoID, cover: homeWatchlistPoster(item),
    title: item.entry_title || item.video_title || '未命名', subtitle: homeWatchlistSubtitle(item), badge: ''
  };
}

// 大图选哪一部：继续观看的第一条优先（它还在读时先等它），没有再取今晚看什么的第一条。
// 两块都读成功又都为空时给一句引导；有一块失败又挑不出时不出大图，失败写在各自区块里。
// 「还在读」只算还没取到过结果的（loaded 为假）：回到首页重取时大图区保持原样，不回到「正在挑一部…」。
export function pickHomeHero(continueBlock, tonightBlock) {
  const resumed = continueBlock?.items?.[0];
  if (resumed) return { state: 'ready', from: 'continue', video: resumed, reasons: [] };
  if (continueBlock?.loading && !continueBlock.loaded) return { state: 'pending' };
  const tonight = tonightBlock?.first;
  if (tonight) return { state: 'ready', from: 'tonight', video: tonight.video, reasons: tonight.reasons || [] };
  if (tonightBlock?.loading && !tonightBlock.loaded) return { state: 'pending' };
  if (continueBlock?.error || tonightBlock?.error) return { state: 'none' };
  return { state: 'guide' };
}

export function homeVideoTitle(video) {
  return String(video?.display_title || video?.title || video?.name || '未命名视频');
}

export function homeProgressText(video) {
  const position = formatDuration(video?.watch_position_seconds);
  const duration = formatDuration(video?.duration);
  if (!position) return duration ? `共 ${duration}` : '';
  return duration ? `看到 ${position} / ${duration}` : `看到 ${position}`;
}

export default {
  name: 'HomePage',
  inject: { discoverySession: { default: createDiscoverySession } },
  components: { CapabilitySetupPrompt, MediaRail, AppBanner, AppIcon, HeroHeader, RecapBackdrop, RecapCountUp, RecapIcon, RecapMediaCard, SkeletonBlock, StatTile, ViewAllDialog },
  // pageActive：宿主把首页切回来时为 true，这里重取会变的区块（继续观看、追到哪了、最近添加、想看已在库、本月回顾；期间可能看过片），
  // 取回之前保留现有内容。今晚看什么返回时轮换部分，播放后单项补位；推荐大图随明确批次变化更新。
  props: { pageActive: { type: Boolean, default: true }, videosVersion: { type: Number, default: 0 } },
  // open-video(id)：进整页详情；open-person({ id, name })：进人物页；navigate(pageKey, params?)：回顾页、片库、设置，
  // 「查看全部」带 { watch } 去「视频」页。
  emits: ['open-video', 'navigate', 'open-person', 'open-setup'],
  data() {
    return {
      // 各块的 loaded：上一次取成功了，块里显示的就是结果（空就是不显示）；重取期间保持这个样子（见 runBlock）。
      // more：这一块没放全（多取的那一条取到了），标题右边给「查看全部」。
      continueBlock: { loading: true, loaded: false, error: '', items: [], more: false },
      progressBlock: { loading: true, loaded: false, error: '', items: [], more: false },
      watchlistBlock: { loading: true, loaded: false, error: '', items: [], more: false },
      tonightBlock: { loading: true, loaded: false, error: '', items: [], first: null, notice: '', libraryChange: false },
      recentBlock: { loading: true, loaded: false, error: '', items: [], more: false },
      // 开着的「查看全部」弹窗：'' | 'progress' | 'watchlist'。
      viewAll: '',
      recapBlock: { loading: true, loaded: false, error: '', result: null },
      heroArtwork: { id: 0, hasFanart: null },
      // 大图优先继续观看，推荐大图只在批次成功提交且未交互时更新。
      heroLock: null,
      tonightCursor: 0
    };
  },
  computed: {
    livePick() { return pickHomeHero(this.continueBlock, this.tonightBlock); },
    // 大图定下后固定是那一部；它来自继续观看且还在新读到的列表里时，用新的那条（进度是新的）。
    heroPick() {
      const lock = this.heroLock;
      if (!lock) return this.livePick;
      if (lock.from === 'continue') {
        const { items, loaded, loading } = this.continueBlock;
        const fresh = items.find(item => Number(item.id) === Number(lock.video.id));
        if (fresh) return { ...lock, video: fresh };
        if (loaded && !loading) return this.livePick;
      } else if (lock.from === 'tonight') {
        const { items, loaded, loading, libraryChange } = this.tonightBlock;
        if (loaded && !loading && (libraryChange || !items.length) &&
            !items.some(item => Number(item.video.id) === Number(lock.video.id))) return this.livePick;
      }
      return lock;
    },
    heroVideoID() { return this.heroPick.state === 'ready' ? Number(this.heroPick.video?.id || 0) : 0; },
    hero() {
      const pick = this.heroPick;
      if (pick.state !== 'ready') return pick;
      const video = pick.video;
      const id = this.heroVideoID;
      // 背景图状态还没回来时先不给帧，免得先拉一轮画面帧又换成背景图。
      const hasFanart = this.heroArtwork.id === id ? this.heroArtwork.hasFanart : null;
      const settled = hasFanart !== null;
      const resumed = pick.from === 'continue';
      return {
        ...pick,
        key: `${pick.from}-${id}`,
        icon: resumed ? 'play' : 'spark',
        eyebrow: resumed ? '继续观看' : '今晚看什么',
        title: homeVideoTitle(video),
        meta: resumed ? homeProgressText(video) : pick.reasons.join(' · '),
        frames: !settled ? [] : hasFanart ? [videoArtwork(id, 'fanart')] : heroFrameURLs(video),
        fallback: settled ? videoThumbnail(id) : ''
      };
    },
    progressCards() { return (this.progressBlock.items || []).map(collectionProgressCard).filter(Boolean); },
    viewAllDialog() {
      if (this.viewAll === 'progress') {
        return {
          title: '追到哪了', unit: '个', dataTest: 'home-progress-dialog', toCard: collectionProgressCard,
          fetchPage: (offset, limit) => ListCollectionProgressPage({ collection_ids: [], continue_only: true, offset, limit })
        };
      }
      if (this.viewAll === 'watchlist') {
        return {
          title: '想看的片片库里已有', unit: '部', dataTest: 'home-watchlist-dialog', toCard: homeWatchlistCard,
          fetchPage: (offset, limit) => ListWatchlistInLibraryPage(offset, limit)
        };
      }
      return null;
    },
    // 会改变本页排版的状态（各块与大图）：layoutState 侦听据此在 DOM 更新后检查视口顶部那一块。
    layoutState() {
      return [this.hero.state, this.continueBlock, this.progressBlock, this.tonightBlock, this.recentBlock, this.watchlistBlock, this.recapBlock];
    },
    topPeople() { return (this.recapBlock.result?.top_people || []).slice(0, HOME_PEOPLE_LIMIT); },
    // 本月没有任何记录（empty）时整块不显示。
    highlight() {
      const result = this.recapBlock.result;
      if (!result || result.empty) return null;
      const overview = result.overview || {};
      return {
        label: result.label || '本月', inProgress: Boolean(result.in_progress), favorite: result.favorite || null,
        stats: [
          { key: 'plays', icon: 'plays', label: '播放次数', unit: '次', value: Number(overview.plays || 0) },
          { key: 'videos', icon: 'videos', label: '看过的视频', unit: '部', value: Number(overview.videos || 0) },
          { key: 'days', icon: 'days', label: '活跃天数', unit: '天', value: Number(overview.active_days || 0) }
        ]
      };
    }
  },
  watch: {
    'tonightBlock.items': { flush: 'post', handler() { this.observeTonight(); } },
    livePick(pick) { if (!this.heroLock && pick.state === 'ready') this.heroLock = pick; },
    heroVideoID(id) { this.loadHeroArtwork(id); },
    videosVersion() {
      this._libraryStale = true;
      this.$nextTick(() => {
        if (this.pageActive && this._libraryStale) this.refreshFromLibraryChange();
      });
    },
    // 离开时记下视口顶部那一块（此刻首页还显示着），隐藏期间不跟滚动；回来时接着跟、重取会变的几块。
    pageActive(active) {
      if (!active) {
        this.captureViewAnchor();
        this.cancelDeferredHome();
        if (this.tonightBlock.loading && this.tonightBlock.libraryChange) this._libraryStale = true;
        for (const name of ['continueBlock', 'tonightBlock', 'recentBlock', 'progressBlock', 'watchlistBlock', 'recapBlock']) {
          this._tokens[name] = (this._tokens[name] || 0) + 1;
        }
        this._exposure?.disconnect();
        this.detachScrollWatch();
        return;
      }
      this.attachScrollWatch();
      this.clearPendingTonight();
      this.observeTonight();
      if (this._libraryStale) this.refreshFromLibraryChange();
      else this.refresh();
    },
    // 任一块的数据变了（重取开始、结果到了）或大图换了状态：DOM 更新完看视口顶部那一块挪没挪，挪了就放回原处。
    layoutState: {
      flush: 'post',
      handler() { this.keepViewAnchor(); }
    }
  },
  created() {
    this._tokens = {};
    this._openedTonight = new Set();
  },
  mounted() {
    if (this.pageActive) {
      this.attachScrollWatch();
      this.load();
    }
  },
  beforeUnmount() {
    this._disposed = true;
    this.cancelDeferredHome();
    this.detachScrollWatch();
    this._exposure?.disconnect();
    for (const key of Object.keys(this._tokens)) this._tokens[key]++;
  },
  methods: {
    removeDiscoveryVideos(ids) {
      if (!ids.length) return;
      const removed = new Set(ids.map(Number));
      this._tokens.tonightBlock = (this._tokens.tonightBlock || 0) + 1;
      this._tokens.continueBlock = (this._tokens.continueBlock || 0) + 1;
      const items = this.tonightBlock.items.filter(item => !removed.has(Number(item.video.id)));
      this.continueBlock = { ...this.continueBlock, loading: false, items: this.continueBlock.items.filter(item => !removed.has(Number(item.id))) };
      this.tonightBlock = { ...this.tonightBlock, items, first: items[0] || null, loading: false };
      if (removed.has(Number(this.heroLock?.video?.id))) this.heroLock = null;
      if (this.pageActive) this.rotateTonight();
    },
    observeTonight() {
      this._exposure?.disconnect();
      this._exposure = observeDiscoveryExposure(this.$el, this.discoverySession, () => this.pageActive && !this._disposed);
    },
    updateTonightHero() {
      const first = this.tonightBlock.items[0];
      if (!first || !this.heroLock || this.heroLock.from === 'continue') return;
      if (this.tonightBlock.items.some(item => Number(item.video.id) === Number(this.heroLock.video.id))) return;
      const hero = this.$el?.querySelector('[data-test="home-hero"]');
      if (hero?.matches(':hover, :focus-within')) return;
      this.heroLock = { state: 'ready', from: 'tonight', video: first.video, reasons: first.reasons || [] };
    },
    videoTitle: homeVideoTitle,
    progressText: homeProgressText,
    posterURL(id) { return videoArtwork(id, 'poster'); },
    // 一块显示不显示：有内容、出错、或第一次取（出错后重试）还没结果时显示骨架；上一次取到的是空的，重取期间照旧不显示。
    blockVisible(block, items = block.items) {
      return Boolean(this.skeletonVisible(block, items) || block.error || items?.length);
    },
    skeletonVisible(block, items = block.items) {
      return Boolean(block.loading && !block.loaded && !items?.length);
    },
    load() { return this.loadHomeBlocks(false); },
    // 回到首页保留锚点，重取动态区块并轮换少量推荐。
    refresh() { return this.loadHomeBlocks(true); },
    refreshFromLibraryChange() {
      this._libraryStale = false;
      return this.loadHomeBlocks(false, true);
    },
    cancelDeferredHome() {
      const waiting = this._deferredHome;
      if (!waiting) return;
      this._deferredHome = null;
      clearTimeout(waiting.timer);
      waiting.release();
    },
    async loadHomeBlocks(refresh, libraryChange = false) {
      if (!this.pageActive || this._disposed) return;
      this.cancelDeferredHome();
      const primary = [this.loadContinue(), refresh ? this.rotateTonight() : this.loadTonight({ libraryChange })];
      const waiting = {};
      const deadline = new Promise(resolve => {
        waiting.release = resolve;
        waiting.timer = setTimeout(resolve, 160);
      });
      this._deferredHome = waiting;
      // Give the hero requests the first slot, without starving other blocks
      // if both are slow. Keep existing data/order and independent results.
      await Promise.race([...primary, deadline]);
      await this.$nextTick();
      if (this._deferredHome !== waiting || !this.pageActive || this._disposed) return;
      this.cancelDeferredHome();
      return Promise.all([...primary, this.loadProgress(), this.loadRecent(), this.loadWatchlist(), this.loadRecap()]);
    },
    loadContinue() {
      return this.runBlock('continueBlock', '继续观看', async () =>
        homeTake((await ListContinueWatchingWithFilter({}, '', 0, HOME_CONTINUE_LIMIT + 1))?.videos, HOME_CONTINUE_LIMIT));
    },
    loadProgress() {
      return this.runBlock('progressBlock', '追到哪了', async () =>
        homeTake(await ListCollectionProgress({ collection_ids: [], continue_only: true, limit: HOME_PROGRESS_LIMIT + 1 }), HOME_PROGRESS_LIMIT));
    },
    loadWatchlist() {
      return this.runBlock('watchlistBlock', '想看片单', async () => {
        const { items, more } = homeTake(await ListWatchlistInLibrary(HOME_WATCHLIST_LIMIT + 1), HOME_WATCHLIST_LIMIT);
        return { items: items.filter(item => Number(item?.video_id) > 0), more };
      });
    },
    watchlistPoster: homeWatchlistPoster,
    watchlistSubtitle: homeWatchlistSubtitle,
    // 「查看全部」弹窗里点了一部：先关弹窗再进整页详情。
    openFromViewAll(id) {
      this.viewAll = '';
      this.openVideo({ id });
    },
    loadRecent() {
      return this.runBlock('recentBlock', '最近添加', async () =>
        homeTake((await SearchLibraryVideoPage({ filter: { smart_view: 'recently_added' }, limit: HOME_RECENT_LIMIT + 1 }))?.videos, HOME_RECENT_LIMIT));
    },
    loadRecap() {
      return this.runBlock('recapBlock', '本月回顾', async () => ({ result: await GetRecap(recapRequest('month', currentCursor())) }));
    },
    // 一块的取数：只接受这块最新一次请求的结果；失败只写这一块的错误，已有内容留着。
    async runBlock(name, label, fetch, libraryChange = false) {
      const token = (this._tokens[name] = (this._tokens[name] || 0) + 1);
      if (name === 'tonightBlock') this.tonightBlock.libraryChange = libraryChange;
      this[name] = { ...this[name], loading: true, error: '' };
      try {
        const patch = await fetch();
        if (token === this._tokens[name]) {
          this[name] = { ...this[name], ...patch, loading: false, loaded: true };
          // heroPick falls back to livePick only when the held video is no longer valid.
          if ((name === 'continueBlock' || name === 'tonightBlock') && this.heroLock && this.heroPick === this.livePick) {
            this.heroLock = this.livePick.state === 'ready' ? this.livePick : null;
          }
          return true;
        }
      } catch (err) {
        if (token === this._tokens[name]) this[name] = { ...this[name], loading: false, loaded: false, error: `读取${label}失败：${translateBackendError(err?.message || err)}` };
      }
    },
    // ===== 回到首页时内容不跳（2026-10-14 G3）=====
    // App 从整页详情返回时按离开时的 scrollTop 原样放回，首页回来后重取的几块结果晚到、多了少了一块或一排，会把视口里的
    // 内容整体推上推下。这里记着视口顶部那一块（本页的直接子节点）、它在内容里的位置、视口顶在它里面的偏移和当时的
    // scrollTop（_viewAnchor）：显示期间跟着滚动记，离开时再记一次。任一块变了就看那一块挪没挪，挪了把它放回原处——
    // 只在视口还停在记下时的位置（App 刚原样放回、用户没再滚）时放；从导航切回首页（视口在别处）或用户刚滚过时不动。
    // 浏览器自带的滚动锚定关掉了（样式里 overflow-anchor: none），只认这一套，免得两边各挪一次。
    scrollOwner() {
      return this.$el?.closest?.('.main-view') || null;
    },
    attachScrollWatch() {
      const owner = this.scrollOwner();
      if (!owner || owner === this._scrollOwner) return;
      this.detachScrollWatch();
      this._scrollOwner = owner;
      owner.addEventListener('scroll', this.captureViewAnchor, { passive: true });
    },
    detachScrollWatch() {
      this._scrollOwner?.removeEventListener('scroll', this.captureViewAnchor);
      this._scrollOwner = null;
    },
    // 本页量不到（已经隐藏、没有滚动宿主）时保留上一次记下的。
    captureViewAnchor() {
      const owner = this._scrollOwner;
      if (!owner || !(this.$el?.getBoundingClientRect().height > 0)) return;
      const viewTop = owner.getBoundingClientRect().top;
      const block = [...this.$el.children].find(child => child.getBoundingClientRect().bottom > viewTop);
      if (!block) {
        this._viewAnchor = null;
        return;
      }
      const top = block.getBoundingClientRect().top;
      this._viewAnchor = { block, scrollTop: owner.scrollTop, top: owner.scrollTop + top - viewTop, offset: viewTop - top };
    },
    keepViewAnchor() {
      const owner = this._scrollOwner;
      const anchor = this._viewAnchor;
      if (!owner || !this.pageActive || !anchor?.block.isConnected) return;
      // 内容变矮时浏览器会把 scrollTop 夹到新的底，那也算停在原处。
      const settled = Math.min(anchor.scrollTop, Math.max(0, owner.scrollHeight - owner.clientHeight));
      if (Math.abs(owner.scrollTop - settled) >= 1) return;
      const viewTop = owner.getBoundingClientRect().top;
      const top = owner.scrollTop + anchor.block.getBoundingClientRect().top - viewTop;
      if (Math.abs(top - anchor.top) < 0.5) return;
      owner.scrollTop = top + anchor.offset;
      this.captureViewAnchor();
    },
    // 默认条件（不限观看状态、不限收藏与时长、不带片库筛选）。换一批在原条件上排除当前这一批，
    // 抽不出新的就留着这一批并说明（与「今晚看什么」弹窗同一口径）。大图只认首次取到的第一条，换一批不换大图。
    async loadTonight({ reroll = false, libraryChange = false } = {}) {
      const previous = this.tonightBlock.items;
      const token = (this._tokens.tonightBlock || 0) + 1;
      const applied = await this.runBlock('tonightBlock', '今晚看什么', async () => {
        const result = await fetchDiscoveryBatch(SuggestTonightVideos, this.discoverySession,
          { filter: {}, ...randomConditionFields(DEFAULT_RANDOM_CONDITIONS) }, HOME_TONIGHT_LIMIT,
          reroll ? previous.map(item => item.video.id) : [], () => !this._disposed && token === this._tokens.tonightBlock);
        if (!result) return {};
        if (!result.items.length && reroll) return { notice: '符合条件的内容都在这里了，暂时没有新的候选。' };
        return { items: result.items, first: result.items[0] || null, notice: result.newRound ? '开始新一轮发现' : '' };
      }, libraryChange);
      if (applied) this.updateTonightHero();
    },
    async rotateTonight() {
      await this._tonightReplacement;
      if (this._disposed || !this.pageActive) return;
      if (!this.tonightBlock.loaded) return this.loadTonight();
      const previous = [...this.tonightBlock.items], token = (this._tokens.tonightBlock || 0) + 1;
      const applied = await this.runBlock('tonightBlock', '今晚看什么', async () => {
        const result = await fetchDiscoveryBatch(SuggestTonightVideos, this.discoverySession,
          { filter: {}, ...randomConditionFields(DEFAULT_RANDOM_CONDITIONS) }, 3,
          previous.map(item => item.video.id), () => !this._disposed && token === this._tokens.tonightBlock);
        if (!result) return {};
        if (!result.items.length) return { notice: '符合条件的内容都在这里了，暂时没有新的候选。' };
        const items = [...previous];
        for (const item of result.items) {
          if (items.length < HOME_TONIGHT_LIMIT) items.push(item);
          else { items[this.tonightCursor % HOME_TONIGHT_LIMIT] = item; this.tonightCursor = (this.tonightCursor + 1) % HOME_TONIGHT_LIMIT; }
        }
        return { items, first: items[0] || null, notice: result.newRound ? '开始新一轮发现' : '' };
      });
      if (applied) this.updateTonightHero();
    },
    rerollTonight() {
      if (this.tonightBlock.loading) return null;
      return this.loadTonight({ reroll: true });
    },
    openTonightVideo(video) {
      if (!video?.id || video.available === false) return;
      this.clearPendingTonight();
      this._openedTonight.add(Number(video.id));
      this.openVideo(video, true);
    },
    clearPendingTonight() { this._openedTonight.clear(); },
    // 打开详情本身不消耗推荐。宿主收到实际开始播放后回调；同一推荐只处理一次，补位串行避免抽到重复项。
    replacePlayedTonight(videoID) {
      const id = Number(videoID);
      if (!this._openedTonight.delete(id)) return;
      const replace = async () => {
        if (this._disposed) return;
        const previous = this.tonightBlock.items;
        if (!previous.some(item => Number(item.video.id) === id)) return;
        let replacement = null;
        const applied = await this.runBlock('tonightBlock', '今晚看什么', async () => {
          const request = { filter: {}, ...randomConditionFields(DEFAULT_RANDOM_CONDITIONS), exclude_ids: previous.map(item => Number(item.video.id)) };
          const token = this._tokens.tonightBlock;
          const result = await fetchDiscoveryBatch(SuggestTonightVideos, this.discoverySession, request, 1, request.exclude_ids,
            () => !this._disposed && token === this._tokens.tonightBlock);
          if (!result) return {};
          replacement = result.items[0];
          if (!replacement) { const items = previous.filter(item => Number(item.video.id) !== id); return { items, first: items[0] || null, notice: '符合条件的候选都在这里了，没有更多可换的。' }; }
          return {
            items: previous.map(item => Number(item.video.id) === id ? replacement : item),
            first: Number(this.tonightBlock.first?.video.id) === id ? replacement : this.tonightBlock.first,
            notice: ''
          };
        });
        if (applied && replacement && this.heroLock?.from === 'tonight' && Number(this.heroLock.video.id) === id) {
          this.heroLock = { state: 'ready', from: 'tonight', video: replacement.video, reasons: replacement.reasons || [] };
        }
      };
      this._tonightReplacement = (this._tonightReplacement || Promise.resolve()).then(replace);
      return this._tonightReplacement;
    },
    // 大图的背景图状态来自详情（artwork.has_fanart）；读不到详情就当没有背景图，用画面帧。
    async loadHeroArtwork(id) {
      const token = (this._tokens.heroArtwork = (this._tokens.heroArtwork || 0) + 1);
      if (!id) return;
      this.heroArtwork = { id, hasFanart: null };
      let hasFanart = false;
      try {
        hasFanart = Boolean((await GetVideoDetails(id))?.artwork?.has_fanart);
      } catch (_err) {
        hasFanart = false;
      }
      if (token === this._tokens.heroArtwork) this.heroArtwork = { id, hasFanart };
    },
    openVideo(video, fromTonight = false) {
      if (!video?.id || video.available === false) return;
      if (!fromTonight) this.clearPendingTonight();
      this.$emit('open-video', Number(video.id));
    },
    openPerson(entity) {
      if (entity?.id) this.$emit('open-person', { id: Number(entity.id), name: entity.name || '' });
    },
    initial(name) {
      return String(name || '?').trim().slice(0, 1) || '?';
    },
    progressRatio(video) {
      const pos = Number(video?.watch_position_seconds || 0);
      const dur = Number(video?.duration || 0);
      if (!Number.isFinite(pos) || !Number.isFinite(dur) || pos <= 0 || dur <= 0) return 0;
      return Math.min(1, pos / dur);
    }
  }
};
</script>

<style scoped>
/* 不参与浏览器的滚动锚定：回到首页时各块变高变矮由脚本按视口顶部那一块放回（keepViewAnchor），两边都挪会挪两次。 */
.viewer-home {
  display: grid;
  gap: var(--space-6);
  align-content: start;
  padding-bottom: var(--space-7);
  overflow-anchor: none;
  background:
    radial-gradient(1200px 420px at 86% -90px, var(--cinema-ambient-primary), transparent 68%),
    radial-gradient(900px 340px at 8% -70px, var(--cinema-ambient-warm), transparent 68%);
}
.viewer-home__error { margin: 0; color: var(--danger-text); font-size: var(--fs-secondary); }
.viewer-home__skeletons { display: grid; grid-template-columns: repeat(auto-fill, minmax(220px, 1fr)); gap: 16px; }
.viewer-home__skeleton-lines { max-width: 520px; }
.viewer-home__reroll { margin-left: auto; align-self: center; }
.viewer-home__tonight { display: grid; grid-template-columns: repeat(auto-fill, minmax(240px, 1fr)); gap: 16px; }
.viewer-home__posters { display: grid; grid-template-columns: repeat(auto-fill, minmax(132px, 1fr)); gap: 16px 14px; }
/* 想看已在库：海报卡下面一个「播放」。 */
.viewer-home__wish { display: grid; gap: var(--space-2); align-content: start; justify-items: start; min-width: 0; }
.viewer-home__highlight { display: grid; grid-template-columns: minmax(220px, 300px) minmax(0, 1fr); gap: 16px; align-items: start; }
/* 本月没有「最爱」那张卡时统计卡占满一行，不挤在左边那一栏里竖着排。 */
.viewer-home__highlight--solo { grid-template-columns: minmax(0, 1fr); }
.viewer-home__stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(170px, 1fr)); gap: 14px; align-content: start; }
@media (max-width: 900px) {
  .viewer-home__highlight { grid-template-columns: minmax(0, 1fr); }
}
</style>
