package app

import (
	"context"
	"fmt"
	"log"
	"strings"
	"time"
	"video-master/database"
	"video-master/models"
	"video-master/services"

	"github.com/wailsapp/wails/v2/pkg/runtime"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

// semanticIndexService 以读锁返回当前语义索引服务指针；恢复失败路径会
// 重建该指针，绑定读取与重建之间需要同步。
func (a *App) semanticIndexService() *services.SemanticIndexService {
	a.semanticMu.RLock()
	defer a.semanticMu.RUnlock()
	return a.semanticIndex
}

func (a *App) StartSemanticIndex(request services.SemanticIndexBuildRequest) (services.SemanticIndexStatus, error) {
	svc := a.semanticIndexService()
	if svc == nil {
		return services.SemanticIndexStatus{}, services.ErrSemanticIndexUnavailable
	}
	ctx := a.ctx
	if ctx == nil {
		ctx = context.Background()
	}
	return svc.Start(ctx, request)
}

func (a *App) GetSemanticIndexStatus() services.SemanticIndexStatus {
	svc := a.semanticIndexService()
	if svc == nil {
		return services.SemanticIndexStatus{Available: false, Unavailable: "数据库未初始化"}
	}
	return svc.Status()
}

func (a *App) CancelSemanticIndex() error {
	svc := a.semanticIndexService()
	if svc == nil {
		return services.ErrSemanticIndexUnavailable
	}
	return svc.Cancel()
}

func (a *App) SearchSemanticVideos(request services.SemanticSearchRequest) (*services.SemanticSearchPage, error) {
	svc := a.semanticIndexService()
	if svc == nil {
		return nil, services.ErrSemanticIndexUnavailable
	}
	ctx := a.ctx
	if ctx == nil {
		ctx = context.Background()
	}
	return svc.Search(ctx, request)
}

func (a *App) FindSimilarVideos(request services.SemanticSimilarRequest) (*services.SemanticSearchPage, error) {
	svc := a.semanticIndexService()
	if svc == nil {
		return nil, services.ErrSemanticIndexUnavailable
	}
	ctx := a.ctx
	if ctx == nil {
		ctx = context.Background()
	}
	return svc.FindSimilar(ctx, request)
}

// TestAITaggingConnection 用设置页当前填写的接口地址 / API Key / 模型发一条极短请求，
// 分清"接口不通"与"抽帧 / 扫描失败"。留空的字段回退到已保存或环境变量配置。
// 日志里不落地址与 Key。
func (a *App) TestAITaggingConnection(input services.AITaggingConnectionTestInput) services.AITaggingConnectionTestResult {
	ctx := a.ctx
	if ctx == nil {
		ctx = context.Background()
	}
	result := services.ProbeAITaggingConnection(ctx, input)
	log.Printf("API TestAITaggingConnection ok=%v model=%q latency_ms=%d", result.OK, result.Model, result.LatencyMS)
	return result
}

// ===== AI Tagging Methods =====

// SearchAITagCandidatePage searches the complete review range without returning every candidate.
func (a *App) SearchAITagCandidatePage(request services.ReviewSearchRequest) (*services.AITagCandidatePage, error) {
	if reason := a.databaseUnavailableReason(); reason != "" {
		return nil, fmt.Errorf("%s", reason)
	}
	if a.aiTaggingService == nil {
		return nil, fmt.Errorf("AI 审阅服务未初始化")
	}
	ctx, cancel := context.WithTimeout(a.backgroundContext(), 30*time.Second)
	defer cancel()
	return a.aiTaggingService.SearchCandidatePage(ctx, request)
}

// ListAITagCandidatePage 是审阅工作台的取数入口：候选没有上限，一次全量下发
// 在大库上既压 IPC 又要前端渲染上千行。cursorID 为 0 取第一页，limit<=0 用服务端默认。
func (a *App) ListAITagCandidatePage(videoID uint, confidence string, status string, cursorID uint, limit int) (*services.AITagCandidatePage, error) {
	page, err := a.aiTaggingService.ListCandidatePage(videoID, confidence, status, cursorID, limit)
	count, next := 0, uint(0)
	if page != nil {
		count, next = len(page.Items), page.NextID
	}
	log.Printf("API ListAITagCandidatePage videoID=%d confidence=%s status=%s cursor=%d limit=%d result=%d next=%d err=%v", videoID, confidence, status, cursorID, limit, count, next, err)
	return page, err
}

func (a *App) ApproveAITagCandidate(candidateID uint) (*services.AITaggingReviewItem, error) {
	item, err := a.aiTaggingService.ApproveCandidate(candidateID)
	log.Printf("API ApproveAITagCandidate candidateID=%d err=%v", candidateID, err)
	return item, err
}

func (a *App) ApproveStructuredFacetCandidate(request services.ApproveStructuredFacetRequest) (*services.AITaggingReviewItem, error) {
	if reason := a.databaseUnavailableReason(); reason != "" {
		return nil, fmt.Errorf("%s", reason)
	}
	if a.aiTaggingService == nil {
		return nil, fmt.Errorf("AI 审阅服务未初始化")
	}
	ctx, cancel := context.WithTimeout(a.backgroundContext(), 30*time.Second)
	defer cancel()
	item, err := a.aiTaggingService.ApproveStructuredFacetCandidate(ctx, request)
	log.Printf("API ApproveStructuredFacetCandidate candidateID=%d err=%v", request.CandidateID, err)
	return item, err
}

// RetryImageAITagging 显式重新分析单张图片：绕过证据指纹，对已有手工标签的图片同样生效（规则 5）。
func (a *App) RetryImageAITagging(imageID uint) ([]models.ImageAITagCandidate, error) {
	svc := a.imageAITaggingService()
	if svc == nil {
		return nil, fmt.Errorf("数据库未初始化")
	}
	candidates, err := svc.RetryImageAITagging(imageID)
	log.Printf("API RetryImageAITagging image=%d err=%v", imageID, err)
	return candidates, err
}

func (a *App) RejectAITagCandidate(candidateID uint) error {
	err := a.aiTaggingService.RejectCandidate(candidateID)
	log.Printf("API RejectAITagCandidate candidateID=%d err=%v", candidateID, err)
	return err
}

func (a *App) RejectAITagCandidatesByVideo(videoID uint) (int64, error) {
	count, err := a.aiTaggingService.RejectPendingCandidatesByVideo(videoID)
	log.Printf("API RejectAITagCandidatesByVideo videoID=%d rejected=%d err=%v", videoID, count, err)
	return count, err
}

func (a *App) RetryAITagging(videoID uint) error {
	err := a.aiTaggingService.RetryVideo(videoID)
	triggered := false
	if err == nil {
		triggered = a.aiTaggingService.Trigger()
	}
	log.Printf("API RetryAITagging videoID=%d ai_triggered=%v err=%v", videoID, triggered, err)
	return err
}

func (a *App) TriggerAITagging() bool {
	triggered := a.aiTaggingService.Trigger()
	log.Printf("API TriggerAITagging triggered=%v", triggered)
	return triggered
}

func (a *App) GetAITaggingStatusSummary() (*services.AITaggingStatusSummary, error) {
	summary, err := a.aiTaggingService.StatusSummary()
	log.Printf("API GetAITaggingStatusSummary err=%v summary=%+v", err, summary)
	return summary, err
}

func (a *App) GetAIQualityReport(filter services.AIQualityFilter) (*services.AIQualityReport, error) {
	startedAt := time.Now()
	report, err := a.aiQualityService.Report(filter)
	var tagSamples, sameSourceSamples, runs int64
	if report != nil {
		tagSamples = report.TagSummary.Decided
		sameSourceSamples = report.SameSourceSummary.Decided
		runs = report.RunSummary.Total
	}
	log.Printf("API GetAIQualityReport window=%s filters={tag:%v confidence:%v model:%v tag_prompt:%v comparison_prompt:%v detection:%v} samples={tag:%d same_source:%d runs:%d} duration_ms=%d failed=%v",
		filter.Window, filter.TagID > 0, filter.Confidence != "", filter.ModelIdentifier != "", filter.PromptSchemaVersion != "", filter.ComparisonPromptVersion != "", filter.DetectionVersion != "",
		tagSamples, sameSourceSamples, runs, time.Since(startedAt).Milliseconds(), err != nil)
	return report, err
}

func (a *App) ListSameSourceRelations(status string, unreadOnly bool) ([]services.VideoSameSourceReviewItem, error) {
	items, err := a.aiTaggingService.ListSameSourceRelations(status, unreadOnly)
	log.Printf("API ListSameSourceRelations status=%s unreadOnly=%v result=%d err=%v", status, unreadOnly, len(items), err)
	return items, err
}

func (a *App) MarkSameSourceRelationRead(relationID uint) error {
	err := a.aiTaggingService.MarkSameSourceRelationRead(relationID)
	log.Printf("API MarkSameSourceRelationRead relationID=%d err=%v", relationID, err)
	return err
}

func (a *App) ConfirmSameSourceRelation(relationID uint) error {
	err := a.aiTaggingService.ConfirmSameSourceRelation(relationID)
	log.Printf("API ConfirmSameSourceRelation relationID=%d err=%v", relationID, err)
	return err
}

func (a *App) RejectSameSourceRelation(relationID uint) error {
	err := a.aiTaggingService.RejectSameSourceRelation(relationID)
	if err == nil {
		a.cleanupService.InvalidateAnalysis()
	}
	log.Printf("API RejectSameSourceRelation relationID=%d err=%v", relationID, err)
	return err
}

func (a *App) resetSemanticIndexService() {
	if database.DB == nil {
		a.semanticMu.Lock()
		a.semanticIndex = nil
		a.semanticMu.Unlock()
		return
	}
	capability := database.PrepareSemanticVectorStorage(database.DB)
	provider := services.SemanticIndexConfigProviderFunc(func() (services.SemanticIndexConfig, error) {
		var settings models.Settings
		var settingsPtr *models.Settings
		if database.DB != nil {
			if err := database.DB.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).First(&settings).Error; err == nil {
				settingsPtr = &settings
			}
		}
		resolved := services.ResolveCapabilityConfig(settingsPtr, services.AICapabilityEmbedding)
		if strings.TrimSpace(resolved.BaseURL) == "" || strings.TrimSpace(resolved.Model) == "" {
			return services.SemanticIndexConfig{}, fmt.Errorf("%w: embedding endpoint and model are required", services.ErrSemanticIndexUnavailable)
		}
		return services.SemanticIndexConfig{
			BaseURL: resolved.BaseURL,
			APIKey:  resolved.APIKey,
			Model:   resolved.Model,
		}, nil
	})
	service := services.NewSemanticIndexService(database.DB, capability, provider)
	if a.contentAnalysis != nil {
		service.SetContentAnalysisReader(a.contentAnalysis)
	}
	service.SetBackgroundTaskRegistry(a.backgroundTasks)
	service.SetDesktopNotifier(a.desktopNotify)
	service.SetEventEmitter(func(status services.SemanticIndexStatus) {
		if a.ctx != nil && a.ctx.Err() == nil {
			runtime.EventsEmit(a.ctx, "semantic-index-state", status)
			a.notifyTaskCenterChanged()
		}
	})
	a.semanticMu.Lock()
	a.semanticIndex = service
	a.semanticMu.Unlock()
}

