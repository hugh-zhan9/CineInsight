<template>
  <div class="settings-view">
    <header class="page-header">
      <h1 class="page-title">设置</h1>
      <div class="segmented">
        <button
          v-for="t in tabs"
          :key="t.key"
          type="button"
          class="seg-btn"
          :class="{ active: activeTab === t.key }"
          @click="activeTab = t.key"
        >
          {{ t.label }}
        </button>
      </div>
    </header>

    <div v-if="loading && !loaded" class="empty-state">加载设置中…</div>

    <div v-else class="settings-body">
      <!-- 1. 片库 -->
      <section v-if="activeTab === 'library'" class="panel setting-stack">
        <div class="section-header">
          <h2 class="section-title">视频扫描目录</h2>
          <button type="button" class="btn btn-primary btn-sm" @click="openFolderBrowser('video')">
            <Icon name="folder" :size="14" />
            浏览服务端目录
          </button>
        </div>

        <div v-if="videoDirs.length === 0" class="mini-empty">尚未添加视频目录</div>
        <div v-else class="dir-list">
          <div v-for="dir in videoDirs" :key="dir.id" class="dir-row">
            <div class="dir-info">
              <div class="dir-alias">{{ dir.alias || dir.path }}</div>
              <div class="dir-path">{{ dir.path }}</div>
            </div>
            <button type="button" class="btn btn-danger btn-sm" @click="removeDirectory(dir.id, 'video')">
              移除
            </button>
          </div>
        </div>

        <div class="divider"></div>

        <div class="section-header">
          <h2 class="section-title">照片扫描目录</h2>
          <button type="button" class="btn btn-secondary btn-sm" @click="openFolderBrowser('image')">
            <Icon name="folder" :size="14" />
            添加照片目录
          </button>
        </div>

        <div v-if="imageDirs.length === 0" class="mini-empty">尚未添加照片目录</div>
        <div v-else class="dir-list">
          <div v-for="dir in imageDirs" :key="dir.id" class="dir-row">
            <div class="dir-info">
              <div class="dir-alias">{{ dir.alias || dir.path }}</div>
              <div class="dir-path">{{ dir.path }}</div>
            </div>
            <button type="button" class="btn btn-danger btn-sm" @click="removeDirectory(dir.id, 'image')">
              移除
            </button>
          </div>
        </div>

        <div class="divider"></div>

        <div class="toggle-row">
          <div>
            <div class="field-title">启动时自动增量扫描</div>
            <div class="field-sub">服务端启动后检查新增与变更文件</div>
          </div>
          <button
            type="button"
            class="switch"
            :class="{ on: form.auto_scan_on_startup }"
            @click="toggleSetting('auto_scan_on_startup')"
          >
            <span class="switch-knob"></span>
          </button>
        </div>

        <div class="toggle-row">
          <div>
            <div class="field-title">实时监听片库目录</div>
            <div class="field-sub">检测到新文件写入时自动入库</div>
          </div>
          <button
            type="button"
            class="switch"
            :class="{ on: form.library_watch_enabled }"
            @click="toggleSetting('library_watch_enabled')"
          >
            <span class="switch-knob"></span>
          </button>
        </div>
      </section>

      <!-- 2. 播放 -->
      <section v-else-if="activeTab === 'playback'" class="panel setting-stack">
        <h2 class="section-title">续播模式</h2>
        <div class="radio-grid">
          <button
            v-for="opt in resumeOptions"
            :key="opt.value"
            type="button"
            class="radio-card"
            :class="{ active: form.playback_resume_mode === opt.value }"
            @click="savePatch({ playback_resume_mode: opt.value })"
          >
            <div class="radio-title">{{ opt.label }}</div>
            <div class="radio-desc">{{ opt.desc }}</div>
          </button>
        </div>
      </section>

      <!-- 3. AI -->
      <section v-else-if="activeTab === 'ai'" class="panel setting-stack">
        <div class="form-grid">
          <label class="field">
            <span class="field-label">API Base URL</span>
            <input
              v-model="form.ai_tagging_base_url"
              class="input"
              placeholder="https://api.openai.com/v1"
            />
          </label>

          <label class="field">
            <span class="field-label">模型名称</span>
            <input
              v-model="form.ai_tagging_model"
              class="input"
              placeholder="gpt-4o / gemini-2.5-flash / qwen-vl-max"
            />
          </label>

          <label class="field field-full">
            <span class="field-label">API Key</span>
            <input
              v-model="aiApiKeyInput"
              type="password"
              class="input"
              :placeholder="hasExistingApiKey ? '已配置密钥（留空保持不变）' : 'sk-...'"
            />
          </label>

          <label class="field">
            <span class="field-label">AI 产物语言</span>
            <select v-model="form.ai_output_language" class="select">
              <option value="zh-CN">简体中文</option>
              <option value="zh-TW">繁體中文</option>
              <option value="en">English</option>
              <option value="ja">日本語</option>
              <option value="ko">한국어</option>
            </select>
          </label>

          <label class="field">
            <span class="field-label">默认分析档位</span>
            <select v-model="form.content_analysis_quality_tier" class="select">
              <option value="economy">省流</option>
              <option value="balanced">均衡</option>
              <option value="detailed">精细</option>
            </select>
          </label>
        </div>

        <div class="toggle-row">
          <div>
            <div class="field-title">启用内容分析（人文观影导览）</div>
            <div class="field-sub">为影片生成摘要、高能看点与时间线</div>
          </div>
          <button
            type="button"
            class="switch"
            :class="{ on: form.content_analysis_enabled }"
            @click="form.content_analysis_enabled = !form.content_analysis_enabled"
          >
            <span class="switch-knob"></span>
          </button>
        </div>

        <div class="toggle-row">
          <div>
            <div class="field-title">AI 打标建议新标签</div>
            <div class="field-sub">允许模型在现有标签库之外提议新标签（进入待审队列）</div>
          </div>
          <button
            type="button"
            class="switch"
            :class="{ on: form.ai_tagging_suggest_new_tags }"
            @click="form.ai_tagging_suggest_new_tags = !form.ai_tagging_suggest_new_tags"
          >
            <span class="switch-knob"></span>
          </button>
        </div>

        <div class="ai-actions">
          <button type="button" class="btn btn-primary" :disabled="saving" @click="saveAISettings">
            {{ saving ? '保存中…' : '保存 AI 设置' }}
          </button>
          <button type="button" class="btn btn-secondary" :disabled="probing" @click="probeConnection">
            {{ probing ? '测试中…' : '测试连接' }}
          </button>
          <span
            v-if="probeResult"
            class="status-badge"
            :class="probeResult.ok ? 'ok' : 'err'"
          >
            {{ probeResult.ok ? `连接成功 · ${probeResult.latency_ms}ms` : probeResult.message || '连接失败' }}
          </span>
        </div>
      </section>

      <!-- 4. 连接 -->
      <section v-else-if="activeTab === 'connect'" class="panel setting-stack">
        <div class="toggle-row">
          <div>
            <div class="field-title">移动端 / iOS 局域网访问</div>
            <div class="field-sub">
              {{
                pairing?.running
                  ? `运行中 · ${pairing.host || 'LAN'}:${pairing.port}`
                  : '开启后可通过 iOS 客户端扫码连接'
              }}
            </div>
          </div>
          <button
            type="button"
            class="switch"
            :class="{ on: Boolean(pairing?.enabled) }"
            :disabled="mobileBusy"
            @click="toggleMobileEnabled"
          >
            <span class="switch-knob"></span>
          </button>
        </div>

        <div v-if="pairing?.enabled" class="pairing-grid">
          <div class="qr-card">
            <img v-if="pairingQR" :src="pairingQR" alt="iOS 配对二维码" class="qr-img" />
            <div v-else class="qr-placeholder">{{ pairing.pairing_uri ? '请复制配对地址' : '暂无二维码' }}</div>
          </div>
          <div class="pairing-info">
            <div class="field-label">配对地址（Pairing URI）</div>
            <div class="uri-box">
              <code class="uri-code">{{ pairing.pairing_uri || '未生成' }}</code>
              <button
                v-if="pairing.pairing_uri"
                type="button"
                class="btn btn-secondary btn-sm"
                @click="copyURI"
              >
                <Icon name="copy" :size="14" />
                复制
              </button>
            </div>

            <div class="pin-block">
              <div class="field-label">访问 PIN 码（{{ pairing.pin_set ? '已设置' : '未设置' }}）</div>
              <div class="pin-row">
                <input
                  v-model="pinInput"
                  type="password"
                  class="input pin-input"
                  placeholder="至少 4 位数字或字符"
                />
                <button
                  type="button"
                  class="btn btn-primary btn-sm"
                  :disabled="mobileBusy || pinInput.trim().length < 4"
                  @click="savePIN"
                >
                  设置 PIN
                </button>
                <button
                  v-if="pairing.pin_set"
                  type="button"
                  class="btn btn-danger btn-sm"
                  :disabled="mobileBusy"
                  @click="clearPIN"
                >
                  清除 PIN
                </button>
              </div>
            </div>
          </div>
        </div>
      </section>

      <!-- 5. 数据 -->
      <section v-else-if="activeTab === 'data'" class="panel setting-stack">
        <div class="section-header">
          <div>
            <h2 class="section-title">
              数据库与备份
              <span class="status-badge amber">{{ (dbInfo.backend || 'sqlite').toUpperCase() }}</span>
            </h2>
          </div>
          <button type="button" class="btn btn-primary btn-sm" :disabled="backupBusy" @click="triggerBackup">
            {{ backupBusy ? '备份中…' : '立即备份' }}
          </button>
        </div>

        <div v-if="backups.length === 0" class="mini-empty">暂无数据库备份文件</div>
        <div v-else class="dir-list">
          <div v-for="b in backups" :key="b.name" class="dir-row">
            <div class="dir-info">
              <div class="dir-alias">{{ b.name }}</div>
              <div class="dir-path tabular">
                {{ formatBytes(b.size) }} · {{ formatDateTime(b.created_at) }}
              </div>
            </div>
            <span class="status-badge ok">可用</span>
          </div>
        </div>
      </section>
    </div>

    <FolderBrowserModal
      v-if="browserTargetKind"
      @close="browserTargetKind = ''"
      @select="onFolderSelected"
    />
  </div>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
