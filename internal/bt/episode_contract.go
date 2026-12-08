package bt

import "video-master/services"

type EpisodeSearchResult struct {
	Status string                    `json:"status"`
	Data   *EpisodeResourceSearch    `json:"data"`
	Error  *services.ExperienceError `json:"error"`
}

type EpisodeDownloadResult struct {
	Status string                    `json:"status"`
	Data   *BTTaskView               `json:"data"`
	Error  *services.ExperienceError `json:"error"`
}

type EpisodeAcquisitionListResult struct {
	Status string                    `json:"status"`
	Data   *EpisodeAcquisitionPage   `json:"data"`
	Error  *services.ExperienceError `json:"error"`
}

type EpisodeAssociationPreviewResult struct {
	Status string                     `json:"status"`
	Data   *EpisodeAssociationPreview `json:"data"`
	Error  *services.ExperienceError  `json:"error"`
}

type EpisodeAssociationConfirmResult struct {
	Status string                    `json:"status"`
	Data   *EpisodeAssociationResult `json:"data"`
	Error  *services.ExperienceError `json:"error"`
}

type EpisodeCandidatesResult struct {
	Status string                    `json:"status"`
	Data   *EpisodeCandidatePage     `json:"data"`
	Error  *services.ExperienceError `json:"error"`
}