// ===== 人脸识别（D-016..D-020、D-022）=====
//
// 人脸数据（向量、裁剪图）只留在本机：这里没有任何一条会把它们发出去的路径，
// 唯一的网络出口是运行时准备时的模型包下载。

// GetFaceRuntimeStatus 返回运行时状态与缺什么的原因（7.2）。
func (a *App) GetFaceRuntimeStatus() services.FaceRuntimeStatus {
	return a.faceRuntime.Status()
}

// PrepareFaceRuntime 重新检查苹果系统人脸能力（7.2）。
func (a *App) PrepareFaceRuntime() (services.FaceRuntimeStatus, error) {
	status, err := a.faceRuntime.Prepare(a.backgroundContext())
	log.Printf("API PrepareFaceRuntime state=%s preparing=%v err=%v", status.State, status.Preparing, err)
	return status, err
}

// StartFaceAnalysis 显式启动人脸分析（7.2）。scope: all / videos / images。
// 显式启动永不经空闲门（D-030）。
func (a *App) StartFaceAnalysis(scope string) (services.FaceAnalysisStatus, error) {
	status, err := a.faceAnalysis.Start(a.backgroundContext(), scope)
	log.Printf("API StartFaceAnalysis scope=%s running=%v err=%v", scope, status.Running, err)
	return status, err
}