import qrcode from 'qrcode-generator'
import { api } from '../api/client'
import { formatBytes, formatDateTime } from '../utils/format'
import FolderBrowserModal from '../components/FolderBrowserModal.vue'
import Icon from '../components/Icon.vue'

const emit = defineEmits(['toast'])

const tabs = [
  { key: 'library', label: '片库' },
  { key: 'playback', label: '播放' },
  { key: 'ai', label: 'AI' },
  { key: 'connect', label: '连接' },
  { key: 'data', label: '数据' },
]

const resumeOptions = [
  { value: 'resume', label: '智能续播', desc: '自动从上次观看位置继续播放' },
  { value: 'restart_watched', label: '已看重播', desc: '未看完接着播，已看完从头开始' },
  { value: 'restart', label: '总是从头', desc: '每次打开影片都从开头播放' },
]

const activeTab = ref('library')
const loading = ref(true)
const loaded = ref(false)
const saving = ref(false)
const probing = ref(false)
const mobileBusy = ref(false)
const backupBusy = ref(false)

const videoDirs = ref([])
const imageDirs = ref([])
const browserTargetKind = ref('')

const pairing = ref(null)
const pairingQR = computed(() => {
  const info = pairing.value
  if (!info?.enabled) return ''
  if (info.qr_code) return info.qr_code
  if (!info.pairing_uri) return ''

  // Windows 仅提供配对地址。地址含访问令牌，必须在本机编码。
  try {
    const qr = qrcode(0, 'M')
    qr.addData(info.pairing_uri)
    qr.make()
    return qr.createDataURL(6)
  } catch {
    return ''
  }
})
const pinInput = ref('')
const dbInfo = reactive({ backend: 'sqlite' })
const backups = ref([])
const probeResult = ref(null)

