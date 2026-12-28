<template>
  <div class="lock-screen">
    <div class="lock-card">
      <div class="lock-emblem">
        <Icon name="lock" :size="24" />
      </div>
      <h1 class="lock-title">{{ serverName || '析微影策' }}</h1>
      <p class="lock-sub">
        {{
          mode === 'token'
            ? '输入服务端访问令牌以进入片库'
            : '输入访问 PIN 码以解锁片库'
        }}
      </p>

      <div v-if="pinRequired && tokenRequired" class="segmented lock-switch">
        <button
          type="button"
          class="seg-btn"
          :class="{ active: mode === 'pin' }"
          @click="mode = 'pin'"
        >
          PIN 码
        </button>
        <button
          type="button"
          class="seg-btn"
          :class="{ active: mode === 'token' }"
          @click="mode = 'token'"
        >
          访问令牌
        </button>
      </div>

      <form class="lock-form" @submit.prevent="submit">
        <input
          v-model="secret"
          :type="mode === 'pin' ? 'password' : 'password'"
          class="input lock-input"
          :placeholder="mode === 'token' ? '输入 Access Token' : '输入访问 PIN'"
          autocomplete="current-password"
          autofocus
        />
        <button type="submit" class="btn btn-primary lock-submit" :disabled="submitting || !secret.trim()">
          {{ submitting ? '验证中…' : '进入片库' }}
        </button>
      </form>

      <div v-if="errorMsg" class="lock-error">{{ errorMsg }}</div>
    </div>
  </div>
</template>

<script setup>
import { ref, watch } from 'vue'
import { api } from '../api/client'
import Icon from './Icon.vue'

const props = defineProps({
  pinRequired: { type: Boolean, default: false },
  tokenRequired: { type: Boolean, default: false },
  serverName: { type: String, default: '' },
})

const emit = defineEmits(['authenticated'])

const mode = ref(props.pinRequired ? 'pin' : 'token')
const secret = ref('')
const submitting = ref(false)
const errorMsg = ref('')

watch(
  () => [props.pinRequired, props.tokenRequired],
  ([pin, tok]) => {
    if (pin && !tok) mode.value = 'pin'
    else if (tok && !pin) mode.value = 'token'
  },
)

async function submit() {
  const val = secret.value.trim()
  if (!val || submitting.value) return
  submitting.value = true
  errorMsg.value = ''
  try {
    const payload = mode.value === 'token' ? { access_token: val } : { pin: val }
    await api.authenticate(payload)
    secret.value = ''
    emit('authenticated')
  } catch (err) {
    errorMsg.value = err?.message || '验证失败，请检查后重试'
  } finally {
    submitting.value = false
  }
}
</script>

<style scoped>
.lock-screen {
  min-height: 100vh;
  display: grid;
  place-items: center;
  padding: 24px;
  background:
    radial-gradient(640px 380px at 50% 20%, rgba(229, 169, 60, 0.1), transparent 70%),
    var(--bg-obsidian);
}

.lock-card {
  width: 100%;
  max-width: 390px;
  padding: 36px 32px 32px;
  border-radius: 22px;
  background: rgba(18, 20, 27, 0.92);
  border: 1px solid var(--border-strong);
  box-shadow: var(--shadow-modal);
  text-align: center;
}

.lock-emblem {
  width: 54px;
  height: 54px;
  margin: 0 auto 18px;
  border-radius: 16px;
  background: var(--amber-soft);
  border: 1px solid var(--amber-border);
  color: var(--amber-bright);
  display: grid;
  place-items: center;
}

.lock-title {
  margin: 0;
  font-size: 21px;
  font-weight: 650;
  letter-spacing: -0.01em;
}

.lock-sub {
  margin: 8px 0 22px;
  font-size: 13px;
  color: var(--text-secondary);
}

.lock-switch {
  margin-bottom: 16px;
}

.lock-form {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.lock-input {
  height: 42px;
  text-align: center;
  letter-spacing: 0.08em;
}

.lock-submit {
  height: 42px;
  width: 100%;
  font-size: 14px;
}

.lock-error {
  margin-top: 14px;
  font-size: 12.5px;
  color: #f38888;
}
</style>