// GetFaceAnalysisStatus 返回分析任务状态（7.2）。
func (a *App) GetFaceAnalysisStatus() services.FaceAnalysisStatus {
	return a.faceAnalysis.Status()
}

// CancelFaceAnalysis 取消分析（7.2）。
func (a *App) CancelFaceAnalysis() error {
	err := a.faceAnalysis.Cancel()
	log.Printf("API CancelFaceAnalysis err=%v", err)
	return err
}

// ClearFaceData 删除全部人脸数据并返回清空后的占用（7.2、D-020）。
// 不触碰 people / video_people / image_people。
func (a *App) ClearFaceData() (services.FaceDataUsage, error) {
	usage, err := a.faceAnalysis.ClearFaceData()
	log.Printf("API ClearFaceData err=%v", err)
	return usage, err
}

// GetFaceDataUsage 返回人脸数据占用（7.2、D-020）。
func (a *App) GetFaceDataUsage() (services.FaceDataUsage, error) {
	usage, err := a.faceAnalysis.DataUsage()
	if err != nil {
		log.Printf("API GetFaceDataUsage err=%v", err)
	}
	return usage, err
}

// ===== 人脸审阅（D-019）=====
//
// 这六个绑定是人脸链路上唯一会让 video_people / image_people 变化的入口，而且每一个
// 都对应用户在面板上的一次点击。审阅动作改完之后发 face-review-changed，面板据此
// 局部刷新，不必整页重载。

