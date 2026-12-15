package app

import "video-master/services"

func (a *App) PreviewImageJXLBatch(req services.ImageJXLPreviewRequest) (*services.ImageJXLPreviewResult, error) {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return nil, err
	}
	defer done()
	result, err := a.imageJXL.Preview(ctx, req)
	return result, services.WithoutAbsolutePaths(err)
}

func (a *App) StartImageJXLBatch(req services.ImageJXLStartRequest) (*services.ImageJXLStatus, error) {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return nil, err
	}
	defer done()
	status, err := a.imageJXL.Start(ctx, req)
	return status, services.WithoutAbsolutePaths(err)
}

func (a *App) GetImageJXLStatus() services.ImageJXLStatus {
	return a.imageJXL.Status()
}

func (a *App) CancelImageJXLBatch() error {
	return services.WithoutAbsolutePaths(a.imageJXL.Cancel())
}

func (a *App) ConvertSingleImageToJXL(imageID uint, allowPermanentDelete bool) (*services.ImageJXLSingleResult, error) {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return nil, err
	}
	defer done()
	result, err := a.imageJXL.ConvertSingleImageToJXL(ctx, imageID, allowPermanentDelete)
	return result, services.WithoutAbsolutePaths(err)
}

func (a *App) RepairAndConvertSingleImageToJXL(imageID uint, allowPermanentDelete bool) (*services.ImageJXLSingleResult, error) {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return nil, err
	}
	defer done()
	result, err := a.imageJXL.RepairAndConvertSingleImageToJXL(ctx, imageID, allowPermanentDelete)
	return result, services.WithoutAbsolutePaths(err)
}

func (a *App) RestoreImageJXLToJPEG(imageID uint, allowPermanentDelete bool) (*services.ImageJXLRestoreResult, error) {
	ctx, done, err := a.beginFunctionalPolish()
	if err != nil {
		return nil, err
	}
	defer done()
	result, err := a.imageJXL.RestoreJXLToJPEG(ctx, imageID, true, allowPermanentDelete)
	return result, services.WithoutAbsolutePaths(err)
}
