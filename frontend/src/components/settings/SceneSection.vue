<template>
  <div id="settings-scenes" class="settings-section">
    <h3>场景检索</h3>
    <p class="help-text" data-test="scene-privacy-note">
      场景检索支持字幕对白检索与苹果系统原生「以图搜片 / 相似画面」。全部计算均在 macOS 本机离线完成，无需下载第三方 Python 模型，也不会向外部接口发送视频帧。
    </p>

    <div class="setting-item">
      <label>画面采样间隔（秒）</label>
      <input data-test="scene-interval" type="number" class="text-input scene-interval" min="2" max="30" step="1" v-model.number="form.scene_visual_interval_seconds" />
      <p class="help-text">2–30 秒，默认 5。间隔越小越精细、建立苹果画面索引越慢；改了之后已建的画面索引不再参与检索，需要重新建立。</p>
    </div>
  </div>
</template>

<script>
// 设置页「场景检索」分区（D-MW-SCENES）：仅保留原生 Apple Vision 以图搜片的采样间隔设置。
export default {
  name: 'SceneSection',
  props: {
    form: { type: Object, required: true },
    ensureSaved: { type: Function, default: null }
  }
};
</script>

<style scoped>
.scene-interval { width: 120px; }
</style>
