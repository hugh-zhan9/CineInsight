package services

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"video-master/database"
	"video-master/models"
)

const (
	envAITaggingBaseURL = "AI_TAGGING_BASE_URL"
	envAITaggingAPIKey  = "AI_TAGGING_API_KEY"
	envAITaggingModel   = "AI_TAGGING_MODEL"

	envAITaggingImagesPerRequest  = "AI_TAGGING_IMAGES_PER_REQUEST"
	envAITaggingSubtitleCharLimit = "AI_TAGGING_SUBTITLE_CHAR_LIMIT"
	envAITaggingStartupBatchSize  = "AI_TAGGING_STARTUP_BATCH_SIZE"
	envAITaggingMaxExtraFrames    = "AI_TAGGING_MAX_EXTRA_FRAMES"

	defaultAITaggingImagesPerRequest  = 10
	defaultAITaggingSubtitleCharLimit = 4000
	defaultAITaggingStartupBatchSize  = 10
	defaultAITaggingMaxExtraFrames    = 20
	maxAITaggingExtraFrames           = 100
)

type AITaggingConfig struct {
	BaseURL           string
	APIKey            string
	Model             string
	ImagesPerRequest  int
	SubtitleCharLimit int
	StartupBatchSize  int
	MaxExtraFrames    int
	SuggestNewTags    bool
	OutputLanguage    string
}

type AITaggingConfigProvider interface {
	Load() (AITaggingConfig, error)
}

type EnvAITaggingConfigProvider struct{}

func (EnvAITaggingConfigProvider) Load() (AITaggingConfig, error) {
	config := AITaggingConfig{
		BaseURL:           strings.TrimSpace(os.Getenv(envAITaggingBaseURL)),
		APIKey:            strings.TrimSpace(os.Getenv(envAITaggingAPIKey)),
		Model:             strings.TrimSpace(os.Getenv(envAITaggingModel)),
		ImagesPerRequest:  envInt(envAITaggingImagesPerRequest, defaultAITaggingImagesPerRequest),
		SubtitleCharLimit: envInt(envAITaggingSubtitleCharLimit, defaultAITaggingSubtitleCharLimit),
		StartupBatchSize:  envInt(envAITaggingStartupBatchSize, defaultAITaggingStartupBatchSize),
		MaxExtraFrames:    normalizeAITaggingMaxExtraFrames(envInt(envAITaggingMaxExtraFrames, defaultAITaggingMaxExtraFrames)),
		OutputLanguage:    models.AIOutputLanguageZhCN,
	}
	if config.BaseURL == "" || config.Model == "" {
		return config, fmt.Errorf("AI tagging config unavailable")
	}
	return config, nil
}

type SettingsAITaggingConfigProvider struct{}

func (SettingsAITaggingConfigProvider) Load() (AITaggingConfig, error) {
	var settings *models.Settings
	if database.DB != nil {
		var row models.Settings
		if database.DB.First(&row).Error == nil {
			settings = &row
		}
	}
	return aiTaggingConfigFromSettings(settings)
}

// aiTaggingConfigFromSettings resolves BaseURL/APIKey/Model through the Vision capability
// router (falling back to legacy AITagging* settings and env vars) while preserving existing
// numeric tagging parameters.
func aiTaggingConfigFromSettings(settings *models.Settings) (AITaggingConfig, error) {
	resolved := ResolveCapabilityConfig(settings, AICapabilityVision)
	config := AITaggingConfig{
		BaseURL:           resolved.BaseURL,
		APIKey:            resolved.APIKey,
		Model:             resolved.Model,
		ImagesPerRequest:  envInt(envAITaggingImagesPerRequest, defaultAITaggingImagesPerRequest),
		SubtitleCharLimit: envInt(envAITaggingSubtitleCharLimit, defaultAITaggingSubtitleCharLimit),
		StartupBatchSize:  envInt(envAITaggingStartupBatchSize, defaultAITaggingStartupBatchSize),
		MaxExtraFrames:    normalizeAITaggingMaxExtraFrames(envInt(envAITaggingMaxExtraFrames, defaultAITaggingMaxExtraFrames)),
		OutputLanguage:    models.AIOutputLanguageZhCN,
	}

	if settings != nil {
		if settings.AITaggingImagesPerRequest > 0 {
			config.ImagesPerRequest = settings.AITaggingImagesPerRequest
		}
		if settings.AITaggingSubtitleCharLimit > 0 {
			config.SubtitleCharLimit = settings.AITaggingSubtitleCharLimit
		}
		if settings.AITaggingStartupBatchSize > 0 {
			config.StartupBatchSize = settings.AITaggingStartupBatchSize
		}
		config.MaxExtraFrames = normalizeAITaggingMaxExtraFrames(settings.AITaggingMaxExtraFrames)
		config.SuggestNewTags = settings.AITaggingSuggestNewTags
		config.OutputLanguage = NormalizeAIOutputLanguage(settings.AIOutputLanguage)
	}
	if config.BaseURL == "" || config.Model == "" {
		return config, fmt.Errorf("AI tagging config unavailable")
	}
	return config, nil
}

func normalizeAITaggingMaxExtraFrames(value int) int {
	if value <= 0 {
		return defaultAITaggingMaxExtraFrames
	}
	if value > maxAITaggingExtraFrames {
		return maxAITaggingExtraFrames
	}
	return value
}

func envInt(key string, fallback int) int {
	value := strings.TrimSpace(os.Getenv(key))
	if value == "" {
		return fallback
	}
	parsed, err := strconv.Atoi(value)
	if err != nil || parsed <= 0 {
		return fallback
	}
	return parsed
}
