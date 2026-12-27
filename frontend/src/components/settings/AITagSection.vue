<template>
  <div :id="`settings-ai-tags`" class="settings-section">
    <h3>AI 标签</h3>
    <div class="setting-item">
      <label>接口地址</label>
      <input
        type="text"
        v-model.trim="form.ai_tagging_base_url"
        placeholder="https://api.openai.com/v1 或 http://127.0.0.1:1234/v1"
        class="text-input"
      />
    </div>
    <div class="setting-item">
      <label>API Key</label>
      <input
        type="password"
        v-model="form.ai_tagging_api_key"
        placeholder="本地 LM Studio 可留空；云端接口填写 API Key"
        class="text-input"
        autocomplete="off"
      />
    </div>
    <div class="setting-item">
      <label>模型</label>
      <input
        type="text"
        v-model.trim="form.ai_tagging_model"
        placeholder="支持图像理解的模型"
        class="text-input"
      />
    </div>
    <div class="setting-item ai-connection-test">
      <div class="ai-connection-test__row">
        <button type="button" class="btn btn--secondary" :disabled="connectionTesting" data-test="ai-connection-test" @click="testConnection">{{ connectionTesting ? '测试中…' : '测试连接' }}</button>
        <span
          v-if="connectionResult"
          :class="['ai-connection-test__result', connectionResult.ok ? 'ai-connection-test__result--ok' : 'ai-connection-test__result--error']"
          data-test="ai-connection-result"
          role="status"
        >{{ connectionResult.message }}<template v-if="connectionResult.ok && connectionResult.reply">，回复「{{ connectionResult.reply }}」</template></span>
      </div>
    </div>
    <details
      class="setting-item ai-routing-overrides"
      data-test="ai-routing-overrides"
      :open="routingOverridesOpen"
      @toggle="routingOverridesOpen = $event.target.open"
    >
      <summary class="ai-routing-overrides__summary">视觉 / 文本独立覆盖</summary>
      <div class="ai-routing-overrides__body">
        <div class="ai-routing-slot">
          <h4 class="ai-routing-slot__title">视觉模型</h4>
          <div class="setting-item">
            <label>接口地址</label>
            <input
              type="text"
              v-model.trim="form.ai_vision_base_url"
              placeholder="留空沿用默认"
              class="text-input"
              data-test="ai-vision-base-url"
            />
          </div>
          <div class="setting-item">
            <label>API Key</label>
            <input
              type="password"
              v-model="form.ai_vision_api_key"
              placeholder="同主机沿用默认"
              class="text-input"
              autocomplete="off"
              data-test="ai-vision-api-key"
            />
            <p v-if="visionCrossHostKeyHint" class="help-text ai-routing-cross-host-hint" data-test="ai-vision-cross-host-hint">
              跨主机不继承默认 Key
            </p>
          </div>
          <div class="setting-item">
            <label>模型</label>
            <input
              type="text"
              v-model.trim="form.ai_vision_model"
              placeholder="留空沿用默认"
              class="text-input"
              data-test="ai-vision-model"
            />
          </div>
          <div class="ai-connection-test__row">
            <button
              type="button"
              class="btn btn--secondary"
              :disabled="visionTesting"
              data-test="ai-vision-connection-test"
              @click="testCapability('vision')"
            >{{ visionTesting ? '测试中…' : '测试视觉输入' }}</button>
            <span
              v-if="visionResult"
              :class="['ai-connection-test__result', visionResult.ok ? 'ai-connection-test__result--ok' : 'ai-connection-test__result--error']"
              data-test="ai-vision-connection-result"
              role="status"
            >{{ visionResult.message }}<template v-if="visionResult.ok && visionResult.reply">，回复「{{ visionResult.reply }}」</template></span>
          </div>
        </div>

        <div class="ai-routing-slot">
          <h4 class="ai-routing-slot__title">文本模型</h4>
          <div class="setting-item">
            <label>接口地址</label>
            <input
              type="text"
              v-model.trim="form.ai_text_base_url"
              placeholder="留空沿用默认"
              class="text-input"
              data-test="ai-text-base-url"
            />
          </div>
          <div class="setting-item">
            <label>API Key</label>
            <input
              type="password"
              v-model="form.ai_text_api_key"
              placeholder="同主机沿用默认"
              class="text-input"
              autocomplete="off"
              data-test="ai-text-api-key"
            />
            <p v-if="textCrossHostKeyHint" class="help-text ai-routing-cross-host-hint" data-test="ai-text-cross-host-hint">
              跨主机不继承默认 Key
            </p>
          </div>
          <div class="setting-item">
            <label>模型</label>
            <input
              type="text"
              v-model.trim="form.ai_text_model"
              placeholder="留空沿用默认"
              class="text-input"
              data-test="ai-text-model"
            />
          </div>
          <div class="ai-connection-test__row">
            <button
              type="button"
              class="btn btn--secondary"
              :disabled="textTesting"
              data-test="ai-text-connection-test"
              @click="testCapability('text')"
            >{{ textTesting ? '测试中…' : '测试文本连接' }}</button>
            <span
              v-if="textResult"
              :class="['ai-connection-test__result', textResult.ok ? 'ai-connection-test__result--ok' : 'ai-connection-test__result--error']"
              data-test="ai-text-connection-result"
              role="status"
            >{{ textResult.message }}<template v-if="textResult.ok && textResult.reply">，回复「{{ textResult.reply }}」</template></span>
          </div>
        </div>
      </div>
    </details>
    <div class="setting-item ai-output-language">
      <label for="ai-tags-output-language">AI 产物语言</label>
      <select
        id="ai-tags-output-language"
        v-model="form.ai_output_language"
        class="select-input ai-output-language__select"
        data-test="ai-output-language"
      >
        <option value="zh-CN">简体中文（默认）</option>
        <option value="zh-TW">繁體中文</option>
        <option value="en">English</option>
        <option value="ja">日本語</option>
        <option value="ko">한국어</option>
      </select>
      <p class="help-text">控制内容分析、章节摘要、视频问答与新建标签建议的生成语言；匹配已有标签库时保持原标签名。</p>
    </div>
    <div class="setting-item ai-text-capabilities">
      <label>文本能力</label>
      <div class="ai-text-capabilities__checks">
        <label class="checkbox-label">
          <input v-model="form.query_parse_enabled" type="checkbox" data-test="query-parse-enabled" />
          <span>组合搜索解析</span>
        </label>
        <label class="checkbox-label">
          <input v-model="form.chapter_summary_enabled" type="checkbox" data-test="chapter-summary-enabled" />
          <span>字幕章节摘要</span>
        </label>
      </div>
      <div>
        <button type="button" class="btn-link" @click="$emit('open-analysis-section')">视频内容分析与问答设置</button>
      </div>
    </div>
    <div class="setting-grid ai-limits-grid">
      <div class="setting-item">
        <label>单次请求图片上限</label>
        <input
          type="number"
          v-model.number="form.ai_tagging_images_per_request"
          min="1"
          max="100"
          step="1"
          class="number-input"
        />
      </div>
      <div class="setting-item">
        <label>字幕字符上限</label>
        <input
          type="number"
          v-model.number="form.ai_tagging_subtitle_char_limit"
          min="200"
          max="12000"
          step="100"
          class="number-input"
        />
      </div>
      <div class="setting-item">
        <label>后台批量数量</label>
        <input
          type="number"
          v-model.number="form.ai_tagging_startup_batch_size"
          min="1"
          max="100"
          step="1"
          class="number-input"
        />
      </div>
      <div class="setting-item">
        <label>补帧上限</label>
        <input
          type="number"
          v-model.number="form.ai_tagging_max_extra_frames"
          min="1"
          max="100"
          step="1"
          class="number-input"
        />
      </div>
    </div>
    <div class="setting-item ai-suggest-new-tags">
      <label class="checkbox-label">
        <input v-model="form.ai_tagging_suggest_new_tags" type="checkbox" data-test="ai-tagging-suggest-new-tags" />
        <span>允许建议词表外新标签（仅入待审）</span>
      </label>
    </div>
    <div class="setting-item semantic-index-controls">
      <label>语义索引模型</label>
      <input type="text" v-model.trim="form.semantic_embedding_model" class="text-input" placeholder="如 text-embedding-3-small（留空沿用默认）" />
      <details
        class="ai-routing-overrides ai-embedding-overrides"
        data-test="ai-embedding-overrides"
        :open="embeddingOverridesOpen"
        @toggle="embeddingOverridesOpen = $event.target.open"
      >
        <summary class="ai-routing-overrides__summary">向量接口独立覆盖</summary>
        <div class="ai-routing-overrides__body">
          <div class="setting-item">
            <label>接口地址</label>
            <input
              type="text"
              v-model.trim="form.ai_embedding_base_url"
              placeholder="留空沿用默认"
              class="text-input"
              data-test="ai-embedding-base-url"
            />
          </div>
          <div class="setting-item">
            <label>API Key</label>
            <input
              type="password"
              v-model="form.ai_embedding_api_key"
              placeholder="同主机沿用默认"
              class="text-input"
              autocomplete="off"
              data-test="ai-embedding-api-key"
            />
            <p v-if="embeddingCrossHostKeyHint" class="help-text ai-routing-cross-host-hint" data-test="ai-embedding-cross-host-hint">
              跨主机不会自动复用默认 API Key，如该服务需要鉴权请单独填写。
            </p>
          </div>
        </div>
      </details>
      <div class="backup-status" :class="{ 'backup-status--error': semanticIndexStatus && !semanticIndexStatus.available }">
        <strong>{{ semanticIndexStatusText }}</strong>
        <span v-if="semanticIndexStatus?.model">模型 {{ semanticIndexStatus.model }}<template v-if="semanticIndexStatus.dimension"> · {{ semanticIndexStatus.dimension }} 维</template></span>
        <span v-if="semanticIndexStatus?.running || semanticIndexStatus?.completed">进度 {{ semanticIndexStatus.processed || 0 }}/{{ semanticIndexStatus.total || 0 }} · 成功 {{ semanticIndexStatus.succeeded || 0 }} · 跳过 {{ semanticIndexStatus.skipped || 0 }} · 失败 {{ semanticIndexStatus.failed || 0 }}</span>
        <span v-if="semanticIndexStatus?.unavailable">{{ semanticIndexStatus.unavailable }}</span>
      </div>
      <div class="backup-actions">
        <button type="button" class="btn btn--primary" :disabled="semanticIndexStatus?.running || !semanticIndexStatus?.available" @click="startSemanticIndex(false)">开始/继续构建</button>
        <button type="button" class="btn btn--secondary" :disabled="semanticIndexStatus?.running || !semanticIndexStatus?.available" @click="startSemanticIndex(true)">重建索引</button>
        <button v-if="semanticIndexStatus?.running" type="button" class="btn btn--secondary" @click="cancelSemanticIndex">取消</button>
      </div>
      <div class="ai-connection-test__row ai-embedding-probe">
        <button
          type="button"
          class="btn btn--secondary"
          :disabled="embeddingTesting"
          data-test="ai-embedding-connection-test"
          @click="testCapability('embedding')"
        >{{ embeddingTesting ? '测试中…' : '测试向量连接' }}</button>
        <span
          v-if="embeddingResult"
          :class="['ai-connection-test__result', embeddingResult.ok ? 'ai-connection-test__result--ok' : 'ai-connection-test__result--error']"
          data-test="ai-embedding-connection-result"
          role="status"
        >{{ embeddingResultText }}</span>
      </div>
    </div>
    <PhotoAITaskPanel />
  </div>
