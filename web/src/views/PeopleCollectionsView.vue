<template>
  <div class="pc-view">
    <header class="page-header">
      <div class="pc-left">
        <h1 class="page-title">人物与合集</h1>
        <div class="segmented">
          <button
            type="button"
            class="seg-btn"
            :class="{ active: tab === 'people' }"
            @click="switchTab('people')"
          >
            人物
          </button>
          <button
            type="button"
            class="seg-btn"
            :class="{ active: tab === 'collections' }"
            @click="switchTab('collections')"
          >
            合集
          </button>
        </div>
      </div>

      <div class="pc-right">
        <div class="search-wrap">
          <Icon name="search" :size="15" class="search-icon" />
          <input
            v-model="query"
            class="input"
            :placeholder="tab === 'people' ? '搜索人物姓名…' : '搜索合集名称…'"
            @input="debouncedLoad"
          />
        </div>
        <button type="button" class="btn btn-primary btn-sm" @click="openCreateForm">
          <Icon name="plus" :size="14" />
          {{ tab === 'people' ? '新建人物' : '新建合集' }}
        </button>
      </div>
    </header>

    <form v-if="showCreate" class="panel create-bar" @submit.prevent="submitCreate">
      <input
        v-model="createPrimary"
        class="input create-input"
        :placeholder="tab === 'people' ? '人物姓名' : '合集名称'"
        autofocus
      />
      <input
        v-model="createSecondary"
        class="input create-input"
        :placeholder="tab === 'people' ? '原名 / 别名（可选）' : '合集简介（可选）'"
      />
      <button type="submit" class="btn btn-primary btn-sm" :disabled="!createPrimary.trim() || saving">
        创建
      </button>
      <button type="button" class="btn btn-ghost btn-sm" @click="showCreate = false">取消</button>
    </form>

    <div v-if="errorMsg" class="error-banner pc-err">
      <span>{{ errorMsg }}</span>
    </div>

    <!-- Detail Sub-View -->
    <section v-if="selectedDetail" class="detail-panel panel">
      <div class="dp-head">
        <div>
          <button type="button" class="btn btn-ghost btn-sm dp-back" @click="selectedDetail = null">
            ← 返回{{ tab === 'people' ? '人物列表' : '合集列表' }}
          </button>
          <div v-if="!editingDetail" class="dp-title-row">
            <h2 class="dp-title">{{ detailTitle }}</h2>
            <button type="button" class="btn btn-secondary btn-sm" @click="startEditDetail">编辑</button>
          </div>
          <form v-else class="dp-edit-form" @submit.prevent="saveEditDetail">
            <input v-model="editPrimary" class="input dp-edit-input" />
            <input
              v-model="editSecondary"
              class="input dp-edit-input"
              :placeholder="tab === 'people' ? '原名 / 别名' : '合集简介'"
            />
            <button type="submit" class="btn btn-primary btn-sm" :disabled="!editPrimary.trim() || saving">
              保存
            </button>
            <button type="button" class="btn btn-ghost btn-sm" @click="editingDetail = false">取消</button>
          </form>
          <p v-if="!editingDetail && detailSub" class="dp-sub">{{ detailSub }}</p>
        </div>
        <div class="dp-link-box">
          <input
            v-model="attachVideoId"
            class="input dp-id-input"
            placeholder="输入影片 ID 关联"
            type="number"
            min="1"
          />
          <button
            type="button"
            class="btn btn-primary btn-sm"
            :disabled="!attachVideoId"
            @click="attachVideo"
          >
            <Icon name="plus" :size="14" />
            关联影片
          </button>
        </div>
      </div>

      <div v-if="detailVideos.length === 0" class="empty-state">暂无关联影片</div>
      <div v-else class="poster-grid">
        <div v-for="v in detailVideos" :key="v.id" class="linked-card">
          <VideoCard :video="v" @select="$emit('open-video', v.id)" />
          <button
            type="button"
            class="btn btn-ghost btn-sm unlink-btn"
            @click="detachVideo(v.id)"
          >
            移出关联
          </button>
        </div>
      </div>
    </section>

    <!-- People Grid -->
    <template v-else-if="tab === 'people'">
      <div v-if="loading && people.length === 0" class="empty-state">加载人物列表中…</div>
      <div v-else-if="people.length === 0" class="empty-state">
        <strong>暂无人物记录</strong>
        可在影片信息或人脸整理中添加人物。
      </div>
      <div v-else class="people-grid">
        <article
          v-for="item in people"
          :key="item.person.id"
          class="person-card"
          @click="openPerson(item.person.id)"
        >
          <div class="person-avatar">
            <img
              v-if="!brokenAvatars[item.person.id]"
              :src="mediaUrl.personThumb(item.person.id)"
              :alt="item.person.display_name"
              loading="lazy"
              @error="brokenAvatars[item.person.id] = true"
            />
            <span v-else class="avatar-monogram">{{ (item.person.display_name || '?').slice(0, 1) }}</span>
          </div>
          <div class="person-name">{{ item.person.display_name }}</div>
          <div class="person-count tabular">
            {{ item.active_video_count || 0 }} 部影片
            <template v-if="item.active_image_count"> · {{ item.active_image_count }} 张图</template>
          </div>
        </article>
      </div>
    </template>

    <!-- Collections Grid -->
    <template v-else>
      <div v-if="loading && collections.length === 0" class="empty-state">加载合集列表中…</div>
      <div v-else-if="collections.length === 0" class="empty-state">
        <strong>暂无合集</strong>
        合集用于将系列电影或同主题影片聚合在一起。
      </div>
      <div v-else class="poster-grid">
        <article
          v-for="item in collections"
          :key="item.collection.id"
          class="coll-card"
          @click="openCollection(item.collection.id)"
        >
          <div class="coll-cover">
            <img
              v-if="!brokenCovers[item.collection.id]"
              :src="mediaUrl.collectionThumb(item.collection.id)"
              :alt="item.collection.name"
              loading="lazy"
              @error="brokenCovers[item.collection.id] = true"
            />
            <div v-else class="coll-fallback">
              <Icon name="film" :size="26" />
            </div>
            <span class="coll-badge tabular">{{ item.active_video_count || 0 }} 部</span>
          </div>
          <div class="coll-info">
            <div class="coll-name">{{ item.collection.name }}</div>
            <div v-if="item.collection.description" class="coll-desc">{{ item.collection.description }}</div>
          </div>
        </article>
      </div>
    </template>
  </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { api, mediaUrl } from '../api/client'
