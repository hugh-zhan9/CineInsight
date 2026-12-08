package app

import (
	"context"
	"errors"
	"video-master/internal/bt"
)

func (a *App) getEpisodeService() *bt.EpisodeService {
	if a.collectionService == nil {
		return nil
	}
	a.episodeServiceMu.Lock()
	defer a.episodeServiceMu.Unlock()
	if a.episodeService == nil {
		a.episodeService = bt.NewEpisodeService(a.collectionService)
	}
	return a.episodeService
}

func (a *App) beginEpisodeOperation(needsBT bool) (context.Context, func(), *bt.EpisodeService, error) {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return nil, nil, nil, err
	}
	episodes := a.getEpisodeService()
	if episodes == nil {
		done()
		return nil, nil, nil, errors.New("作品集服务尚未就绪")
	}
	if needsBT {
		if a.bt == nil || a.bt.service == nil {
			done()
			return nil, nil, nil, bt.ErrBTConnection
		}
		a.bt.mu.Lock()
		ready := a.bt.ready
		a.bt.mu.Unlock()
		if !ready {
			done()
			return nil, nil, nil, bt.ErrBTRestorePending
		}
	}
	return ctx, done, episodes, nil
}
func (a *App) PrepareEpisodeResourceSearch(request bt.EpisodeResourceSearchRequest) bt.EpisodeSearchResult {
	ctx, done, episodes, err := a.beginEpisodeOperation(false)
	if err != nil {
		return bt.EpisodeSearchResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	data, err := episodes.PrepareEpisodeResourceSearch(ctx, request)
	if err != nil {
		return bt.EpisodeSearchResult{Status: "error", Error: a.experienceError(err)}
	}
	return bt.EpisodeSearchResult{Status: "ok", Data: data}
}
func (a *App) SubmitEpisodeDownload(request bt.EpisodeDownloadRequest) bt.EpisodeDownloadResult {
	ctx, done, episodes, err := a.beginEpisodeOperation(true)
	if err != nil {
		return bt.EpisodeDownloadResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	data, err := a.bt.service.SubmitEpisodeDownload(ctx, episodes, request)
	if err != nil {
		return bt.EpisodeDownloadResult{Status: "error", Error: a.experienceError(err)}
	}
	return bt.EpisodeDownloadResult{Status: "ok", Data: &data}
}
func (a *App) ListEpisodeAcquisitions(request bt.EpisodeAcquisitionRequest) bt.EpisodeAcquisitionListResult {
	ctx, done, episodes, err := a.beginEpisodeOperation(true)
	if err != nil {
		return bt.EpisodeAcquisitionListResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	data, err := episodes.ListEpisodeAcquisitions(ctx, request)
	if err != nil {
		return bt.EpisodeAcquisitionListResult{Status: "error", Error: a.experienceError(err)}
	}
	return bt.EpisodeAcquisitionListResult{Status: "ok", Data: data}
}
func (a *App) PreviewEpisodeAssociation(request bt.EpisodeAssociationRequest) bt.EpisodeAssociationPreviewResult {
	ctx, done, episodes, err := a.beginEpisodeOperation(true)
	if err != nil {
		return bt.EpisodeAssociationPreviewResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	data, err := episodes.PreviewEpisodeAssociation(ctx, request)
	if err != nil {
		return bt.EpisodeAssociationPreviewResult{Status: "error", Error: a.experienceError(err)}
	}
	return bt.EpisodeAssociationPreviewResult{Status: "ok", Data: data}
}
func (a *App) ConfirmEpisodeAssociation(token string) bt.EpisodeAssociationConfirmResult {
	ctx, done, episodes, err := a.beginEpisodeOperation(true)
	if err != nil {
		return bt.EpisodeAssociationConfirmResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	data, err := episodes.ConfirmEpisodeAssociation(ctx, token)
	if err != nil {
		return bt.EpisodeAssociationConfirmResult{Status: "error", Error: a.experienceError(err)}
	}
	return bt.EpisodeAssociationConfirmResult{Status: "ok", Data: data}
}

func (a *App) DescribeEpisodeCandidates(request bt.EpisodeCandidatesRequest) bt.EpisodeCandidatesResult {
	ctx, done, episodes, err := a.beginEpisodeOperation(true)
	if err != nil {
		return bt.EpisodeCandidatesResult{Status: "error", Error: a.experienceError(err)}
	}
	defer done()
	data, err := a.bt.service.DescribeEpisodeCandidates(ctx, episodes, request)
	if err != nil {
		return bt.EpisodeCandidatesResult{Status: "error", Error: a.experienceError(err)}
	}
	return bt.EpisodeCandidatesResult{Status: "ok", Data: data}
}