</template>

<script>
import { GetSemanticIndexStatus, StartSemanticIndex, CancelSemanticIndex, TestAITaggingConnection } from '../../../wailsjs/go/app/App';
import PhotoAITaskPanel from '../PhotoAITaskPanel.vue';
import { confirmAction, notifyError } from '../../utils/feedback.js';
import { videoAnalysisAPI } from '../../utils/videoAnalysisAPI.js';

// 语义索引任务从库里读 AI 接口与 embedding 模型，这几项改了没保存就启动会用旧配置。
export const SEMANTIC_INDEX_FIELDS = [
  'ai_tagging_base_url',
  'ai_tagging_api_key',
  'ai_tagging_model',
  'semantic_embedding_model',
  'ai_embedding_base_url',
  'ai_embedding_api_key'
];

function endpointOrigin(rawURL) {
  const trimmed = String(rawURL || '').trim();
  if (!trimmed) return '';
  try {
    const parsed = new URL(trimmed);
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return '';
    return parsed.origin.toLowerCase();
  } catch {
    return '';
  }
}

function sameEndpointHost(leftURL, rightURL) {
  const left = endpointOrigin(leftURL);
  const right = endpointOrigin(rightURL);
  return Boolean(left && left === right);
}

// AI 标签分区：接口配置、能力分流覆盖、抽帧与字幕预算，以及视频语义索引的启动/取消。
// 图片侧的三个任务面板由 PhotoAITaskPanel 自己管。
export default {
  name: 'AITagSection',
  components: { PhotoAITaskPanel },
  props: {
    form: { type: Object, required: true },
    // (fields, actionLabel) => Promise<boolean>：语义索引用的是已保存的接口与模型配置（D-PC57）。
    ensureSaved: { type: Function, default: null }
  },
  emits: ['open-analysis-section'],
  data() {
    const hasRouting = Boolean(
      String(this.form?.ai_vision_base_url || '').trim() ||
      String(this.form?.ai_vision_api_key || '').trim() ||
      String(this.form?.ai_vision_model || '').trim() ||
      String(this.form?.ai_text_base_url || '').trim() ||
      String(this.form?.ai_text_api_key || '').trim() ||
      String(this.form?.ai_text_model || '').trim()
    );
    const hasEmbedding = Boolean(
      String(this.form?.ai_embedding_base_url || '').trim() ||
      String(this.form?.ai_embedding_api_key || '').trim()
    );
    return {
      semanticIndexStatus: null,
      semanticIndexStatusOff: null,
      connectionTesting: false,
      connectionResult: null,
      visionTesting: false,
      visionResult: null,
      textTesting: false,
      textResult: null,
      embeddingTesting: false,
      embeddingResult: null,
      routingOverridesOpen: hasRouting,
      embeddingOverridesOpen: hasEmbedding
    };
  },
  watch: {
    hasRoutingOverrides(val) {
      if (val) this.routingOverridesOpen = true;
    },
    hasEmbeddingOverrides(val) {
      if (val) this.embeddingOverridesOpen = true;
    }
  },
  mounted() {
    this.loadSemanticIndexStatus();
    if (window.runtime?.EventsOn) {
      const semanticOff = window.runtime.EventsOn('semantic-index-state', (status) => {
        this.semanticIndexStatus = { ...(this.semanticIndexStatus || {}), ...(status || {}) };
      });
      if (typeof semanticOff === 'function') this.semanticIndexStatusOff = semanticOff;
    }
  },
  beforeUnmount() {
    this.semanticIndexStatusOff?.();
  },
  computed: {
    hasRoutingOverrides() {
      return Boolean(
        String(this.form?.ai_vision_base_url || '').trim() ||
        String(this.form?.ai_vision_api_key || '').trim() ||
        String(this.form?.ai_vision_model || '').trim() ||
        String(this.form?.ai_text_base_url || '').trim() ||
        String(this.form?.ai_text_api_key || '').trim() ||
        String(this.form?.ai_text_model || '').trim()
      );
    },
    hasEmbeddingOverrides() {
      return Boolean(
        String(this.form?.ai_embedding_base_url || '').trim() ||
        String(this.form?.ai_embedding_api_key || '').trim()
      );
    },
    visionCrossHostKeyHint() {
      return this.isCrossHostBlankKey(this.form?.ai_vision_base_url, this.form?.ai_vision_api_key);
    },
    textCrossHostKeyHint() {
      return this.isCrossHostBlankKey(this.form?.ai_text_base_url, this.form?.ai_text_api_key);
    },
    embeddingCrossHostKeyHint() {
      return this.isCrossHostBlankKey(this.form?.ai_embedding_base_url, this.form?.ai_embedding_api_key);
    },
    embeddingResultText() {
      const result = this.embeddingResult;
      if (!result) return '';
      const base = result.message || (result.ok ? '向量接口正常' : '测试失败');
      if (result.ok && Number(result.dimension) > 0 && !base.includes(String(result.dimension))) {
        return `${base}（${result.dimension} 维）`;
      }
      return base;
    },
    semanticIndexStatusText() {
      const status = this.semanticIndexStatus;
      if (!status) return '正在读取语义索引状态…';
      if (!status.available) return '语义索引不可用';
      if (status.running) return '语义索引构建中';
      if (status.needs_rebuild) return '模型或维度已变化，需要重建';
      if (status.cancelled) return '语义索引构建已取消，可继续';
      if (status.completed) return '语义索引构建完成';
      return '语义索引可用，尚未构建';
    }
  },
  methods: {
    isCrossHostBlankKey(overrideURL, overrideKey) {
      const slotOrigin = endpointOrigin(overrideURL);
      if (!slotOrigin || String(overrideKey || '').trim()) return false;
      const defaultOrigin = endpointOrigin(this.form?.ai_tagging_base_url);
      return Boolean(defaultOrigin && slotOrigin !== defaultOrigin);
    },
    buildCapabilityProbeInput(slot) {
      const defaultBase = String(this.form?.ai_tagging_base_url || '').trim();
      const defaultKey = String(this.form?.ai_tagging_api_key || '').trim();
      const defaultModel = String(this.form?.ai_tagging_model || '').trim();

      let slotBase = '';
      let slotKey = '';
      let slotModel = '';
      if (slot === 'vision') {
        slotBase = String(this.form?.ai_vision_base_url || '').trim();
        slotKey = String(this.form?.ai_vision_api_key || '').trim();
        slotModel = String(this.form?.ai_vision_model || '').trim();
      } else if (slot === 'text') {
        slotBase = String(this.form?.ai_text_base_url || '').trim();
        slotKey = String(this.form?.ai_text_api_key || '').trim();
        slotModel = String(this.form?.ai_text_model || '').trim();
      } else if (slot === 'embedding') {
        slotBase = String(this.form?.ai_embedding_base_url || '').trim();
        slotKey = String(this.form?.ai_embedding_api_key || '').trim();
        slotModel = String(this.form?.semantic_embedding_model || '').trim();
      }

      const baseURL = slotBase || defaultBase;
      const apiKey = slotKey || (!slotBase || sameEndpointHost(slotBase, defaultBase) ? defaultKey : '');
      const model = slotModel || defaultModel;

      if (slot === 'embedding') {
        return { slot: 'embedding', base_url: baseURL, api_key: apiKey, model };
      }
      return {
        slot,
        base_url: baseURL,
        api_key: apiKey,
        model,
        check_vision: slot === 'vision'
      };
    },
    async testCapability(slot) {
      const busyKey = `${slot}Testing`;
      const resultKey = `${slot}Result`;
      this[busyKey] = true;
      this[resultKey] = null;
      try {
        this[resultKey] = await videoAnalysisAPI.testCapabilityConnection(this.buildCapabilityProbeInput(slot));
      } catch (err) {
        const message = err instanceof Error ? err.message : String(err);
        this[resultKey] = { ok: false, message: '测试失败：' + message };
      } finally {
        this[busyKey] = false;
      }
    },
    // 用表单当前值测，不要求先保存；返回值只回显地址与模型，不含 Key。
    async testConnection() {
      this.connectionTesting = true;
      this.connectionResult = null;
      try {
        this.connectionResult = await TestAITaggingConnection({
          base_url: this.form.ai_tagging_base_url || '',
          api_key: this.form.ai_tagging_api_key || '',
          model: this.form.ai_tagging_model || ''
        });
      } catch (err) {
        this.connectionResult = { ok: false, message: '测试失败：' + err };
      } finally {
        this.connectionTesting = false;
      }
    },
    async loadSemanticIndexStatus() {
      try {
        this.semanticIndexStatus = await GetSemanticIndexStatus();
      } catch (err) {
        this.semanticIndexStatus = { available: false, unavailable: String(err) };
      }
    },
    async startSemanticIndex(rebuild) {
      if (typeof this.ensureSaved === 'function' &&
        !await this.ensureSaved(SEMANTIC_INDEX_FIELDS, rebuild ? '重建语义索引' : '构建语义索引')) return;
      if (rebuild && !await confirmAction({ title: '重建语义索引', message: '重建会为当前模型重新请求全部视频的 embedding。继续吗？', confirmText: '重建' })) return;
      try {
        this.semanticIndexStatus = { ...(this.semanticIndexStatus || {}), ...(await StartSemanticIndex({ rebuild })) };
      } catch (err) {
        notifyError((rebuild ? '重建' : '启动') + '语义索引失败：' + err);
        await this.loadSemanticIndexStatus();
      }
    },
    async cancelSemanticIndex() {
      try {
        await CancelSemanticIndex();
        await this.loadSemanticIndexStatus();
      } catch (err) {
        notifyError('取消语义索引失败：' + err);
      }
    },
  }
};
</script>