import Icon from '../components/Icon.vue'
import VideoCard from '../components/VideoCard.vue'

const emit = defineEmits(['open-video', 'toast'])

const tab = ref('people')
const query = ref('')
const loading = ref(false)
const errorMsg = ref('')
const people = ref([])
const collections = ref([])
const selectedDetail = ref(null)
const attachVideoId = ref('')
const showCreate = ref(false)
const createPrimary = ref('')
const createSecondary = ref('')
const editingDetail = ref(false)
const editPrimary = ref('')
const editSecondary = ref('')
const saving = ref(false)
const brokenAvatars = reactive({})
const brokenCovers = reactive({})
let timer = null

const detailTitle = computed(() => {
  if (!selectedDetail.value) return ''
  return tab.value === 'people'
    ? selectedDetail.value.person?.display_name
    : selectedDetail.value.collection?.name
})

const detailSub = computed(() => {
  if (!selectedDetail.value) return ''
  return tab.value === 'people'
    ? selectedDetail.value.person?.original_name || ''
    : selectedDetail.value.collection?.description || ''
})

const detailVideos = computed(() => {
  if (!selectedDetail.value) return []
  if (tab.value === 'people') return selectedDetail.value.videos || []
  return (selectedDetail.value.videos || []).map((x) => x.video || x)
})