// GetFaceClusterObservations returns source media for an on-demand review page.
func (a *App) GetFaceClusterObservations(clusterID, cursorID uint, limit int) (*services.FaceClusterObservationPage, error) {
	return a.faceReview.GetFaceClusterObservations(a.backgroundContext(), clusterID, cursorID, limit)
}

// RemoveFaceClusterObservation removes one source from an unnamed face cluster.
func (a *App) RemoveFaceClusterObservation(clusterID, observationID uint) (bool, error) {
	removed, err := a.faceReview.RemoveFaceClusterObservation(a.backgroundContext(), clusterID, observationID)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return removed, err
}

// NameFaceCluster 命名未命名簇：建人物并把簇内媒体关联上去（7.3.1）。
func (a *App) NameFaceCluster(clusterID uint, displayName, originalName string) (services.FaceClusterView, error) {
	view, err := a.faceReview.NameFaceCluster(a.backgroundContext(), clusterID, displayName, originalName)
	log.Printf("API NameFaceCluster cluster_id=%d err=%v", clusterID, err)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return view, err
}

// LinkFaceCluster 把未命名簇关联到现有人物（7.2）。
func (a *App) LinkFaceCluster(clusterID, personID uint) (services.FaceClusterView, error) {
	view, err := a.faceReview.LinkFaceCluster(a.backgroundContext(), clusterID, personID)
	log.Printf("API LinkFaceCluster cluster_id=%d person_id=%d err=%v", clusterID, personID, err)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return view, err
}

// IgnoreFaceCluster 忽略簇：观测保留，源不变就不再提示（AC-12）。
func (a *App) IgnoreFaceCluster(clusterID uint) error {
	err := a.faceReview.IgnoreFaceCluster(a.backgroundContext(), clusterID)
	log.Printf("API IgnoreFaceCluster cluster_id=%d err=%v", clusterID, err)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return err
}

// ConfirmFaceClusterAppend 确认已命名簇的追加候选：这一步才写关系（D-019）。
func (a *App) ConfirmFaceClusterAppend(clusterID uint) error {
	err := a.faceReview.ConfirmFaceClusterAppend(a.backgroundContext(), clusterID)
	log.Printf("API ConfirmFaceClusterAppend cluster_id=%d err=%v", clusterID, err)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return err
}

// ConfirmFaceClusterAppendObservations 逐条确认追加候选（D-PC30）：observationIDs 为空表示
// 全部（与 ConfirmFaceClusterAppend 相同），非空时只确认所列观测，其余保持 pending。
// 旧的 ConfirmFaceClusterAppend 绑定在前端调用点改完前保留，由收尾切片删除。
func (a *App) ConfirmFaceClusterAppendObservations(clusterID uint, observationIDs []uint) error {
	err := a.faceReview.ConfirmFaceClusterAppendObservations(a.backgroundContext(), clusterID, observationIDs)
	log.Printf("API ConfirmFaceClusterAppendObservations cluster_id=%d selected=%d err=%v", clusterID, len(observationIDs), err)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return err
}

