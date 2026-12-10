<template>
  <div :id="`settings-mobile`" class="settings-section">
    <h3>手机端浏览</h3>

    <!-- 老库升级后服务默认仍开着（D-PC45 保持现状），这时还没有 PIN 就提醒一次；
         关掉提示只记在本机（localStorage），不新增数据库列。 -->
    <AppBanner
      v-if="pinBannerVisible"
      class="short-feed-pin-banner"
      tone="warning"
      title="手机端访问已开启，但还没有设置 PIN"
      message="同一局域网里的任何设备都能打开，并可以收藏或删除视频。建议设置 PIN。"
      data-test="short-feed-pin-banner"
    >
      <template #actions>
        <button type="button" class="btn btn--secondary btn--sm" data-test="short-feed-pin-banner-dismiss" @click="dismissPinBanner">不再提示</button>
      </template>
    </AppBanner>

    <div class="setting-item">
      <label class="checkbox-label">
        <input
          type="checkbox"
          data-test="short-feed-enabled-toggle"
          :checked="shortFeedEnabled"
          :disabled="toggleBusy || !accessLoaded"
          @change="toggleShortFeed($event)"
        />
        <span>开启手机端访问</span>
      </label>
      <p class="help-text">开关即时生效：关闭后立刻停止监听，手机上再也打不开；不需要点「保存所有设置」。</p>
      <p v-if="toggleError" class="settings-error" role="alert" data-test="short-feed-toggle-error">{{ toggleError }}</p>
    </div>

    <div class="short-feed-status">
      <div class="short-feed-status-main">
        <strong>{{ shortFeedStatusText }}</strong>
        <!-- 主位放手机该输的局域网地址；127.0.0.1 只有这台机器自己能开，
             顶在"手机端浏览"下面会让人拿着手机去试一个必然连不上的地址。 -->
        <template v-if="shortFeedStatus && shortFeedStatus.running">
          <span v-if="shortFeedPhoneURL" class="short-feed-url short-feed-url--primary" data-test="short-feed-phone-url">{{ shortFeedPhoneURL }}</span>
          <span v-else class="short-feed-hint" data-test="short-feed-no-lan">没找到局域网地址，手机连不上；检查这台电脑是否连着 Wi-Fi 或有线网。</span>
        </template>
        <span v-else-if="shortFeedStatus && shortFeedStatus.startup_error">{{ shortFeedStatus.startup_error }}</span>
        <span v-else-if="accessLoaded && !shortFeedEnabled">手机端访问已关闭。</span>
        <span v-else>手机端浏览服务状态未知</span>
      </div>
      <div class="short-feed-actions">
        <button type="button" class="btn btn--secondary" @click="refreshAll">刷新</button>
        <button
          v-if="shortFeedStatus && shortFeedStatus.running"
          type="button"
          class="btn btn--primary"
          @click="openShortFeed"
        >
          打开
        </button>
      </div>
    </div>
    <!-- 手机扫码即可打开（D-PC47）。非 macOS 平台后端返回空串，这里就不显示。 -->
    <div v-if="qrCode && shortFeedStatus && shortFeedStatus.running" class="short-feed-qr" data-test="short-feed-qr">
      <img :src="qrCode" alt="手机扫码打开手机端浏览" />
      <span>用手机相机扫码打开上面的地址。</span>
    </div>
    <!-- 127.0.0.1 不出现在界面上：这一节的用途就是"手机上输哪个地址"，
         环回地址只在「打开」按钮内部使用。多网卡时其余的作为备用地址列出。 -->
    <div v-if="shortFeedAlternateURLs.length" class="short-feed-lan-list">
      <div v-for="url in shortFeedAlternateURLs" :key="url" class="short-feed-url" data-test="short-feed-alt-url">
        备用地址：{{ url }}
      </div>
    </div>

    <!-- iOS 原生客户端独立 HTTPS 配对（固定证书 TLS 端口 18445） -->
    <div class="setting-item ios-pairing-block" data-test="ios-pairing-section">
      <div class="ios-pairing-header">
        <div>
          <label>iOS 客户端配对（固定证书 HTTPS）</label>
          <p class="help-text" data-test="ios-pairing-status">{{ iosPairingStatusText }}</p>
        </div>
        <div class="ios-pairing-actions">
          <button
            v-if="iosPairing?.pairing_uri"
            type="button"
            class="btn btn--secondary btn--sm"
            data-test="ios-pairing-copy"
            @click="copyIOSPairingURI"
          >复制配对链接</button>
          <button
            type="button"
            class="btn btn--danger btn--sm"
            :disabled="iosPairingBusy || !shortFeedEnabled"
            data-test="ios-pairing-reset"
            @click="resetIOSPairing"
          >重置配对</button>
        </div>
      </div>
      <div v-if="iosPairing?.running && iosPairing?.qr_code" class="short-feed-qr ios-pairing-qr" data-test="ios-pairing-qr">
        <img :src="iosPairing.qr_code" alt="iOS 客户端扫码配对二维码" />
        <div class="ios-pairing-meta">
          <span>在 iPhone 端「析微影策」打开扫码配对，无需数据线即可建立局域网固定证书连接。</span>
          <span v-if="iosPairing.host" class="ios-pairing-code">地址：https://{{ iosPairing.host }}:{{ iosPairing.port }}</span>
          <span v-if="iosPairing.fingerprint" class="ios-pairing-code">证书指纹：{{ iosPairing.fingerprint.slice(0, 16) }}…</span>
        </div>
      </div>
      <p v-if="iosPairingMessage" :class="['help-text', { 'settings-error': iosPairingMessageIsError }]" data-test="ios-pairing-message">{{ iosPairingMessage }}</p>
    </div>

    <!-- 访问 PIN（D-PC45）：6–32 个字符；设置、修改、清除都会让已登录的手机重新输入。
         输入框不设 maxlength（m6）：粘贴超长的 PIN 会被静默截断，用户以为设的是整串，实际存的是前 32 个字符；
         超长靠下面的提示与保存时的校验挡住。 -->
    <div class="setting-item short-feed-pin" data-test="short-feed-pin">
      <label for="short-feed-pin-input">访问 PIN</label>
      <p class="help-text" data-test="short-feed-pin-state">{{ pinStateText }}</p>
      <div class="short-feed-pin-row">
        <input
          id="short-feed-pin-input"
          v-model="pinInput"
          type="password"
          class="text-input"
          autocomplete="new-password"
          :placeholder="accessStatus?.pin_set ? '输入新的 PIN' : '6–32 个字符'"
          :disabled="pinBusy || !accessLoaded"
          data-test="short-feed-pin-input"
        />
        <button type="button" class="btn btn--primary" :disabled="pinBusy || !accessLoaded" data-test="short-feed-pin-save" @click="savePIN">
          {{ accessStatus?.pin_set ? '修改 PIN' : '设置 PIN' }}
        </button>
        <button
          v-if="accessStatus?.pin_set"
          type="button"
          class="btn btn--danger"
          :disabled="pinBusy"
          data-test="short-feed-pin-clear"
          @click="clearPIN"
        >清除 PIN</button>
      </div>
      <p v-if="pinInputTooLong" class="help-text settings-error" role="alert" data-test="short-feed-pin-length-hint">{{ pinInputTooLong }}</p>
      <p v-if="pinMessage" :class="['help-text', { 'settings-error': pinMessageIsError }]" data-test="short-feed-pin-message" :role="pinMessageIsError ? 'alert' : 'status'">{{ pinMessage }}</p>
      <!-- 输错太多次会锁住所有新登录（24 小时后自动解除）；在电脑上可以直接解除。 -->
      <AppBanner
        v-if="accessStatus?.login_locked"
        class="short-feed-lock"
        tone="warning"
        title="手机端的新登录已被锁定"
        :message="lockText"
        data-test="short-feed-login-locked"
      >
        <template #actions>
          <button type="button" class="btn btn--secondary btn--sm" :disabled="pinBusy" data-test="short-feed-unlock" @click="unlockLogin">解除锁定</button>
        </template>
      </AppBanner>
    </div>

    <div class="setting-item short-feed-duration-setting">
      <label>视频时长上限（分钟）</label>
      <input
        type="number"
        v-model.number="form.short_feed_max_duration_minutes"
        min="1"
        max="180"
        step="1"
        class="number-input"
      />
      <p class="help-text">只有时长小于此上限的视频会进入手机端 Feed，并自动维护“短视频”标签，默认 5 分钟。此上限只对视频生效，图片不受它限制。这一项需要点「保存所有设置」。</p>
    </div>
    <p class="help-text">手机端 Feed 混编视频与图片：视频自动播放并有进度条，图片停在原地直到你划走，双击可在适屏与原图之间切换。手机上的收藏、点赞与桌面端是同一份数据。</p>
    <p class="help-text">手机端只显示片库里看得到的内容（扫描目录内、不在黑名单、路径未失效）。设置 PIN 后，手机打开页面要先输入 PIN，连续输错会暂时锁定。</p>
  </div>