function switchTab(next) {
  tab.value = next
  selectedDetail.value = null
  showCreate.value = false
  editingDetail.value = false
  loadList()
}

function openCreateForm() {
  createPrimary.value = ''
  createSecondary.value = ''
  showCreate.value = !showCreate.value
}

async function submitCreate() {
  const name = createPrimary.value.trim()
  if (!name || saving.value) return
  saving.value = true
  try {
    if (tab.value === 'people') {
      await api.createPerson({ display_name: name, original_name: createSecondary.value.trim() })
    } else {
      await api.createCollection({ name, description: createSecondary.value.trim() })
    }
    showCreate.value = false
    emit('toast', { text: tab.value === 'people' ? '已新建人物' : '已新建合集', type: 'success' })
    await loadList()
  } catch (err) {
    emit('toast', { text: err?.message || '创建失败', type: 'error' })
  } finally {
    saving.value = false
  }
}

function startEditDetail() {
  editPrimary.value = detailTitle.value || ''
  editSecondary.value = detailSub.value || ''
  editingDetail.value = true
}

async function saveEditDetail() {
  const name = editPrimary.value.trim()
  if (!name || !selectedDetail.value || saving.value) return
  saving.value = true
  try {
    if (tab.value === 'people') {
      const pid = selectedDetail.value.person.id
      const res = await api.updatePerson(pid, { display_name: name, original_name: editSecondary.value.trim() })
      if (res?.person) selectedDetail.value = { ...selectedDetail.value, person: res.person }
    } else {
      const cid = selectedDetail.value.collection.id
      const res = await api.updateCollection(cid, { name, description: editSecondary.value.trim() })
      if (res?.collection) selectedDetail.value = { ...selectedDetail.value, collection: res.collection }
    }
    editingDetail.value = false
    emit('toast', { text: '已保存修改', type: 'success' })
    loadList()
  } catch (err) {
    emit('toast', { text: err?.message || '保存失败', type: 'error' })
  } finally {
    saving.value = false
  }
}

function debouncedLoad() {
  if (timer) window.clearTimeout(timer)
  timer = window.setTimeout(loadList, 250)
}

async function loadList() {
  loading.value = true
  errorMsg.value = ''
  try {
    if (tab.value === 'people') {
      const res = await api.listPeople({ q: query.value.trim(), sort: 'count', limit: 60 })
      people.value = Array.isArray(res?.people) ? res.people : []
    } else {
      const res = await api.listCollections({ q: query.value.trim(), limit: 60 })
      collections.value = Array.isArray(res?.collections) ? res.collections : []
    }
  } catch (err) {
    errorMsg.value = err?.message || '加载失败'
  } finally {
    loading.value = false
  }
}

async function openPerson(id) {
  loading.value = true
  try {
    selectedDetail.value = await api.getPersonDetail(id)
  } catch (err) {
    emit('toast', { text: err?.message || '加载人物详情失败', type: 'error' })
  } finally {
    loading.value = false
  }
}

async function openCollection(id) {
  loading.value = true
  try {
    selectedDetail.value = await api.getCollectionDetail(id)
  } catch (err) {
    emit('toast', { text: err?.message || '加载合集详情失败', type: 'error' })
  } finally {
    loading.value = false
  }
}

async function attachVideo() {
  const vid = Number(attachVideoId.value)
  if (!vid || !selectedDetail.value) return
  try {
    if (tab.value === 'people') {
      const pid = selectedDetail.value.person.id
      await api.addVideoPerson(vid, pid)
      await openPerson(pid)
    } else {
      const cid = selectedDetail.value.collection.id
      await api.addVideoCollection(vid, cid)
      await openCollection(cid)
    }
    attachVideoId.value = ''
    emit('toast', { text: '已更新关联', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '关联失败', type: 'error' })
  }
}

