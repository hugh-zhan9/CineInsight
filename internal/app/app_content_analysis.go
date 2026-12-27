package app

import (
	"log"
	"video-master/services"
)

// ===== AI 路由、能力探测与视频内容分析 Wails 绑定（01 §5.1 / 03 §5.2）=====

// GetAIRoutingStatus 返回三能力槽位（vision / text / embedding）与 6 项用途授权的只读状态（零外网探测、零密钥）。
func (a *App) GetAIRoutingStatus() services.AIRoutingStatusResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.AIRoutingStatusResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.textAI == nil {
		return services.AIRoutingStatusResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "AI 路由服务尚未就绪"}}
	}
	data, err := a.textAI.RoutingStatus(ctx)
	if err != nil {
		return services.AIRoutingStatusResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.AIRoutingStatusResult{Status: "ok", Data: data}
}

// TestAICapabilityConnection 验证指定能力槽位（vision / text / embedding）连通性，绝不回传 API Key。
func (a *App) TestAICapabilityConnection(input services.AIConnectionProbeInput) services.AIConnectionProbeResult {
	result := services.ProbeAICapabilityConnection(a.backgroundContext(), input)
	log.Printf("API TestAICapabilityConnection slot=%s ok=%v provider=%q model=%q latency_ms=%d",
		result.Slot, result.OK, result.Provider, result.Model, result.LatencyMS)
	return result
}

// GetVideoContentAnalysis 读取视频当前已发布的内容分析快照与实时四态新鲜度。
func (a *App) GetVideoContentAnalysis(videoID uint) services.VideoContentAnalysisResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.VideoContentAnalysisResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.contentAnalysis == nil {
		return services.VideoContentAnalysisResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "视频内容分析服务尚未就绪"}}
	}
	data, err := a.contentAnalysis.GetAnalysis(ctx, videoID)
	if err != nil {
		return services.VideoContentAnalysisResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.VideoContentAnalysisResult{Status: "ok", Data: data}
}

// ListContentAnalysisJobs 按游标分页列出未压缩的内容分析作业。
func (a *App) ListContentAnalysisJobs(request services.ContentAnalysisJobQuery) services.ContentAnalysisJobPageResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.ContentAnalysisJobPageResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.contentAnalysis == nil {
		return services.ContentAnalysisJobPageResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "视频内容分析服务尚未就绪"}}
	}
	data, err := a.contentAnalysis.ListContentAnalysisJobs(ctx, request)
	if err != nil {
		return services.ContentAnalysisJobPageResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.ContentAnalysisJobPageResult{Status: "ok", Data: data}
}

// PrepareContentAnalysis 核验授权、计算源/字幕指纹与自适应抽帧费用估算（零外网请求）。
func (a *App) PrepareContentAnalysis(request services.PrepareContentAnalysisRequest) services.ContentAnalysisPreparationResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.ContentAnalysisPreparationResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.contentAnalysis == nil {
		return services.ContentAnalysisPreparationResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "视频内容分析服务尚未就绪"}}
	}
	data, err := a.contentAnalysis.PrepareContentAnalysis(ctx, request)
	if err != nil {
		return services.ContentAnalysisPreparationResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.ContentAnalysisPreparationResult{Status: "ok", Data: data}
}

// StartContentAnalysis 经用户披露确认后幂等启动内容分析作业（UUID + SHA256 Digest）。
func (a *App) StartContentAnalysis(request services.StartContentAnalysisRequest) services.ContentAnalysisJobStartResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.ContentAnalysisJobStartResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.contentAnalysis == nil {
		return services.ContentAnalysisJobStartResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "视频内容分析服务尚未就绪"}}
	}
	data, err := a.contentAnalysis.StartContentAnalysis(ctx, request)
	if err != nil {
		return services.ContentAnalysisJobStartResult{Status: "error", Error: a.experienceError(err)}
	}
	a.notifyTaskCenterChanged()
	return services.ContentAnalysisJobStartResult{Status: "ok", Data: data}
}