</template>

<script>
import {
  ClearShortFeedPIN, GetIOSPairingInfo, GetShortFeedAccessStatus, GetShortFeedQRCode, GetShortFeedServerStatus,
  ResetIOSPairing, SetShortFeedEnabled, SetShortFeedPIN, UnlockShortFeedLogin
} from '../../../wailsjs/go/app/App';
import { confirmAction } from '../../utils/feedback.js';
import AppBanner from '../ui/AppBanner.vue';

export const SHORT_FEED_PIN_BANNER_KEY = 'short-feed-pin-banner-dismissed';
const PIN_MIN_LENGTH = 6;
const PIN_MAX_LENGTH = 32;
// bcrypt 只看前 72 字节，后端另设字节上限（short_feed_auth.go 的 shortFeedPINMaxBytes）。
const PIN_MAX_BYTES = 72;

function pinByteLength(text) {
  return new TextEncoder().encode(text).length;
}

// 超长的两种情况（按字符数超过 32、按 UTF-8 字节超过 72）；不超长时返回空串。输入框不设 maxlength，
// 这条提示在输入时就显示（m6），保存时也按它拦下。
export function shortFeedPINLengthProblem(pin) {
  const text = String(pin ?? '');
  const length = Array.from(text).length;
  if (length > PIN_MAX_LENGTH) return `PIN 最多 ${PIN_MAX_LENGTH} 个字符，当前 ${length} 个`;
  const bytes = pinByteLength(text);
  if (bytes > PIN_MAX_BYTES) return `PIN 过长：最多 ${PIN_MAX_BYTES} 字节（约 24 个汉字），当前 ${bytes} 字节`;
  return '';
}