<style scoped>
.ai-connection-test__row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 12px;
}

.ai-connection-test__result {
  min-width: 0;
  font-size: var(--fs-secondary);
  overflow-wrap: anywhere;
}

.ai-connection-test__result--ok { color: var(--success-color); }
.ai-connection-test__result--error { color: var(--danger-color); }

.ai-routing-overrides {
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
  padding: var(--space-3) var(--space-4);
}

.ai-routing-overrides__summary {
  cursor: pointer;
  color: var(--text-primary);
  font-size: var(--fs-secondary);
  font-weight: var(--fw-semibold);
}

.ai-routing-overrides__body {
  display: grid;
  gap: var(--space-4);
  margin-top: var(--space-3);
}

.ai-routing-slot {
  display: grid;
  gap: var(--space-2);
  padding-top: var(--space-3);
  border-top: 1px solid var(--hairline-faint);
}

.ai-routing-slot:first-child {
  padding-top: 0;
  border-top: 0;
}

.ai-routing-slot__title {
  margin: 0;
  color: var(--text-primary);
  font-size: var(--fs-body);
  font-weight: var(--fw-semibold);
}

.ai-routing-slot .setting-item,
.ai-embedding-overrides .setting-item {
  margin-bottom: var(--space-2);
}

.ai-routing-cross-host-hint {
  color: var(--warning-text);
}

.ai-text-capabilities {
  display: grid;
  gap: var(--space-2);
}

.ai-text-capabilities > label {
  margin-bottom: 2px;
}

.ai-text-capabilities__checks {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: var(--space-2);
}

.ai-text-capabilities__checks .checkbox-label {
  margin-bottom: 0;
}

.ai-limits-grid {
  grid-template-columns: repeat(2, minmax(180px, 1fr));
}

@media (max-width: 760px) {
  .ai-limits-grid {
    grid-template-columns: 1fr;
  }
}

.ai-suggest-new-tags {
  margin-top: 0;
}

.ai-embedding-overrides {
  margin: var(--space-3) 0;
}

.ai-embedding-probe {
  margin-top: var(--space-3);
}
</style>