// ListFaceClusterPage 键集分页列出簇卡片（D-PC29）：按 (观测数 DESC, id DESC)，
// 游标为上一页返回的 next，零值从头开始。
func (a *App) ListFaceClusterPage(filter services.FaceClusterFilter, cursor services.FaceClusterCursorKey, limit int) (services.FaceClusterPage, error) {
	page, err := a.faceReview.ListFaceClusterPage(a.backgroundContext(), filter, cursor, limit)
	if err != nil {
		log.Printf("API ListFaceClusterPage status=%q media_kind=%q err=%v", filter.Status, filter.MediaKind, err)
	}
	return page, err
}

// ListIgnoredFaceClusters 列出已忽略的簇，附忽略之后并入的观测数（D-PC30）。
func (a *App) ListIgnoredFaceClusters(cursor uint, limit int) (services.IgnoredFaceClusterPage, error) {
	page, err := a.faceReview.ListIgnoredFaceClusters(a.backgroundContext(), cursor, limit)
	if err != nil {
		log.Printf("API ListIgnoredFaceClusters err=%v", err)
	}
	return page, err
}

// RestoreFaceCluster 把已忽略的簇恢复为未命名（D-PC30）。
func (a *App) RestoreFaceCluster(clusterID uint) error {
	err := a.faceReview.RestoreFaceCluster(a.backgroundContext(), clusterID)
	log.Printf("API RestoreFaceCluster cluster_id=%d err=%v", clusterID, err)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return err
}

// PreviewFaceClusterUnlink 预览解除关联/改派牵动的媒体（只读）。
func (a *App) PreviewFaceClusterUnlink(clusterID uint) ([]services.FaceUnlinkMediaView, error) {
	views, err := a.faceReview.PreviewFaceClusterUnlink(a.backgroundContext(), clusterID)
	if err != nil {
		log.Printf("API PreviewFaceClusterUnlink cluster_id=%d err=%v", clusterID, err)
	}
	return views, err
}

// UnlinkFaceCluster 把已命名簇解回未命名；removeRelations 为真时同时删除只由该簇覆盖的关系。
func (a *App) UnlinkFaceCluster(clusterID uint, removeRelations bool) (services.FaceClusterView, error) {
	view, err := a.faceReview.UnlinkFaceCluster(a.backgroundContext(), clusterID, removeRelations)
	log.Printf("API UnlinkFaceCluster cluster_id=%d remove_relations=%v err=%v", clusterID, removeRelations, err)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return view, err
}

// ReassignFaceCluster 把已命名簇改派给其他人物；moveRelations 为真时同时迁移关系。
func (a *App) ReassignFaceCluster(clusterID, targetPersonID uint, moveRelations bool) (services.FaceClusterView, error) {
	view, err := a.faceReview.ReassignFaceCluster(a.backgroundContext(), clusterID, targetPersonID, moveRelations)
	log.Printf("API ReassignFaceCluster cluster_id=%d target_person_id=%d move_relations=%v err=%v", clusterID, targetPersonID, moveRelations, err)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return view, err
}

// DismissFaceClusterAppend 忽略追加候选：同一条观测不再提示，关系不动（D-019）。
func (a *App) DismissFaceClusterAppend(clusterID uint) error {
	err := a.faceReview.DismissFaceClusterAppend(a.backgroundContext(), clusterID)
	log.Printf("API DismissFaceClusterAppend cluster_id=%d err=%v", clusterID, err)
	if err == nil {
		a.emitFaceReviewChanged()
	}
	return err
}

// emitFaceReviewChanged 通知前端审阅数据变了。只在动作成功后发：失败时面板上的
// 数据还是对的，白刷一次只会把用户正在看的卡片抽走。
func (a *App) emitFaceReviewChanged() {
	if a.ctx != nil && a.ctx.Err() == nil {
		runtime.EventsEmit(a.ctx, "face-review-changed")
	}
}