// 与后端 SetShortFeedPIN 同口径：6–32 个字符、不超过 72 字节，不含控制字符。前端先挡一遍，报错更直接。
export function shortFeedPINProblem(pin) {
  const text = String(pin ?? '');
  if (Array.from(text).length < PIN_MIN_LENGTH) return `PIN 至少 ${PIN_MIN_LENGTH} 个字符`;
  const tooLong = shortFeedPINLengthProblem(text);
  if (tooLong) return tooLong;
  // 与后端 unicode.IsControl 一致：C0、DEL 与 C1 控制字符。
  // eslint-disable-next-line no-control-regex
  if (/[\u0000-\u001f\u007f-\u009f]/.test(text)) return 'PIN 不能包含控制字符';
  return '';
}

function readBannerDismissed() {
  try {
    return window.localStorage?.getItem(SHORT_FEED_PIN_BANNER_KEY) === '1';
  } catch {
    return false;
  }
}

// 手机端浏览分区：开关、访问 PIN 与锁定状态、服务运行状态、局域网地址与二维码。
// 开关与 PIN 走各自的专用绑定、即时生效；只有时长上限是表单字段、随设置页统一保存。
export default {
  name: 'MobileSection',
  components: { AppBanner },
  props: {
    form: { type: Object, required: true }
  },
  data() {
    return {
      shortFeedStatus: null,
      accessStatus: null,
      accessLoaded: false,
      qrCode: '',
      toggleBusy: false,
      toggleError: '',
      pinInput: '',
      pinBusy: false,
      pinMessage: '',
      pinMessageIsError: false,
      bannerDismissed: readBannerDismissed(),
      iosPairing: null,
      iosPairingBusy: false,
      iosPairingMessage: '',
      iosPairingMessageIsError: false
    };
  },
  mounted() {
    this.refreshAll();
  },
  computed: {
    shortFeedEnabled() {
      return Boolean(this.accessStatus?.enabled);
    },
    shortFeedPhoneURL() {
      return (this.shortFeedStatus?.lan_urls || [])[0] || '';
    },
    shortFeedAlternateURLs() {
      return (this.shortFeedStatus?.lan_urls || []).slice(1);
    },
    shortFeedStatusText() {
      if (!this.shortFeedStatus) return '未加载';
      if (this.shortFeedStatus.running) {
        return this.shortFeedStatus.fallback_used ? '运行中（备用端口）' : '运行中';
      }
      return '未运行';
    },
    // 保存时已经把同一句报在 pinMessage 里了，就不再重复显示。
    pinInputTooLong() {
      const problem = this.pinInput ? shortFeedPINLengthProblem(this.pinInput) : '';
      return problem && problem !== this.pinMessage ? problem : '';
    },
    pinBannerVisible() {
      return this.accessLoaded && this.shortFeedEnabled && !this.accessStatus?.pin_set && !this.bannerDismissed;
    },
    pinStateText() {
      if (!this.accessLoaded) return '正在读取 PIN 状态…';
      return this.accessStatus?.pin_set
        ? '已设置 PIN：手机打开页面需要先输入它。修改或清除后，已登录的手机需要重新输入。'
        : '未设置 PIN：同一局域网里的设备可以直接打开。';
    },
    lockText() {
      const until = this.accessStatus?.locked_until ? new Date(this.accessStatus.locked_until) : null;
      const untilText = until && !Number.isNaN(until.getTime()) ? `，将于 ${until.toLocaleString('zh-CN')} 自动解除` : '';
      // 横幅标题已经写了「手机端的新登录已被锁定」，这里只说原因、何时解除与影响范围。
      return `PIN 输错次数过多${untilText}。已登录的手机不受影响。`;
    },
    iosPairingStatusText() {
      if (!this.shortFeedEnabled) return '开启上方「开启手机端访问」后，将自动启动 iOS 独立 HTTPS 服务（端口 18445）。';
      if (!this.iosPairing) return '正在读取 iOS 配对信息…';
      if (this.iosPairing.error) return `iOS 服务启动异常：${this.iosPairing.error}`;
      if (this.iosPairing.running) {
        return this.iosPairing.host
          ? `运行中（${this.iosPairing.host}:${this.iosPairing.port}），使用独立自签名证书固定配对，共享上方访问 PIN。`
          : `运行中（端口 ${this.iosPairing.port}），未检测到局域网 IPv4 地址。`;
      }
      return 'iOS 独立 HTTPS 服务未运行。';
    }
  },
  methods: {
    async refreshAll() {
      await Promise.all([this.loadShortFeedStatus(), this.loadAccessStatus(), this.loadIOSPairing()]);
      await this.loadQRCode();
    },
    async loadIOSPairing() {
      try {
        this.iosPairing = await GetIOSPairingInfo();
      } catch (err) {
        this.iosPairing = { enabled: false, running: false, error: String(err) };
      }
    },
    async copyIOSPairingURI() {
      const uri = this.iosPairing?.pairing_uri;
      if (!uri) return;
      this.iosPairingMessageIsError = false;
      try {
        if (navigator.clipboard?.writeText) {
          await navigator.clipboard.writeText(uri);
          this.iosPairingMessage = '已复制 iOS 配对链接，可在 iPhone 端粘贴连接。';
        } else {
          this.iosPairingMessage = uri;
        }
      } catch (err) {
        this.iosPairingMessage = `复制失败：${err}`;
        this.iosPairingMessageIsError = true;
      }
    },
    async resetIOSPairing() {
      const confirmed = await confirmAction({
        title: '重置 iOS 配对凭证',
        message: '将重新生成新的自签名 TLS 证书与配对令牌，所有已配对的 iPhone 需要重新扫码。确认重置吗？',
        confirmText: '重置配对',
        danger: true
      });
      if (!confirmed) return;
      this.iosPairingBusy = true;
      this.iosPairingMessage = '';
      this.iosPairingMessageIsError = false;
      try {
        this.iosPairing = await ResetIOSPairing();
        this.iosPairingMessage = 'iOS 配对凭证已轮换，请使用新二维码重新扫码配对。';
      } catch (err) {
        this.iosPairingMessage = `重置 iOS 配对失败：${err}`;
        this.iosPairingMessageIsError = true;
      } finally {
        this.iosPairingBusy = false;
      }
    },
    async loadShortFeedStatus() {
      try {
        this.shortFeedStatus = await GetShortFeedServerStatus();
      } catch (err) {
        this.shortFeedStatus = {
          running: false,
          startup_error: String(err)
        };
      }
    },
    async loadAccessStatus() {
      try {
        this.accessStatus = await GetShortFeedAccessStatus();
        this.accessLoaded = true;
      } catch (err) {
        this.accessStatus = null;
        this.accessLoaded = false;
        this.toggleError = `读取手机端访问状态失败：${err}`;
      }
    },
    async loadQRCode() {
      if (!this.shortFeedStatus?.running) {
        this.qrCode = '';
        return;
      }
      try {
        this.qrCode = (await GetShortFeedQRCode()) || '';
      } catch {
        // 二维码只是便利：生成失败不影响地址本身，照样可以手输。
        this.qrCode = '';
      }
    },
    async toggleShortFeed(event) {
      const input = event?.target || null;
      const enabled = Boolean(input?.checked);
      if (this.toggleBusy) return;
      this.toggleBusy = true;
      this.toggleError = '';
      try {
        await SetShortFeedEnabled(enabled);
      } catch (err) {
        // 启动失败后端已回写关闭；界面以重读到的状态为准，不停在用户点的那个值上。
        this.toggleError = `${enabled ? '开启' : '关闭'}手机端访问失败：${err}`;
      } finally {
        this.toggleBusy = false;
        await this.refreshAll();
        // 绑定值没变（失败后仍是关）时 Vue 不会回写 DOM，勾选框会停在用户点的那一下，这里手动对齐。
        if (input) input.checked = this.shortFeedEnabled;
      }
    },
    async savePIN() {
      const problem = shortFeedPINProblem(this.pinInput);
      if (problem) {
        this.pinMessage = problem;
        this.pinMessageIsError = true;
        return;
      }
      this.pinBusy = true;
      this.pinMessage = '';
      this.pinMessageIsError = false;
      const replacing = Boolean(this.accessStatus?.pin_set);
      try {
        await SetShortFeedPIN(this.pinInput);
        this.pinInput = '';
        this.pinMessage = replacing ? 'PIN 已修改，已登录的手机需要重新输入。' : 'PIN 已设置，手机打开页面时需要输入它。';
      } catch (err) {
        this.pinMessage = `设置 PIN 失败：${err}`;
        this.pinMessageIsError = true;
      } finally {
        this.pinBusy = false;
        await this.loadAccessStatus();
      }
    },
    async clearPIN() {
      const confirmed = await confirmAction({
        title: '清除访问 PIN',
        message: '清除后，同一局域网里的任何设备都能直接打开手机端浏览，已登录的手机也会退出。确认清除吗？',
        confirmText: '清除 PIN',
        danger: true
      });
      if (!confirmed) return;
      this.pinBusy = true;
      this.pinMessage = '';
      this.pinMessageIsError = false;
      try {
        await ClearShortFeedPIN();
        this.pinMessage = 'PIN 已清除。';
      } catch (err) {
        this.pinMessage = `清除 PIN 失败：${err}`;
        this.pinMessageIsError = true;
      } finally {
        this.pinBusy = false;
        await this.loadAccessStatus();
      }
    },
    async unlockLogin() {
      this.pinBusy = true;
      this.pinMessage = '';
      this.pinMessageIsError = false;
      try {
        await UnlockShortFeedLogin();
        this.pinMessage = '已解除锁定，手机可以重新输入 PIN 登录。';
      } catch (err) {
        this.pinMessage = `解除锁定失败：${err}`;
        this.pinMessageIsError = true;
      } finally {
        this.pinBusy = false;
        await this.loadAccessStatus();
      }
    },
    dismissPinBanner() {
      this.bannerDismissed = true;
      try {
        window.localStorage?.setItem(SHORT_FEED_PIN_BANNER_KEY, '1');
      } catch {
        // 本机存不下就只在这次打开页面期间收起。
      }
    },
    openShortFeed() {
      if (this.shortFeedStatus?.url) {
        window.open(this.shortFeedStatus.url, '_blank', 'noopener,noreferrer');
      }
    },
  }
};
</script>