const hasExistingApiKey = ref(false)
const aiApiKeyInput = ref('')

const form = reactive({
  auto_scan_on_startup: false,
  library_watch_enabled: false,
  playback_resume_mode: 'resume',
  ai_tagging_base_url: '',
  ai_tagging_model: '',
  ai_output_language: 'zh-CN',
  content_analysis_quality_tier: 'balanced',
  content_analysis_enabled: false,
  ai_tagging_suggest_new_tags: false,
})

function hydrateSettings(res) {
  const s = res?.settings || {}
  form.auto_scan_on_startup = Boolean(s.auto_scan_on_startup)
  form.library_watch_enabled = Boolean(s.library_watch_enabled)
  form.playback_resume_mode = s.playback_resume_mode || 'resume'
  form.ai_tagging_base_url = s.ai_tagging_base_url || ''
  form.ai_tagging_model = s.ai_tagging_model || ''
  form.ai_output_language = s.ai_output_language || 'zh-CN'
  form.content_analysis_quality_tier = s.content_analysis_quality_tier || 'balanced'
  form.content_analysis_enabled = Boolean(s.content_analysis_enabled)
  form.ai_tagging_suggest_new_tags = Boolean(s.ai_tagging_suggest_new_tags)
  hasExistingApiKey.value = Boolean(
    s.ai_tagging_api_key || res?.routing?.vision?.available || res?.routing?.text?.available,
  )
  aiApiKeyInput.value = ''

  pairing.value = res?.pairing || null
  dbInfo.backend = res?.database?.backend || 'sqlite'
  backups.value = Array.isArray(res?.database?.backups) ? res.database.backups : []
}

