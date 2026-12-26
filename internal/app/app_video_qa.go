package app

import "video-master/services"

func (a *App) PrepareVideoQA(request services.PrepareVideoQARequest) services.VideoQAPreparationResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.VideoQAPreparationResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.videoQA == nil {
		return services.VideoQAPreparationResult{Status: "error", Error: a.experienceError(services.ErrVideoQAUnavailable)}
	}
	data, err := a.videoQA.PrepareVideoQA(ctx, request)
	if err != nil {
		return services.VideoQAPreparationResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.VideoQAPreparationResult{Status: "ok", Data: data}
}

func (a *App) AskVideo(request services.AskVideoRequest) services.VideoQAAnswerResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.VideoQAAnswerResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.videoQA == nil {
		return services.VideoQAAnswerResult{Status: "error", Error: a.experienceError(services.ErrVideoQAUnavailable)}
	}
	data, err := a.videoQA.AskVideo(ctx, request)
	if err != nil {
		return services.VideoQAAnswerResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.VideoQAAnswerResult{Status: "ok", Data: data}
}

func (a *App) CancelVideoQA(requestID string) services.VideoQACancelResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.VideoQACancelResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.videoQA == nil {
		return services.VideoQACancelResult{Status: "error", Error: a.experienceError(services.ErrVideoQAUnavailable)}
	}
	data, err := a.videoQA.CancelVideoQA(ctx, requestID)
	if err != nil {
		return services.VideoQACancelResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.VideoQACancelResult{Status: "ok", Data: data}
}

func (a *App) SaveVideoQAToBookmark(request services.SaveVideoQABookmarkRequest) services.VideoQABookmarkResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.VideoQABookmarkResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.videoQA == nil {
		return services.VideoQABookmarkResult{Status: "error", Error: a.experienceError(services.ErrVideoQAUnavailable)}
	}
	data, err := a.videoQA.SaveVideoQAToBookmark(ctx, request)
	if err != nil {
		return services.VideoQABookmarkResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.VideoQABookmarkResult{Status: "ok", Data: data}
}