async function detachVideo(videoId) {
  if (!selectedDetail.value) return
  try {
    if (tab.value === 'people') {
      const pid = selectedDetail.value.person.id
      await api.removeVideoPerson(videoId, pid)
      await openPerson(pid)
    } else {
      const cid = selectedDetail.value.collection.id
      await api.removeVideoCollection(videoId, cid)
      await openCollection(cid)
    }
    emit('toast', { text: '已移出关联', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '移除失败', type: 'error' })
  }
}

onMounted(loadList)
onBeforeUnmount(() => {
  if (timer) window.clearTimeout(timer)
})
</script>

<style scoped>
.pc-left,
.pc-right {
  display: flex;
  align-items: center;
  gap: 12px;
}

.pc-err {
  margin-bottom: 18px;
}

.people-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(156px, 1fr));
  gap: 18px;
}

.person-card {
  padding: 18px 14px 16px;
  border-radius: 16px;
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
  text-align: center;
  cursor: pointer;
  transition: transform 0.18s ease, border-color 0.18s ease;
}

.person-card:hover {
  transform: translateY(-3px);
  border-color: var(--amber-border);
}

.person-avatar {
  width: 82px;
  height: 82px;
  margin: 0 auto 12px;
  border-radius: 999px;
  overflow: hidden;
  background: var(--bg-surface);
  border: 1px solid var(--border-strong);
  display: grid;
  place-items: center;
}

.person-avatar img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.avatar-monogram {
  font-size: 28px;
  font-weight: 650;
  color: var(--amber);
}

.person-name {
  font-size: 14px;
  font-weight: 600;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.person-count {
  margin-top: 4px;
  font-size: 12px;
  color: var(--text-muted);
}

.coll-card {
  border-radius: 14px;
  overflow: hidden;
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
  cursor: pointer;
  transition: transform 0.18s ease, border-color 0.18s ease;
}

.coll-card:hover {
  transform: translateY(-3px);
  border-color: var(--amber-border);
}

.coll-cover {
  position: relative;
  aspect-ratio: 16 / 10;
  background: var(--bg-surface);
}

.coll-cover img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.coll-fallback {
  width: 100%;
  height: 100%;
  display: grid;
  place-items: center;
  color: var(--text-muted);
}

.coll-badge {
  position: absolute;
  right: 9px;
  bottom: 9px;
  padding: 2px 8px;
  border-radius: 6px;
  background: rgba(11, 12, 16, 0.82);
  color: var(--amber-bright);
  font-size: 11.5px;
  font-weight: 600;
}

.coll-info {
  padding: 12px 14px;
}

.coll-name {
  font-size: 14px;
  font-weight: 600;
}

.coll-desc {
  margin-top: 4px;
  font-size: 12px;
  color: var(--text-secondary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.detail-panel {
  display: flex;
  flex-direction: column;
  gap: 20px;
}

.dp-head {
  display: flex;
  align-items: flex-end;
  justify-content: space-between;
  gap: 16px;
  flex-wrap: wrap;
}

.dp-back {
  padding-left: 0;
  margin-bottom: 6px;
}

.dp-title {
  margin: 0;
  font-size: 20px;
  font-weight: 650;
}

.dp-title-row {
  display: flex;
  align-items: center;
  gap: 10px;
}

.create-bar,
.dp-edit-form {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.create-bar {
  margin-bottom: 18px;
  padding: 14px 16px;
}

.create-input,
.dp-edit-input {
  min-width: 180px;
  height: 34px;
}

.dp-sub {
  margin: 4px 0 0;
  color: var(--text-secondary);
  font-size: 13px;
}

.dp-link-box {
  display: flex;
  align-items: center;
  gap: 8px;
}

.dp-id-input {
  width: 148px;
  height: 32px;
}

.linked-card {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.unlink-btn {
  align-self: flex-start;
  font-size: 12px;
  color: var(--text-muted);
}
</style>