// ResumeContentAnalysis 从失败/中断作业的已完成窗口检查点续跑（或按 allow_partial 直接归约）。
func (a *App) ResumeContentAnalysis(request services.ResumeContentAnalysisRequest) services.ContentAnalysisJobStartResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.ContentAnalysisJobStartResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.contentAnalysis == nil {
		return services.ContentAnalysisJobStartResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "视频内容分析服务尚未就绪"}}
	}
	data, err := a.contentAnalysis.ResumeContentAnalysis(ctx, request)
	if err != nil {
		return services.ContentAnalysisJobStartResult{Status: "error", Error: a.experienceError(err)}
	}
	a.notifyTaskCenterChanged()
	return services.ContentAnalysisJobStartResult{Status: "ok", Data: data}
}

// CancelContentAnalysis 取消单条内容分析作业（expectedRevision==0 仅取消活跃作业；>0 严格 CAS）。
func (a *App) CancelContentAnalysis(jobID uint, expectedRevision uint64) services.ExperienceMutationResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.ExperienceMutationResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.contentAnalysis == nil {
		return services.ExperienceMutationResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "视频内容分析服务尚未就绪"}}
	}
	changed, err := a.contentAnalysis.CancelContentAnalysis(ctx, jobID, expectedRevision)
	if err != nil {
		return services.ExperienceMutationResult{Status: "error", Error: a.experienceError(err)}
	}
	if changed {
		a.notifyTaskCenterChanged()
	}
	return services.ExperienceMutationResult{Status: "ok", Data: &services.ExperienceMutation{Changed: changed}}
}

// CancelAllContentAnalyses 取消全部运行中/排队的内容分析作业、章节草稿与当前批次视频 AI 打标（供任务中心 content_analysis key 与命令面板零参取消）。
func (a *App) CancelAllContentAnalyses() services.ExperienceMutationResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.ExperienceMutationResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.contentAnalysis == nil && a.chapters == nil && a.aiTaggingService == nil {
		return services.ExperienceMutationResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "视频内容分析服务尚未就绪"}}
	}
	var changed bool
	if a.contentAnalysis != nil {
		var cErr error
		changed, cErr = a.contentAnalysis.CancelAllContentAnalyses(ctx)
		if cErr != nil {
			return services.ExperienceMutationResult{Status: "error", Error: a.experienceError(cErr)}
		}
	}
	if a.chapters != nil && a.chapters.CancelActiveDrafts() > 0 {
		changed = true
	}
	if a.aiTaggingService != nil && a.aiTaggingService.CancelCurrentRun() {
		changed = true
	}
	if changed {
		a.notifyTaskCenterChanged()
	}
	return services.ExperienceMutationResult{Status: "ok", Data: &services.ExperienceMutation{Changed: changed}}
}

// DeleteVideoContentAnalysis 清除单部视频的派生内容分析（级联删 events/facets，不动原片、人工章节与正式标签）。
func (a *App) DeleteVideoContentAnalysis(videoID uint) services.ExperienceMutationResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.ExperienceMutationResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.contentAnalysis == nil {
		return services.ExperienceMutationResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "视频内容分析服务尚未就绪"}}
	}
	changed, err := a.contentAnalysis.DeleteVideoContentAnalysis(ctx, videoID)
	if err != nil {
		return services.ExperienceMutationResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.ExperienceMutationResult{Status: "ok", Data: &services.ExperienceMutation{Changed: changed}}
}

// ResolveContentAnalysisPoint 校验视频可见性、源版本并将 StartMS 钳制到 [0, duration_ms-1]，复用 ChapterResolution 返回给播放器跳播。
func (a *App) ResolveContentAnalysisPoint(request services.ResolveAnalysisPointRequest) services.ChapterResolutionResult {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return services.ChapterResolutionResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	if a.contentAnalysis == nil {
		return services.ChapterResolutionResult{Status: "error", Error: &services.ExperienceError{Code: "dependency_unavailable", Message: "视频内容分析服务尚未就绪"}}
	}
	data, err := a.contentAnalysis.ResolveContentAnalysisPoint(ctx, request)
	if err != nil {
		return services.ChapterResolutionResult{Status: "error", Error: a.experienceError(err)}
	}
	return services.ChapterResolutionResult{Status: "ok", Data: data}
}