async function loadAll() {
  loading.value = true
  try {
    const [settingsRes, dirsRes] = await Promise.all([
      api.getSettings(),
      api.getDirectories().catch(() => ({ video_directories: [], image_directories: [] })),
    ])
    hydrateSettings(settingsRes)
    videoDirs.value = Array.isArray(dirsRes?.video_directories) ? dirsRes.video_directories : []
    imageDirs.value = Array.isArray(dirsRes?.image_directories) ? dirsRes.image_directories : []
    loaded.value = true
  } catch (err) {
    emit('toast', { text: err?.message || '加载设置失败', type: 'error' })
  } finally {
    loading.value = false
  }
}

async function savePatch(patch) {
  saving.value = true
  try {
    const res = await api.updateSettings(patch)
    hydrateSettings(res)
    emit('toast', { text: '设置已保存', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '保存设置失败', type: 'error' })
  } finally {
    saving.value = false
  }
}

function toggleSetting(key) {
  const next = !form[key]
  form[key] = next
  savePatch({ [key]: next })
}

async function saveAISettings() {
  const patch = {
    ai_tagging_base_url: form.ai_tagging_base_url.trim(),
    ai_tagging_model: form.ai_tagging_model.trim(),
    ai_output_language: form.ai_output_language,
    content_analysis_quality_tier: form.content_analysis_quality_tier,
    content_analysis_enabled: form.content_analysis_enabled,
    ai_tagging_suggest_new_tags: form.ai_tagging_suggest_new_tags,
  }
  if (aiApiKeyInput.value.trim()) {
    patch.ai_tagging_api_key = aiApiKeyInput.value.trim()
  }
  await savePatch(patch)
}

async function probeConnection() {
  probing.value = true
  probeResult.value = null
  try {
    probeResult.value = await api.probeAI({
      slot: 'vision',
      base_url: form.ai_tagging_base_url.trim(),
      api_key: aiApiKeyInput.value.trim(),
      model: form.ai_tagging_model.trim(),
      check_vision: true,
    })
  } catch (err) {
    probeResult.value = { ok: false, message: err?.message || '连接失败' }
  } finally {
    probing.value = false
  }
}

function openFolderBrowser(kind) {
  browserTargetKind.value = kind
}

async function onFolderSelected({ path, alias }) {
  const kind = browserTargetKind.value
  browserTargetKind.value = ''
  if (!path) return
  try {
    const res = await api.addDirectory({ kind, path, alias })
    videoDirs.value = Array.isArray(res?.video_directories) ? res.video_directories : videoDirs.value
    imageDirs.value = Array.isArray(res?.image_directories) ? res.image_directories : imageDirs.value
    emit('toast', { text: '已添加扫描目录', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '添加目录失败', type: 'error' })
  }
}

async function removeDirectory(id, kind) {
  try {
    await api.deleteDirectory(id, kind)
    if (kind === 'video') {
      videoDirs.value = videoDirs.value.filter((d) => d.id !== id)
    } else {
      imageDirs.value = imageDirs.value.filter((d) => d.id !== id)
    }
    emit('toast', { text: '已移除目录', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '移除目录失败', type: 'error' })
  }
}

async function toggleMobileEnabled() {
  mobileBusy.value = true
  try {
    pairing.value = await api.updateMobileAccess({ enabled: !pairing.value?.enabled })
  } catch (err) {
    emit('toast', { text: err?.message || '切换失败', type: 'error' })
  } finally {
    mobileBusy.value = false
  }
}

