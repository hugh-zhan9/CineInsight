package services

import (
	"context"
	"errors"
	"strings"
	"video-master/database"
	"video-master/models"
)

// 场景检索设置的归一化与读取（D-MW-SCENES）。
// M1 起本地 Python CLIP 与旧外部逐帧描述已下线，画面索引仅保留原生 Apple Vision 以图搜片。
const (
	SceneProviderLocal    = "local"
	SceneProviderExternal = "external"

	sceneIntervalMinSeconds = 2
	sceneIntervalMaxSeconds = 30
)

// NormalizeSceneVisualProvider 保留设置字段写库归一化兼容。
func NormalizeSceneVisualProvider(value string) string {
	if strings.TrimSpace(strings.ToLower(value)) == SceneProviderExternal {
		return SceneProviderExternal
	}
	return SceneProviderLocal
}

// NormalizeSceneVisualIntervalSeconds：≤0 取默认 5，其余夹到 2–30。
func NormalizeSceneVisualIntervalSeconds(value int) int {
	switch {
	case value <= 0:
		return database.DefaultSceneVisualIntervalSeconds
	case value < sceneIntervalMinSeconds:
		return sceneIntervalMinSeconds
	case value > sceneIntervalMaxSeconds:
		return sceneIntervalMaxSeconds
	}
	return value
}

// sceneSettings 是画面索引与以图搜片用到的设置生效值。
type sceneSettings struct {
	Provider   string
	IntervalMS int64
}

func (s sceneSettings) currentModelID() string {
	return SceneAppleModelID
}

var errSceneDatabaseUnavailable = errors.New("database_unavailable")

func loadSceneSettings(ctx context.Context) (sceneSettings, error) {
	if database.DB == nil {
		return sceneSettings{}, errSceneDatabaseUnavailable
	}
	var row models.Settings
	if err := database.DB.WithContext(ctx).
		Select("id", "scene_visual_interval_seconds").
		First(&row).Error; err != nil {
		return sceneSettings{}, err
	}
	return sceneSettings{
		Provider:   SceneProviderApple,
		IntervalMS: int64(NormalizeSceneVisualIntervalSeconds(row.SceneVisualIntervalSeconds)) * 1000,
	}, nil
}
