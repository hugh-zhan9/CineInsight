<template>
  <div id="settings-scenes" class="settings-section">
    <h3>场景检索</h3>
    <p class="help-text" data-test="scene-privacy-note">
      苹果系统原生离线检索，不外发视频帧。
    </p>

    <div class="setting-item">
      <label>采样间隔（秒）</label>
      <input data-test="scene-interval" type="number" class="text-input scene-interval" min="2" max="30" step="1" v-model.number="form.scene_visual_interval_seconds" />
      <p class="help-text">2–30 秒，默认 5；修改后需重建索引。</p>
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