async function savePIN() {
  mobileBusy.value = true
  try {
    pairing.value = await api.updateMobileAccess({
      enabled: Boolean(pairing.value?.enabled),
      pin: pinInput.value.trim(),
    })
    pinInput.value = ''
    emit('toast', { text: 'PIN 已更新', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '设置 PIN 失败', type: 'error' })
  } finally {
    mobileBusy.value = false
  }
}

async function clearPIN() {
  mobileBusy.value = true
  try {
    pairing.value = await api.updateMobileAccess({
      enabled: Boolean(pairing.value?.enabled),
      clear_pin: true,
    })
    emit('toast', { text: 'PIN 已清除', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '清除 PIN 失败', type: 'error' })
  } finally {
    mobileBusy.value = false
  }
}

async function copyURI() {
  if (!pairing.value?.pairing_uri) return
  try {
    await navigator.clipboard.writeText(pairing.value.pairing_uri)
    emit('toast', { text: '已复制配对地址', type: 'success' })
  } catch {
    emit('toast', { text: '请手动选中复制', type: 'error' })
  }
}

async function triggerBackup() {
  backupBusy.value = true
  try {
    const res = await api.createBackup()
    if (Array.isArray(res?.backups)) {
      backups.value = res.backups
    }
    emit('toast', { text: '数据库备份已创建', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '备份失败', type: 'error' })
  } finally {
    backupBusy.value = false
  }
}

onMounted(loadAll)
</script>

<style scoped>
.settings-view {
  max-width: 920px;
}

.settings-body {
  width: 100%;
}

.setting-stack {
  display: flex;
  flex-direction: column;
  gap: 18px;
}

.divider {
  height: 1px;
  background: var(--border-hairline);
}

.mini-empty {
  padding: 18px 12px;
  color: var(--text-muted);
  font-size: 13px;
}

.dir-list {
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.dir-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  padding: 12px 14px;
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}

.dir-info {
  min-width: 0;
}

.dir-alias {
  font-size: 14px;
  font-weight: 600;
}

.dir-path {
  margin-top: 2px;
  font-family: var(--font-mono);
  font-size: 12px;
  color: var(--text-muted);
  word-break: break-all;
}

.toggle-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
}

.field-title {
  font-size: 14px;
  font-weight: 560;
}

.field-sub {
  margin-top: 2px;
  font-size: 12.5px;
  color: var(--text-muted);
}

.radio-grid {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(210px, 1fr));
  gap: 12px;
}

.radio-card {
  padding: 16px;
  border-radius: 14px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  text-align: left;
  transition: border-color 0.16s ease, background 0.16s ease;
}

.radio-card.active {
  background: var(--amber-soft);
  border-color: var(--amber-border);
}

.radio-title {
  font-size: 14px;
  font-weight: 650;
  color: var(--text-primary);
}

.radio-desc {
  margin-top: 5px;
  font-size: 12.5px;
  color: var(--text-secondary);
}

.form-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 14px;
}

.field {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.field-full {
  grid-column: 1 / -1;
}

.field-label {
  font-size: 12.5px;
  font-weight: 600;
  color: var(--text-secondary);
}

.ai-actions {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
  padding-top: 4px;
}

.pairing-grid {
  display: grid;
  grid-template-columns: 184px minmax(0, 1fr);
  gap: 22px;
  align-items: start;
}

.qr-card {
  width: 184px;
  height: 184px;
  padding: 12px;
  border-radius: 16px;
  background: #fff;
  display: grid;
  place-items: center;
}

.qr-img {
  width: 100%;
  height: 100%;
  object-fit: contain;
  image-rendering: pixelated;
}

.qr-placeholder {
  color: #555;
  font-size: 12.5px;
}

.pairing-info {
  display: flex;
  flex-direction: column;
  gap: 16px;
}

.uri-box {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 10px 12px;
  border-radius: 11px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}

.uri-code {
  flex: 1;
  font-family: var(--font-mono);
  font-size: 12px;
  color: var(--amber-bright);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.pin-block {
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.pin-row {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.pin-input {
  width: 210px;
  height: 32px;
}

@media (max-width: 720px) {
  .form-grid,
  .pairing-grid {
    grid-template-columns: 1fr;
  }
}
</style>