<style scoped>

.short-feed-lan-list {
  display: grid;
  gap: 6px;
  margin-top: 10px;
}

.short-feed-url {
  padding: 8px 10px;
  border-radius: 6px;
  background: var(--bg-color);
}

.short-feed-url--primary {
  color: var(--text-primary);
  font-weight: var(--fw-semibold);
}

.short-feed-hint {
  color: var(--warning-text);
}

.short-feed-pin-banner { margin-bottom: 14px; }
.short-feed-lock { margin-top: 10px; }

.short-feed-qr {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-top: 10px;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
}

/* 二维码 PNG 自带不透明的白底与白边（services/qrcode_darwin.go 先整张填白再画码），两种主题下都能扫，
   不再另垫白色底。 */
.short-feed-qr img {
  width: 132px;
  height: 132px;
  image-rendering: pixelated;
  border-radius: var(--radius-sm);
}

.short-feed-pin { margin-top: 18px; }
.short-feed-pin-row { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
.short-feed-pin-row .text-input { flex: 1; min-width: 160px; }

.ios-pairing-block {
  margin-top: 16px;
  padding-top: 14px;
  border-top: 1px solid var(--border-color);
}
.ios-pairing-header {
  display: flex;
  justify-content: space-between;
  align-items: flex-start;
  gap: 12px;
  flex-wrap: wrap;
}
.ios-pairing-actions {
  display: flex;
  gap: 8px;
  flex-shrink: 0;
}
.ios-pairing-meta {
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.ios-pairing-code {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: var(--fs-caption);
  color: var(--text-primary);
}

</style>
