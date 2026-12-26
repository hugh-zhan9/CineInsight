package app

import (
	"context"

	"video-master/services"
)

// 数据维护四项（docs/loopx/design/2026-10-12-data-care）在 App 层的公共接线。
// 每一项的初始化、启动、停止与任务中心适配各在自己的文件里（app_lost_media.go、
// app_metadata_edit.go、app_automation_rules.go、app_data_health.go），这里只按固定顺序调用。

type dataCareServices struct {
	lost         *services.LostMediaService
	completeness *services.MetadataCompletenessService
	batchEdit    *services.MetadataBatchEditService
	rules        *services.AutomationRuleService
	health       *services.DataHealthService
}

// initDataCare 在 NewApp 末尾构造四项服务并接上登记表等对象间引用（不依赖启动顺序）。
func (a *App) initDataCare(dataDir string) {
	a.initLostMedia(dataDir)
	a.initMetadataEdit(dataDir)
	a.initAutomationRules(dataDir)
	a.initDataHealth(dataDir)
	// 体检的「孤儿文件」项只汇总，判定与回收归失联页签（D-DH-04 / D-LD-05）。
	a.dataCare.health.SetOrphanFileSummary(a.dataCare.lost.OrphanFileTotals)
}

// startDataCare 在 startup 里接上依赖运行时上下文的部分（事件推送、常驻队列）。
func (a *App) startDataCare(ctx context.Context, emit func(event string, data any)) {
	a.startLostMedia(ctx, emit)
	a.startMetadataEdit(ctx, emit)
	a.startAutomationRules(ctx, emit)
	a.startDataHealth(ctx, emit)
}

// stopDataCare 停止并等待四项的后台工作：进入数据库恢复维护与退出时调用。
func (a *App) stopDataCare() {
	a.stopLostMedia()
	a.stopMetadataEdit()
	a.stopAutomationRules()
	a.stopDataHealth()
}

// resumeDataCare 在数据库恢复失败续跑时恢复常驻部分（例如新入库的规则队列）。
func (a *App) resumeDataCare() {
	// Resume only opens the existing local rule queue; it needs no UI runtime.
	a.resumeAutomationRules(a.ctx)
}

// taskCenterDataCare 是数据维护四项合并后的统一任务中心适配（BackgroundTaskDataCare）。
// 聚合失联治理、批量编辑、自动规则与数据体检的运行态、进度与上一轮结果；没有零参启动，
// 运行中可取消可中断子项（失联治理、自动规则、数据体检）。
func (a *App) taskCenterDataCare(src *taskCenterSources) taskCenterKeyState {
	var (
		lostRunning   bool
		batchRunning  bool
		rulesRunning  bool
		healthRunning bool
		progress      *TaskProgress
		lastRun       *TaskLastRun
	)
	if a.dataCare.lost != nil {
		status := a.dataCare.lost.Status()
		lostRunning = status.Running
		if status.Running {
			progress = runningProgress(true, status.Processed, status.Total)
		}
	}
	if a.dataCare.batchEdit != nil {
		status := a.dataCare.batchEdit.Status()
		batchRunning = status.Running
		if progress == nil && status.Running {
			progress = runningProgress(true, status.Done, status.Total)
		}
		if !status.Running && status.FinishedAt != nil {
			lastRun = newerTaskLastRun(lastRun, singleOutcomeRun(status.FinishedAt, status.LastError))
		}
	}
	if a.dataCare.rules != nil {
		status := a.dataCare.rules.GetAutomationRuleRunStatus()
		rulesRunning = status.Running
		if progress == nil && status.Running {
			progress = runningProgress(true, status.Processed, status.Total)
		}
		if !status.Running && status.Completed {
			lastRun = newerTaskLastRun(lastRun, automationRuleLastRun(status))
		}
	}
	if a.dataCare.health != nil {
		healthRunning = a.dataCare.health.Running()
	}
	regRunning := src.running[string(services.BackgroundTaskDataCare)]
	running := lostRunning || batchRunning || rulesRunning || healthRunning || regRunning
	cancellable := lostRunning || rulesRunning || healthRunning || (regRunning && !batchRunning)
	return taskCenterKeyState{
		running:   running,
		canCancel: cancellable,
		progress:  progress,
		lastRun:   lastRun,
	}
}

// dataCareQuitTasks 报告会被退出打断的写任务（仅失联治理、批量编辑、自动规则）。
// 数据体检只读，不阻止退出；直接读内存运行位，避免把数据体检误算作退出阻塞项。
func (a *App) dataCareQuitTasks() []QuitBlockingTask {
	count := 0
	if a.dataCare.lost != nil && a.dataCare.lost.Status().Running {
		count++
	}
	if a.dataCare.batchEdit != nil && a.dataCare.batchEdit.Status().Running {
		count++
	}
	if a.dataCare.rules != nil && a.dataCare.rules.GetAutomationRuleRunStatus().Running {
		count++
	}
	if count == 0 {
		return []QuitBlockingTask{}
	}
	return []QuitBlockingTask{{Key: string(services.BackgroundTaskDataCare), Running: count, Names: []string{}}}
}
