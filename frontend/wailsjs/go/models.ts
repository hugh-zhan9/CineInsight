export namespace app {
	
	export class HealthMetric {
	    key: string;
	    label: string;
	    value: number;
	    unit: string;
	
	    static createFrom(source: any = {}) {
	        return new HealthMetric(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.key = source["key"];
	        this.label = source["label"];
	        this.value = source["value"];
	        this.unit = source["unit"];
	    }
	}
	export class HealthItem {
	    key: string;
	    label: string;
	    state: string;
	    reason_code: string;
	    detail: string;
	    observed_at?: string;
	    local_detail?: string;
	    action_id?: string;
	    metrics: HealthMetric[];
	
	    static createFrom(source: any = {}) {
	        return new HealthItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.key = source["key"];
	        this.label = source["label"];
	        this.state = source["state"];
	        this.reason_code = source["reason_code"];
	        this.detail = source["detail"];
	        this.observed_at = source["observed_at"];
	        this.local_detail = source["local_detail"];
	        this.action_id = source["action_id"];
	        this.metrics = this.convertValues(source["metrics"], HealthMetric);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class HealthReportExport {
	    saved: boolean;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new HealthReportExport(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.saved = source["saved"];
	        this.message = source["message"];
	    }
	}
	export class HealthSection {
	    key: string;
	    checked_at: string;
	    items: HealthItem[];
	
	    static createFrom(source: any = {}) {
	        return new HealthSection(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.key = source["key"];
	        this.checked_at = source["checked_at"];
	        this.items = this.convertValues(source["items"], HealthItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PendingWorkSummary {
	    ai_video_candidates: number;
	    ai_video_failed_runs: number;
	    ai_image_candidates: number;
	    same_source_unconfirmed: number;
	    face_unnamed: number;
	    face_append_pending: number;
	    collection_suggestions: number;
	    cleanup_candidates: number;
	    local_metadata_updates: number;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new PendingWorkSummary(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.ai_video_candidates = source["ai_video_candidates"];
	        this.ai_video_failed_runs = source["ai_video_failed_runs"];
	        this.ai_image_candidates = source["ai_image_candidates"];
	        this.same_source_unconfirmed = source["same_source_unconfirmed"];
	        this.face_unnamed = source["face_unnamed"];
	        this.face_append_pending = source["face_append_pending"];
	        this.collection_suggestions = source["collection_suggestions"];
	        this.cleanup_candidates = source["cleanup_candidates"];
	        this.local_metadata_updates = source["local_metadata_updates"];
	        this.total = source["total"];
	    }
	}
	export class TaskLastRun {
	    finished_at?: string;
	    succeeded: number;
	    skipped: number;
	    remaining?: number;
	    failed: number;
	    failures: string[];
	    cancelled: boolean;
	    reused: number;
	    out_of_scope: number;
	    nothing_to_do: boolean;
	
	    static createFrom(source: any = {}) {
	        return new TaskLastRun(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.finished_at = source["finished_at"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.remaining = source["remaining"];
	        this.failed = source["failed"];
	        this.failures = source["failures"];
	        this.cancelled = source["cancelled"];
	        this.reused = source["reused"];
	        this.out_of_scope = source["out_of_scope"];
	        this.nothing_to_do = source["nothing_to_do"];
	    }
	}
	export class TaskRunCounts {
	    succeeded: number;
	    reused: number;
	    failed: number;
	    out_of_scope: number;
	
	    static createFrom(source: any = {}) {
	        return new TaskRunCounts(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.succeeded = source["succeeded"];
	        this.reused = source["reused"];
	        this.failed = source["failed"];
	        this.out_of_scope = source["out_of_scope"];
	    }
	}
	export class TaskProgress {
	    done: number;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new TaskProgress(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.done = source["done"];
	        this.total = source["total"];
	    }
	}
	export class TaskCenterItem {
	    key: string;
	    state: string;
	    gate_reason: string;
	    preparing: boolean;
	    progress?: TaskProgress;
	    run_counts?: TaskRunCounts;
	    last_run?: TaskLastRun;
	    actions: string[];
	
	    static createFrom(source: any = {}) {
	        return new TaskCenterItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.key = source["key"];
	        this.state = source["state"];
	        this.gate_reason = source["gate_reason"];
	        this.preparing = source["preparing"];
	        this.progress = this.convertValues(source["progress"], TaskProgress);
	        this.run_counts = this.convertValues(source["run_counts"], TaskRunCounts);
	        this.last_run = this.convertValues(source["last_run"], TaskLastRun);
	        this.actions = source["actions"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TaskRecentJob {
	    kind: string;
	    id: string;
	    video_id: number;
	    output_video_id?: number;
	    title: string;
	    status: string;
	    error_code?: string;
	    message: string;
	    finished_at?: string;
	    actions: string[];
	
	    static createFrom(source: any = {}) {
	        return new TaskRecentJob(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.output_video_id = source["output_video_id"];
	        this.title = source["title"];
	        this.status = source["status"];
	        this.error_code = source["error_code"];
	        this.message = source["message"];
	        this.finished_at = source["finished_at"];
	        this.actions = source["actions"];
	    }
	}
	export class TaskCenterSnapshot {
	    items: TaskCenterItem[];
	    recent: TaskRecentJob[];
	    warnings: string[];
	
	    static createFrom(source: any = {}) {
	        return new TaskCenterSnapshot(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], TaskCenterItem);
	        this.recent = this.convertValues(source["recent"], TaskRecentJob);
	        this.warnings = source["warnings"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TaskFailureRuns {
	    runs: models.TaskFailureRun[];
	    warning: string;
	
	    static createFrom(source: any = {}) {
	        return new TaskFailureRuns(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.runs = this.convertValues(source["runs"], models.TaskFailureRun);
	        this.warning = source["warning"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	

}

export namespace browserbridge {

	export class BrowserBridgeStatus {
	    running: boolean;
	    enabled: boolean;
	    port: number;
	    url: string;
	    startup_error: string;
	    allowed_access: string;

	    static createFrom(source: any = {}) {
	        return new BrowserBridgeStatus(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.enabled = source["enabled"];
	        this.port = source["port"];
	        this.url = source["url"];
	        this.startup_error = source["startup_error"];
	        this.allowed_access = source["allowed_access"];
	    }
	}
	export class BrowserDownloadTask {
	    id: string;
	    url: string;
	    kind: string;
	    title: string;
	    filename: string;
	    output_path: string;
	    directory: string;
	    page_url: string;
	    state: string;
	    video_id: number;
	    processed_seconds: number;
	    bytes_written: number;
	    error: string;
	    import_error: string;
	    import_status: string;
	    retryable: boolean;
	    duplicate?: services.DownloadDuplicateView;
	    created_at: number;
	    updated_at: number;
	    finished_at: number;

	    static createFrom(source: any = {}) {
	        return new BrowserDownloadTask(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.url = source["url"];
	        this.kind = source["kind"];
	        this.title = source["title"];
	        this.filename = source["filename"];
	        this.output_path = source["output_path"];
	        this.directory = source["directory"];
	        this.page_url = source["page_url"];
	        this.state = source["state"];
	        this.video_id = source["video_id"];
	        this.processed_seconds = source["processed_seconds"];
	        this.bytes_written = source["bytes_written"];
	        this.error = source["error"];
	        this.import_error = source["import_error"];
	        this.import_status = source["import_status"];
	        this.retryable = source["retryable"];
	        this.duplicate = this.convertValues(source["duplicate"], services.DownloadDuplicateView);
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.finished_at = source["finished_at"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BrowserDownloadActionResult {
	    code: string;
	    message?: string;
	    task?: BrowserDownloadTask;
	
	    static createFrom(source: any = {}) {
	        return new BrowserDownloadActionResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.code = source["code"];
	        this.message = source["message"];
	        this.task = this.convertValues(source["task"], BrowserDownloadTask);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

}

export namespace bt {

	export class BTSecretChange {
	    operation: string;
	    value: string;
	
	    static createFrom(source: any = {}) {
	        return new BTSecretChange(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.operation = source["operation"];
	        this.value = source["value"];
	    }
	}
	export class BTConnectionRequest {
	    expected_revision: number;
	    prowlarr_base: string;
	    qb_base: string;
	    qb_username: string;
	    download_root: string;
	    enabled: boolean;
	    prowlarr_key: BTSecretChange;
	    qb_password: BTSecretChange;
	
	    static createFrom(source: any = {}) {
	        return new BTConnectionRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.expected_revision = source["expected_revision"];
	        this.prowlarr_base = source["prowlarr_base"];
	        this.qb_base = source["qb_base"];
	        this.qb_username = source["qb_username"];
	        this.download_root = source["download_root"];
	        this.enabled = source["enabled"];
	        this.prowlarr_key = this.convertValues(source["prowlarr_key"], BTSecretChange);
	        this.qb_password = this.convertValues(source["qb_password"], BTSecretChange);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BTConnectionTestResult {
	    prowlarr_status: string;
	    qb_status: string;
	    prowlarr_version: string;
	    qb_version: string;
	    qb_api_version: string;
	    metadata_preview_status: string;
	
	    static createFrom(source: any = {}) {
	        return new BTConnectionTestResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.prowlarr_status = source["prowlarr_status"];
	        this.qb_status = source["qb_status"];
	        this.prowlarr_version = source["prowlarr_version"];
	        this.qb_version = source["qb_version"];
	        this.qb_api_version = source["qb_api_version"];
	        this.metadata_preview_status = source["metadata_preview_status"];
	    }
	}
	export class BTConnectionView {
	    instance_id: string;
	    revision: number;
	    prowlarr_base: string;
	    qb_base: string;
	    qb_username: string;
	    download_root: string;
	    enabled: boolean;
	    prowlarr_key_configured: boolean;
	    qb_password_configured: boolean;
	    credential_status: string;

	    static createFrom(source: any = {}) {
	        return new BTConnectionView(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.instance_id = source["instance_id"];
	        this.revision = source["revision"];
	        this.prowlarr_base = source["prowlarr_base"];
	        this.qb_base = source["qb_base"];
	        this.qb_username = source["qb_username"];
	        this.download_root = source["download_root"];
	        this.enabled = source["enabled"];
	        this.prowlarr_key_configured = source["prowlarr_key_configured"];
	        this.qb_password_configured = source["qb_password_configured"];
	        this.credential_status = source["credential_status"];
	    }
	}
	export class BTControlRequest {
	    task_id: string;
	    expected_revision: number;
	    action: string;
	    confirmed: boolean;

	    static createFrom(source: any = {}) {
	        return new BTControlRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.task_id = source["task_id"];
	        this.expected_revision = source["expected_revision"];
	        this.action = source["action"];
	        this.confirmed = source["confirmed"];
	    }
	}
	export class BTDuplicateMatchView {
	    video_id: number;
	    title: string;
	    kind: string;
	    relation: string;
	    width: number;
	    height: number;
	    size: string;
	
	    static createFrom(source: any = {}) {
	        return new BTDuplicateMatchView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.kind = source["kind"];
	        this.relation = source["relation"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.size = source["size"];
	    }
	}
	export class BTDuplicateView {
	    status: string;
	    matches: BTDuplicateMatchView[];
	    unhashed_videos: number;
	    error: string;
	    version_error: string;

	    static createFrom(source: any = {}) {
	        return new BTDuplicateView(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.matches = this.convertValues(source["matches"], BTDuplicateMatchView);
	        this.unhashed_videos = source["unhashed_videos"];
	        this.error = source["error"];
	        this.version_error = source["version_error"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BTFileView {
	    duplicate?: BTDuplicateView;
	    id: string;
	    path: string;
	    size: string;
	    selected: boolean;
	    selectable: boolean;
	    padding: boolean;
	    kind: string;
	    progress: number;
	    import_state: string;
	    video_id?: number;
	    error_code: string;
	
	    static createFrom(source: any = {}) {
	        return new BTFileView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.duplicate = this.convertValues(source["duplicate"], BTDuplicateView);
	        this.id = source["id"];
	        this.path = source["path"];
	        this.size = source["size"];
	        this.selected = source["selected"];
	        this.selectable = source["selectable"];
	        this.padding = source["padding"];
	        this.kind = source["kind"];
	        this.progress = source["progress"];
	        this.import_state = source["import_state"];
	        this.video_id = source["video_id"];
	        this.error_code = source["error_code"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BTIndexerSearchStatus {
	    indexer_id: number;
	    status: string;
	    coverage: string;
	
	    static createFrom(source: any = {}) {
	        return new BTIndexerSearchStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.indexer_id = source["indexer_id"];
	        this.status = source["status"];
	        this.coverage = source["coverage"];
	    }
	}
	export class BTIndexerView {
	    id: number;
	    name: string;
	    protocol: string;
	    enabled: boolean;
	    health: string;
	
	    static createFrom(source: any = {}) {
	        return new BTIndexerView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.protocol = source["protocol"];
	        this.enabled = source["enabled"];
	        this.health = source["health"];
	    }
	}
	export class BTResource {
	    result_token: string;
	    title: string;
	    indexer_id: number;
	    indexer: string;
	    size: string;
	    seeders?: number;
	    publish_time?: string;
	    poster_path: string;
	
	    static createFrom(source: any = {}) {
	        return new BTResource(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.result_token = source["result_token"];
	        this.title = source["title"];
	        this.indexer_id = source["indexer_id"];
	        this.indexer = source["indexer"];
	        this.size = source["size"];
	        this.seeders = source["seeders"];
	        this.publish_time = source["publish_time"];
	        this.poster_path = source["poster_path"];
	    }
	}
	export class BTResourceDetail {
	    description: string;
	    media_info: string;
	    image_paths: string[];
	
	    static createFrom(source: any = {}) {
	        return new BTResourceDetail(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.description = source["description"];
	        this.media_info = source["media_info"];
	        this.image_paths = source["image_paths"];
	    }
	}
	export class BTSearchResult {
	    resources: BTResource[];
	    indexers: BTIndexerSearchStatus[];
	    truncated: boolean;
	
	    static createFrom(source: any = {}) {
	        return new BTSearchResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.resources = this.convertValues(source["resources"], BTResource);
	        this.indexers = this.convertValues(source["indexers"], BTIndexerSearchStatus);
	        this.truncated = source["truncated"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class BTSubmitRequest {
	    draft_id: string;
	    expected_revision: number;
	    selected_file_ids: string[];
	
	    static createFrom(source: any = {}) {
	        return new BTSubmitRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.draft_id = source["draft_id"];
	        this.expected_revision = source["expected_revision"];
	        this.selected_file_ids = source["selected_file_ids"];
	    }
	}
	export class BTTaskView {
	    id: string;
	    revision: number;
	    title: string;
	    indexer_id: number;
	    indexer_name: string;
	    stage: string;
	    remote_state: string;
	    save_path: string;
	    error_code: string;
	    pending_action: string;
	    unresolved_write: boolean;
	    read_only_reason?: string;
	    files: BTFileView[];
	    selected_bytes: string;
	    total_bytes: string;
	    progress: number;
	    download_complete: boolean;
	    selected_video_count: number;
	    imported_count: number;
	    failed_count: number;
	    expires_at?: string;
	    actions: string[];
	
	    static createFrom(source: any = {}) {
	        return new BTTaskView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.revision = source["revision"];
	        this.title = source["title"];
	        this.indexer_id = source["indexer_id"];
	        this.indexer_name = source["indexer_name"];
	        this.stage = source["stage"];
	        this.remote_state = source["remote_state"];
	        this.save_path = source["save_path"];
	        this.error_code = source["error_code"];
	        this.pending_action = source["pending_action"];
	        this.unresolved_write = source["unresolved_write"];
	        this.read_only_reason = source["read_only_reason"];
	        this.files = this.convertValues(source["files"], BTFileView);
	        this.selected_bytes = source["selected_bytes"];
	        this.total_bytes = source["total_bytes"];
	        this.progress = source["progress"];
	        this.download_complete = source["download_complete"];
	        this.selected_video_count = source["selected_video_count"];
	        this.imported_count = source["imported_count"];
	        this.failed_count = source["failed_count"];
	        this.expires_at = source["expires_at"];
	        this.actions = source["actions"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EpisodeAcquisitionCursor {
	    signature: string;
	    created_at: string;
	    id: string;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAcquisitionCursor(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.signature = source["signature"];
	        this.created_at = source["created_at"];
	        this.id = source["id"];
	    }
	}
	export class EpisodeAcquisitionItem {
	    origin_id: string;
	    revision: number;
	    task_id: string;
	    file_id: string;
	    collection_id: number;
	    collection_title: string;
	    title: string;
	    requested_season: number;
	    requested_episodes: number[];
	    season?: number;
	    episode?: number;
	    video_id?: number;
	    state: string;
	    reason: string;
	    can_associate: boolean;

	    static createFrom(source: any = {}) {
	        return new EpisodeAcquisitionItem(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.origin_id = source["origin_id"];
	        this.revision = source["revision"];
	        this.task_id = source["task_id"];
	        this.file_id = source["file_id"];
	        this.collection_id = source["collection_id"];
	        this.collection_title = source["collection_title"];
	        this.title = source["title"];
	        this.requested_season = source["requested_season"];
	        this.requested_episodes = source["requested_episodes"];
	        this.season = source["season"];
	        this.episode = source["episode"];
	        this.video_id = source["video_id"];
	        this.state = source["state"];
	        this.reason = source["reason"];
	        this.can_associate = source["can_associate"];
	    }
	}
	export class EpisodeAcquisitionPage {
	    items: EpisodeAcquisitionItem[];
	    next_cursor?: EpisodeAcquisitionCursor;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAcquisitionPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], EpisodeAcquisitionItem);
	        this.next_cursor = this.convertValues(source["next_cursor"], EpisodeAcquisitionCursor);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EpisodeAcquisitionListResult {
	    status: string;
	    data?: EpisodeAcquisitionPage;
	    error?: services.ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAcquisitionListResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], EpisodeAcquisitionPage);
	        this.error = this.convertValues(source["error"], services.ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class EpisodeAcquisitionRequest {
	    collection_id: number;
	    task_id: string;
	    cursor?: EpisodeAcquisitionCursor;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAcquisitionRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.collection_id = source["collection_id"];
	        this.task_id = source["task_id"];
	        this.cursor = this.convertValues(source["cursor"], EpisodeAcquisitionCursor);
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EpisodeAssociationChoice {
	    file_id: string;
	    origin_id: string;
	    expected_origin_revision: number;
	    season: number;
	    episode: number;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAssociationChoice(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.file_id = source["file_id"];
	        this.origin_id = source["origin_id"];
	        this.expected_origin_revision = source["expected_origin_revision"];
	        this.season = source["season"];
	        this.episode = source["episode"];
	    }
	}
	export class EpisodeAssociationResult {
	    collection_id: number;
	    linked_count: number;
	    video_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAssociationResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.collection_id = source["collection_id"];
	        this.linked_count = source["linked_count"];
	        this.video_ids = source["video_ids"];
	    }
	}
	export class EpisodeAssociationConfirmResult {
	    status: string;
	    data?: EpisodeAssociationResult;
	    error?: services.ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAssociationConfirmResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], EpisodeAssociationResult);
	        this.error = this.convertValues(source["error"], services.ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EpisodeAssociationItem {
	    origin_id: string;
	    file_id: string;
	    video_id: number;
	    title: string;
	    season: number;
	    episode: number;
	    existing_season?: number;
	    existing_episode?: number;
	    different_from_request: boolean;
	    already_linked: boolean;
	    conflict: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAssociationItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.origin_id = source["origin_id"];
	        this.file_id = source["file_id"];
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.season = source["season"];
	        this.episode = source["episode"];
	        this.existing_season = source["existing_season"];
	        this.existing_episode = source["existing_episode"];
	        this.different_from_request = source["different_from_request"];
	        this.already_linked = source["already_linked"];
	        this.conflict = source["conflict"];
	        this.message = source["message"];
	    }
	}
	export class EpisodeAssociationPreview {
	    preview_token: string;
	    expires_at: string;
	    collection_id: number;
	    collection_title: string;
	    items: EpisodeAssociationItem[];
	    conflicts: number;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAssociationPreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.preview_token = source["preview_token"];
	        this.expires_at = source["expires_at"];
	        this.collection_id = source["collection_id"];
	        this.collection_title = source["collection_title"];
	        this.items = this.convertValues(source["items"], EpisodeAssociationItem);
	        this.conflicts = source["conflicts"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EpisodeAssociationPreviewResult {
	    status: string;
	    data?: EpisodeAssociationPreview;
	    error?: services.ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAssociationPreviewResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], EpisodeAssociationPreview);
	        this.error = this.convertValues(source["error"], services.ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EpisodeAssociationRequest {
	    task_id: string;
	    items: EpisodeAssociationChoice[];
	
	    static createFrom(source: any = {}) {
	        return new EpisodeAssociationRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.task_id = source["task_id"];
	        this.items = this.convertValues(source["items"], EpisodeAssociationChoice);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class EpisodeCandidateHint {
	    result_token: string;
	    hint: string;
	    library_status: string;
	    download_status: string;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeCandidateHint(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.result_token = source["result_token"];
	        this.hint = source["hint"];
	        this.library_status = source["library_status"];
	        this.download_status = source["download_status"];
	    }
	}
	export class EpisodeCandidatePage {
	    items: EpisodeCandidateHint[];
	
	    static createFrom(source: any = {}) {
	        return new EpisodeCandidatePage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], EpisodeCandidateHint);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EpisodeCandidatesRequest {
	    origin_token: string;
	    result_tokens: string[];
	
	    static createFrom(source: any = {}) {
	        return new EpisodeCandidatesRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.origin_token = source["origin_token"];
	        this.result_tokens = source["result_tokens"];
	    }
	}
	export class EpisodeCandidatesResult {
	    status: string;
	    data?: EpisodeCandidatePage;
	    error?: services.ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeCandidatesResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], EpisodeCandidatePage);
	        this.error = this.convertValues(source["error"], services.ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EpisodeFileChoice {
	    file_id: string;
	    season: number;
	    episode: number;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeFileChoice(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.file_id = source["file_id"];
	        this.season = source["season"];
	        this.episode = source["episode"];
	    }
	}
	export class EpisodeDownloadRequest {
	    draft_id: string;
	    expected_revision: number;
	    selected_file_ids: string[];
	    origin_token: string;
	    file_episode_choices: EpisodeFileChoice[];
	
	    static createFrom(source: any = {}) {
	        return new EpisodeDownloadRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.draft_id = source["draft_id"];
	        this.expected_revision = source["expected_revision"];
	        this.selected_file_ids = source["selected_file_ids"];
	        this.origin_token = source["origin_token"];
	        this.file_episode_choices = this.convertValues(source["file_episode_choices"], EpisodeFileChoice);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EpisodeDownloadResult {
	    status: string;
	    data?: BTTaskView;
	    error?: services.ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeDownloadResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], BTTaskView);
	        this.error = this.convertValues(source["error"], services.ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class EpisodeResourceSearch {
	    origin_token: string;
	    expires_at: string;
	    collection_id: number;
	    collection_title: string;
	    season: number;
	    targets: number[];
	    query: string;
	    notice: string;
	    report_signature: string;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeResourceSearch(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.origin_token = source["origin_token"];
	        this.expires_at = source["expires_at"];
	        this.collection_id = source["collection_id"];
	        this.collection_title = source["collection_title"];
	        this.season = source["season"];
	        this.targets = source["targets"];
	        this.query = source["query"];
	        this.notice = source["notice"];
	        this.report_signature = source["report_signature"];
	    }
	}
	export class EpisodeResourceSearchRequest {
	    collection_id: number;
	    season: number;
	    episodes: number[];
	    series_confirmed: boolean;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeResourceSearchRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.collection_id = source["collection_id"];
	        this.season = source["season"];
	        this.episodes = source["episodes"];
	        this.series_confirmed = source["series_confirmed"];
	    }
	}
	export class EpisodeSearchResult {
	    status: string;
	    data?: EpisodeResourceSearch;
	    error?: services.ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeSearchResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], EpisodeResourceSearch);
	        this.error = this.convertValues(source["error"], services.ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

}

export namespace database {

	export class BackendConfigFile {
	    path: string;
	    exists: boolean;
	
	    static createFrom(source: any = {}) {
	        return new BackendConfigFile(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.exists = source["exists"];
	    }
	}
	export class StartupBackendGuard {
	    blocked: boolean;
	    reason: string;
	    previous_location: string;
	    config_files: BackendConfigFile[];
	    data_dir_config: string;
	    data_dir_config_status: string;
	    config_snippet: string;
	    pg_host_empty_in_launch_env: boolean;
	
	    static createFrom(source: any = {}) {
	        return new StartupBackendGuard(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.blocked = source["blocked"];
	        this.reason = source["reason"];
	        this.previous_location = source["previous_location"];
	        this.config_files = this.convertValues(source["config_files"], BackendConfigFile);
	        this.data_dir_config = source["data_dir_config"];
	        this.data_dir_config_status = source["data_dir_config_status"];
	        this.config_snippet = source["config_snippet"];
	        this.pg_host_empty_in_launch_env = source["pg_host_empty_in_launch_env"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

}

export namespace jellyfin {
	
	export class JellyfinConfigInput {
	    enabled: boolean;
	    port: number;
	    username: string;
	    password: string;
	
	    static createFrom(source: any = {}) {
	        return new JellyfinConfigInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.enabled = source["enabled"];
	        this.port = source["port"];
	        this.username = source["username"];
	        this.password = source["password"];
	    }
	}
	export class JellyfinFailure {
	    at: string;
	    route_shape: string;
	    status: number;
	
	    static createFrom(source: any = {}) {
	        return new JellyfinFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.at = source["at"];
	        this.route_shape = source["route_shape"];
	        this.status = source["status"];
	    }
	}
	export class JellyfinDiagnostics {
	    enabled: boolean;
	    listening: boolean;
	    last_request_at?: string;
	    last_client: string;
	    last_failure?: JellyfinFailure;
	
	    static createFrom(source: any = {}) {
	        return new JellyfinDiagnostics(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.enabled = source["enabled"];
	        this.listening = source["listening"];
	        this.last_request_at = source["last_request_at"];
	        this.last_client = source["last_client"];
	        this.last_failure = this.convertValues(source["last_failure"], JellyfinFailure);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class JellyfinStatus {
	    enabled: boolean;
	    running: boolean;
	    port: number;
	    username: string;
	    password_set: boolean;
	    lan_urls: string[];
	    startup_error: string;
	
	    static createFrom(source: any = {}) {
	        return new JellyfinStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.enabled = source["enabled"];
	        this.running = source["running"];
	        this.port = source["port"];
	        this.username = source["username"];
	        this.password_set = source["password_set"];
	        this.lan_urls = source["lan_urls"];
	        this.startup_error = source["startup_error"];
	    }
	}

}

export namespace lan {

	export class IOSPairingInfo {
	    enabled: boolean;
	    running: boolean;
	    port: number;
	    host: string;
	    lan_hosts: string[];
	    server_name: string;
	    fingerprint: string;
	    pairing_uri: string;
	    qr_code: string;
	    pin_set: boolean;
	    error?: string;
	
	    static createFrom(source: any = {}) {
	        return new IOSPairingInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.enabled = source["enabled"];
	        this.running = source["running"];
	        this.port = source["port"];
	        this.host = source["host"];
	        this.lan_hosts = source["lan_hosts"];
	        this.server_name = source["server_name"];
	        this.fingerprint = source["fingerprint"];
	        this.pairing_uri = source["pairing_uri"];
	        this.qr_code = source["qr_code"];
	        this.pin_set = source["pin_set"];
	        this.error = source["error"];
	    }
	}

}

export namespace mobile {
	
	export class ShortFeedAccessStatus {
	    enabled: boolean;
	    pin_set: boolean;
	    listening: boolean;
	    url: string;
	    login_locked: boolean;
	    locked_until?: string;
	
	    static createFrom(source: any = {}) {
	        return new ShortFeedAccessStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.enabled = source["enabled"];
	        this.pin_set = source["pin_set"];
	        this.listening = source["listening"];
	        this.url = source["url"];
	        this.login_locked = source["login_locked"];
	        this.locked_until = source["locked_until"];
	    }
	}
	export class ShortFeedServerStatus {
	    running: boolean;
	    bind_address: string;
	    port: number;
	    url: string;
	    lan_urls: string[];
	    startup_error: string;
	    fallback_used: boolean;
	    allowed_access: string;
	
	    static createFrom(source: any = {}) {
	        return new ShortFeedServerStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.bind_address = source["bind_address"];
	        this.port = source["port"];
	        this.url = source["url"];
	        this.lan_urls = source["lan_urls"];
	        this.startup_error = source["startup_error"];
	        this.fallback_used = source["fallback_used"];
	        this.allowed_access = source["allowed_access"];
	    }
	}

}

export namespace models {

	export class ChapterDraftJob {
	    id: number;
	    video_id?: number;
	    title_snapshot: string;
	    status: string;
	    revision: number;
	    attempt: number;
	    input_mode: string;
	    analysis_id?: number;
	    model: string;
	    scope_start_ms: number;
	    scope_end_ms: number;
	    whole: boolean;
	    completed_chunks: number;
	    total_chunks: number;
	    error_code: string;
	    compacted: boolean;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new ChapterDraftJob(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.title_snapshot = source["title_snapshot"];
	        this.status = source["status"];
	        this.revision = source["revision"];
	        this.attempt = source["attempt"];
	        this.input_mode = source["input_mode"];
	        this.analysis_id = source["analysis_id"];
	        this.model = source["model"];
	        this.scope_start_ms = source["scope_start_ms"];
	        this.scope_end_ms = source["scope_end_ms"];
	        this.whole = source["whole"];
	        this.completed_chunks = source["completed_chunks"];
	        this.total_chunks = source["total_chunks"];
	        this.error_code = source["error_code"];
	        this.compacted = source["compacted"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class ChapterSet {
	    id: number;
	    video_id: number;
	    title_snapshot: string;
	    revision: number;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new ChapterSet(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.title_snapshot = source["title_snapshot"];
	        this.revision = source["revision"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class ClipTopic {
	    id: number;
	    name: string;
	    note: string;
	    revision: number;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopic(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.note = source["note"];
	        this.revision = source["revision"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class Tag {
	    id: number;
	    name: string;
	    color: string;
	    namespace: string;
	    automatic_kind: string;
	    is_system: boolean;
	    is_active: boolean;
	    review_required: boolean;
	    sort_order: number;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new Tag(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.color = source["color"];
	        this.namespace = source["namespace"];
	        this.automatic_kind = source["automatic_kind"];
	        this.is_system = source["is_system"];
	        this.is_active = source["is_active"];
	        this.review_required = source["review_required"];
	        this.sort_order = source["sort_order"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class Image {
	    deleted_by: string;
	    id: number;
	    name: string;
	    path: string;
	    directory: string;
	    size: number;
	    width: number;
	    height: number;
	    format: string;
	    is_stale: boolean;
	    is_favorite: boolean;
	    favorited_at?: string;
	    is_liked: boolean;
	    personal_rating?: number;
	    perceptual_hash: string;
	    hash_source_size: number;
	    hash_source_mod_time_ns: number;
	    view_count: number;
	    last_viewed_at?: string;
	    taken_at?: string;
	    camera_make: string;
	    camera_model: string;
	    lens_model: string;
	    iso: number;
	    f_number: number;
	    exposure_time: string;
	    focal_length: number;
	    exif_orientation: number;
	    gps_latitude?: number;
	    gps_longitude?: number;
	    exif_parsed_at?: string;
	    tags: Tag[];
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new Image(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.deleted_by = source["deleted_by"];
	        this.id = source["id"];
	        this.name = source["name"];
	        this.path = source["path"];
	        this.directory = source["directory"];
	        this.size = source["size"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.format = source["format"];
	        this.is_stale = source["is_stale"];
	        this.is_favorite = source["is_favorite"];
	        this.favorited_at = source["favorited_at"];
	        this.is_liked = source["is_liked"];
	        this.personal_rating = source["personal_rating"];
	        this.perceptual_hash = source["perceptual_hash"];
	        this.hash_source_size = source["hash_source_size"];
	        this.hash_source_mod_time_ns = source["hash_source_mod_time_ns"];
	        this.view_count = source["view_count"];
	        this.last_viewed_at = source["last_viewed_at"];
	        this.taken_at = source["taken_at"];
	        this.camera_make = source["camera_make"];
	        this.camera_model = source["camera_model"];
	        this.lens_model = source["lens_model"];
	        this.iso = source["iso"];
	        this.f_number = source["f_number"];
	        this.exposure_time = source["exposure_time"];
	        this.focal_length = source["focal_length"];
	        this.exif_orientation = source["exif_orientation"];
	        this.gps_latitude = source["gps_latitude"];
	        this.gps_longitude = source["gps_longitude"];
	        this.exif_parsed_at = source["exif_parsed_at"];
	        this.tags = this.convertValues(source["tags"], Tag);
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageAITagCandidate {
	    id: number;
	    image_id: number;
	    image: Image;
	    suggested_name: string;
	    normalized_name: string;
	    matched_tag_id?: number;
	    matched_tag?: Tag;
	    confidence: string;
	    reasoning: string;
	    source_summary: string;
	    status: string;
	    created_at: string;
	    updated_at: string;
	    approved_at?: string;
	    rejected_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new ImageAITagCandidate(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.image_id = source["image_id"];
	        this.image = this.convertValues(source["image"], Image);
	        this.suggested_name = source["suggested_name"];
	        this.normalized_name = source["normalized_name"];
	        this.matched_tag_id = source["matched_tag_id"];
	        this.matched_tag = this.convertValues(source["matched_tag"], Tag);
	        this.confidence = source["confidence"];
	        this.reasoning = source["reasoning"];
	        this.source_summary = source["source_summary"];
	        this.status = source["status"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.approved_at = source["approved_at"];
	        this.rejected_at = source["rejected_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageDirectory {
	    id: number;
	    path: string;
	    alias: string;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new ImageDirectory(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.path = source["path"];
	        this.alias = source["alias"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class MediaCollection {
	    id: number;
	    name: string;
	    description: string;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new MediaCollection(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.description = source["description"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class MediaStream {
	    id: number;
	    video_id: number;
	    stream_index: number;
	    stream_type: string;
	    codec_name: string;
	    codec_long_name: string;
	    codec_tag: string;
	    profile: string;
	    bit_rate?: number;
	    language: string;
	    title: string;
	    is_default: boolean;
	    width?: number;
	    height?: number;
	    avg_frame_rate: string;
	    real_frame_rate: string;
	    pixel_format: string;
	    bits_per_raw_sample?: number;
	    color_range: string;
	    color_space: string;
	    color_transfer: string;
	    color_primaries: string;
	    is_hdr?: boolean;
	    is_attached_pic: boolean;
	    sample_rate?: number;
	    channels?: number;
	    channel_layout: string;
	    created_at: string;
	
	    static createFrom(source: any = {}) {
	        return new MediaStream(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.stream_index = source["stream_index"];
	        this.stream_type = source["stream_type"];
	        this.codec_name = source["codec_name"];
	        this.codec_long_name = source["codec_long_name"];
	        this.codec_tag = source["codec_tag"];
	        this.profile = source["profile"];
	        this.bit_rate = source["bit_rate"];
	        this.language = source["language"];
	        this.title = source["title"];
	        this.is_default = source["is_default"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.avg_frame_rate = source["avg_frame_rate"];
	        this.real_frame_rate = source["real_frame_rate"];
	        this.pixel_format = source["pixel_format"];
	        this.bits_per_raw_sample = source["bits_per_raw_sample"];
	        this.color_range = source["color_range"];
	        this.color_space = source["color_space"];
	        this.color_transfer = source["color_transfer"];
	        this.color_primaries = source["color_primaries"];
	        this.is_hdr = source["is_hdr"];
	        this.is_attached_pic = source["is_attached_pic"];
	        this.sample_rate = source["sample_rate"];
	        this.channels = source["channels"];
	        this.channel_layout = source["channel_layout"];
	        this.created_at = source["created_at"];
	    }
	}
	export class MigrationStagedSource {
	    id: number;
	    video_id?: number;
	    original_path: string;
	    staged_path: string;
	    size: number;
	    state: string;
	    cleaned_at?: string;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new MigrationStagedSource(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.original_path = source["original_path"];
	        this.staged_path = source["staged_path"];
	        this.size = source["size"];
	        this.state = source["state"];
	        this.cleaned_at = source["cleaned_at"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class Person {
	    id: number;
	    display_name: string;
	    original_name: string;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new Person(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.display_name = source["display_name"];
	        this.original_name = source["original_name"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class PhotoRecap {
	    id: number;
	    name: string;
	    date_from: string;
	    date_to: string;
	    revision: number;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new PhotoRecap(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.date_from = source["date_from"];
	        this.date_to = source["date_to"];
	        this.revision = source["revision"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class PlaybackQueueState {
	    id: number;
	    revision: number;
	    autoplay: boolean;
	    player: string;
	    current_entry_id?: number;
	    status: string;
	    active_token: string;
	    last_error_code: string;
	    last_error_message: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new PlaybackQueueState(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.revision = source["revision"];
	        this.autoplay = source["autoplay"];
	        this.player = source["player"];
	        this.current_entry_id = source["current_entry_id"];
	        this.status = source["status"];
	        this.active_token = source["active_token"];
	        this.last_error_code = source["last_error_code"];
	        this.last_error_message = source["last_error_message"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class RecommendationFeedback {
	    id: number;
	    target_kind: string;
	    target_id: number;
	    effect: string;
	    expires_at?: string;
	    revision: number;
	    created_at: string;
	    updated_at: string;

	    static createFrom(source: any = {}) {
	        return new RecommendationFeedback(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.target_kind = source["target_kind"];
	        this.target_id = source["target_id"];
	        this.effect = source["effect"];
	        this.expires_at = source["expires_at"];
	        this.revision = source["revision"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class SavedLibraryView {
	    watch_state: string;
	    favorites_only: boolean;
	    min_duration_seconds: number;
	    max_duration_seconds: number;
	    id: number;
	    name: string;
	    search_mode: string;
	    keyword: string;
	    directory_keyword: string;
	    filename_keyword: string;
	    smart_view: string;
	    tag_ids_json: string;
	    person_ids_json: string;
	    min_size: number;
	    max_size: number;
	    min_height: number;
	    max_height: number;
	    min_rating?: number;
	    max_rating?: number;
	    missing: string;
	    sort_mode: string;
	    created_at: string;
	    updated_at: string;

	    static createFrom(source: any = {}) {
	        return new SavedLibraryView(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.watch_state = source["watch_state"];
	        this.favorites_only = source["favorites_only"];
	        this.min_duration_seconds = source["min_duration_seconds"];
	        this.max_duration_seconds = source["max_duration_seconds"];
	        this.id = source["id"];
	        this.name = source["name"];
	        this.search_mode = source["search_mode"];
	        this.keyword = source["keyword"];
	        this.directory_keyword = source["directory_keyword"];
	        this.filename_keyword = source["filename_keyword"];
	        this.smart_view = source["smart_view"];
	        this.tag_ids_json = source["tag_ids_json"];
	        this.person_ids_json = source["person_ids_json"];
	        this.min_size = source["min_size"];
	        this.max_size = source["max_size"];
	        this.min_height = source["min_height"];
	        this.max_height = source["max_height"];
	        this.min_rating = source["min_rating"];
	        this.max_rating = source["max_rating"];
	        this.missing = source["missing"];
	        this.sort_mode = source["sort_mode"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class ScanDirectory {
	    id: number;
	    path: string;
	    alias: string;
	    created_at: string;
	    updated_at: string;

	    static createFrom(source: any = {}) {
	        return new ScanDirectory(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.path = source["path"];
	        this.alias = source["alias"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class Settings {
	    auto_structure_enabled: boolean;
	    map_tiles_enabled: boolean;
	    desktop_player: string;
	    jellyfin_enabled: boolean;
	    jellyfin_port: number;
	    jellyfin_username: string;
	    id: number;
	    confirm_before_delete: boolean;
	    delete_original_file: boolean;
	    video_extensions: string;
	    image_extensions: string;
	    scan_exclude_paths: string;
	    image_scan_exclude_paths: string;
	    play_weight: number;
	    random_half_life_days: number;
	    auto_scan_on_startup: boolean;
	    library_watch_enabled: boolean;
	    local_metadata_enabled: boolean;
	    playback_resume_mode: string;
	    auto_technical_backfill: boolean;
	    auto_perceptual_hash: boolean;
	    auto_cleanup_analysis: boolean;
	    auto_image_exif_backfill: boolean;
	    auto_image_perceptual_hash: boolean;
	    auto_collection_suggestions: boolean;
	    ai_quality_enabled: boolean;
	    short_feed_max_duration_minutes: number;
	    short_feed_feedback_sync_enabled: boolean;
	    theme: string;
	    log_enabled: boolean;
	    discover_video_count: number;
	    perf_log_enabled?: boolean;
	    bilingual_enabled: boolean;
	    bilingual_lang: string;
	    query_parse_enabled: boolean;
	    chapter_summary_enabled: boolean;
	    ai_tagging_base_url: string;
	    ai_tagging_api_key: string;
	    ai_tagging_model: string;
	    semantic_embedding_model: string;
	    ai_vision_base_url: string;
	    ai_vision_api_key: string;
	    ai_vision_model: string;
	    ai_text_base_url: string;
	    ai_text_api_key: string;
	    ai_text_model: string;
	    ai_embedding_base_url: string;
	    ai_embedding_api_key: string;
	    content_analysis_enabled: boolean;
	    visual_chapter_enabled: boolean;
	    video_qa_enabled: boolean;
	    ai_tagging_suggest_new_tags: boolean;
	    content_analysis_quality_tier: string;
	    ai_output_language: string;
	    ai_tagging_frame_count: number;
	    ai_tagging_images_per_request: number;
	    ai_tagging_subtitle_char_limit: number;
	    ai_tagging_startup_batch_size: number;
	    ai_tagging_max_extra_frames: number;
	    backup_directory: string;
	    backup_retention_count: number;
	    backup_interval_hours: number;
	    backup_last_attempt_at?: string;
	    backup_last_success_at?: string;
	    backup_last_error: string;
	    idle_scheduling_enabled: boolean;
	    idle_threshold_minutes: number;
	    idle_require_ac_power: boolean;
	    idle_window_start: string;
	    idle_window_end: string;
	    desktop_notifications_enabled: boolean;
	    auto_compatibility_proxy: boolean;
	    proxy_cache_limit_bytes: number;
	    auto_face_analysis: boolean;
	    auto_crop_detection: boolean;
	    auto_frame_hash_sequence: boolean;
	    browser_bridge_enabled: boolean;
	    browser_bridge_token: string;
	    browser_download_directory: string;
	    browser_download_concurrency: number;
	    metadata_proxy_url: string;
	    tmdb_api_key: string;
	    bangumi_access_token: string;
	    short_feed_enabled: boolean;
	    cleanup_short_seconds: number;
	    cleanup_low_width: number;
	    cleanup_low_height: number;
	    scene_visual_provider: string;
	    scene_visual_interval_seconds: number;
	    scene_model_mirror_url: string;
	    updated_at: string;

	    static createFrom(source: any = {}) {
	        return new Settings(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.auto_structure_enabled = source["auto_structure_enabled"];
	        this.map_tiles_enabled = source["map_tiles_enabled"];
	        this.desktop_player = source["desktop_player"];
	        this.jellyfin_enabled = source["jellyfin_enabled"];
	        this.jellyfin_port = source["jellyfin_port"];
	        this.jellyfin_username = source["jellyfin_username"];
	        this.id = source["id"];
	        this.confirm_before_delete = source["confirm_before_delete"];
	        this.delete_original_file = source["delete_original_file"];
	        this.video_extensions = source["video_extensions"];
	        this.image_extensions = source["image_extensions"];
	        this.scan_exclude_paths = source["scan_exclude_paths"];
	        this.image_scan_exclude_paths = source["image_scan_exclude_paths"];
	        this.play_weight = source["play_weight"];
	        this.random_half_life_days = source["random_half_life_days"];
	        this.auto_scan_on_startup = source["auto_scan_on_startup"];
	        this.library_watch_enabled = source["library_watch_enabled"];
	        this.local_metadata_enabled = source["local_metadata_enabled"];
	        this.playback_resume_mode = source["playback_resume_mode"];
	        this.auto_technical_backfill = source["auto_technical_backfill"];
	        this.auto_perceptual_hash = source["auto_perceptual_hash"];
	        this.auto_cleanup_analysis = source["auto_cleanup_analysis"];
	        this.auto_image_exif_backfill = source["auto_image_exif_backfill"];
	        this.auto_image_perceptual_hash = source["auto_image_perceptual_hash"];
	        this.auto_collection_suggestions = source["auto_collection_suggestions"];
	        this.ai_quality_enabled = source["ai_quality_enabled"];
	        this.short_feed_max_duration_minutes = source["short_feed_max_duration_minutes"];
	        this.short_feed_feedback_sync_enabled = source["short_feed_feedback_sync_enabled"];
	        this.theme = source["theme"];
	        this.log_enabled = source["log_enabled"];
	        this.discover_video_count = source["discover_video_count"];
	        this.perf_log_enabled = source["perf_log_enabled"];
	        this.bilingual_enabled = source["bilingual_enabled"];
	        this.bilingual_lang = source["bilingual_lang"];
	        this.query_parse_enabled = source["query_parse_enabled"];
	        this.chapter_summary_enabled = source["chapter_summary_enabled"];
	        this.ai_tagging_base_url = source["ai_tagging_base_url"];
	        this.ai_tagging_api_key = source["ai_tagging_api_key"];
	        this.ai_tagging_model = source["ai_tagging_model"];
	        this.semantic_embedding_model = source["semantic_embedding_model"];
	        this.ai_vision_base_url = source["ai_vision_base_url"];
	        this.ai_vision_api_key = source["ai_vision_api_key"];
	        this.ai_vision_model = source["ai_vision_model"];
	        this.ai_text_base_url = source["ai_text_base_url"];
	        this.ai_text_api_key = source["ai_text_api_key"];
	        this.ai_text_model = source["ai_text_model"];
	        this.ai_embedding_base_url = source["ai_embedding_base_url"];
	        this.ai_embedding_api_key = source["ai_embedding_api_key"];
	        this.content_analysis_enabled = source["content_analysis_enabled"];
	        this.visual_chapter_enabled = source["visual_chapter_enabled"];
	        this.video_qa_enabled = source["video_qa_enabled"];
	        this.ai_tagging_suggest_new_tags = source["ai_tagging_suggest_new_tags"];
	        this.content_analysis_quality_tier = source["content_analysis_quality_tier"];
	        this.ai_output_language = source["ai_output_language"];
	        this.ai_tagging_frame_count = source["ai_tagging_frame_count"];
	        this.ai_tagging_images_per_request = source["ai_tagging_images_per_request"];
	        this.ai_tagging_subtitle_char_limit = source["ai_tagging_subtitle_char_limit"];
	        this.ai_tagging_startup_batch_size = source["ai_tagging_startup_batch_size"];
	        this.ai_tagging_max_extra_frames = source["ai_tagging_max_extra_frames"];
	        this.backup_directory = source["backup_directory"];
	        this.backup_retention_count = source["backup_retention_count"];
	        this.backup_interval_hours = source["backup_interval_hours"];
	        this.backup_last_attempt_at = source["backup_last_attempt_at"];
	        this.backup_last_success_at = source["backup_last_success_at"];
	        this.backup_last_error = source["backup_last_error"];
	        this.idle_scheduling_enabled = source["idle_scheduling_enabled"];
	        this.idle_threshold_minutes = source["idle_threshold_minutes"];
	        this.idle_require_ac_power = source["idle_require_ac_power"];
	        this.idle_window_start = source["idle_window_start"];
	        this.idle_window_end = source["idle_window_end"];
	        this.desktop_notifications_enabled = source["desktop_notifications_enabled"];
	        this.auto_compatibility_proxy = source["auto_compatibility_proxy"];
	        this.proxy_cache_limit_bytes = source["proxy_cache_limit_bytes"];
	        this.auto_face_analysis = source["auto_face_analysis"];
	        this.auto_crop_detection = source["auto_crop_detection"];
	        this.auto_frame_hash_sequence = source["auto_frame_hash_sequence"];
	        this.browser_bridge_enabled = source["browser_bridge_enabled"];
	        this.browser_bridge_token = source["browser_bridge_token"];
	        this.browser_download_directory = source["browser_download_directory"];
	        this.browser_download_concurrency = source["browser_download_concurrency"];
	        this.metadata_proxy_url = source["metadata_proxy_url"];
	        this.tmdb_api_key = source["tmdb_api_key"];
	        this.bangumi_access_token = source["bangumi_access_token"];
	        this.short_feed_enabled = source["short_feed_enabled"];
	        this.cleanup_short_seconds = source["cleanup_short_seconds"];
	        this.cleanup_low_width = source["cleanup_low_width"];
	        this.cleanup_low_height = source["cleanup_low_height"];
	        this.scene_visual_provider = source["scene_visual_provider"];
	        this.scene_visual_interval_seconds = source["scene_visual_interval_seconds"];
	        this.scene_model_mirror_url = source["scene_model_mirror_url"];
	        this.updated_at = source["updated_at"];
	    }
	}

	export class TaskFailureItem {
	    id: number;
	    run_id: number;
	    media_kind: string;
	    media_id: number;
	    attempt_key: string;
	    source_version: string;
	    state_version: string;
	    error_code: string;
	    error_summary: string;
	    failed_at: string;
	
	    static createFrom(source: any = {}) {
	        return new TaskFailureItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.run_id = source["run_id"];
	        this.media_kind = source["media_kind"];
	        this.media_id = source["media_id"];
	        this.attempt_key = source["attempt_key"];
	        this.source_version = source["source_version"];
	        this.state_version = source["state_version"];
	        this.error_code = source["error_code"];
	        this.error_summary = source["error_summary"];
	        this.failed_at = source["failed_at"];
	    }
	}
	export class TaskFailureRun {
	    id: number;
	    task_key: string;
	    started_at: string;
	    finished_at?: string;
	    state: string;
	    records_complete: boolean;
	
	    static createFrom(source: any = {}) {
	        return new TaskFailureRun(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.task_key = source["task_key"];
	        this.started_at = source["started_at"];
	        this.finished_at = source["finished_at"];
	        this.state = source["state"];
	        this.records_complete = source["records_complete"];
	    }
	}
	export class Video {
	    deleted_by: string;
	    id: number;
	    name: string;
	    display_title: string;
	    original_title: string;
	    description: string;
	    personal_rating?: number;
	    year?: number;
	    path: string;
	    directory: string;
	    size: number;
	    duration: number;
	    resolution: string;
	    width: number;
	    height: number;
	    is_stale: boolean;
	    stale_reason: string;
	    play_count: number;
	    random_play_count: number;
	    last_played_at?: string;
	    is_favorite: boolean;
	    favorited_at?: string;
	    is_liked: boolean;
	    is_watched: boolean;
	    watch_position_seconds: number;
	    watch_progress_updated_at?: string;
	    watched_at?: string;
	    tags: Tag[];
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new Video(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.deleted_by = source["deleted_by"];
	        this.id = source["id"];
	        this.name = source["name"];
	        this.display_title = source["display_title"];
	        this.original_title = source["original_title"];
	        this.description = source["description"];
	        this.personal_rating = source["personal_rating"];
	        this.year = source["year"];
	        this.path = source["path"];
	        this.directory = source["directory"];
	        this.size = source["size"];
	        this.duration = source["duration"];
	        this.resolution = source["resolution"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.is_stale = source["is_stale"];
	        this.stale_reason = source["stale_reason"];
	        this.play_count = source["play_count"];
	        this.random_play_count = source["random_play_count"];
	        this.last_played_at = source["last_played_at"];
	        this.is_favorite = source["is_favorite"];
	        this.favorited_at = source["favorited_at"];
	        this.is_liked = source["is_liked"];
	        this.is_watched = source["is_watched"];
	        this.watch_position_seconds = source["watch_position_seconds"];
	        this.watch_progress_updated_at = source["watch_progress_updated_at"];
	        this.watched_at = source["watched_at"];
	        this.tags = this.convertValues(source["tags"], Tag);
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VideoAutomaticTagOverride {
	    id: number;
	    video_id: number;
	    automatic_kind: string;
	    present: boolean;
	
	    static createFrom(source: any = {}) {
	        return new VideoAutomaticTagOverride(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.automatic_kind = source["automatic_kind"];
	        this.present = source["present"];
	    }
	}
	export class VideoContentAnalysisJob {
	    id: number;
	    video_id?: number;
	    title_snapshot: string;
	    status: string;
	    phase: string;
	    revision: number;
	    attempt: number;
	    source_version: string;
	    analysis_mode: string;
	    quality_tier: string;
	    pipeline_version: string;
	    vision_model: string;
	    text_model: string;
	    planned_frames: number;
	    planned_sheets: number;
	    total_windows: number;
	    completed_windows: number;
	    failed_windows: number;
	    zoom_frames_used: number;
	    request_count: number;
	    duration_ms: number;
	    allow_partial: boolean;
	    error_code: string;
	    error_message: string;
	    compacted: boolean;
	    completed_at?: string;
	    created_at: string;
	    updated_at: string;

	    static createFrom(source: any = {}) {
	        return new VideoContentAnalysisJob(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.title_snapshot = source["title_snapshot"];
	        this.status = source["status"];
	        this.phase = source["phase"];
	        this.revision = source["revision"];
	        this.attempt = source["attempt"];
	        this.source_version = source["source_version"];
	        this.analysis_mode = source["analysis_mode"];
	        this.quality_tier = source["quality_tier"];
	        this.pipeline_version = source["pipeline_version"];
	        this.vision_model = source["vision_model"];
	        this.text_model = source["text_model"];
	        this.planned_frames = source["planned_frames"];
	        this.planned_sheets = source["planned_sheets"];
	        this.total_windows = source["total_windows"];
	        this.completed_windows = source["completed_windows"];
	        this.failed_windows = source["failed_windows"];
	        this.zoom_frames_used = source["zoom_frames_used"];
	        this.request_count = source["request_count"];
	        this.duration_ms = source["duration_ms"];
	        this.allow_partial = source["allow_partial"];
	        this.error_code = source["error_code"];
	        this.error_message = source["error_message"];
	        this.compacted = source["compacted"];
	        this.completed_at = source["completed_at"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class VideoTechnicalMetadata {
	    video_id: number;
	    format_name: string;
	    format_long_name: string;
	    total_bit_rate?: number;
	    successful_source_size?: number;
	    successful_source_mod_time_ns?: number;
	    probed_at?: string;
	    last_attempt_source_size?: number;
	    last_attempt_source_mod_time_ns?: number;
	    last_attempt_at?: string;
	    last_error: string;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new VideoTechnicalMetadata(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.format_name = source["format_name"];
	        this.format_long_name = source["format_long_name"];
	        this.total_bit_rate = source["total_bit_rate"];
	        this.successful_source_size = source["successful_source_size"];
	        this.successful_source_mod_time_ns = source["successful_source_mod_time_ns"];
	        this.probed_at = source["probed_at"];
	        this.last_attempt_source_size = source["last_attempt_source_size"];
	        this.last_attempt_source_mod_time_ns = source["last_attempt_source_mod_time_ns"];
	        this.last_attempt_at = source["last_attempt_at"];
	        this.last_error = source["last_error"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class WatchlistEntry {
	    id: number;
	    title: string;
	    kind: string;
	    enrichment_status: string;
	    enrichment_error: string;
	    source_name: string;
	    source_item_id: string;
	    source_title: string;
	    source_fields: string;
	    enriched_at?: string;
	    year: number;
	    overview: string;
	    genres: string;
	    credits: string;
	    rating: number;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new WatchlistEntry(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.title = source["title"];
	        this.kind = source["kind"];
	        this.enrichment_status = source["enrichment_status"];
	        this.enrichment_error = source["enrichment_error"];
	        this.source_name = source["source_name"];
	        this.source_item_id = source["source_item_id"];
	        this.source_title = source["source_title"];
	        this.source_fields = source["source_fields"];
	        this.enriched_at = source["enriched_at"];
	        this.year = source["year"];
	        this.overview = source["overview"];
	        this.genres = source["genres"];
	        this.credits = source["credits"];
	        this.rating = source["rating"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	}

}

export namespace services {

	export class AICapabilitySlotStatus {
	    slot: string;
	    available: boolean;
	    provider: string;
	    model: string;
	    inherited_from_default: boolean;
	    reason: string;

	    static createFrom(source: any = {}) {
	        return new AICapabilitySlotStatus(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.slot = source["slot"];
	        this.available = source["available"];
	        this.provider = source["provider"];
	        this.model = source["model"];
	        this.inherited_from_default = source["inherited_from_default"];
	        this.reason = source["reason"];
	    }
	}
	export class AIConnectionProbeInput {
	    slot: string;
	    base_url: string;
	    api_key: string;
	    model: string;
	    check_vision: boolean;

	    static createFrom(source: any = {}) {
	        return new AIConnectionProbeInput(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.slot = source["slot"];
	        this.base_url = source["base_url"];
	        this.api_key = source["api_key"];
	        this.model = source["model"];
	        this.check_vision = source["check_vision"];
	    }
	}
	export class AIConnectionProbeResult {
	    ok: boolean;
	    slot: string;
	    provider: string;
	    model: string;
	    latency_ms: number;
	    dimension?: number;
	    reply?: string;
	    message: string;

	    static createFrom(source: any = {}) {
	        return new AIConnectionProbeResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.ok = source["ok"];
	        this.slot = source["slot"];
	        this.provider = source["provider"];
	        this.model = source["model"];
	        this.latency_ms = source["latency_ms"];
	        this.dimension = source["dimension"];
	        this.reply = source["reply"];
	        this.message = source["message"];
	    }
	}
	export class AIPurposeStatus {
	    enabled: boolean;
	    revision: string;

	    static createFrom(source: any = {}) {
	        return new AIPurposeStatus(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.enabled = source["enabled"];
	        this.revision = source["revision"];
	    }
	}
	export class AIQualityDecisionMetrics {
	    decided: number;
	    approved: number;
	    rejected: number;
	    approval_rate?: number;
	    rejection_rate?: number;
	
	    static createFrom(source: any = {}) {
	        return new AIQualityDecisionMetrics(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.decided = source["decided"];
	        this.approved = source["approved"];
	        this.rejected = source["rejected"];
	        this.approval_rate = source["approval_rate"];
	        this.rejection_rate = source["rejection_rate"];
	    }
	}
	export class AIQualityFilter {
	    window: string;
	    tag_id: number;
	    confidence: string;
	    model_identifier: string;
	    prompt_schema_version: string;
	    comparison_prompt_version: string;
	    detection_version: string;
	
	    static createFrom(source: any = {}) {
	        return new AIQualityFilter(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.window = source["window"];
	        this.tag_id = source["tag_id"];
	        this.confidence = source["confidence"];
	        this.model_identifier = source["model_identifier"];
	        this.prompt_schema_version = source["prompt_schema_version"];
	        this.comparison_prompt_version = source["comparison_prompt_version"];
	        this.detection_version = source["detection_version"];
	    }
	}
	export class AIQualityRunGroup {
	    model_identifier: string;
	    prompt_schema_version: string;
	    total: number;
	    completed: number;
	    skipped: number;
	    failed: number;
	    processing: number;
	    failure_rate?: number;
	    duration_p50_ms?: number;
	    duration_p95_ms?: number;
	    average_requests?: number;
	    average_tool_calls?: number;
	
	    static createFrom(source: any = {}) {
	        return new AIQualityRunGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.model_identifier = source["model_identifier"];
	        this.prompt_schema_version = source["prompt_schema_version"];
	        this.total = source["total"];
	        this.completed = source["completed"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.processing = source["processing"];
	        this.failure_rate = source["failure_rate"];
	        this.duration_p50_ms = source["duration_p50_ms"];
	        this.duration_p95_ms = source["duration_p95_ms"];
	        this.average_requests = source["average_requests"];
	        this.average_tool_calls = source["average_tool_calls"];
	    }
	}
	export class AIQualityRunMetrics {
	    total: number;
	    completed: number;
	    skipped: number;
	    failed: number;
	    processing: number;
	    failure_rate?: number;
	    duration_p50_ms?: number;
	    duration_p95_ms?: number;
	    average_requests?: number;
	    average_tool_calls?: number;
	
	    static createFrom(source: any = {}) {
	        return new AIQualityRunMetrics(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.total = source["total"];
	        this.completed = source["completed"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.processing = source["processing"];
	        this.failure_rate = source["failure_rate"];
	        this.duration_p50_ms = source["duration_p50_ms"];
	        this.duration_p95_ms = source["duration_p95_ms"];
	        this.average_requests = source["average_requests"];
	        this.average_tool_calls = source["average_tool_calls"];
	    }
	}
	export class AIQualitySameSourceGroup {
	    confidence: string;
	    model_identifier: string;
	    comparison_prompt_version: string;
	    detection_version: string;
	    decided: number;
	    approved: number;
	    rejected: number;
	    approval_rate?: number;
	    rejection_rate?: number;
	
	    static createFrom(source: any = {}) {
	        return new AIQualitySameSourceGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.confidence = source["confidence"];
	        this.model_identifier = source["model_identifier"];
	        this.comparison_prompt_version = source["comparison_prompt_version"];
	        this.detection_version = source["detection_version"];
	        this.decided = source["decided"];
	        this.approved = source["approved"];
	        this.rejected = source["rejected"];
	        this.approval_rate = source["approval_rate"];
	        this.rejection_rate = source["rejection_rate"];
	    }
	}
	export class AIQualityTagGroup {
	    tag_id: number;
	    tag_name: string;
	    confidence: string;
	    model_identifier: string;
	    prompt_schema_version: string;
	    decided: number;
	    approved: number;
	    rejected: number;
	    approval_rate?: number;
	    rejection_rate?: number;
	
	    static createFrom(source: any = {}) {
	        return new AIQualityTagGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.tag_id = source["tag_id"];
	        this.tag_name = source["tag_name"];
	        this.confidence = source["confidence"];
	        this.model_identifier = source["model_identifier"];
	        this.prompt_schema_version = source["prompt_schema_version"];
	        this.decided = source["decided"];
	        this.approved = source["approved"];
	        this.rejected = source["rejected"];
	        this.approval_rate = source["approval_rate"];
	        this.rejection_rate = source["rejection_rate"];
	    }
	}
	export class AIQualityReport {
	    window: string;
	    from?: string;
	    generated_at: string;
	    tag_summary: AIQualityDecisionMetrics;
	    tag_groups: AIQualityTagGroup[];
	    same_source_summary: AIQualityDecisionMetrics;
	    same_source_groups: AIQualitySameSourceGroup[];
	    run_summary: AIQualityRunMetrics;
	    run_groups: AIQualityRunGroup[];
	
	    static createFrom(source: any = {}) {
	        return new AIQualityReport(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.window = source["window"];
	        this.from = source["from"];
	        this.generated_at = source["generated_at"];
	        this.tag_summary = this.convertValues(source["tag_summary"], AIQualityDecisionMetrics);
	        this.tag_groups = this.convertValues(source["tag_groups"], AIQualityTagGroup);
	        this.same_source_summary = this.convertValues(source["same_source_summary"], AIQualityDecisionMetrics);
	        this.same_source_groups = this.convertValues(source["same_source_groups"], AIQualitySameSourceGroup);
	        this.run_summary = this.convertValues(source["run_summary"], AIQualityRunMetrics);
	        this.run_groups = this.convertValues(source["run_groups"], AIQualityRunGroup);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	



	export class AIRoutingStatus {
	    vision: AICapabilitySlotStatus;
	    text: AICapabilitySlotStatus;
	    embedding: AICapabilitySlotStatus;
	    output_language: string;
	    purposes: Record<string, AIPurposeStatus>;
	
	    static createFrom(source: any = {}) {
	        return new AIRoutingStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.vision = this.convertValues(source["vision"], AICapabilitySlotStatus);
	        this.text = this.convertValues(source["text"], AICapabilitySlotStatus);
	        this.embedding = this.convertValues(source["embedding"], AICapabilitySlotStatus);
	        this.output_language = source["output_language"];
	        this.purposes = this.convertValues(source["purposes"], AIPurposeStatus, true);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ExperienceError {
	    code: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new ExperienceError(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.code = source["code"];
	        this.message = source["message"];
	    }
	}
	export class AIRoutingStatusResult {
	    status: string;
	    data?: AIRoutingStatus;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new AIRoutingStatusResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], AIRoutingStatus);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class AITaggingReviewItem {
	    id: number;
	    video_id: number;
	    video?: models.Video;
	    video_deleted: boolean;
	    suggested_name: string;
	    normalized_name: string;
	    matched_tag_id?: number;
	    matched_tag?: models.Tag;
	    candidate_kind: string;
	    suggested_namespace?: string;
	    evidence_timestamps_ms?: number[];
	    analysis_reused?: boolean;
	    confidence: string;
	    reasoning: string;
	    source_summary: string;
	    status: string;
	    created_at: string;
	    updated_at: string;

	    static createFrom(source: any = {}) {
	        return new AITaggingReviewItem(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.video = this.convertValues(source["video"], models.Video);
	        this.video_deleted = source["video_deleted"];
	        this.suggested_name = source["suggested_name"];
	        this.normalized_name = source["normalized_name"];
	        this.matched_tag_id = source["matched_tag_id"];
	        this.matched_tag = this.convertValues(source["matched_tag"], models.Tag);
	        this.candidate_kind = source["candidate_kind"];
	        this.suggested_namespace = source["suggested_namespace"];
	        this.evidence_timestamps_ms = source["evidence_timestamps_ms"];
	        this.analysis_reused = source["analysis_reused"];
	        this.confidence = source["confidence"];
	        this.reasoning = source["reasoning"];
	        this.source_summary = source["source_summary"];
	        this.status = source["status"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class AITagCandidatePage {
	    items: AITaggingReviewItem[];
	    next_id: number;

	    static createFrom(source: any = {}) {
	        return new AITagCandidatePage(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], AITaggingReviewItem);
	        this.next_id = source["next_id"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class AITaggingConnectionTestInput {
	    base_url: string;
	    api_key: string;
	    model: string;

	    static createFrom(source: any = {}) {
	        return new AITaggingConnectionTestInput(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.base_url = source["base_url"];
	        this.api_key = source["api_key"];
	        this.model = source["model"];
	    }
	}
	export class AITaggingConnectionTestResult {
	    ok: boolean;
	    base_url: string;
	    model: string;
	    latency_ms: number;
	    reply: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new AITaggingConnectionTestResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.ok = source["ok"];
	        this.base_url = source["base_url"];
	        this.model = source["model"];
	        this.latency_ms = source["latency_ms"];
	        this.reply = source["reply"];
	        this.message = source["message"];
	    }
	}

	export class AITaggingStatusSummary {
	    config_available: boolean;
	    pending: number;
	    same_source_unread: number;
	    processing: number;
	    completed: number;
	    skipped: number;
	    failed: number;
	
	    static createFrom(source: any = {}) {
	        return new AITaggingStatusSummary(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.config_available = source["config_available"];
	        this.pending = source["pending"];
	        this.same_source_unread = source["same_source_unread"];
	        this.processing = source["processing"];
	        this.completed = source["completed"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	    }
	}
	export class ActivePersonIDsResult {
	    person_ids: number[];
	    dropped: number;
	
	    static createFrom(source: any = {}) {
	        return new ActivePersonIDsResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.person_ids = source["person_ids"];
	        this.dropped = source["dropped"];
	    }
	}
	export class ActiveTagIDsResult {
	    tag_ids: number[];
	    dropped: number;
	
	    static createFrom(source: any = {}) {
	        return new ActiveTagIDsResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.tag_ids = source["tag_ids"];
	        this.dropped = source["dropped"];
	    }
	}
	export class AppendClipQueueRequest {
	    preview_token: string;
	    switch_to_inline: boolean;

	    static createFrom(source: any = {}) {
	        return new AppendClipQueueRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.preview_token = source["preview_token"];
	        this.switch_to_inline = source["switch_to_inline"];
	    }
	}
	export class AppleLanguage {
	    code: string;
	    name: string;
	    installed: boolean;
	
	    static createFrom(source: any = {}) {
	        return new AppleLanguage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.code = source["code"];
	        this.name = source["name"];
	        this.installed = source["installed"];
	    }
	}
	export class AppleLanguageCandidate {
	    language: string;
	    confidence: number;
	
	    static createFrom(source: any = {}) {
	        return new AppleLanguageCandidate(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.language = source["language"];
	        this.confidence = source["confidence"];
	    }
	}
	export class AppleLanguageDetection {
	    language: string;
	    candidates: AppleLanguageCandidate[];
	
	    static createFrom(source: any = {}) {
	        return new AppleLanguageDetection(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.language = source["language"];
	        this.candidates = this.convertValues(source["candidates"], AppleLanguageCandidate);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ApproveStructuredFacetRequest {
	    candidate_id: number;
	    override_name?: string;
	    override_namespace?: string;

	    static createFrom(source: any = {}) {
	        return new ApproveStructuredFacetRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.candidate_id = source["candidate_id"];
	        this.override_name = source["override_name"];
	        this.override_namespace = source["override_namespace"];
	    }
	}
	export class TimeIntervalMS {
	    start_ms: number;
	    end_ms: number;

	    static createFrom(source: any = {}) {
	        return new TimeIntervalMS(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	    }
	}
	export class VideoQAVisualZoomConfirmation {
	    vision_revision: string;
	    ranges: TimeIntervalMS[];
	    max_frames: number;
	    confirmed_images: boolean;

	    static createFrom(source: any = {}) {
	        return new VideoQAVisualZoomConfirmation(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.vision_revision = source["vision_revision"];
	        this.ranges = this.convertValues(source["ranges"], TimeIntervalMS);
	        this.max_frames = source["max_frames"];
	        this.confirmed_images = source["confirmed_images"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class AskVideoRequest {
	    request_id: string;
	    session_id?: string;
	    video_id: number;
	    source_version: string;
	    analysis_fingerprint?: string;
	    subtitle_fingerprint?: string;
	    provider_revision: string;
	    question: string;
	    confirmed_disclosure: boolean;
	    visual_zoom?: VideoQAVisualZoomConfirmation;

	    static createFrom(source: any = {}) {
	        return new AskVideoRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.request_id = source["request_id"];
	        this.session_id = source["session_id"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.analysis_fingerprint = source["analysis_fingerprint"];
	        this.subtitle_fingerprint = source["subtitle_fingerprint"];
	        this.provider_revision = source["provider_revision"];
	        this.question = source["question"];
	        this.confirmed_disclosure = source["confirmed_disclosure"];
	        this.visual_zoom = this.convertValues(source["visual_zoom"], VideoQAVisualZoomConfirmation);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class AutomationRuleAction {
	    type: string;
	    tag_id?: number;
	    collection_id?: number;
	
	    static createFrom(source: any = {}) {
	        return new AutomationRuleAction(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.type = source["type"];
	        this.tag_id = source["tag_id"];
	        this.collection_id = source["collection_id"];
	    }
	}
	export class AutomationRuleActionView {
	    type: string;
	    tag_id?: number;
	    collection_id?: number;
	    target_name: string;
	
	    static createFrom(source: any = {}) {
	        return new AutomationRuleActionView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.type = source["type"];
	        this.tag_id = source["tag_id"];
	        this.collection_id = source["collection_id"];
	        this.target_name = source["target_name"];
	    }
	}
	export class AutomationRuleCondition {
	    type: string;
	    path?: string;
	    text?: string;
	    pattern?: string;
	    exts?: string[];
	    codecs?: string[];
	    min?: number;
	    max?: number;
	    value?: boolean;
	
	    static createFrom(source: any = {}) {
	        return new AutomationRuleCondition(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.type = source["type"];
	        this.path = source["path"];
	        this.text = source["text"];
	        this.pattern = source["pattern"];
	        this.exts = source["exts"];
	        this.codecs = source["codecs"];
	        this.min = source["min"];
	        this.max = source["max"];
	        this.value = source["value"];
	    }
	}
	export class AutomationRuleInput {
	    id: number;
	    name: string;
	    media_kind: string;
	    enabled: boolean;
	    conditions: AutomationRuleCondition[];
	    actions: AutomationRuleAction[];
	
	    static createFrom(source: any = {}) {
	        return new AutomationRuleInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.media_kind = source["media_kind"];
	        this.enabled = source["enabled"];
	        this.conditions = this.convertValues(source["conditions"], AutomationRuleCondition);
	        this.actions = this.convertValues(source["actions"], AutomationRuleAction);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class AutomationRuleSample {
	    media_kind: string;
	    id: number;
	    name: string;
	    directory: string;

	    static createFrom(source: any = {}) {
	        return new AutomationRuleSample(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.media_kind = source["media_kind"];
	        this.id = source["id"];
	        this.name = source["name"];
	        this.directory = source["directory"];
	    }
	}
	export class AutomationRulePreview {
	    rule_id: number;
	    count: number;
	    samples: AutomationRuleSample[];
	
	    static createFrom(source: any = {}) {
	        return new AutomationRulePreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.rule_id = source["rule_id"];
	        this.count = source["count"];
	        this.samples = this.convertValues(source["samples"], AutomationRuleSample);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class AutomationRuleRunStatus {
	    running: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    rule_ids: number[];
	    total: number;
	    processed: number;
	    matched: number;
	    added: number;
	    error: string;
	    started_at?: string;
	    finished_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new AutomationRuleRunStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.rule_ids = source["rule_ids"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.matched = source["matched"];
	        this.added = source["added"];
	        this.error = source["error"];
	        this.started_at = source["started_at"];
	        this.finished_at = source["finished_at"];
	    }
	}
	
	export class AutomationRuleView {
	    id: number;
	    name: string;
	    media_kind: string;
	    enabled: boolean;
	    position: number;
	    conditions: AutomationRuleCondition[];
	    actions: AutomationRuleActionView[];
	    disabled_reason: string;
	    last_run_at?: string;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new AutomationRuleView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.media_kind = source["media_kind"];
	        this.enabled = source["enabled"];
	        this.position = source["position"];
	        this.conditions = this.convertValues(source["conditions"], AutomationRuleCondition);
	        this.actions = this.convertValues(source["actions"], AutomationRuleActionView);
	        this.disabled_reason = source["disabled_reason"];
	        this.last_run_at = source["last_run_at"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BackupVerification {
	    name: string;
	    level: string;
	    ok: boolean;
	    hash_ok: boolean;
	    files_ok: boolean;
	    quick_check: string;
	    rows_ok: boolean;
	    schema_compatible: boolean;
	    problems: string[];
	    verified_at: string;
	
	    static createFrom(source: any = {}) {
	        return new BackupVerification(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.name = source["name"];
	        this.level = source["level"];
	        this.ok = source["ok"];
	        this.hash_ok = source["hash_ok"];
	        this.files_ok = source["files_ok"];
	        this.quick_check = source["quick_check"];
	        this.rows_ok = source["rows_ok"];
	        this.schema_compatible = source["schema_compatible"];
	        this.problems = source["problems"];
	        this.verified_at = source["verified_at"];
	    }
	}
	export class BackupFile {
	    name: string;
	    size: number;
	    created_at: string;
	    fingerprint: string;
	    legacy: boolean;
	    manifest_error: string;
	    files_size: number;
	    file_count: number;
	    verification?: BackupVerification;
	    unavailable_roots: string[];
	
	    static createFrom(source: any = {}) {
	        return new BackupFile(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.name = source["name"];
	        this.size = source["size"];
	        this.created_at = source["created_at"];
	        this.fingerprint = source["fingerprint"];
	        this.legacy = source["legacy"];
	        this.manifest_error = source["manifest_error"];
	        this.files_size = source["files_size"];
	        this.file_count = source["file_count"];
	        this.verification = this.convertValues(source["verification"], BackupVerification);
	        this.unavailable_roots = source["unavailable_roots"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BackupRestoreRequest {
	    name: string;
	    size: number;
	    fingerprint: string;

	    static createFrom(source: any = {}) {
	        return new BackupRestoreRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.name = source["name"];
	        this.size = source["size"];
	        this.fingerprint = source["fingerprint"];
	    }
	}
	export class BackupStatus {
	    available: boolean;
	    backup_available: boolean;
	    restore_available: boolean;
	    reason: string;
	    running: boolean;
	    backup_directory: string;
	    retention_count: number;
	    interval_hours: number;
	    last_attempt_at?: string;
	    last_success_at?: string;
	    last_error: string;
	    files_warning: string;
	    notice: string;
	    recovery_pending: boolean;
	    recovery_leftovers: string[];

	    static createFrom(source: any = {}) {
	        return new BackupStatus(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.available = source["available"];
	        this.backup_available = source["backup_available"];
	        this.restore_available = source["restore_available"];
	        this.reason = source["reason"];
	        this.running = source["running"];
	        this.backup_directory = source["backup_directory"];
	        this.retention_count = source["retention_count"];
	        this.interval_hours = source["interval_hours"];
	        this.last_attempt_at = source["last_attempt_at"];
	        this.last_success_at = source["last_success_at"];
	        this.last_error = source["last_error"];
	        this.files_warning = source["files_warning"];
	        this.notice = source["notice"];
	        this.recovery_pending = source["recovery_pending"];
	        this.recovery_leftovers = source["recovery_leftovers"];
	    }
	}

	export class BatchImageOperationError {
	    image_id: number;
	    error: string;

	    static createFrom(source: any = {}) {
	        return new BatchImageOperationError(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_id = source["image_id"];
	        this.error = source["error"];
	    }
	}
	export class BatchImageOperationWarning {
	    image_id: number;
	    warning: string;

	    static createFrom(source: any = {}) {
	        return new BatchImageOperationWarning(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_id = source["image_id"];
	        this.warning = source["warning"];
	    }
	}
	export class BatchImageOperationResult {
	    requested: number;
	    succeeded: number;
	    failed: number;
	    errors: BatchImageOperationError[];
	    warnings: BatchImageOperationWarning[];
	
	    static createFrom(source: any = {}) {
	        return new BatchImageOperationResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.requested = source["requested"];
	        this.succeeded = source["succeeded"];
	        this.failed = source["failed"];
	        this.errors = this.convertValues(source["errors"], BatchImageOperationError);
	        this.warnings = this.convertValues(source["warnings"], BatchImageOperationWarning);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class BatchItemResult {
	    id: number;
	    code: string;
	    message?: string;
	
	    static createFrom(source: any = {}) {
	        return new BatchItemResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.code = source["code"];
	        this.message = source["message"];
	    }
	}
	export class BatchMergeGroupSpec {
	    title: string;
	    output_base_name: string;
	    mode: string;
	    video_ids: number[];
	    chapter_titles: Record<number, string>;
	    spec_source_video_id: number;
	    write_chapters: boolean;
	    inherit_tags: boolean;
	    inherit_collections: boolean;

	    static createFrom(source: any = {}) {
	        return new BatchMergeGroupSpec(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.title = source["title"];
	        this.output_base_name = source["output_base_name"];
	        this.mode = source["mode"];
	        this.video_ids = source["video_ids"];
	        this.chapter_titles = source["chapter_titles"];
	        this.spec_source_video_id = source["spec_source_video_id"];
	        this.write_chapters = source["write_chapters"];
	        this.inherit_tags = source["inherit_tags"];
	        this.inherit_collections = source["inherit_collections"];
	    }
	}
	export class BatchMergeProjectCreateRequest {
	    groups: BatchMergeGroupSpec[];

	    static createFrom(source: any = {}) {
	        return new BatchMergeProjectCreateRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.groups = this.convertValues(source["groups"], BatchMergeGroupSpec);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BatchResult {
	    batch_id: string;
	    requested: number;
	    succeeded: number;
	    failed: number;
	    cancelled: number;
	    items: BatchItemResult[];

	    static createFrom(source: any = {}) {
	        return new BatchResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.batch_id = source["batch_id"];
	        this.requested = source["requested"];
	        this.succeeded = source["succeeded"];
	        this.failed = source["failed"];
	        this.cancelled = source["cancelled"];
	        this.items = this.convertValues(source["items"], BatchItemResult);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BatchVideoOperationError {
	    video_id: number;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new BatchVideoOperationError(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.error = source["error"];
	    }
	}
	export class BatchVideoOperationWarning {
	    video_id: number;
	    warning: string;

	    static createFrom(source: any = {}) {
	        return new BatchVideoOperationWarning(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.warning = source["warning"];
	    }
	}
	export class BatchVideoOperationResult {
	    requested: number;
	    succeeded: number;
	    failed: number;
	    errors: BatchVideoOperationError[];
	    warnings: BatchVideoOperationWarning[];

	    static createFrom(source: any = {}) {
	        return new BatchVideoOperationResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.requested = source["requested"];
	        this.succeeded = source["succeeded"];
	        this.failed = source["failed"];
	        this.errors = this.convertValues(source["errors"], BatchVideoOperationError);
	        this.warnings = this.convertValues(source["warnings"], BatchVideoOperationWarning);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class BookmarkDTO {
	    id: number;
	    video_id: number;
	    video_title: string;
	    start_ms: number;
	    end_ms?: number;
	    title: string;
	    note: string;
	    revision: number;
	    created_at: string;
	    updated_at: string;
	    tags: string[];
	    source_available: boolean;
	
	    static createFrom(source: any = {}) {
	        return new BookmarkDTO(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.video_title = source["video_title"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.title = source["title"];
	        this.note = source["note"];
	        this.revision = source["revision"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.tags = source["tags"];
	        this.source_available = source["source_available"];
	    }
	}
	export class BookmarkInput {
	    id: number;
	    revision: number;
	    video_id: number;
	    start_ms: number;
	    end_ms?: number;
	    title: string;
	    note: string;
	    tags: string[];
	    source_token: string;
	    accept_source_token: string;
	
	    static createFrom(source: any = {}) {
	        return new BookmarkInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.revision = source["revision"];
	        this.video_id = source["video_id"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.title = source["title"];
	        this.note = source["note"];
	        this.tags = source["tags"];
	        this.source_token = source["source_token"];
	        this.accept_source_token = source["accept_source_token"];
	    }
	}
	export class BookmarkPage {
	    items: BookmarkDTO[];
	    has_more: boolean;
	    cursor_id: number;
	
	    static createFrom(source: any = {}) {
	        return new BookmarkPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], BookmarkDTO);
	        this.has_more = source["has_more"];
	        this.cursor_id = source["cursor_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BookmarkQuery {
	    video_id: number;
	    keyword: string;
	    cursor_id: number;
	    limit: number;

	    static createFrom(source: any = {}) {
	        return new BookmarkQuery(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.keyword = source["keyword"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class BookmarkResolution {
	    status: string;
	    bookmark: BookmarkDTO;
	    video?: models.Video;
	    source_token: string;
	
	    static createFrom(source: any = {}) {
	        return new BookmarkResolution(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.bookmark = this.convertValues(source["bookmark"], BookmarkDTO);
	        this.video = this.convertValues(source["video"], models.Video);
	        this.source_token = source["source_token"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class BookmarkTopicReferences {
	    bookmark_id: number;
	    revision: number;
	    topic_count: number;
	
	    static createFrom(source: any = {}) {
	        return new BookmarkTopicReferences(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.bookmark_id = source["bookmark_id"];
	        this.revision = source["revision"];
	        this.topic_count = source["topic_count"];
	    }
	}
	export class BookmarkTopicReferencesResult {
	    status: string;
	    data?: BookmarkTopicReferences;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new BookmarkTopicReferencesResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], BookmarkTopicReferences);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterInput {
	    id: number;
	    start_ms: number;
	    end_ms: number;
	    title: string;
	    summary: string;
	
	    static createFrom(source: any = {}) {
	        return new ChapterInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.title = source["title"];
	        this.summary = source["summary"];
	    }
	}
	export class ChapterScope {
	    start_ms: number;
	    end_ms: number;
	    whole: boolean;
	
	    static createFrom(source: any = {}) {
	        return new ChapterScope(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.whole = source["whole"];
	    }
	}
	export class ChapterApplicationPreview {
	    apply_token: string;
	    expires_at: string;
	    job_id: number;
	    scope: ChapterScope;
	    remove_ids: number[];
	    additions: ChapterInput[];
	    retained: number;
	    conflicts: ChapterInput[];
	    code: string;

	    static createFrom(source: any = {}) {
	        return new ChapterApplicationPreview(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.apply_token = source["apply_token"];
	        this.expires_at = source["expires_at"];
	        this.job_id = source["job_id"];
	        this.scope = this.convertValues(source["scope"], ChapterScope);
	        this.remove_ids = source["remove_ids"];
	        this.additions = this.convertValues(source["additions"], ChapterInput);
	        this.retained = source["retained"];
	        this.conflicts = this.convertValues(source["conflicts"], ChapterInput);
	        this.code = source["code"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterApplicationPreviewResult {
	    status: string;
	    data?: ChapterApplicationPreview;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterApplicationPreviewResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ChapterApplicationPreview);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterApplicationReceipt {
	    job_id: number;
	    set_id: string;
	    revision: number;

	    static createFrom(source: any = {}) {
	        return new ChapterApplicationReceipt(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.job_id = source["job_id"];
	        this.set_id = source["set_id"];
	        this.revision = source["revision"];
	    }
	}
	export class ChapterApplicationRequest {
	    job_id: number;
	    expected_job_revision: number;
	    expected_chapter_revision: number;

	    static createFrom(source: any = {}) {
	        return new ChapterApplicationRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.job_id = source["job_id"];
	        this.expected_job_revision = source["expected_job_revision"];
	        this.expected_chapter_revision = source["expected_chapter_revision"];
	    }
	}
	export class ChapterApplicationResult {
	    status: string;
	    data?: ChapterApplicationReceipt;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterApplicationResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ChapterApplicationReceipt);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterEvidence {
	    kind?: string;
	    cue_id?: number;
	    event_id?: number;
	    start_ms: number;
	    end_ms: number;
	
	    static createFrom(source: any = {}) {
	        return new ChapterEvidence(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.cue_id = source["cue_id"];
	        this.event_id = source["event_id"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	    }
	}
	export class ChapterDraftItem {
	    id: number;
	    start_ms: number;
	    end_ms: number;
	    title: string;
	    summary: string;
	    evidence: ChapterEvidence[];
	
	    static createFrom(source: any = {}) {
	        return new ChapterDraftItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.title = source["title"];
	        this.summary = source["summary"];
	        this.evidence = this.convertValues(source["evidence"], ChapterEvidence);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterDraftPreparation {
	    title: string;
	    video_id: number;
	    source_version: string;
	    input_mode: string;
	    subtitle_fingerprint: string;
	    analysis_id?: number;
	    analysis_fingerprint?: string;
	    expected_chapter_revision: number;
	    provider_revision: string;
	    scope: ChapterScope;
	    cue_count: number;
	    event_count: number;
	    character_count: number;
	    chunk_count: number;
	    reused_from_analysis: boolean;
	    estimated_requests: number;
	    provider: string;
	    model: string;
	
	    static createFrom(source: any = {}) {
	        return new ChapterDraftPreparation(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.title = source["title"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.input_mode = source["input_mode"];
	        this.subtitle_fingerprint = source["subtitle_fingerprint"];
	        this.analysis_id = source["analysis_id"];
	        this.analysis_fingerprint = source["analysis_fingerprint"];
	        this.expected_chapter_revision = source["expected_chapter_revision"];
	        this.provider_revision = source["provider_revision"];
	        this.scope = this.convertValues(source["scope"], ChapterScope);
	        this.cue_count = source["cue_count"];
	        this.event_count = source["event_count"];
	        this.character_count = source["character_count"];
	        this.chunk_count = source["chunk_count"];
	        this.reused_from_analysis = source["reused_from_analysis"];
	        this.estimated_requests = source["estimated_requests"];
	        this.provider = source["provider"];
	        this.model = source["model"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterDraftView {
	    expected_chapter_revision: number;
	    source_version: string;
	    job: models.ChapterDraftJob;
	    chapters: ChapterDraftItem[];
	
	    static createFrom(source: any = {}) {
	        return new ChapterDraftView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.expected_chapter_revision = source["expected_chapter_revision"];
	        this.source_version = source["source_version"];
	        this.job = this.convertValues(source["job"], models.ChapterDraftJob);
	        this.chapters = this.convertValues(source["chapters"], ChapterDraftItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterDraftResult {
	    status: string;
	    data?: ChapterDraftView;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterDraftResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ChapterDraftView);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterDraftStart {
	    job_id: number;
	    status: string;
	
	    static createFrom(source: any = {}) {
	        return new ChapterDraftStart(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.job_id = source["job_id"];
	        this.status = source["status"];
	    }
	}



	export class ChapterJobPage {
	    items: models.ChapterDraftJob[];
	    next_cursor: number;

	    static createFrom(source: any = {}) {
	        return new ChapterJobPage(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], models.ChapterDraftJob);
	        this.next_cursor = source["next_cursor"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterJobListResult {
	    status: string;
	    data?: ChapterJobPage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterJobListResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ChapterJobPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class ChapterJobQuery {
	    video_id: number;
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new ChapterJobQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class ChapterPreparationResult {
	    status: string;
	    data?: ChapterDraftPreparation;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterPreparationResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ChapterDraftPreparation);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterResolution {
	    video_id: number;
	    start_ms: number;
	    source_version: string;
	
	    static createFrom(source: any = {}) {
	        return new ChapterResolution(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.start_ms = source["start_ms"];
	        this.source_version = source["source_version"];
	    }
	}
	export class ChapterResolutionResult {
	    status: string;
	    data?: ChapterResolution;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterResolutionResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ChapterResolution);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class ChapterSetPage {
	    items: models.ChapterSet[];
	    next_cursor: number;
	
	    static createFrom(source: any = {}) {
	        return new ChapterSetPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], models.ChapterSet);
	        this.next_cursor = source["next_cursor"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterSetListResult {
	    status: string;
	    data?: ChapterSetPage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterSetListResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ChapterSetPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class ChapterSetQuery {
	    keyword: string;
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new ChapterSetQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.keyword = source["keyword"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class ChapterSetView {
	    set_id: string;
	    kind: string;
	    revision: number;
	    source_version: string;
	    source_status: string;
	    chapters: ChapterInput[];

	    static createFrom(source: any = {}) {
	        return new ChapterSetView(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.set_id = source["set_id"];
	        this.kind = source["kind"];
	        this.revision = source["revision"];
	        this.source_version = source["source_version"];
	        this.source_status = source["source_status"];
	        this.chapters = this.convertValues(source["chapters"], ChapterInput);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterSetResult {
	    status: string;
	    data?: ChapterSetView;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterSetResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ChapterSetView);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class VideoStructureSegmentView {
	    position: number;
	    start_ms: number;
	    end_ms: number;
	    representative_ms: number;
	    title: string;
	    basis: string;
	
	    static createFrom(source: any = {}) {
	        return new VideoStructureSegmentView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.position = source["position"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.representative_ms = source["representative_ms"];
	        this.title = source["title"];
	        this.basis = source["basis"];
	    }
	}
	export class VideoStructureView {
	    video_id: number;
	    revision: number;
	    status: string;
	    source_status: string;
	    source_version: string;
	    algorithm_version: string;
	    generation: number;
	    checkpoint_ms: number;
	    duration_ms: number;
	    error_code: string;
	    segments: VideoStructureSegmentView[];
	
	    static createFrom(source: any = {}) {
	        return new VideoStructureView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.revision = source["revision"];
	        this.status = source["status"];
	        this.source_status = source["source_status"];
	        this.source_version = source["source_version"];
	        this.algorithm_version = source["algorithm_version"];
	        this.generation = source["generation"];
	        this.checkpoint_ms = source["checkpoint_ms"];
	        this.duration_ms = source["duration_ms"];
	        this.error_code = source["error_code"];
	        this.segments = this.convertValues(source["segments"], VideoStructureSegmentView);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VideoChapterSets {
	    automatic?: VideoStructureView;
	    video_id: number;
	    title: string;
	    duration_ms: number;
	    source_version: string;
	    embedded?: ChapterSetView;
	    manual?: ChapterSetView;
	
	    static createFrom(source: any = {}) {
	        return new VideoChapterSets(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.automatic = this.convertValues(source["automatic"], VideoStructureView);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.duration_ms = source["duration_ms"];
	        this.source_version = source["source_version"];
	        this.embedded = this.convertValues(source["embedded"], ChapterSetView);
	        this.manual = this.convertValues(source["manual"], ChapterSetView);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterSetsResult {
	    status: string;
	    data?: VideoChapterSets;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterSetsResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], VideoChapterSets);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ChapterStartResult {
	    status: string;
	    data?: ChapterDraftStart;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ChapterStartResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ChapterDraftStart);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CleanupThresholds {
	    short_seconds: number;
	    low_width: number;
	    low_height: number;

	    static createFrom(source: any = {}) {
	        return new CleanupThresholds(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.short_seconds = source["short_seconds"];
	        this.low_width = source["low_width"];
	        this.low_height = source["low_height"];
	    }
	}
	export class CleanupCuration {
	    favorite: boolean;
	    liked: boolean;
	    rating: boolean;
	    people: boolean;
	    tags: boolean;
	    subtitle: boolean;
	    collections: boolean;
	    progress: boolean;

	    static createFrom(source: any = {}) {
	        return new CleanupCuration(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.favorite = source["favorite"];
	        this.liked = source["liked"];
	        this.rating = source["rating"];
	        this.people = source["people"];
	        this.tags = source["tags"];
	        this.subtitle = source["subtitle"];
	        this.collections = source["collections"];
	        this.progress = source["progress"];
	    }
	}
	export class CleanupSameSourceCoverage {
	    evaluated: number;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new CleanupSameSourceCoverage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.evaluated = source["evaluated"];
	        this.total = source["total"];
	    }
	}
	export class CleanupCoverageCount {
	    done: number;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new CleanupCoverageCount(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.done = source["done"];
	        this.total = source["total"];
	    }
	}
	export class CleanupCoverage {
	    perceptual_hash: CleanupCoverageCount;
	    frame_hash: CleanupCoverageCount;
	    same_source: CleanupSameSourceCoverage;
	
	    static createFrom(source: any = {}) {
	        return new CleanupCoverage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.perceptual_hash = this.convertValues(source["perceptual_hash"], CleanupCoverageCount);
	        this.frame_hash = this.convertValues(source["frame_hash"], CleanupCoverageCount);
	        this.same_source = this.convertValues(source["same_source"], CleanupSameSourceCoverage);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CleanupClipGroup {
	    full: models.Video;
	    clip: models.Video;
	    offset_seconds: number;
	    match_rate: number;
	    estimated_savings: number;
	
	    static createFrom(source: any = {}) {
	        return new CleanupClipGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.full = this.convertValues(source["full"], models.Video);
	        this.clip = this.convertValues(source["clip"], models.Video);
	        this.offset_seconds = source["offset_seconds"];
	        this.match_rate = source["match_rate"];
	        this.estimated_savings = source["estimated_savings"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CleanupSameSourceGroup {
	    relation_id: number;
	    preferred: models.Video;
	    alternative: models.Video;
	    confidence: string;
	    reason: string;
	    estimated_savings: number;
	    confirmed: boolean;
	
	    static createFrom(source: any = {}) {
	        return new CleanupSameSourceGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.relation_id = source["relation_id"];
	        this.preferred = this.convertValues(source["preferred"], models.Video);
	        this.alternative = this.convertValues(source["alternative"], models.Video);
	        this.confidence = source["confidence"];
	        this.reason = source["reason"];
	        this.estimated_savings = source["estimated_savings"];
	        this.confirmed = source["confirmed"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CleanupDuplicateGroup {
	    original: models.Video;
	    candidates: models.Video[];
	    reason: string;
	
	    static createFrom(source: any = {}) {
	        return new CleanupDuplicateGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.original = this.convertValues(source["original"], models.Video);
	        this.candidates = this.convertValues(source["candidates"], models.Video);
	        this.reason = source["reason"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CleanupAnalysis {
	    duplicate_groups: CleanupDuplicateGroup[];
	    near_duplicate_groups: CleanupDuplicateGroup[];
	    same_source_groups: CleanupSameSourceGroup[];
	    low_duration: models.Video[];
	    low_resolution: models.Video[];
	    stale_hash_count: number;
	    clip_groups: CleanupClipGroup[];
	    stale_frame_hash_count: number;
	    skipped_clip_verification: number;
	    skipped_unavailable: number;
	    skipped_metadata: number;
	    coverage: CleanupCoverage;
	    curation: Record<number, CleanupCuration>;
	    thresholds: CleanupThresholds;
	
	    static createFrom(source: any = {}) {
	        return new CleanupAnalysis(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.duplicate_groups = this.convertValues(source["duplicate_groups"], CleanupDuplicateGroup);
	        this.near_duplicate_groups = this.convertValues(source["near_duplicate_groups"], CleanupDuplicateGroup);
	        this.same_source_groups = this.convertValues(source["same_source_groups"], CleanupSameSourceGroup);
	        this.low_duration = this.convertValues(source["low_duration"], models.Video);
	        this.low_resolution = this.convertValues(source["low_resolution"], models.Video);
	        this.stale_hash_count = source["stale_hash_count"];
	        this.clip_groups = this.convertValues(source["clip_groups"], CleanupClipGroup);
	        this.stale_frame_hash_count = source["stale_frame_hash_count"];
	        this.skipped_clip_verification = source["skipped_clip_verification"];
	        this.skipped_unavailable = source["skipped_unavailable"];
	        this.skipped_metadata = source["skipped_metadata"];
	        this.coverage = this.convertValues(source["coverage"], CleanupCoverage);
	        this.curation = this.convertValues(source["curation"], CleanupCuration, true);
	        this.thresholds = this.convertValues(source["thresholds"], CleanupThresholds);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class CleanupConsolidationGroup {
	    kind: string;
	    member_ids: number[];
	    keeper_id: number;
	    keeper_pinned: boolean;
	    selected_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new CleanupConsolidationGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.member_ids = source["member_ids"];
	        this.keeper_id = source["keeper_id"];
	        this.keeper_pinned = source["keeper_pinned"];
	        this.selected_ids = source["selected_ids"];
	    }
	}
	export class CleanupConsolidationItemStatus {
	    video_id: number;
	    source: string;
	    destination: string;
	    phase: string;
	    error: string;
	    retained_paths: string[];

	    static createFrom(source: any = {}) {
	        return new CleanupConsolidationItemStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.source = source["source"];
	        this.destination = source["destination"];
	        this.phase = source["phase"];
	        this.error = source["error"];
	        this.retained_paths = source["retained_paths"];
	    }
	}
	export class FileMigrationSource {
	    path: string;
	    real_path: string;
	    identity: string;
	    size: number;
	    mod_time_ns: number;
	    mode: number;
	
	    static createFrom(source: any = {}) {
	        return new FileMigrationSource(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.real_path = source["real_path"];
	        this.identity = source["identity"];
	        this.size = source["size"];
	        this.mod_time_ns = source["mod_time_ns"];
	        this.mode = source["mode"];
	    }
	}
	export class FileMigrationFile {
	    kind: string;
	    source: FileMigrationSource;
	    destination: string;
	    copy_only: boolean;
	    cross_volume: boolean;

	    static createFrom(source: any = {}) {
	        return new FileMigrationFile(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.source = this.convertValues(source["source"], FileMigrationSource);
	        this.destination = source["destination"];
	        this.copy_only = source["copy_only"];
	        this.cross_volume = source["cross_volume"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class FileMigrationItem {
	    video_id: number;
	    source_path: string;
	    destination_path: string;
	    stay: boolean;
	    files: FileMigrationFile[];
	    warnings: string[];
	
	    static createFrom(source: any = {}) {
	        return new FileMigrationItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.source_path = source["source_path"];
	        this.destination_path = source["destination_path"];
	        this.stay = source["stay"];
	        this.files = this.convertValues(source["files"], FileMigrationFile);
	        this.warnings = source["warnings"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class FileMigrationDirectory {
	    path: string;
	    real_path: string;
	    identity: string;
	
	    static createFrom(source: any = {}) {
	        return new FileMigrationDirectory(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.real_path = source["real_path"];
	        this.identity = source["identity"];
	    }
	}
	export class CleanupConsolidationPreview {
	    preview_id: string;
	    analysis_version: number;
	    destination: string;
	    destination_info: FileMigrationDirectory;
	    in_scan_roots: boolean;
	    groups: CleanupConsolidationGroup[];
	    items: FileMigrationItem[];
	    move_bytes: number;
	    cross_volume_bytes: number;
	    copy_bytes: number;
	    available_bytes: number;
	    warnings: string[];
	    errors: string[];

	    static createFrom(source: any = {}) {
	        return new CleanupConsolidationPreview(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.preview_id = source["preview_id"];
	        this.analysis_version = source["analysis_version"];
	        this.destination = source["destination"];
	        this.destination_info = this.convertValues(source["destination_info"], FileMigrationDirectory);
	        this.in_scan_roots = source["in_scan_roots"];
	        this.groups = this.convertValues(source["groups"], CleanupConsolidationGroup);
	        this.items = this.convertValues(source["items"], FileMigrationItem);
	        this.move_bytes = source["move_bytes"];
	        this.cross_volume_bytes = source["cross_volume_bytes"];
	        this.copy_bytes = source["copy_bytes"];
	        this.available_bytes = source["available_bytes"];
	        this.warnings = source["warnings"];
	        this.errors = source["errors"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CleanupConsolidationProtection {
	    kind: string;
	    member_ids: number[];
	    keeper_id: number;
	    keeper_pinned: boolean;
	    skipped: boolean;
	
	    static createFrom(source: any = {}) {
	        return new CleanupConsolidationProtection(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.member_ids = source["member_ids"];
	        this.keeper_id = source["keeper_id"];
	        this.keeper_pinned = source["keeper_pinned"];
	        this.skipped = source["skipped"];
	    }
	}
	export class CleanupConsolidationRequest {
	    destination: string;
	    groups: CleanupConsolidationGroup[];
	    protections: CleanupConsolidationProtection[];
	
	    static createFrom(source: any = {}) {
	        return new CleanupConsolidationRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.destination = source["destination"];
	        this.groups = this.convertValues(source["groups"], CleanupConsolidationGroup);
	        this.protections = this.convertValues(source["protections"], CleanupConsolidationProtection);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CleanupConsolidationReview {
	    task_id: number;
	    groups: CleanupConsolidationGroup[];
	    analysis?: CleanupAnalysis;
	    locked_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new CleanupConsolidationReview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.task_id = source["task_id"];
	        this.groups = this.convertValues(source["groups"], CleanupConsolidationGroup);
	        this.analysis = this.convertValues(source["analysis"], CleanupAnalysis);
	        this.locked_ids = source["locked_ids"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CleanupConsolidationStatus {
	    id: number;
	    preview_id: string;
	    status: string;
	    version: number;
	    total: number;
	    completed: number;
	    bytes_done: number;
	    bytes_total: number;
	    error: string;
	    created_at: string;
	    updated_at: string;
	    finished_at?: string;
	    preview: CleanupConsolidationPreview;
	    items: CleanupConsolidationItemStatus[];
	
	    static createFrom(source: any = {}) {
	        return new CleanupConsolidationStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.preview_id = source["preview_id"];
	        this.status = source["status"];
	        this.version = source["version"];
	        this.total = source["total"];
	        this.completed = source["completed"];
	        this.bytes_done = source["bytes_done"];
	        this.bytes_total = source["bytes_total"];
	        this.error = source["error"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.finished_at = source["finished_at"];
	        this.preview = this.convertValues(source["preview"], CleanupConsolidationPreview);
	        this.items = this.convertValues(source["items"], CleanupConsolidationItemStatus);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	
	export class CleanupDismissalMedia {
	    id: number;
	    name: string;
	    missing: boolean;
	
	    static createFrom(source: any = {}) {
	        return new CleanupDismissalMedia(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.missing = source["missing"];
	    }
	}
	export class CleanupDismissalItem {
	    id: number;
	    kind: string;
	    media: CleanupDismissalMedia[];
	    created_at: string;
	
	    static createFrom(source: any = {}) {
	        return new CleanupDismissalItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.kind = source["kind"];
	        this.media = this.convertValues(source["media"], CleanupDismissalMedia);
	        this.created_at = source["created_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class CleanupDismissalPage {
	    items: CleanupDismissalItem[];
	    next_cursor: number;
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new CleanupDismissalPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], CleanupDismissalItem);
	        this.next_cursor = source["next_cursor"];
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CleanupDismissalUndoResult {
	    kind: string;
	    removed: number;
	
	    static createFrom(source: any = {}) {
	        return new CleanupDismissalUndoResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.removed = source["removed"];
	    }
	}

	export class CleanupProgress {
	    stage: string;
	    message: string;
	    current: number;
	    total: number;
	    path: string;

	    static createFrom(source: any = {}) {
	        return new CleanupProgress(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.stage = source["stage"];
	        this.message = source["message"];
	        this.current = source["current"];
	        this.total = source["total"];
	        this.path = source["path"];
	    }
	}


	export class CleanupStatus {
	    running: boolean;
	    completed: boolean;
	    cancelled: boolean;
	    error: string;
	    progress: CleanupProgress;
	    stale: boolean;
	    analysis?: CleanupAnalysis;
	    started_at?: string;
	    updated_at?: string;

	    static createFrom(source: any = {}) {
	        return new CleanupStatus(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.completed = source["completed"];
	        this.cancelled = source["cancelled"];
	        this.error = source["error"];
	        this.progress = this.convertValues(source["progress"], CleanupProgress);
	        this.stale = source["stale"];
	        this.analysis = this.convertValues(source["analysis"], CleanupAnalysis);
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class ClipBookmarkInput {
	    topic_id: number;
	    expected_topic_revision: number;
	    bookmark: BookmarkInput;
	
	    static createFrom(source: any = {}) {
	        return new ClipBookmarkInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.topic_id = source["topic_id"];
	        this.expected_topic_revision = source["expected_topic_revision"];
	        this.bookmark = this.convertValues(source["bookmark"], BookmarkInput);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipTopicDTO {
	    topic: models.ClipTopic;
	    member_count: number;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicDTO(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.topic = this.convertValues(source["topic"], models.ClipTopic);
	        this.member_count = source["member_count"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipBookmarkResult {
	    topic: ClipTopicDTO;
	    bookmark: BookmarkDTO;
	
	    static createFrom(source: any = {}) {
	        return new ClipBookmarkResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.topic = this.convertValues(source["topic"], ClipTopicDTO);
	        this.bookmark = this.convertValues(source["bookmark"], BookmarkDTO);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipBookmarkSaveResult {
	    status: string;
	    data?: ClipBookmarkResult;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ClipBookmarkSaveResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ClipBookmarkResult);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipQueueAppendResult {
	    entry_ids: number[];
	    first_entry_id: number;
	    batch_id: string;
	    play_requested: boolean;
	    warning: string;
	
	    static createFrom(source: any = {}) {
	        return new ClipQueueAppendResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.entry_ids = source["entry_ids"];
	        this.first_entry_id = source["first_entry_id"];
	        this.batch_id = source["batch_id"];
	        this.play_requested = source["play_requested"];
	        this.warning = source["warning"];
	    }
	}
	export class ClipQueueItem {
	    bookmark_id: number;
	    bookmark_revision: number;
	    video_id: number;
	    title: string;
	    start_ms: number;
	    end_ms: number;
	    source_version: string;
	    reason: string;

	    static createFrom(source: any = {}) {
	        return new ClipQueueItem(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.bookmark_id = source["bookmark_id"];
	        this.bookmark_revision = source["bookmark_revision"];
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.source_version = source["source_version"];
	        this.reason = source["reason"];
	    }
	}
	export class ClipQueuePreview {
	    preview_token: string;
	    expires_at: string;
	    topic_id: number;
	    topic_title: string;
	    queue_revision: number;
	    items: ClipQueueItem[];
	    conflicts: number;
	    requires_inline: boolean;
	    will_interrupt: boolean;
	    notice: string;

	    static createFrom(source: any = {}) {
	        return new ClipQueuePreview(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.preview_token = source["preview_token"];
	        this.expires_at = source["expires_at"];
	        this.topic_id = source["topic_id"];
	        this.topic_title = source["topic_title"];
	        this.queue_revision = source["queue_revision"];
	        this.items = this.convertValues(source["items"], ClipQueueItem);
	        this.conflicts = source["conflicts"];
	        this.requires_inline = source["requires_inline"];
	        this.will_interrupt = source["will_interrupt"];
	        this.notice = source["notice"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipQueuePreviewResult {
	    status: string;
	    data?: ClipQueuePreview;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ClipQueuePreviewResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ClipQueuePreview);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipQueueRequest {
	    topic_id: number;
	    topic_revision: number;
	    bookmark_ids: number[];
	    all: boolean;
	    queue_revision: number;
	
	    static createFrom(source: any = {}) {
	        return new ClipQueueRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.topic_id = source["topic_id"];
	        this.topic_revision = source["topic_revision"];
	        this.bookmark_ids = source["bookmark_ids"];
	        this.all = source["all"];
	        this.queue_revision = source["queue_revision"];
	    }
	}
	export class ClipQueueResult {
	    status: string;
	    data?: ClipQueueAppendResult;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new ClipQueueResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ClipQueueAppendResult);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class ClipTopicEdit {
	    topic_id: number;
	    expected_revision: number;
	    action: string;
	    bookmark_ids: number[];
	    before_bookmark_id: number;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicEdit(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.topic_id = source["topic_id"];
	        this.expected_revision = source["expected_revision"];
	        this.action = source["action"];
	        this.bookmark_ids = source["bookmark_ids"];
	        this.before_bookmark_id = source["before_bookmark_id"];
	    }
	}
	export class ClipTopicInput {
	    id: number;
	    expected_revision: number;
	    name: string;
	    note: string;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.expected_revision = source["expected_revision"];
	        this.name = source["name"];
	        this.note = source["note"];
	    }
	}
	export class ClipTopicPage {
	    items: ClipTopicDTO[];
	    next_cursor: number;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicPage(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], ClipTopicDTO);
	        this.next_cursor = source["next_cursor"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipTopicListResult {
	    status: string;
	    data?: ClipTopicPage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicListResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ClipTopicPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipTopicMemberDTO {
	    bookmark: BookmarkDTO;
	    position: number;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicMemberDTO(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.bookmark = this.convertValues(source["bookmark"], BookmarkDTO);
	        this.position = source["position"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipTopicMembersPage {
	    topic: ClipTopicDTO;
	    items: ClipTopicMemberDTO[];
	    cursor_position: number;
	    cursor_bookmark_id: number;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicMembersPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.topic = this.convertValues(source["topic"], ClipTopicDTO);
	        this.items = this.convertValues(source["items"], ClipTopicMemberDTO);
	        this.cursor_position = source["cursor_position"];
	        this.cursor_bookmark_id = source["cursor_bookmark_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ClipTopicMembersQuery {
	    topic_id: number;
	    revision: number;
	    cursor_position: number;
	    cursor_bookmark_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicMembersQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.topic_id = source["topic_id"];
	        this.revision = source["revision"];
	        this.cursor_position = source["cursor_position"];
	        this.cursor_bookmark_id = source["cursor_bookmark_id"];
	        this.limit = source["limit"];
	    }
	}
	export class ClipTopicMembersResult {
	    status: string;
	    data?: ClipTopicMembersPage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicMembersResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ClipTopicMembersPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class ClipTopicQuery {
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class ClipTopicResult {
	    status: string;
	    data?: ClipTopicDTO;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ClipTopicResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ClipTopicDTO);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CollectionVideoItem {
	    video: models.Video;
	    position: number;
	
	    static createFrom(source: any = {}) {
	        return new CollectionVideoItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], models.Video);
	        this.position = source["position"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CollectionListItem {
	    collection: models.MediaCollection;
	    cover_url: string;
	    active_video_count: number;
	    cursor_name: string;
	
	    static createFrom(source: any = {}) {
	        return new CollectionListItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.collection = this.convertValues(source["collection"], models.MediaCollection);
	        this.cover_url = source["cover_url"];
	        this.active_video_count = source["active_video_count"];
	        this.cursor_name = source["cursor_name"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CollectionDetail {
	    collection: CollectionListItem;
	    videos: CollectionVideoItem[];
	
	    static createFrom(source: any = {}) {
	        return new CollectionDetail(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.collection = this.convertValues(source["collection"], CollectionListItem);
	        this.videos = this.convertValues(source["videos"], CollectionVideoItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CollectionEpisodeEdit {
	    video_id: number;
	    season?: number;
	    episode?: number;
	    excluded: boolean;
	    expected_revision: number;
	
	    static createFrom(source: any = {}) {
	        return new CollectionEpisodeEdit(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.season = source["season"];
	        this.episode = source["episode"];
	        this.excluded = source["excluded"];
	        this.expected_revision = source["expected_revision"];
	    }
	}
	export class CollectionEpisodeMember {
	    video_id: number;
	    name: string;
	    season?: number;
	    episode?: number;
	    excluded: boolean;
	    revision: number;
	    offline: boolean;
	    issue: string;
	    version_group_id: number;
	
	    static createFrom(source: any = {}) {
	        return new CollectionEpisodeMember(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.name = source["name"];
	        this.season = source["season"];
	        this.episode = source["episode"];
	        this.excluded = source["excluded"];
	        this.revision = source["revision"];
	        this.offline = source["offline"];
	        this.issue = source["issue"];
	        this.version_group_id = source["version_group_id"];
	    }
	}
	export class EpisodeMissingRange {
	    start: number;
	    end: number;
	
	    static createFrom(source: any = {}) {
	        return new EpisodeMissingRange(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.start = source["start"];
	        this.end = source["end"];
	    }
	}
	export class CollectionSeasonReport {
	    season: number;
	    recognized: number;
	    playable: number;
	    offline: number;
	    duplicate_episodes: number;
	    expected_count?: number;
	    revision: number;
	    missing_ranges: EpisodeMissingRange[];
	    range_conflicts: number;
	
	    static createFrom(source: any = {}) {
	        return new CollectionSeasonReport(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.season = source["season"];
	        this.recognized = source["recognized"];
	        this.playable = source["playable"];
	        this.offline = source["offline"];
	        this.duplicate_episodes = source["duplicate_episodes"];
	        this.expected_count = source["expected_count"];
	        this.revision = source["revision"];
	        this.missing_ranges = this.convertValues(source["missing_ranges"], EpisodeMissingRange);
	        this.range_conflicts = source["range_conflicts"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CollectionEpisodeReport {
	    seasons: CollectionSeasonReport[];
	    members: CollectionEpisodeMember[];
	    total: number;
	    uncertain: number;
	    next_cursor: number;
	    mixed_series: boolean;

	    static createFrom(source: any = {}) {
	        return new CollectionEpisodeReport(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.seasons = this.convertValues(source["seasons"], CollectionSeasonReport);
	        this.members = this.convertValues(source["members"], CollectionEpisodeMember);
	        this.total = source["total"];
	        this.uncertain = source["uncertain"];
	        this.next_cursor = source["next_cursor"];
	        this.mixed_series = source["mixed_series"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class CollectionProgressWork {
	    work_index: number;
	    video_ids: number[];
	    representative_video_id: number;
	    state: string;
	    resume_video_id: number;
	
	    static createFrom(source: any = {}) {
	        return new CollectionProgressWork(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.work_index = source["work_index"];
	        this.video_ids = source["video_ids"];
	        this.representative_video_id = source["representative_video_id"];
	        this.state = source["state"];
	        this.resume_video_id = source["resume_video_id"];
	    }
	}
	export class CollectionProgressNext {
	    video_id: number;
	    title: string;
	    work_index: number;
	    resume: boolean;
	    watch_position_seconds: number;
	    duration: number;
	
	    static createFrom(source: any = {}) {
	        return new CollectionProgressNext(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.work_index = source["work_index"];
	        this.resume = source["resume"];
	        this.watch_position_seconds = source["watch_position_seconds"];
	        this.duration = source["duration"];
	    }
	}
	export class CollectionProgress {
	    collection_id: number;
	    name: string;
	    has_cover: boolean;
	    total_works: number;
	    watched_works: number;
	    in_progress_works: number;
	    complete: boolean;
	    next?: CollectionProgressNext;
	    last_activity_at?: string;
	    works?: CollectionProgressWork[];
	    offline_video_ids?: number[];
	
	    static createFrom(source: any = {}) {
	        return new CollectionProgress(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.collection_id = source["collection_id"];
	        this.name = source["name"];
	        this.has_cover = source["has_cover"];
	        this.total_works = source["total_works"];
	        this.watched_works = source["watched_works"];
	        this.in_progress_works = source["in_progress_works"];
	        this.complete = source["complete"];
	        this.next = this.convertValues(source["next"], CollectionProgressNext);
	        this.last_activity_at = source["last_activity_at"];
	        this.works = this.convertValues(source["works"], CollectionProgressWork);
	        this.offline_video_ids = source["offline_video_ids"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class CollectionProgressPage {
	    items: CollectionProgress[];
	    total: number;
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new CollectionProgressPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], CollectionProgress);
	        this.total = source["total"];
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class CollectionProgressRequest {
	    collection_ids: number[];
	    continue_only: boolean;
	    limit: number;
	    offset: number;
	    include_works: boolean;
	
	    static createFrom(source: any = {}) {
	        return new CollectionProgressRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.collection_ids = source["collection_ids"];
	        this.continue_only = source["continue_only"];
	        this.limit = source["limit"];
	        this.offset = source["offset"];
	        this.include_works = source["include_works"];
	    }
	}


	export class CollectionSuggestionMemberView {
	    video_id: number;
	    name: string;
	    path: string;
	    size: number;
	    season?: number;
	    episode?: number;
	    position: number;
	    thumbnail_url: string;
	    multiple_versions: boolean;

	    static createFrom(source: any = {}) {
	        return new CollectionSuggestionMemberView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.name = source["name"];
	        this.path = source["path"];
	        this.size = source["size"];
	        this.season = source["season"];
	        this.episode = source["episode"];
	        this.position = source["position"];
	        this.thumbnail_url = source["thumbnail_url"];
	        this.multiple_versions = source["multiple_versions"];
	    }
	}
	export class CollectionSuggestionStatus {
	    running: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    total: number;
	    scanned: number;
	    matched: number;
	    pending: number;
	    last_error: string;
	    started_at?: string;
	    updated_at?: string;

	    static createFrom(source: any = {}) {
	        return new CollectionSuggestionStatus(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.total = source["total"];
	        this.scanned = source["scanned"];
	        this.matched = source["matched"];
	        this.pending = source["pending"];
	        this.last_error = source["last_error"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class CollectionSuggestionView {
	    id: number;
	    scan_root: string;
	    series_name: string;
	    status: string;
	    kind: string;
	    target_collection_id?: number;
	    target_collection_name: string;
	    member_count: number;
	    members: CollectionSuggestionMemberView[];
	    created_at: string;
	    basis: string;
	    folder: string;
	
	    static createFrom(source: any = {}) {
	        return new CollectionSuggestionView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.scan_root = source["scan_root"];
	        this.series_name = source["series_name"];
	        this.status = source["status"];
	        this.kind = source["kind"];
	        this.target_collection_id = source["target_collection_id"];
	        this.target_collection_name = source["target_collection_name"];
	        this.member_count = source["member_count"];
	        this.members = this.convertValues(source["members"], CollectionSuggestionMemberView);
	        this.created_at = source["created_at"];
	        this.basis = source["basis"];
	        this.folder = source["folder"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class ContentAnalysisJobPage {
	    items: models.VideoContentAnalysisJob[];
	    next_cursor: number;
	
	    static createFrom(source: any = {}) {
	        return new ContentAnalysisJobPage(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], models.VideoContentAnalysisJob);
	        this.next_cursor = source["next_cursor"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ContentAnalysisJobPageResult {
	    status: string;
	    data?: ContentAnalysisJobPage;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new ContentAnalysisJobPageResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ContentAnalysisJobPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ContentAnalysisJobQuery {
	    video_id: number;
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new ContentAnalysisJobQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class ContentAnalysisJobStart {
	    job_id: number;
	    status: string;
	    revision: number;
	
	    static createFrom(source: any = {}) {
	        return new ContentAnalysisJobStart(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.job_id = source["job_id"];
	        this.status = source["status"];
	        this.revision = source["revision"];
	    }
	}
	export class ContentAnalysisJobStartResult {
	    status: string;
	    data?: ContentAnalysisJobStart;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new ContentAnalysisJobStartResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ContentAnalysisJobStart);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ContentAnalysisPreparation {
	    video_id: number;
	    title: string;
	    duration_ms: number;
	    source_version: string;
	    subtitle_fingerprint: string;
	    analysis_mode: string;
	    quality_tier: string;
	    output_language: string;
	    vision_provider: string;
	    vision_model: string;
	    text_provider: string;
	    text_model: string;
	    purpose_revision: string;
	    estimated_frames: number;
	    estimated_sheets: number;
	    estimated_map_requests: number;
	    estimated_reduce_calls: number;
	    subtitle_chars: number;
	    estimated_input_tokens: number;
	    reusable_existing: boolean;
	    reusable_analysis_id?: number;
	
	    static createFrom(source: any = {}) {
	        return new ContentAnalysisPreparation(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.duration_ms = source["duration_ms"];
	        this.source_version = source["source_version"];
	        this.subtitle_fingerprint = source["subtitle_fingerprint"];
	        this.analysis_mode = source["analysis_mode"];
	        this.quality_tier = source["quality_tier"];
	        this.output_language = source["output_language"];
	        this.vision_provider = source["vision_provider"];
	        this.vision_model = source["vision_model"];
	        this.text_provider = source["text_provider"];
	        this.text_model = source["text_model"];
	        this.purpose_revision = source["purpose_revision"];
	        this.estimated_frames = source["estimated_frames"];
	        this.estimated_sheets = source["estimated_sheets"];
	        this.estimated_map_requests = source["estimated_map_requests"];
	        this.estimated_reduce_calls = source["estimated_reduce_calls"];
	        this.subtitle_chars = source["subtitle_chars"];
	        this.estimated_input_tokens = source["estimated_input_tokens"];
	        this.reusable_existing = source["reusable_existing"];
	        this.reusable_analysis_id = source["reusable_analysis_id"];
	    }
	}
	export class ContentAnalysisPreparationResult {
	    status: string;
	    data?: ContentAnalysisPreparation;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new ContentAnalysisPreparationResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ContentAnalysisPreparation);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ContentChapterSeed {
	    title: string;
	    summary: string;
	    start_ms: number;
	    end_ms: number;
	    event_seqs: number[];

	    static createFrom(source: any = {}) {
	        return new ContentChapterSeed(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.title = source["title"];
	        this.summary = source["summary"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.event_seqs = source["event_seqs"];
	    }
	}
	export class ContentFacetView {
	    facet_key: string;
	    value: string;
	    normalized_value: string;
	    confidence: string;
	    evidence_seqs: number[];

	    static createFrom(source: any = {}) {
	        return new ContentFacetView(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.facet_key = source["facet_key"];
	        this.value = source["value"];
	        this.normalized_value = source["normalized_value"];
	        this.confidence = source["confidence"];
	        this.evidence_seqs = source["evidence_seqs"];
	    }
	}
	export class ContentTagEvidence {
	    label: string;
	    facet_key: string;
	    confidence: string;
	    reasoning: string;
	    evidence_seqs: number[];

	    static createFrom(source: any = {}) {
	        return new ContentTagEvidence(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.label = source["label"];
	        this.facet_key = source["facet_key"];
	        this.confidence = source["confidence"];
	        this.reasoning = source["reasoning"];
	        this.evidence_seqs = source["evidence_seqs"];
	    }
	}
	export class ControlledPlaybackState {
	    status: string;
	    video_id: number;
	    message: string;

	    static createFrom(source: any = {}) {
	        return new ControlledPlaybackState(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.video_id = source["video_id"];
	        this.message = source["message"];
	    }
	}
	export class DataHealthGroup {
	    key: string;
	    label: string;
	    count: number;
	    detail: string;
	    examples: string[];
	    repairable: boolean;

	    static createFrom(source: any = {}) {
	        return new DataHealthGroup(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.key = source["key"];
	        this.label = source["label"];
	        this.count = source["count"];
	        this.detail = source["detail"];
	        this.examples = source["examples"];
	        this.repairable = source["repairable"];
	    }
	}
	export class DataHealthCheckResult {
	    check: string;
	    status: string;
	    count: number;
	    bytes: number;
	    summary: string;
	    examples: string[];
	    groups: DataHealthGroup[];
	    repairable: boolean;
	    link: string;
	    duration_ms: number;

	    static createFrom(source: any = {}) {
	        return new DataHealthCheckResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.check = source["check"];
	        this.status = source["status"];
	        this.count = source["count"];
	        this.bytes = source["bytes"];
	        this.summary = source["summary"];
	        this.examples = source["examples"];
	        this.groups = this.convertValues(source["groups"], DataHealthGroup);
	        this.repairable = source["repairable"];
	        this.link = source["link"];
	        this.duration_ms = source["duration_ms"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class DataHealthProgress {
	    phase: string;
	    check: string;
	    done: number;
	    total: number;

	    static createFrom(source: any = {}) {
	        return new DataHealthProgress(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.phase = source["phase"];
	        this.check = source["check"];
	        this.done = source["done"];
	        this.total = source["total"];
	    }
	}
	export class DataHealthRepairResult {
	    check: string;
	    repaired: number;
	    cancelled: boolean;
	    result: DataHealthCheckResult;

	    static createFrom(source: any = {}) {
	        return new DataHealthRepairResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.check = source["check"];
	        this.repaired = source["repaired"];
	        this.cancelled = source["cancelled"];
	        this.result = this.convertValues(source["result"], DataHealthCheckResult);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class DataHealthReportView {
	    id: number;
	    backend: string;
	    started_at: string;
	    finished_at: string;
	    checks: DataHealthCheckResult[];

	    static createFrom(source: any = {}) {
	        return new DataHealthReportView(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.backend = source["backend"];
	        this.started_at = source["started_at"];
	        this.finished_at = source["finished_at"];
	        this.checks = this.convertValues(source["checks"], DataHealthCheckResult);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class DataHealthState {
	    running: boolean;
	    progress: DataHealthProgress;
	    report?: DataHealthReportView;
	
	    static createFrom(source: any = {}) {
	        return new DataHealthState(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.progress = this.convertValues(source["progress"], DataHealthProgress);
	        this.report = this.convertValues(source["report"], DataHealthReportView);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class DatabaseBackendStatus {
	    backend: string;
	    location: string;
	    semantic_available: boolean;
	    semantic_reason: string;
	    pending_restart: boolean;
	    next_backend: string;
	
	    static createFrom(source: any = {}) {
	        return new DatabaseBackendStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.backend = source["backend"];
	        this.location = source["location"];
	        this.semantic_available = source["semantic_available"];
	        this.semantic_reason = source["semantic_reason"];
	        this.pending_restart = source["pending_restart"];
	        this.next_backend = source["next_backend"];
	    }
	}
	export class DatabaseSwitchConfigResult {
	    target: string;
	    switched: boolean;
	    relaunch_required: boolean;
	    reason_code: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new DatabaseSwitchConfigResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.target = source["target"];
	        this.switched = source["switched"];
	        this.relaunch_required = source["relaunch_required"];
	        this.reason_code = source["reason_code"];
	        this.message = source["message"];
	    }
	}
	export class DatabaseSwitchPreflight {
	    target: string;
	    reachable: boolean;
	    empty: boolean;
	    location: string;
	    reason_code: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new DatabaseSwitchPreflight(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.target = source["target"];
	        this.reachable = source["reachable"];
	        this.empty = source["empty"];
	        this.location = source["location"];
	        this.reason_code = source["reason_code"];
	        this.message = source["message"];
	    }
	}
	export class DatabaseSwitchStatus {
	    running: boolean;
	    target: string;
	    table: string;
	    table_index: number;
	    table_total: number;
	    completed: boolean;
	    failed: boolean;
	    message: string;
	    location: string;
	    relaunch_required: boolean;
	
	    static createFrom(source: any = {}) {
	        return new DatabaseSwitchStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.target = source["target"];
	        this.table = source["table"];
	        this.table_index = source["table_index"];
	        this.table_total = source["table_total"];
	        this.completed = source["completed"];
	        this.failed = source["failed"];
	        this.message = source["message"];
	        this.location = source["location"];
	        this.relaunch_required = source["relaunch_required"];
	    }
	}
	export class DatabaseTargetClearResult {
	    target: string;
	    location: string;
	    cleared: boolean;
	    removed: string[];
	    reason_code: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new DatabaseTargetClearResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.target = source["target"];
	        this.location = source["location"];
	        this.cleared = source["cleared"];
	        this.removed = source["removed"];
	        this.reason_code = source["reason_code"];
	        this.message = source["message"];
	    }
	}
	export class SearchResultHit {
	    video_id: number;
	    title: string;
	    start_ms: number;
	    end_ms: number;
	    source: string;
	    score: number;
	    text: string;
	    context_before: string;
	    context_after: string;
	    segment_id: number;
	    source_version: string;
	    preview_start_ms: number;
	    preview_end_ms: number;
	
	    static createFrom(source: any = {}) {
	        return new SearchResultHit(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.source = source["source"];
	        this.score = source["score"];
	        this.text = source["text"];
	        this.context_before = source["context_before"];
	        this.context_after = source["context_after"];
	        this.segment_id = source["segment_id"];
	        this.source_version = source["source_version"];
	        this.preview_start_ms = source["preview_start_ms"];
	        this.preview_end_ms = source["preview_end_ms"];
	    }
	}
	export class DialogueHitPage {
	    items: SearchResultHit[];
	    hit_count: number;
	    next_cursor: string;
	    extent: string;
	
	    static createFrom(source: any = {}) {
	        return new DialogueHitPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], SearchResultHit);
	        this.hit_count = source["hit_count"];
	        this.next_cursor = source["next_cursor"];
	        this.extent = source["extent"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class DialogueHitResult {
	    status: string;
	    data?: DialogueHitPage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new DialogueHitResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], DialogueHitPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LibraryFilter {
	    watch_state: string;
	    favorites_only: boolean;
	    min_duration_seconds: number;
	    max_duration_seconds: number;
	    video_id?: number;
	    search_mode: string;
	    keyword: string;
	    directory_keyword: string;
	    filename_keyword: string;
	    path_prefix: string;
	    smart_view: string;
	    tag_ids: number[];
	    person_ids: number[];
	    stale_reason: string;
	    min_size: number;
	    max_size: number;
	    min_height: number;
	    max_height: number;
	    min_rating?: number;
	    max_rating?: number;
	    missing: string;
	    sort_mode: string;
	    collapse_versions: boolean;
	
	    static createFrom(source: any = {}) {
	        return new LibraryFilter(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.watch_state = source["watch_state"];
	        this.favorites_only = source["favorites_only"];
	        this.min_duration_seconds = source["min_duration_seconds"];
	        this.max_duration_seconds = source["max_duration_seconds"];
	        this.video_id = source["video_id"];
	        this.search_mode = source["search_mode"];
	        this.keyword = source["keyword"];
	        this.directory_keyword = source["directory_keyword"];
	        this.filename_keyword = source["filename_keyword"];
	        this.path_prefix = source["path_prefix"];
	        this.smart_view = source["smart_view"];
	        this.tag_ids = source["tag_ids"];
	        this.person_ids = source["person_ids"];
	        this.stale_reason = source["stale_reason"];
	        this.min_size = source["min_size"];
	        this.max_size = source["max_size"];
	        this.min_height = source["min_height"];
	        this.max_height = source["max_height"];
	        this.min_rating = source["min_rating"];
	        this.max_rating = source["max_rating"];
	        this.missing = source["missing"];
	        this.sort_mode = source["sort_mode"];
	        this.collapse_versions = source["collapse_versions"];
	    }
	}
	export class DialogueSearchRequest {
	    query: string;
	    filter?: LibraryFilter;
	    video_id: number;
	    cursor: string;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new DialogueSearchRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.query = source["query"];
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.video_id = source["video_id"];
	        this.cursor = source["cursor"];
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class DialogueVideoGroup {
	    video_id: number;
	    title: string;
	    hit_count: number;
	    hits: SearchResultHit[];
	    next_cursor: string;
	
	    static createFrom(source: any = {}) {
	        return new DialogueVideoGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.hit_count = source["hit_count"];
	        this.hits = this.convertValues(source["hits"], SearchResultHit);
	        this.next_cursor = source["next_cursor"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SceneCoverage {
	    image_indexed: number;
	    image_available: boolean;
	    total_videos: number;
	    subtitle_indexed: number;
	    subtitle_unindexed: number;
	    visual_indexed: number;
	    visual_model_id: string;
	    visual_provider: string;
	
	    static createFrom(source: any = {}) {
	        return new SceneCoverage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_indexed = source["image_indexed"];
	        this.image_available = source["image_available"];
	        this.total_videos = source["total_videos"];
	        this.subtitle_indexed = source["subtitle_indexed"];
	        this.subtitle_unindexed = source["subtitle_unindexed"];
	        this.visual_indexed = source["visual_indexed"];
	        this.visual_model_id = source["visual_model_id"];
	        this.visual_provider = source["visual_provider"];
	    }
	}
	export class DialogueVideoPage {
	    items: DialogueVideoGroup[];
	    next_cursor: string;
	    coverage: SceneCoverage;
	    notices: string[];
	    extent: string;
	
	    static createFrom(source: any = {}) {
	        return new DialogueVideoPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], DialogueVideoGroup);
	        this.next_cursor = source["next_cursor"];
	        this.coverage = this.convertValues(source["coverage"], SceneCoverage);
	        this.notices = source["notices"];
	        this.extent = source["extent"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class DialogueVideoResult {
	    status: string;
	    data?: DialogueVideoPage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new DialogueVideoResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], DialogueVideoPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class DiaryEntryDTO {
	    id: number;
	    video_id?: number;
	    title: string;
	    watched_on: string;
	    recorded_at?: string;
	    date_basis: string;
	    utc_offset_seconds?: number;
	    origin: string;
	    source: string;
	    rating?: number;
	    note: string;
	    revision: number;
	    created_at: string;
	    updated_at: string;
	    source_available: boolean;
	
	    static createFrom(source: any = {}) {
	        return new DiaryEntryDTO(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.watched_on = source["watched_on"];
	        this.recorded_at = source["recorded_at"];
	        this.date_basis = source["date_basis"];
	        this.utc_offset_seconds = source["utc_offset_seconds"];
	        this.origin = source["origin"];
	        this.source = source["source"];
	        this.rating = source["rating"];
	        this.note = source["note"];
	        this.revision = source["revision"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.source_available = source["source_available"];
	    }
	}
	export class DiaryInput {
	    id: number;
	    revision: number;
	    video_id?: number;
	    title: string;
	    watched_on: string;
	    rating?: number;
	    note: string;
	
	    static createFrom(source: any = {}) {
	        return new DiaryInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.revision = source["revision"];
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.watched_on = source["watched_on"];
	        this.rating = source["rating"];
	        this.note = source["note"];
	    }
	}
	export class DiaryPage {
	    items: DiaryEntryDTO[];
	    has_more: boolean;
	    cursor_date: string;
	    cursor_id: number;
	
	    static createFrom(source: any = {}) {
	        return new DiaryPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], DiaryEntryDTO);
	        this.has_more = source["has_more"];
	        this.cursor_date = source["cursor_date"];
	        this.cursor_id = source["cursor_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class DiaryQuery {
	    year: number;
	    keyword: string;
	    cursor_date: string;
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new DiaryQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.year = source["year"];
	        this.keyword = source["keyword"];
	        this.cursor_date = source["cursor_date"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class DiaryRepeat {
	    video_id?: number;
	    title: string;
	    count: number;
	
	    static createFrom(source: any = {}) {
	        return new DiaryRepeat(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.count = source["count"];
	    }
	}
	export class PathRewriteCounts {
	    videos: number;
	    directories: number;
	    trash_entries: number;
	    scan_exclusions: number;
	    subtitle_indexes: number;
	    staged_sources: number;
	    images: number;
	    image_trash_entries: number;
	    image_directories: number;
	    image_scan_exclusions: number;
	
	    static createFrom(source: any = {}) {
	        return new PathRewriteCounts(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.videos = source["videos"];
	        this.directories = source["directories"];
	        this.trash_entries = source["trash_entries"];
	        this.scan_exclusions = source["scan_exclusions"];
	        this.subtitle_indexes = source["subtitle_indexes"];
	        this.staged_sources = source["staged_sources"];
	        this.images = source["images"];
	        this.image_trash_entries = source["image_trash_entries"];
	        this.image_directories = source["image_directories"];
	        this.image_scan_exclusions = source["image_scan_exclusions"];
	    }
	}
	export class DirectoryUpdateResult {
	    mode: string;
	    old_path: string;
	    new_path: string;
	    path_changed: boolean;
	    rewritten: PathRewriteCounts;
	    marked_stale: number;
	
	    static createFrom(source: any = {}) {
	        return new DirectoryUpdateResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.mode = source["mode"];
	        this.old_path = source["old_path"];
	        this.new_path = source["new_path"];
	        this.path_changed = source["path_changed"];
	        this.rewritten = this.convertValues(source["rewritten"], PathRewriteCounts);
	        this.marked_stale = source["marked_stale"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class DownloadDuplicateMatchView {
	    video_id: number;
	    kind: string;
	    relation: string;
	    title: string;
	    width: number;
	    height: number;
	    size: number;
	
	    static createFrom(source: any = {}) {
	        return new DownloadDuplicateMatchView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.kind = source["kind"];
	        this.relation = source["relation"];
	        this.title = source["title"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.size = source["size"];
	    }
	}
	export class DownloadDuplicateView {
	    status: string;
	    matches: DownloadDuplicateMatchView[];
	    unhashed_videos: number;
	    error: string;
	    version_error: string;

	    static createFrom(source: any = {}) {
	        return new DownloadDuplicateView(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.matches = this.convertValues(source["matches"], DownloadDuplicateMatchView);
	        this.unhashed_videos = source["unhashed_videos"];
	        this.error = source["error"];
	        this.version_error = source["version_error"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditAlignedSegment {
	    long_start_ms: number;
	    long_end_ms: number;
	    hd_start_ms: number;
	    hd_end_ms: number;
	    match_rate: number;
	    status: string;
	    applied: boolean;

	    static createFrom(source: any = {}) {
	        return new EditAlignedSegment(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.long_start_ms = source["long_start_ms"];
	        this.long_end_ms = source["long_end_ms"];
	        this.hd_start_ms = source["hd_start_ms"];
	        this.hd_end_ms = source["hd_end_ms"];
	        this.match_rate = source["match_rate"];
	        this.status = source["status"];
	        this.applied = source["applied"];
	    }
	}
	export class EditIntroResult {
	    video_id: number;
	    status: string;
	    start_ms: number;
	    end_ms: number;
	    match_rate: number;
	    matched_with: number;
	    applied: boolean;
	
	    static createFrom(source: any = {}) {
	        return new EditIntroResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.status = source["status"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.match_rate = source["match_rate"];
	        this.matched_with = source["matched_with"];
	        this.applied = source["applied"];
	    }
	}
	export class EditCropRect {
	    x: number;
	    y: number;
	    width: number;
	    height: number;
	
	    static createFrom(source: any = {}) {
	        return new EditCropRect(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.x = source["x"];
	        this.y = source["y"];
	        this.width = source["width"];
	        this.height = source["height"];
	    }
	}
	export class EditCropResult {
	    video_id: number;
	    status: string;
	    rect?: EditCropRect;
	    applied: boolean;
	    display_width: number;
	    display_height: number;
	    duration_ms: number;
	    source_version: string;
	
	    static createFrom(source: any = {}) {
	        return new EditCropResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.status = source["status"];
	        this.rect = this.convertValues(source["rect"], EditCropRect);
	        this.applied = source["applied"];
	        this.display_width = source["display_width"];
	        this.display_height = source["display_height"];
	        this.duration_ms = source["duration_ms"];
	        this.source_version = source["source_version"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditCutResult {
	    video_id: number;
	    kind: string;
	    status: string;
	    start_ms: number;
	    end_ms: number;
	    match_rate: number;
	    matched_with: number;
	    source: string;
	    applied: boolean;
	    duration_ms: number;

	    static createFrom(source: any = {}) {
	        return new EditCutResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.kind = source["kind"];
	        this.status = source["status"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.match_rate = source["match_rate"];
	        this.matched_with = source["matched_with"];
	        this.source = source["source"];
	        this.applied = source["applied"];
	        this.duration_ms = source["duration_ms"];
	    }
	}
	export class EditAnalysisResult {
	    cuts?: EditCutResult[];
	    kind: string;
	    crops: EditCropResult[];
	    status: string;
	    error: string;
	    window_ms: number;
	    started_at?: string;
	    finished_at?: string;
	    intros: EditIntroResult[];
	    segments: EditAlignedSegment[];
	
	    static createFrom(source: any = {}) {
	        return new EditAnalysisResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.cuts = this.convertValues(source["cuts"], EditCutResult);
	        this.kind = source["kind"];
	        this.crops = this.convertValues(source["crops"], EditCropResult);
	        this.status = source["status"];
	        this.error = source["error"];
	        this.window_ms = source["window_ms"];
	        this.started_at = source["started_at"];
	        this.finished_at = source["finished_at"];
	        this.intros = this.convertValues(source["intros"], EditIntroResult);
	        this.segments = this.convertValues(source["segments"], EditAlignedSegment);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditAnalyzeRequest {
	    project_id: number;
	    expected_revision: number;
	    window_ms: number;
	
	    static createFrom(source: any = {}) {
	        return new EditAnalyzeRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.project_id = source["project_id"];
	        this.expected_revision = source["expected_revision"];
	        this.window_ms = source["window_ms"];
	    }
	}
	export class EditCropRange {
	    start_ms: number;
	    end_ms: number;
	
	    static createFrom(source: any = {}) {
	        return new EditCropRange(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	    }
	}
	export class EditCropItem {
	    video_id: number;
	    rect?: EditCropRect;
	    source_version: string;
	    confirmed: boolean;
	    range?: EditCropRange;
	
	    static createFrom(source: any = {}) {
	        return new EditCropItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.rect = this.convertValues(source["rect"], EditCropRect);
	        this.source_version = source["source_version"];
	        this.confirmed = source["confirmed"];
	        this.range = this.convertValues(source["range"], EditCropRange);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class EditCropRecipe {
	    publish_policy?: string;
	    items: EditCropItem[];
	
	    static createFrom(source: any = {}) {
	        return new EditCropRecipe(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.publish_policy = source["publish_policy"];
	        this.items = this.convertValues(source["items"], EditCropItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}


	export class EditCut {
	    kind: string;
	    status: string;
	    start_ms: number;
	    end_ms: number;
	    match_rate: number;

	    static createFrom(source: any = {}) {
	        return new EditCut(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.status = source["status"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.match_rate = source["match_rate"];
	    }
	}
	export class EditCutPoint {
	    seq: number;
	    segment: number;
	    video_id: number;
	    requested_ms: number;
	    actual_ms: number;
	
	    static createFrom(source: any = {}) {
	        return new EditCutPoint(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.seq = source["seq"];
	        this.segment = source["segment"];
	        this.video_id = source["video_id"];
	        this.requested_ms = source["requested_ms"];
	        this.actual_ms = source["actual_ms"];
	    }
	}
	export class EditFastInfo {
	    available: boolean;
	    reasons: string[];
	    cut_points: EditCutPoint[];
	
	    static createFrom(source: any = {}) {
	        return new EditFastInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.available = source["available"];
	        this.reasons = source["reasons"];
	        this.cut_points = this.convertValues(source["cut_points"], EditCutPoint);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditFramePosition {
	    at_ms: number;

	    static createFrom(source: any = {}) {
	        return new EditFramePosition(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.at_ms = source["at_ms"];
	    }
	}
	export class EditFrameRequest {
	    project_id: number;
	    video_id: number;
	    source_version: string;
	    at_ms: number;
	    direction: number;

	    static createFrom(source: any = {}) {
	        return new EditFrameRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.project_id = source["project_id"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.at_ms = source["at_ms"];
	        this.direction = source["direction"];
	    }
	}
	export class EditHDSegment {
	    long_start_ms: number;
	    long_end_ms: number;
	    hd_start_ms: number;
	    hd_end_ms: number;
	    audio_source: string;
	    origin: string;
	    match_rate: number;
	    status: string;
	    confirmed: boolean;
	
	    static createFrom(source: any = {}) {
	        return new EditHDSegment(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.long_start_ms = source["long_start_ms"];
	        this.long_end_ms = source["long_end_ms"];
	        this.hd_start_ms = source["hd_start_ms"];
	        this.hd_end_ms = source["hd_end_ms"];
	        this.audio_source = source["audio_source"];
	        this.origin = source["origin"];
	        this.match_rate = source["match_rate"];
	        this.status = source["status"];
	        this.confirmed = source["confirmed"];
	    }
	}
	export class EditHDRecipe {
	    long_video_id: number;
	    hd_video_id: number;
	    segments: EditHDSegment[];
	
	    static createFrom(source: any = {}) {
	        return new EditHDRecipe(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.long_video_id = source["long_video_id"];
	        this.hd_video_id = source["hd_video_id"];
	        this.segments = this.convertValues(source["segments"], EditHDSegment);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	

	export class EditIssue {
	    code: string;
	    key: string;
	    message: string;
	    video_id: number;
	    seq: number;
	
	    static createFrom(source: any = {}) {
	        return new EditIssue(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.code = source["code"];
	        this.key = source["key"];
	        this.message = source["message"];
	        this.video_id = source["video_id"];
	        this.seq = source["seq"];
	    }
	}
	export class EditItemView {
	    publish_mode: string;
	    id: number;
	    seq: number;
	    status: string;
	    phase: string;
	    progress: number;
	    output_name: string;
	    output_video_id?: number;
	    source_video_ids: number[];
	    error_code: string;
	    error_message: string;
	    started_at?: string;
	    finished_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new EditItemView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.publish_mode = source["publish_mode"];
	        this.id = source["id"];
	        this.seq = source["seq"];
	        this.status = source["status"];
	        this.phase = source["phase"];
	        this.progress = source["progress"];
	        this.output_name = source["output_name"];
	        this.output_video_id = source["output_video_id"];
	        this.source_video_ids = source["source_video_ids"];
	        this.error_code = source["error_code"];
	        this.error_message = source["error_message"];
	        this.started_at = source["started_at"];
	        this.finished_at = source["finished_at"];
	    }
	}
	export class EditMergeSource {
	    video_id: number;
	    chapter_title?: string;
	
	    static createFrom(source: any = {}) {
	        return new EditMergeSource(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.chapter_title = source["chapter_title"];
	    }
	}
	export class EditMergeRecipe {
	    sources: EditMergeSource[];
	    spec_source_video_id: number;
	    output_base_name?: string;
	    write_chapters?: boolean;
	    inherit_tags?: boolean;
	    inherit_collections?: boolean;
	
	    static createFrom(source: any = {}) {
	        return new EditMergeRecipe(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.sources = this.convertValues(source["sources"], EditMergeSource);
	        this.spec_source_video_id = source["spec_source_video_id"];
	        this.output_base_name = source["output_base_name"];
	        this.write_chapters = source["write_chapters"];
	        this.inherit_tags = source["inherit_tags"];
	        this.inherit_collections = source["inherit_collections"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class EditOutputSegment {
	    video_id: number;
	    in_ms: number;
	    requested_in_ms: number;
	    duration_ms: number;
	    out_ms: number;
	    replaced: boolean;
	
	    static createFrom(source: any = {}) {
	        return new EditOutputSegment(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.in_ms = source["in_ms"];
	        this.requested_in_ms = source["requested_in_ms"];
	        this.duration_ms = source["duration_ms"];
	        this.out_ms = source["out_ms"];
	        this.replaced = source["replaced"];
	    }
	}
	export class EditTrackMapping {
	    video_id: number;
	    role: string;
	    stream_index: number;
	    fill: string;
	    explicit: boolean;
	    status: string;
	
	    static createFrom(source: any = {}) {
	        return new EditTrackMapping(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.role = source["role"];
	        this.stream_index = source["stream_index"];
	        this.fill = source["fill"];
	        this.explicit = source["explicit"];
	        this.status = source["status"];
	    }
	}
	export class EditOutputTrack {
	    output_index: number;
	    language: string;
	    title: string;
	    codec: string;
	    channels: number;
	    image: boolean;
	    dropped: boolean;
	    mappings: EditTrackMapping[];
	
	    static createFrom(source: any = {}) {
	        return new EditOutputTrack(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.output_index = source["output_index"];
	        this.language = source["language"];
	        this.title = source["title"];
	        this.codec = source["codec"];
	        this.channels = source["channels"];
	        this.image = source["image"];
	        this.dropped = source["dropped"];
	        this.mappings = this.convertValues(source["mappings"], EditTrackMapping);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditTrackConflict {
	    scope_video_id?: number;
	    seq: number;
	    kind: string;
	    output_index: number;
	    video_id: number;
	    reason: string;
	    candidates: EditStreamInfo[];
	    allowed_fills: string[];
	
	    static createFrom(source: any = {}) {
	        return new EditTrackConflict(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.scope_video_id = source["scope_video_id"];
	        this.seq = source["seq"];
	        this.kind = source["kind"];
	        this.output_index = source["output_index"];
	        this.video_id = source["video_id"];
	        this.reason = source["reason"];
	        this.candidates = this.convertValues(source["candidates"], EditStreamInfo);
	        this.allowed_fills = source["allowed_fills"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditPreflightOutput {
	    publish_mode: string;
	    seq: number;
	    video_ids: number[];
	    planned_name: string;
	    container: string;
	    video_codec: string;
	    encoder: string;
	    width: number;
	    height: number;
	    frame_rate: string;
	    pix_fmt: string;
	    color_primaries: string;
	    color_transfer: string;
	    color_space: string;
	    hdr: boolean;
	    bit_rate: number;
	    audio_codec: string;
	    audio_tracks: EditOutputTrack[];
	    subtitle_tracks: EditOutputTrack[];
	    attachments: number;
	    sidecar: string;
	    duration_ms: number;
	    estimated_bytes: number;
	    work_bytes: number;
	    free_bytes: number;
	    segments: EditOutputSegment[];
	
	    static createFrom(source: any = {}) {
	        return new EditPreflightOutput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.publish_mode = source["publish_mode"];
	        this.seq = source["seq"];
	        this.video_ids = source["video_ids"];
	        this.planned_name = source["planned_name"];
	        this.container = source["container"];
	        this.video_codec = source["video_codec"];
	        this.encoder = source["encoder"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.frame_rate = source["frame_rate"];
	        this.pix_fmt = source["pix_fmt"];
	        this.color_primaries = source["color_primaries"];
	        this.color_transfer = source["color_transfer"];
	        this.color_space = source["color_space"];
	        this.hdr = source["hdr"];
	        this.bit_rate = source["bit_rate"];
	        this.audio_codec = source["audio_codec"];
	        this.audio_tracks = this.convertValues(source["audio_tracks"], EditOutputTrack);
	        this.subtitle_tracks = this.convertValues(source["subtitle_tracks"], EditOutputTrack);
	        this.attachments = source["attachments"];
	        this.sidecar = source["sidecar"];
	        this.duration_ms = source["duration_ms"];
	        this.estimated_bytes = source["estimated_bytes"];
	        this.work_bytes = source["work_bytes"];
	        this.free_bytes = source["free_bytes"];
	        this.segments = this.convertValues(source["segments"], EditOutputSegment);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditSpecOption {
	    video_id: number;
	    width: number;
	    height: number;
	    frame_rate: string;
	    hdr: boolean;
	    selected: boolean;

	    static createFrom(source: any = {}) {
	        return new EditSpecOption(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.frame_rate = source["frame_rate"];
	        this.hdr = source["hdr"];
	        this.selected = source["selected"];
	    }
	}
	export class EditStreamInfo {
	    index: number;
	    codec: string;
	    profile: string;
	    width: number;
	    height: number;
	    frame_rate: string;
	    pix_fmt: string;
	    color_primaries: string;
	    color_transfer: string;
	    color_space: string;
	    bit_rate: number;
	    language: string;
	    title: string;
	    channels: number;
	    channel_layout: string;
	    sample_rate: number;
	    image: boolean;
	    default: boolean;

	    static createFrom(source: any = {}) {
	        return new EditStreamInfo(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.index = source["index"];
	        this.codec = source["codec"];
	        this.profile = source["profile"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.frame_rate = source["frame_rate"];
	        this.pix_fmt = source["pix_fmt"];
	        this.color_primaries = source["color_primaries"];
	        this.color_transfer = source["color_transfer"];
	        this.color_space = source["color_space"];
	        this.bit_rate = source["bit_rate"];
	        this.language = source["language"];
	        this.title = source["title"];
	        this.channels = source["channels"];
	        this.channel_layout = source["channel_layout"];
	        this.sample_rate = source["sample_rate"];
	        this.image = source["image"];
	        this.default = source["default"];
	    }
	}
	export class EditPreflightSource {
	    video_id: number;
	    display_width: number;
	    display_height: number;
	    source_version: string;
	    name: string;
	    duration_ms: number;
	    container: string;
	    size: number;
	    video?: EditStreamInfo;
	    audio: EditStreamInfo[];
	    subtitles: EditStreamInfo[];
	    attachments: number;
	    font_attachments: number;
	    sidecar_srt: boolean;
	    sidecar_other: string[];
	    hdr: boolean;
	    dolby_vision: boolean;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new EditPreflightSource(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.display_width = source["display_width"];
	        this.display_height = source["display_height"];
	        this.source_version = source["source_version"];
	        this.name = source["name"];
	        this.duration_ms = source["duration_ms"];
	        this.container = source["container"];
	        this.size = source["size"];
	        this.video = this.convertValues(source["video"], EditStreamInfo);
	        this.audio = this.convertValues(source["audio"], EditStreamInfo);
	        this.subtitles = this.convertValues(source["subtitles"], EditStreamInfo);
	        this.attachments = source["attachments"];
	        this.font_attachments = source["font_attachments"];
	        this.sidecar_srt = source["sidecar_srt"];
	        this.sidecar_other = source["sidecar_other"];
	        this.hdr = source["hdr"];
	        this.dolby_vision = source["dolby_vision"];
	        this.error = source["error"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditPreflight {
	    project_id: number;
	    revision: number;
	    kind: string;
	    mode: string;
	    sources: EditPreflightSource[];
	    spec_options: EditSpecOption[];
	    outputs: EditPreflightOutput[];
	    conflicts: EditTrackConflict[];
	    fast: EditFastInfo;
	    warnings: EditIssue[];
	    errors: EditIssue[];
	    ready: boolean;
	
	    static createFrom(source: any = {}) {
	        return new EditPreflight(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.project_id = source["project_id"];
	        this.revision = source["revision"];
	        this.kind = source["kind"];
	        this.mode = source["mode"];
	        this.sources = this.convertValues(source["sources"], EditPreflightSource);
	        this.spec_options = this.convertValues(source["spec_options"], EditSpecOption);
	        this.outputs = this.convertValues(source["outputs"], EditPreflightOutput);
	        this.conflicts = this.convertValues(source["conflicts"], EditTrackConflict);
	        this.fast = this.convertValues(source["fast"], EditFastInfo);
	        this.warnings = this.convertValues(source["warnings"], EditIssue);
	        this.errors = this.convertValues(source["errors"], EditIssue);
	        this.ready = source["ready"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class EditProjectCreateRequest {
	    kind: string;
	    title: string;
	    video_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new EditProjectCreateRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.title = source["title"];
	        this.video_ids = source["video_ids"];
	    }
	}
	export class EditProjectSummary {
	    hd_title?: string;
	    id: number;
	    kind: string;
	    title: string;
	    status: string;
	    revision: number;
	    mode: string;
	    item_count: number;
	    completed_count: number;
	    progress: number;
	    error_code: string;
	    error_message: string;
	    created_at: string;
	    updated_at: string;
	    finished_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new EditProjectSummary(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.hd_title = source["hd_title"];
	        this.id = source["id"];
	        this.kind = source["kind"];
	        this.title = source["title"];
	        this.status = source["status"];
	        this.revision = source["revision"];
	        this.mode = source["mode"];
	        this.item_count = source["item_count"];
	        this.completed_count = source["completed_count"];
	        this.progress = source["progress"];
	        this.error_code = source["error_code"];
	        this.error_message = source["error_message"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.finished_at = source["finished_at"];
	    }
	}
	export class EditTrackChoice {
	    scope_video_id?: number;
	    output: number;
	    video_id: number;
	    choice: string;
	    stream_index: number;
	
	    static createFrom(source: any = {}) {
	        return new EditTrackChoice(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.scope_video_id = source["scope_video_id"];
	        this.output = source["output"];
	        this.video_id = source["video_id"];
	        this.choice = source["choice"];
	        this.stream_index = source["stream_index"];
	    }
	}
	export class EditTrackChoices {
	    audio: EditTrackChoice[];
	    subtitle: EditTrackChoice[];
	
	    static createFrom(source: any = {}) {
	        return new EditTrackChoices(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.audio = this.convertValues(source["audio"], EditTrackChoice);
	        this.subtitle = this.convertValues(source["subtitle"], EditTrackChoice);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditTrimItem {
	    cuts?: EditCut[];
	    video_id: number;
	    remove_start_ms: number;
	    remove_end_ms: number;
	    origin: string;
	    confidence: number;
	    detect_status: string;
	    confirmed: boolean;
	
	    static createFrom(source: any = {}) {
	        return new EditTrimItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.cuts = this.convertValues(source["cuts"], EditCut);
	        this.video_id = source["video_id"];
	        this.remove_start_ms = source["remove_start_ms"];
	        this.remove_end_ms = source["remove_end_ms"];
	        this.origin = source["origin"];
	        this.confidence = source["confidence"];
	        this.detect_status = source["detect_status"];
	        this.confirmed = source["confirmed"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditTrimRecipe {
	    targets?: string[];
	    items: EditTrimItem[];
	    analysis_window_ms: number;
	
	    static createFrom(source: any = {}) {
	        return new EditTrimRecipe(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.targets = source["targets"];
	        this.items = this.convertValues(source["items"], EditTrimItem);
	        this.analysis_window_ms = source["analysis_window_ms"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditRecipe {
	    v: number;
	    crop?: EditCropRecipe;
	    merge?: EditMergeRecipe;
	    trim_intro?: EditTrimRecipe;
	    hd_replace?: EditHDRecipe;
	    tracks: EditTrackChoices;
	
	    static createFrom(source: any = {}) {
	        return new EditRecipe(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.v = source["v"];
	        this.crop = this.convertValues(source["crop"], EditCropRecipe);
	        this.merge = this.convertValues(source["merge"], EditMergeRecipe);
	        this.trim_intro = this.convertValues(source["trim_intro"], EditTrimRecipe);
	        this.hd_replace = this.convertValues(source["hd_replace"], EditHDRecipe);
	        this.tracks = this.convertValues(source["tracks"], EditTrackChoices);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditProjectView {
	    id: number;
	    kind: string;
	    title: string;
	    status: string;
	    revision: number;
	    mode: string;
	    recipe: EditRecipe;
	    analysis?: EditAnalysisResult;
	    acknowledged_warnings: string[];
	    error_code: string;
	    error_message: string;
	    progress: number;
	    items: EditItemView[];
	    created_at: string;
	    updated_at: string;
	    queued_at?: string;
	    finished_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new EditProjectView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.kind = source["kind"];
	        this.title = source["title"];
	        this.status = source["status"];
	        this.revision = source["revision"];
	        this.mode = source["mode"];
	        this.recipe = this.convertValues(source["recipe"], EditRecipe);
	        this.analysis = this.convertValues(source["analysis"], EditAnalysisResult);
	        this.acknowledged_warnings = source["acknowledged_warnings"];
	        this.error_code = source["error_code"];
	        this.error_message = source["error_message"];
	        this.progress = source["progress"];
	        this.items = this.convertValues(source["items"], EditItemView);
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.queued_at = source["queued_at"];
	        this.finished_at = source["finished_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class EditQueueRequest {
	    project_id: number;
	    expected_revision: number;
	    acknowledged_warnings: string[];
	
	    static createFrom(source: any = {}) {
	        return new EditQueueRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.project_id = source["project_id"];
	        this.expected_revision = source["expected_revision"];
	        this.acknowledged_warnings = source["acknowledged_warnings"];
	    }
	}
	export class EditQueueResult {
	    queued: boolean;
	    project?: EditProjectView;
	    preflight?: EditPreflight;
	    unacknowledged: string[];
	
	    static createFrom(source: any = {}) {
	        return new EditQueueResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.queued = source["queued"];
	        this.project = this.convertValues(source["project"], EditProjectView);
	        this.preflight = this.convertValues(source["preflight"], EditPreflight);
	        this.unacknowledged = source["unacknowledged"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class EditRecipeUpdateRequest {
	    project_id: number;
	    expected_revision: number;
	    recipe: EditRecipe;
	    mode: string;
	    title: string;
	
	    static createFrom(source: any = {}) {
	        return new EditRecipeUpdateRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.project_id = source["project_id"];
	        this.expected_revision = source["expected_revision"];
	        this.recipe = this.convertValues(source["recipe"], EditRecipe);
	        this.mode = source["mode"];
	        this.title = source["title"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	






	export class EnhancementCreateRequest {
	    video_id: number;
	    profile: string;
	    copy_metadata: boolean;
	
	    static createFrom(source: any = {}) {
	        return new EnhancementCreateRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.profile = source["profile"];
	        this.copy_metadata = source["copy_metadata"];
	    }
	}
	export class EnhancementModelStatus {
	    running: boolean;
	    completed: boolean;
	    cancelled: boolean;
	    downloaded_bytes: number;
	    total_bytes: number;
	    stage: string;
	    message: string;
	    error: string;
	    install_dir: string;

	    static createFrom(source: any = {}) {
	        return new EnhancementModelStatus(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.completed = source["completed"];
	        this.cancelled = source["cancelled"];
	        this.downloaded_bytes = source["downloaded_bytes"];
	        this.total_bytes = source["total_bytes"];
	        this.stage = source["stage"];
	        this.message = source["message"];
	        this.error = source["error"];
	        this.install_dir = source["install_dir"];
	    }
	}
	export class EnhancementRuntimeCapability {
	    available: boolean;
	    runtime_version: string;
	    reason_code: string;
	    message: string;
	    models_installable: boolean;
	    state: string;
	    hint: string;

	    static createFrom(source: any = {}) {
	        return new EnhancementRuntimeCapability(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.available = source["available"];
	        this.runtime_version = source["runtime_version"];
	        this.reason_code = source["reason_code"];
	        this.message = source["message"];
	        this.models_installable = source["models_installable"];
	        this.state = source["state"];
	        this.hint = source["hint"];
	    }
	}
	export class EnhancementTaskView {
	    id: number;
	    video_id: number;
	    profile: string;
	    scale: number;
	    copy_metadata: boolean;
	    status: string;
	    phase: string;
	    runtime_version: string;
	    model_version: string;
	    output_basename: string;
	    total_frames: number;
	    committed_frames: number;
	    error_code: string;
	    error_summary: string;
	    output_video_id?: number;
	    relation_id?: number;
	    started_at?: string;
	    finished_at?: string;
	    created_at: string;
	    updated_at: string;
	    video_name: string;
	
	    static createFrom(source: any = {}) {
	        return new EnhancementTaskView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.profile = source["profile"];
	        this.scale = source["scale"];
	        this.copy_metadata = source["copy_metadata"];
	        this.status = source["status"];
	        this.phase = source["phase"];
	        this.runtime_version = source["runtime_version"];
	        this.model_version = source["model_version"];
	        this.output_basename = source["output_basename"];
	        this.total_frames = source["total_frames"];
	        this.committed_frames = source["committed_frames"];
	        this.error_code = source["error_code"];
	        this.error_summary = source["error_summary"];
	        this.output_video_id = source["output_video_id"];
	        this.relation_id = source["relation_id"];
	        this.started_at = source["started_at"];
	        this.finished_at = source["finished_at"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.video_name = source["video_name"];
	    }
	}
	export class EnhancementVideoPreflight {
	    output_basename_general: string;
	    output_basename_anime: string;
	    required_bytes: number;
	    free_bytes: number;
	
	    static createFrom(source: any = {}) {
	        return new EnhancementVideoPreflight(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.output_basename_general = source["output_basename_general"];
	        this.output_basename_anime = source["output_basename_anime"];
	        this.required_bytes = source["required_bytes"];
	        this.free_bytes = source["free_bytes"];
	    }
	}
	

	export class ExperienceMutation {
	    changed: boolean;
	
	    static createFrom(source: any = {}) {
	        return new ExperienceMutation(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.changed = source["changed"];
	    }
	}
	export class ExperienceMutationResult {
	    status: string;
	    data?: ExperienceMutation;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ExperienceMutationResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ExperienceMutation);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ExplorationCard {
	    entry_id: number;
	    kind: string;
	    media_id: number;
	    title: string;
	    thumbnail_url: string;
	    aspect_ratio?: number;
	    duration_ms?: number;
	    unavailable_reason: string;
	
	    static createFrom(source: any = {}) {
	        return new ExplorationCard(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.entry_id = source["entry_id"];
	        this.kind = source["kind"];
	        this.media_id = source["media_id"];
	        this.title = source["title"];
	        this.thumbnail_url = source["thumbnail_url"];
	        this.aspect_ratio = source["aspect_ratio"];
	        this.duration_ms = source["duration_ms"];
	        this.unavailable_reason = source["unavailable_reason"];
	    }
	}
	export class ExplorationCards {
	    items: ExplorationCard[];
	
	    static createFrom(source: any = {}) {
	        return new ExplorationCards(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], ExplorationCard);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ExplorationCardsResult {
	    status: string;
	    data?: ExplorationCards;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ExplorationCardsResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ExplorationCards);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ExplorationItemsRequest {
	    database_epoch: string;
	    scope: string;
	    scene_id: string;
	    entry_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new ExplorationItemsRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.database_epoch = source["database_epoch"];
	        this.scope = source["scope"];
	        this.scene_id = source["scene_id"];
	        this.entry_ids = source["entry_ids"];
	    }
	}
	export class ExplorationReceipt {
	    request_id: string;
	    revision: number;
	    scene_id: string;
	
	    static createFrom(source: any = {}) {
	        return new ExplorationReceipt(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.request_id = source["request_id"];
	        this.revision = source["revision"];
	        this.scene_id = source["scene_id"];
	    }
	}
	export class ExplorationView {
	    mode: string;
	    scale: number;
	    x: number;
	    y: number;
	    selected_id: number;
	    gallery_id: number;
	    gallery_entry_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new ExplorationView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.mode = source["mode"];
	        this.scale = source["scale"];
	        this.x = source["x"];
	        this.y = source["y"];
	        this.selected_id = source["selected_id"];
	        this.gallery_id = source["gallery_id"];
	        this.gallery_entry_ids = source["gallery_entry_ids"];
	    }
	}
	export class ExplorationRequest {
	    database_epoch: string;
	    scope: string;
	    scene_id: string;
	    round_id: string;
	    expected_revision: number;
	    request_id: string;
	    action: string;
	    entry_ids?: number[];
	    view?: ExplorationView;
	    entry_id?: number;
	    source_version?: string;
	
	    static createFrom(source: any = {}) {
	        return new ExplorationRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.database_epoch = source["database_epoch"];
	        this.scope = source["scope"];
	        this.scene_id = source["scene_id"];
	        this.round_id = source["round_id"];
	        this.expected_revision = source["expected_revision"];
	        this.request_id = source["request_id"];
	        this.action = source["action"];
	        this.entry_ids = source["entry_ids"];
	        this.view = this.convertValues(source["view"], ExplorationView);
	        this.entry_id = source["entry_id"];
	        this.source_version = source["source_version"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ExplorationSample {
	    start_ms: number;
	    end_ms: number;
	    source_version: string;
	
	    static createFrom(source: any = {}) {
	        return new ExplorationSample(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.source_version = source["source_version"];
	    }
	}
	export class ExplorationSceneEntry {
	    entry_id: number;
	    slot: number;
	    kind: string;
	    media_id: number;
	    presented: boolean;
	    samples: ExplorationSample[];
	
	    static createFrom(source: any = {}) {
	        return new ExplorationSceneEntry(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.entry_id = source["entry_id"];
	        this.slot = source["slot"];
	        this.kind = source["kind"];
	        this.media_id = source["media_id"];
	        this.presented = source["presented"];
	        this.samples = this.convertValues(source["samples"], ExplorationSample);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ExplorationSnapshot {
	    database_epoch: string;
	    scope: string;
	    scene_id: string;
	    round_id: string;
	    revision: number;
	    view_state: ExplorationView;
	    status: string;
	    available_count: number;
	    presented_count: number;
	    remaining_count: number;
	    entries: ExplorationSceneEntry[];
	    last_receipt: ExplorationReceipt;
	
	    static createFrom(source: any = {}) {
	        return new ExplorationSnapshot(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.database_epoch = source["database_epoch"];
	        this.scope = source["scope"];
	        this.scene_id = source["scene_id"];
	        this.round_id = source["round_id"];
	        this.revision = source["revision"];
	        this.view_state = this.convertValues(source["view_state"], ExplorationView);
	        this.status = source["status"];
	        this.available_count = source["available_count"];
	        this.presented_count = source["presented_count"];
	        this.remaining_count = source["remaining_count"];
	        this.entries = this.convertValues(source["entries"], ExplorationSceneEntry);
	        this.last_receipt = this.convertValues(source["last_receipt"], ExplorationReceipt);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ExplorationResult {
	    status: string;
	    data?: ExplorationSnapshot;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ExplorationResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ExplorationSnapshot);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	
	
	export class ExternalSubtitleDetails {
	    path: string;
	    language: string;
	    segment_count: number;
	    last_segment_index: number;
	
	    static createFrom(source: any = {}) {
	        return new ExternalSubtitleDetails(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.language = source["language"];
	        this.segment_count = source["segment_count"];
	        this.last_segment_index = source["last_segment_index"];
	    }
	}
	export class ExtractableSubtitleTrack {
	    index: number;
	    language: string;
	    title: string;
	    codec: string;
	    supported: boolean;
	    reason: string;
	
	    static createFrom(source: any = {}) {
	        return new ExtractableSubtitleTrack(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.index = source["index"];
	        this.language = source["language"];
	        this.title = source["title"];
	        this.codec = source["codec"];
	        this.supported = source["supported"];
	        this.reason = source["reason"];
	    }
	}
	export class ExtractableSubtitleTracks {
	    source_version: string;
	    tracks: ExtractableSubtitleTrack[];
	
	    static createFrom(source: any = {}) {
	        return new ExtractableSubtitleTracks(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.source_version = source["source_version"];
	        this.tracks = this.convertValues(source["tracks"], ExtractableSubtitleTrack);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class FaceAnalysisFailure {
	    media_kind: string;
	    media_id: number;
	    name: string;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new FaceAnalysisFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.media_kind = source["media_kind"];
	        this.media_id = source["media_id"];
	        this.name = source["name"];
	        this.error = source["error"];
	    }
	}
	export class TaskGateState {
	    waiting_idle: boolean;
	    reason: string;
	
	    static createFrom(source: any = {}) {
	        return new TaskGateState(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.waiting_idle = source["waiting_idle"];
	        this.reason = source["reason"];
	    }
	}
	export class FaceAnalysisStatus {
	    migration_pending: number;
	    migrating: boolean;
	    migration_total: number;
	    migration_processed: number;
	    running: boolean;
	    preparing: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    interrupted: boolean;
	    scope: string;
	    total: number;
	    processed: number;
	    succeeded: number;
	    failed: number;
	    faces_detected: number;
	    clusters_created: number;
	    current_media: string;
	    started_at?: string;
	    updated_at?: string;
	    failures: FaceAnalysisFailure[];
	    last_error: string;
	    gate: TaskGateState;
	
	    static createFrom(source: any = {}) {
	        return new FaceAnalysisStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.migration_pending = source["migration_pending"];
	        this.migrating = source["migrating"];
	        this.migration_total = source["migration_total"];
	        this.migration_processed = source["migration_processed"];
	        this.running = source["running"];
	        this.preparing = source["preparing"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.interrupted = source["interrupted"];
	        this.scope = source["scope"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.failed = source["failed"];
	        this.faces_detected = source["faces_detected"];
	        this.clusters_created = source["clusters_created"];
	        this.current_media = source["current_media"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.failures = this.convertValues(source["failures"], FaceAnalysisFailure);
	        this.last_error = source["last_error"];
	        this.gate = this.convertValues(source["gate"], TaskGateState);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class FaceClusterCandidateView {
	    person_id: number;
	    display_name: string;
	    similarity: number;
	
	    static createFrom(source: any = {}) {
	        return new FaceClusterCandidateView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.person_id = source["person_id"];
	        this.display_name = source["display_name"];
	        this.similarity = source["similarity"];
	    }
	}
	export class FaceClusterCursorKey {
	    count: number;
	    id: number;
	
	    static createFrom(source: any = {}) {
	        return new FaceClusterCursorKey(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.count = source["count"];
	        this.id = source["id"];
	    }
	}
	export class FaceClusterFilter {
	    status: string;
	    media_kind: string;
	
	    static createFrom(source: any = {}) {
	        return new FaceClusterFilter(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.media_kind = source["media_kind"];
	    }
	}
	export class FaceClusterMediaView {
	    media_kind: string;
	    media_id: number;
	    name: string;
	
	    static createFrom(source: any = {}) {
	        return new FaceClusterMediaView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.media_kind = source["media_kind"];
	        this.media_id = source["media_id"];
	        this.name = source["name"];
	    }
	}
	export class FaceClusterObservationView {
	    observation_id: number;
	    media_kind: string;
	    media_id: number;
	    name: string;
	    path: string;
	    size: number;
	    frame_ms: number;
	    bbox: string;
	    unavailable: string;
	
	    static createFrom(source: any = {}) {
	        return new FaceClusterObservationView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.observation_id = source["observation_id"];
	        this.media_kind = source["media_kind"];
	        this.media_id = source["media_id"];
	        this.name = source["name"];
	        this.path = source["path"];
	        this.size = source["size"];
	        this.frame_ms = source["frame_ms"];
	        this.bbox = source["bbox"];
	        this.unavailable = source["unavailable"];
	    }
	}
	export class FaceClusterObservationPage {
	    observations: FaceClusterObservationView[];
	    next_id: number;
	
	    static createFrom(source: any = {}) {
	        return new FaceClusterObservationPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.observations = this.convertValues(source["observations"], FaceClusterObservationView);
	        this.next_id = source["next_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class FaceClusterView {
	    id: number;
	    status: string;
	    observation_count: number;
	    video_count: number;
	    image_count: number;
	    representative_observation_id: number;
	    person_id: number;
	    person_name: string;
	    candidates: FaceClusterCandidateView[];
	    append_pending_count: number;
	    append_pending_media: FaceClusterMediaView[];
	
	    static createFrom(source: any = {}) {
	        return new FaceClusterView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.status = source["status"];
	        this.observation_count = source["observation_count"];
	        this.video_count = source["video_count"];
	        this.image_count = source["image_count"];
	        this.representative_observation_id = source["representative_observation_id"];
	        this.person_id = source["person_id"];
	        this.person_name = source["person_name"];
	        this.candidates = this.convertValues(source["candidates"], FaceClusterCandidateView);
	        this.append_pending_count = source["append_pending_count"];
	        this.append_pending_media = this.convertValues(source["append_pending_media"], FaceClusterMediaView);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class FaceClusterPage {
	    clusters: FaceClusterView[];
	    next: FaceClusterCursorKey;
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new FaceClusterPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.clusters = this.convertValues(source["clusters"], FaceClusterView);
	        this.next = this.convertValues(source["next"], FaceClusterCursorKey);
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class FaceDataUsage {
	    observation_count: number;
	    cluster_count: number;
	    candidate_count: number;
	    crop_file_count: number;
	    crop_bytes: number;
	
	    static createFrom(source: any = {}) {
	        return new FaceDataUsage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.observation_count = source["observation_count"];
	        this.cluster_count = source["cluster_count"];
	        this.candidate_count = source["candidate_count"];
	        this.crop_file_count = source["crop_file_count"];
	        this.crop_bytes = source["crop_bytes"];
	    }
	}
	export class FaceRuntimeStatus {
	    state: string;
	    reason: string;
	    identity: string;
	    runtime_dir: string;
	    preparing: boolean;
	
	    static createFrom(source: any = {}) {
	        return new FaceRuntimeStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.state = source["state"];
	        this.reason = source["reason"];
	        this.identity = source["identity"];
	        this.runtime_dir = source["runtime_dir"];
	        this.preparing = source["preparing"];
	    }
	}
	export class FaceUnlinkMediaView {
	    media_kind: string;
	    media_id: number;
	    name: string;
	    has_relation: boolean;
	    source: string;
	    covered_by_other: boolean;
	
	    static createFrom(source: any = {}) {
	        return new FaceUnlinkMediaView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.media_kind = source["media_kind"];
	        this.media_id = source["media_id"];
	        this.name = source["name"];
	        this.has_relation = source["has_relation"];
	        this.source = source["source"];
	        this.covered_by_other = source["covered_by_other"];
	    }
	}
	
	
	
	export class FileMigrationResult {
	    video_id: number;
	    source: string;
	    destination: string;
	    warning?: string;
	
	    static createFrom(source: any = {}) {
	        return new FileMigrationResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.source = source["source"];
	        this.destination = source["destination"];
	        this.warning = source["warning"];
	    }
	}
	
	export class FolderMigrationResult {
	    source: string;
	    destination: string;
	    videos_updated: number;
	    directories_updated: number;
	    trash_entries_updated: number;
	    scan_exclusions_updated: number;
	    warning?: string;
	
	    static createFrom(source: any = {}) {
	        return new FolderMigrationResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.source = source["source"];
	        this.destination = source["destination"];
	        this.videos_updated = source["videos_updated"];
	        this.directories_updated = source["directories_updated"];
	        this.trash_entries_updated = source["trash_entries_updated"];
	        this.scan_exclusions_updated = source["scan_exclusions_updated"];
	        this.warning = source["warning"];
	    }
	}
	export class HiddenImage {
	    id: number;
	    name: string;
	    path: string;
	    directory: string;
	    reason: string;
	    deleted_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new HiddenImage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.path = source["path"];
	        this.directory = source["directory"];
	        this.reason = source["reason"];
	        this.deleted_at = source["deleted_at"];
	    }
	}
	export class HiddenImagePage {
	    items: HiddenImage[];
	    next_cursor: number;
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new HiddenImagePage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], HiddenImage);
	        this.next_cursor = source["next_cursor"];
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class HistoryQuery {
	    keyword: string;
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new HistoryQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.keyword = source["keyword"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class IINASyncStatus {
	    enabled: boolean;
	    watching_dir: string;
	    last_sync_at?: string;
	    last_error: string;
	
	    static createFrom(source: any = {}) {
	        return new IINASyncStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.enabled = source["enabled"];
	        this.watching_dir = source["watching_dir"];
	        this.last_sync_at = source["last_sync_at"];
	        this.last_error = source["last_error"];
	    }
	}
	export class IdleWaitingTask {
	    task_key: string;
	    reason: string;
	    since: string;
	
	    static createFrom(source: any = {}) {
	        return new IdleWaitingTask(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.task_key = source["task_key"];
	        this.reason = source["reason"];
	        this.since = source["since"];
	    }
	}
	export class IdleSchedulerStatus {
	    enabled: boolean;
	    threshold_minutes: number;
	    require_ac_power: boolean;
	    window_start: string;
	    window_end: string;
	    idle_seconds: number;
	    on_ac_power: boolean;
	    probed: boolean;
	    probe_error: string;
	    settings_error: string;
	    supports_probe: boolean;
	    waiting: IdleWaitingTask[];
	    bypass_tasks: string[];
	
	    static createFrom(source: any = {}) {
	        return new IdleSchedulerStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.enabled = source["enabled"];
	        this.threshold_minutes = source["threshold_minutes"];
	        this.require_ac_power = source["require_ac_power"];
	        this.window_start = source["window_start"];
	        this.window_end = source["window_end"];
	        this.idle_seconds = source["idle_seconds"];
	        this.on_ac_power = source["on_ac_power"];
	        this.probed = source["probed"];
	        this.probe_error = source["probe_error"];
	        this.settings_error = source["settings_error"];
	        this.supports_probe = source["supports_probe"];
	        this.waiting = this.convertValues(source["waiting"], IdleWaitingTask);
	        this.bypass_tasks = source["bypass_tasks"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class IgnoredFaceClusterView {
	    cluster: FaceClusterView;
	    ignored_at?: string;
	    absorbed_since_ignored: number;
	
	    static createFrom(source: any = {}) {
	        return new IgnoredFaceClusterView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.cluster = this.convertValues(source["cluster"], FaceClusterView);
	        this.ignored_at = source["ignored_at"];
	        this.absorbed_since_ignored = source["absorbed_since_ignored"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class IgnoredFaceClusterPage {
	    clusters: IgnoredFaceClusterView[];
	    next_cursor: number;
	
	    static createFrom(source: any = {}) {
	        return new IgnoredFaceClusterPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.clusters = this.convertValues(source["clusters"], IgnoredFaceClusterView);
	        this.next_cursor = source["next_cursor"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class ImageAITaggingReviewItem {
	    id: number;
	    image_id: number;
	    image?: models.Image;
	    image_deleted: boolean;
	    suggested_name: string;
	    normalized_name: string;
	    matched_tag_id?: number;
	    matched_tag?: models.Tag;
	    confidence: string;
	    reasoning: string;
	    source_summary: string;
	    status: string;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new ImageAITaggingReviewItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.image_id = source["image_id"];
	        this.image = this.convertValues(source["image"], models.Image);
	        this.image_deleted = source["image_deleted"];
	        this.suggested_name = source["suggested_name"];
	        this.normalized_name = source["normalized_name"];
	        this.matched_tag_id = source["matched_tag_id"];
	        this.matched_tag = this.convertValues(source["matched_tag"], models.Tag);
	        this.confidence = source["confidence"];
	        this.reasoning = source["reasoning"];
	        this.source_summary = source["source_summary"];
	        this.status = source["status"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageAITagCandidatePage {
	    items: ImageAITaggingReviewItem[];
	    next_id: number;
	
	    static createFrom(source: any = {}) {
	        return new ImageAITagCandidatePage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], ImageAITaggingReviewItem);
	        this.next_id = source["next_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageAITaggingFailure {
	    image_id: number;
	    name: string;
	    code: string;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new ImageAITaggingFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_id = source["image_id"];
	        this.name = source["name"];
	        this.code = source["code"];
	        this.error = source["error"];
	    }
	}
	
	export class ImageAITaggingStatus {
	    running: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    total: number;
	    processed: number;
	    succeeded: number;
	    failed: number;
	    skipped: number;
	    candidates: number;
	    current_image_id: number;
	    started_at?: string;
	    updated_at?: string;
	    failures: ImageAITaggingFailure[];
	    gate: TaskGateState;
	
	    static createFrom(source: any = {}) {
	        return new ImageAITaggingStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.failed = source["failed"];
	        this.skipped = source["skipped"];
	        this.candidates = source["candidates"];
	        this.current_image_id = source["current_image_id"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.failures = this.convertValues(source["failures"], ImageAITaggingFailure);
	        this.gate = this.convertValues(source["gate"], TaskGateState);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageAITaggingSummary {
	    config_available: boolean;
	    pending: number;
	    pending_images: number;
	
	    static createFrom(source: any = {}) {
	        return new ImageAITaggingSummary(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.config_available = source["config_available"];
	        this.pending = source["pending"];
	        this.pending_images = source["pending_images"];
	    }
	}
	export class ImageAnniversaryCursor {
	    signature: string;
	    taken_at: string;
	    id: number;
	
	    static createFrom(source: any = {}) {
	        return new ImageAnniversaryCursor(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.signature = source["signature"];
	        this.taken_at = source["taken_at"];
	        this.id = source["id"];
	    }
	}
	export class ImageAnniversaryPage {
	    items: models.Image[];
	    total: number;
	    next_cursor?: ImageAnniversaryCursor;
	
	    static createFrom(source: any = {}) {
	        return new ImageAnniversaryPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], models.Image);
	        this.total = source["total"];
	        this.next_cursor = this.convertValues(source["next_cursor"], ImageAnniversaryCursor);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageAnniversaryRequest {
	    date: string;
	    person_ids: number[];
	    cursor?: ImageAnniversaryCursor;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new ImageAnniversaryRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.date = source["date"];
	        this.person_ids = source["person_ids"];
	        this.cursor = this.convertValues(source["cursor"], ImageAnniversaryCursor);
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageCleanupCoverage {
	    perceptual_hash: CleanupCoverageCount;
	
	    static createFrom(source: any = {}) {
	        return new ImageCleanupCoverage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.perceptual_hash = this.convertValues(source["perceptual_hash"], CleanupCoverageCount);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageCleanupCuration {
	    favorite: boolean;
	    rating: boolean;
	    people: boolean;
	    tags: boolean;
	
	    static createFrom(source: any = {}) {
	        return new ImageCleanupCuration(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.favorite = source["favorite"];
	        this.rating = source["rating"];
	        this.people = source["people"];
	        this.tags = source["tags"];
	    }
	}
	export class ImageCleanupMember {
	    deleted_by: string;
	    id: number;
	    name: string;
	    path: string;
	    directory: string;
	    size: number;
	    width: number;
	    height: number;
	    format: string;
	    is_stale: boolean;
	    is_favorite: boolean;
	    favorited_at?: string;
	    is_liked: boolean;
	    personal_rating?: number;
	    perceptual_hash: string;
	    hash_source_size: number;
	    hash_source_mod_time_ns: number;
	    view_count: number;
	    last_viewed_at?: string;
	    taken_at?: string;
	    camera_make: string;
	    camera_model: string;
	    lens_model: string;
	    iso: number;
	    f_number: number;
	    exposure_time: string;
	    focal_length: number;
	    exif_orientation: number;
	    gps_latitude?: number;
	    gps_longitude?: number;
	    exif_parsed_at?: string;
	    tags: models.Tag[];
	    created_at: string;
	    updated_at: string;
	    file_size: number;
	    mod_time_ns: number;
	    curation: ImageCleanupCuration;
	
	    static createFrom(source: any = {}) {
	        return new ImageCleanupMember(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.deleted_by = source["deleted_by"];
	        this.id = source["id"];
	        this.name = source["name"];
	        this.path = source["path"];
	        this.directory = source["directory"];
	        this.size = source["size"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.format = source["format"];
	        this.is_stale = source["is_stale"];
	        this.is_favorite = source["is_favorite"];
	        this.favorited_at = source["favorited_at"];
	        this.is_liked = source["is_liked"];
	        this.personal_rating = source["personal_rating"];
	        this.perceptual_hash = source["perceptual_hash"];
	        this.hash_source_size = source["hash_source_size"];
	        this.hash_source_mod_time_ns = source["hash_source_mod_time_ns"];
	        this.view_count = source["view_count"];
	        this.last_viewed_at = source["last_viewed_at"];
	        this.taken_at = source["taken_at"];
	        this.camera_make = source["camera_make"];
	        this.camera_model = source["camera_model"];
	        this.lens_model = source["lens_model"];
	        this.iso = source["iso"];
	        this.f_number = source["f_number"];
	        this.exposure_time = source["exposure_time"];
	        this.focal_length = source["focal_length"];
	        this.exif_orientation = source["exif_orientation"];
	        this.gps_latitude = source["gps_latitude"];
	        this.gps_longitude = source["gps_longitude"];
	        this.exif_parsed_at = source["exif_parsed_at"];
	        this.tags = this.convertValues(source["tags"], models.Tag);
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.file_size = source["file_size"];
	        this.mod_time_ns = source["mod_time_ns"];
	        this.curation = this.convertValues(source["curation"], ImageCleanupCuration);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageCleanupDuplicateGroup {
	    original: ImageCleanupMember;
	    candidates: ImageCleanupMember[];
	    reason: string;
	    max_hamming_distance: number;
	
	    static createFrom(source: any = {}) {
	        return new ImageCleanupDuplicateGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.original = this.convertValues(source["original"], ImageCleanupMember);
	        this.candidates = this.convertValues(source["candidates"], ImageCleanupMember);
	        this.reason = source["reason"];
	        this.max_hamming_distance = source["max_hamming_distance"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageCleanupAnalysis {
	    duplicate_groups: ImageCleanupDuplicateGroup[];
	    near_duplicate_groups: ImageCleanupDuplicateGroup[];
	    stale_hash_count: number;
	    skipped_unavailable: number;
	    skipped_verification: number;
	    coverage: ImageCleanupCoverage;
	
	    static createFrom(source: any = {}) {
	        return new ImageCleanupAnalysis(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.duplicate_groups = this.convertValues(source["duplicate_groups"], ImageCleanupDuplicateGroup);
	        this.near_duplicate_groups = this.convertValues(source["near_duplicate_groups"], ImageCleanupDuplicateGroup);
	        this.stale_hash_count = source["stale_hash_count"];
	        this.skipped_unavailable = source["skipped_unavailable"];
	        this.skipped_verification = source["skipped_verification"];
	        this.coverage = this.convertValues(source["coverage"], ImageCleanupCoverage);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	
	
	export class ImageCleanupProgress {
	    stage: string;
	    message: string;
	    current: number;
	    total: number;
	    path: string;
	
	    static createFrom(source: any = {}) {
	        return new ImageCleanupProgress(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.stage = source["stage"];
	        this.message = source["message"];
	        this.current = source["current"];
	        this.total = source["total"];
	        this.path = source["path"];
	    }
	}
	export class ImageCleanupStatus {
	    running: boolean;
	    completed: boolean;
	    cancelled: boolean;
	    error: string;
	    progress: ImageCleanupProgress;
	    stale: boolean;
	    analysis?: ImageCleanupAnalysis;
	    started_at?: string;
	    updated_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new ImageCleanupStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.completed = source["completed"];
	        this.cancelled = source["cancelled"];
	        this.error = source["error"];
	        this.progress = this.convertValues(source["progress"], ImageCleanupProgress);
	        this.stale = source["stale"];
	        this.analysis = this.convertValues(source["analysis"], ImageCleanupAnalysis);
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageCursor {
	    sort_mode: string;
	    created_at?: string;
	    name?: string;
	    taken_at?: string;
	    size: number;
	    rating?: number;
	    rating_is_null: boolean;
	    id: number;
	
	    static createFrom(source: any = {}) {
	        return new ImageCursor(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.sort_mode = source["sort_mode"];
	        this.created_at = source["created_at"];
	        this.name = source["name"];
	        this.taken_at = source["taken_at"];
	        this.size = source["size"];
	        this.rating = source["rating"];
	        this.rating_is_null = source["rating_is_null"];
	        this.id = source["id"];
	    }
	}
	export class PersonListItem {
	    person: models.Person;
	    avatar_url: string;
	    active_video_count: number;
	    active_image_count: number;
	    cursor_name: string;
	
	    static createFrom(source: any = {}) {
	        return new PersonListItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.person = this.convertValues(source["person"], models.Person);
	        this.avatar_url = source["avatar_url"];
	        this.active_video_count = source["active_video_count"];
	        this.active_image_count = source["active_image_count"];
	        this.cursor_name = source["cursor_name"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageDetail {
	    image: models.Image;
	    people: PersonListItem[];
	
	    static createFrom(source: any = {}) {
	        return new ImageDetail(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image = this.convertValues(source["image"], models.Image);
	        this.people = this.convertValues(source["people"], PersonListItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageFilter {
	    image_id?: number;
	    keyword: string;
	    directory: string;
	    tag_ids: number[];
	    person_ids: number[];
	    favorite_only: boolean;
	    min_rating?: number;
	    max_rating?: number;
	    min_size: number;
	    max_size: number;
	    taken_after?: string;
	    taken_before?: string;
	    sort_mode: string;
	    ai_tag_state: string;
	    missing: string;

	    static createFrom(source: any = {}) {
	        return new ImageFilter(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_id = source["image_id"];
	        this.keyword = source["keyword"];
	        this.directory = source["directory"];
	        this.tag_ids = source["tag_ids"];
	        this.person_ids = source["person_ids"];
	        this.favorite_only = source["favorite_only"];
	        this.min_rating = source["min_rating"];
	        this.max_rating = source["max_rating"];
	        this.min_size = source["min_size"];
	        this.max_size = source["max_size"];
	        this.taken_after = source["taken_after"];
	        this.taken_before = source["taken_before"];
	        this.sort_mode = source["sort_mode"];
	        this.ai_tag_state = source["ai_tag_state"];
	        this.missing = source["missing"];
	    }
	}
	export class ImageFolderCover {
	    id: number;
	    name: string;
	    format: string;

	    static createFrom(source: any = {}) {
	        return new ImageFolderCover(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.format = source["format"];
	    }
	}
	export class ImageFolderGroup {
	    directory: string;
	    name: string;
	    count: number;
	    total_size: number;
	    covers: ImageFolderCover[];

	    static createFrom(source: any = {}) {
	        return new ImageFolderGroup(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = source["directory"];
	        this.name = source["name"];
	        this.count = source["count"];
	        this.total_size = source["total_size"];
	        this.covers = this.convertValues(source["covers"], ImageFolderCover);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageJXLDirOption {
	    directory: string;
	    name: string;
	    count: number;
	    total_bytes: number;

	    static createFrom(source: any = {}) {
	        return new ImageJXLDirOption(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = source["directory"];
	        this.name = source["name"];
	        this.count = source["count"];
	        this.total_bytes = source["total_bytes"];
	    }
	}
	export class ImageJXLItemFailure {
	    image_id: number;
	    name: string;
	    code: string;
	    reason: string;

	    static createFrom(source: any = {}) {
	        return new ImageJXLItemFailure(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_id = source["image_id"];
	        this.name = source["name"];
	        this.code = source["code"];
	        this.reason = source["reason"];
	    }
	}
	export class ImageJXLPreviewRequest {
	    directory: string;
	    min_size_mb: number;
	    image_ids: number[];
	    include_subdirs: boolean;

	    static createFrom(source: any = {}) {
	        return new ImageJXLPreviewRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = source["directory"];
	        this.min_size_mb = source["min_size_mb"];
	        this.image_ids = source["image_ids"];
	        this.include_subdirs = source["include_subdirs"];
	    }
	}
	export class ImageJXLPreviewResult {
	    tool_available: boolean;
	    tool_error?: string;
	    candidate_count: number;
	    total_bytes: number;
	    estimated_savings_min_bytes: number;
	    estimated_savings_max_bytes: number;
	    directories: ImageJXLDirOption[];
	    sample_names: string[];

	    static createFrom(source: any = {}) {
	        return new ImageJXLPreviewResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.tool_available = source["tool_available"];
	        this.tool_error = source["tool_error"];
	        this.candidate_count = source["candidate_count"];
	        this.total_bytes = source["total_bytes"];
	        this.estimated_savings_min_bytes = source["estimated_savings_min_bytes"];
	        this.estimated_savings_max_bytes = source["estimated_savings_max_bytes"];
	        this.directories = this.convertValues(source["directories"], ImageJXLDirOption);
	        this.sample_names = source["sample_names"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageJXLRestoreResult {
	    image_id: number;
	    name: string;
	    path: string;
	    size: number;
	    replaced: boolean;
	
	    static createFrom(source: any = {}) {
	        return new ImageJXLRestoreResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_id = source["image_id"];
	        this.name = source["name"];
	        this.path = source["path"];
	        this.size = source["size"];
	        this.replaced = source["replaced"];
	    }
	}
	export class ImageJXLSingleResult {
	    image_id: number;
	    name: string;
	    bytes_before: number;
	    bytes_after: number;
	    bytes_saved: number;
	    skipped: boolean;
	    error_code: string;
	
	    static createFrom(source: any = {}) {
	        return new ImageJXLSingleResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_id = source["image_id"];
	        this.name = source["name"];
	        this.bytes_before = source["bytes_before"];
	        this.bytes_after = source["bytes_after"];
	        this.bytes_saved = source["bytes_saved"];
	        this.skipped = source["skipped"];
	        this.error_code = source["error_code"];
	    }
	}
	export class ImageJXLStartRequest {
	    directory: string;
	    min_size_mb: number;
	    image_ids: number[];
	    include_subdirs: boolean;
	    allow_permanent_delete_when_trash_unavailable: boolean;
	    effort: number;
	    repair_corrupt_jpeg?: boolean;
	
	    static createFrom(source: any = {}) {
	        return new ImageJXLStartRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = source["directory"];
	        this.min_size_mb = source["min_size_mb"];
	        this.image_ids = source["image_ids"];
	        this.include_subdirs = source["include_subdirs"];
	        this.allow_permanent_delete_when_trash_unavailable = source["allow_permanent_delete_when_trash_unavailable"];
	        this.effort = source["effort"];
	        this.repair_corrupt_jpeg = source["repair_corrupt_jpeg"];
	    }
	}
	export class ImageJXLStatus {
	    running: boolean;
	    preparing: boolean;
	    finished: boolean;
	    cancelled: boolean;
	    tool_available: boolean;
	    tool_error?: string;
	    total: number;
	    processed: number;
	    succeeded: number;
	    skipped: number;
	    failed: number;
	    trash_unsupported_count: number;
	    bytes_before: number;
	    bytes_after: number;
	    bytes_saved: number;
	    current_name: string;
	    started_at?: string;
	    finished_at?: string;
	    failures: ImageJXLItemFailure[];

	    static createFrom(source: any = {}) {
	        return new ImageJXLStatus(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.preparing = source["preparing"];
	        this.finished = source["finished"];
	        this.cancelled = source["cancelled"];
	        this.tool_available = source["tool_available"];
	        this.tool_error = source["tool_error"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.trash_unsupported_count = source["trash_unsupported_count"];
	        this.bytes_before = source["bytes_before"];
	        this.bytes_after = source["bytes_after"];
	        this.bytes_saved = source["bytes_saved"];
	        this.current_name = source["current_name"];
	        this.started_at = source["started_at"];
	        this.finished_at = source["finished_at"];
	        this.failures = this.convertValues(source["failures"], ImageJXLItemFailure);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImagePage {
	    images: models.Image[];
	    next_cursor?: ImageCursor;
	
	    static createFrom(source: any = {}) {
	        return new ImagePage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.images = this.convertValues(source["images"], models.Image);
	        this.next_cursor = this.convertValues(source["next_cursor"], ImageCursor);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImagePageRequest {
	    filter: ImageFilter;
	    cursor?: ImageCursor;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new ImagePageRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.filter = this.convertValues(source["filter"], ImageFilter);
	        this.cursor = this.convertValues(source["cursor"], ImageCursor);
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImagePerceptualHashBackfillFailure {
	    image_id: number;
	    name: string;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new ImagePerceptualHashBackfillFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_id = source["image_id"];
	        this.name = source["name"];
	        this.error = source["error"];
	    }
	}
	export class ImagePerceptualHashBackfillStatus {
	    running: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    total: number;
	    processed: number;
	    succeeded: number;
	    skipped: number;
	    failed: number;
	    current_image_id: number;
	    started_at?: string;
	    updated_at?: string;
	    failures: ImagePerceptualHashBackfillFailure[];
	    gate: TaskGateState;
	
	    static createFrom(source: any = {}) {
	        return new ImagePerceptualHashBackfillStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.current_image_id = source["current_image_id"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.failures = this.convertValues(source["failures"], ImagePerceptualHashBackfillFailure);
	        this.gate = this.convertValues(source["gate"], TaskGateState);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageScanError {
	    operation: string;
	    directory?: string;
	    path?: string;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new ImageScanError(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.operation = source["operation"];
	        this.directory = source["directory"];
	        this.path = source["path"];
	        this.error = source["error"];
	    }
	}
	export class ImageScanResult {
	    added: number;
	    restored: number;
	    relocated: number;
	    removed: number;
	    skipped: number;
	    errors: ImageScanError[];
	
	    static createFrom(source: any = {}) {
	        return new ImageScanResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.added = source["added"];
	        this.restored = source["restored"];
	        this.relocated = source["relocated"];
	        this.removed = source["removed"];
	        this.skipped = source["skipped"];
	        this.errors = this.convertValues(source["errors"], ImageScanError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ImageStatsBucket {
	    label: string;
	    total_size: number;
	
	    static createFrom(source: any = {}) {
	        return new ImageStatsBucket(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.label = source["label"];
	        this.total_size = source["total_size"];
	    }
	}
	export class ImageStatsSummary {
	    image_count: number;
	    total_size: number;
	    favorite_count: number;
	
	    static createFrom(source: any = {}) {
	        return new ImageStatsSummary(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_count = source["image_count"];
	        this.total_size = source["total_size"];
	        this.favorite_count = source["favorite_count"];
	    }
	}
	export class ImageStats {
	    generated_at: string;
	    summary: ImageStatsSummary;
	    storage_by_directory: ImageStatsBucket[];
	    storage_by_format: ImageStatsBucket[];
	
	    static createFrom(source: any = {}) {
	        return new ImageStats(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.generated_at = source["generated_at"];
	        this.summary = this.convertValues(source["summary"], ImageStatsSummary);
	        this.storage_by_directory = this.convertValues(source["storage_by_directory"], ImageStatsBucket);
	        this.storage_by_format = this.convertValues(source["storage_by_format"], ImageStatsBucket);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class ImageTimelineBucket {
	    year: number;
	    month: number;
	    count: number;
	
	    static createFrom(source: any = {}) {
	        return new ImageTimelineBucket(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.year = source["year"];
	        this.month = source["month"];
	        this.count = source["count"];
	    }
	}
	export class ImageViewResult {
	    image_id: number;
	    recorded: boolean;
	    view_count: number;
	    last_viewed_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new ImageViewResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_id = source["image_id"];
	        this.recorded = source["recorded"];
	        this.view_count = source["view_count"];
	        this.last_viewed_at = source["last_viewed_at"];
	    }
	}
	export class InlineQueueEvent {
	    token: string;
	    video_id: number;
	    source_version: string;
	    seq: number;
	    view_cycle: number;
	    kind: string;
	    position: number;
	    duration: number;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new InlineQueueEvent(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.token = source["token"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.seq = source["seq"];
	        this.view_cycle = source["view_cycle"];
	        this.kind = source["kind"];
	        this.position = source["position"];
	        this.duration = source["duration"];
	        this.message = source["message"];
	    }
	}
	export class LibraryCounts {
	    video_count: number;
	    image_count: number;
	
	    static createFrom(source: any = {}) {
	        return new LibraryCounts(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_count = source["video_count"];
	        this.image_count = source["image_count"];
	    }
	}
	
	export class LibraryMatchQuery {
	    title: string;
	    year: number;
	
	    static createFrom(source: any = {}) {
	        return new LibraryMatchQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.title = source["title"];
	        this.year = source["year"];
	    }
	}
	export class LibraryQueryRequestState {
	    request_id: string;
	    status: string;
	
	    static createFrom(source: any = {}) {
	        return new LibraryQueryRequestState(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.request_id = source["request_id"];
	        this.status = source["status"];
	    }
	}
	export class LibraryQueryCancelResult {
	    status: string;
	    data?: LibraryQueryRequestState;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new LibraryQueryCancelResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], LibraryQueryRequestState);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LibraryQueryCandidate {
	    id: number;
	    label: string;
	    disambiguation: string;
	
	    static createFrom(source: any = {}) {
	        return new LibraryQueryCandidate(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.label = source["label"];
	        this.disambiguation = source["disambiguation"];
	    }
	}
	export class LibraryQueryCondition {
	    condition_id: string;
	    kind: string;
	    operator: string;
	    value: string;
	    source_text: string;
	    label: string;
	    entity_id: number;
	    requires_relation_acceptance: boolean;
	
	    static createFrom(source: any = {}) {
	        return new LibraryQueryCondition(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.condition_id = source["condition_id"];
	        this.kind = source["kind"];
	        this.operator = source["operator"];
	        this.value = source["value"];
	        this.source_text = source["source_text"];
	        this.label = source["label"];
	        this.entity_id = source["entity_id"];
	        this.requires_relation_acceptance = source["requires_relation_acceptance"];
	    }
	}
	export class LibraryVideoCursor {
	    sort_mode: string;
	    score: number;
	    size: number;
	    rating?: number;
	    rating_is_null: boolean;
	    created_at?: string;
	    year?: number;
	    year_is_null: boolean;
	    title_key?: string;
	    filename?: string;
	    id: number;
	
	    static createFrom(source: any = {}) {
	        return new LibraryVideoCursor(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.sort_mode = source["sort_mode"];
	        this.score = source["score"];
	        this.size = source["size"];
	        this.rating = source["rating"];
	        this.rating_is_null = source["rating_is_null"];
	        this.created_at = source["created_at"];
	        this.year = source["year"];
	        this.year_is_null = source["year_is_null"];
	        this.title_key = source["title_key"];
	        this.filename = source["filename"];
	        this.id = source["id"];
	    }
	}
	export class LibraryQueryCursor {
	    signature: string;
	    position?: LibraryVideoCursor;
	
	    static createFrom(source: any = {}) {
	        return new LibraryQueryCursor(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.signature = source["signature"];
	        this.position = this.convertValues(source["position"], LibraryVideoCursor);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LibraryQueryIssue {
	    id: string;
	    source_text: string;
	    reason: string;
	    candidates: LibraryQueryCandidate[];
	
	    static createFrom(source: any = {}) {
	        return new LibraryQueryIssue(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.source_text = source["source_text"];
	        this.reason = source["reason"];
	        this.candidates = this.convertValues(source["candidates"], LibraryQueryCandidate);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LibraryQueryDraft {
	    draft_id: string;
	    expires_at: string;
	    conditions: LibraryQueryCondition[];
	    unresolved: LibraryQueryIssue[];
	    unsupported: LibraryQueryIssue[];
	    notices: string[];
	    status: string;
	
	    static createFrom(source: any = {}) {
	        return new LibraryQueryDraft(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.draft_id = source["draft_id"];
	        this.expires_at = source["expires_at"];
	        this.conditions = this.convertValues(source["conditions"], LibraryQueryCondition);
	        this.unresolved = this.convertValues(source["unresolved"], LibraryQueryIssue);
	        this.unsupported = this.convertValues(source["unsupported"], LibraryQueryIssue);
	        this.notices = source["notices"];
	        this.status = source["status"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LibraryQueryDraftResult {
	    status: string;
	    data?: LibraryQueryDraft;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new LibraryQueryDraftResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], LibraryQueryDraft);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class LibraryQueryResolution {
	    condition_id: string;
	    entity_id: number;
	    accept_person_relation: boolean;
	
	    static createFrom(source: any = {}) {
	        return new LibraryQueryResolution(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.condition_id = source["condition_id"];
	        this.entity_id = source["entity_id"];
	        this.accept_person_relation = source["accept_person_relation"];
	    }
	}
	export class SkipBreakdown {
	    bt_pending: number;
	    existing: number;
	    blocked_user_delete: number;
	    recently_modified: number;
	    temp_file: number;
	    not_video: number;
	    read_error: number;
	    legacy_trash: number;
	
	    static createFrom(source: any = {}) {
	        return new SkipBreakdown(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.bt_pending = source["bt_pending"];
	        this.existing = source["existing"];
	        this.blocked_user_delete = source["blocked_user_delete"];
	        this.recently_modified = source["recently_modified"];
	        this.temp_file = source["temp_file"];
	        this.not_video = source["not_video"];
	        this.read_error = source["read_error"];
	        this.legacy_trash = source["legacy_trash"];
	    }
	}
	export class LibraryReconcileSummary {
	    scanned: number;
	    added: number;
	    relocated: number;
	    stale: number;
	    restored: number;
	    metadata_refreshed: number;
	    skipped: number;
	    skip_breakdown: SkipBreakdown;
	    error_count: number;
	    stale_video_ids?: number[];
	
	    static createFrom(source: any = {}) {
	        return new LibraryReconcileSummary(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.scanned = source["scanned"];
	        this.added = source["added"];
	        this.relocated = source["relocated"];
	        this.stale = source["stale"];
	        this.restored = source["restored"];
	        this.metadata_refreshed = source["metadata_refreshed"];
	        this.skipped = source["skipped"];
	        this.skip_breakdown = this.convertValues(source["skip_breakdown"], SkipBreakdown);
	        this.error_count = source["error_count"];
	        this.stale_video_ids = source["stale_video_ids"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LibraryStatsRatingBucket {
	    rating: number;
	    count: number;
	
	    static createFrom(source: any = {}) {
	        return new LibraryStatsRatingBucket(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.rating = source["rating"];
	        this.count = source["count"];
	    }
	}
	export class LibraryStatsWatchDay {
	    date: string;
	    count: number;
	    by_source: Record<string, number>;
	
	    static createFrom(source: any = {}) {
	        return new LibraryStatsWatchDay(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.date = source["date"];
	        this.count = source["count"];
	        this.by_source = source["by_source"];
	    }
	}
	export class LibraryStatsBucket {
	    label: string;
	    count: number;
	    bytes: number;
	
	    static createFrom(source: any = {}) {
	        return new LibraryStatsBucket(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.label = source["label"];
	        this.count = source["count"];
	        this.bytes = source["bytes"];
	    }
	}
	export class LibraryStatsSummary {
	    viewed_count: number;
	    viewed_percent: number;
	    video_count: number;
	    total_duration: number;
	    total_size: number;
	    watched_count: number;
	    watched_percent: number;
	    recent_added_count: number;
	
	    static createFrom(source: any = {}) {
	        return new LibraryStatsSummary(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.viewed_count = source["viewed_count"];
	        this.viewed_percent = source["viewed_percent"];
	        this.video_count = source["video_count"];
	        this.total_duration = source["total_duration"];
	        this.total_size = source["total_size"];
	        this.watched_count = source["watched_count"];
	        this.watched_percent = source["watched_percent"];
	        this.recent_added_count = source["recent_added_count"];
	    }
	}
	export class LibraryStats {
	    generated_at: string;
	    summary: LibraryStatsSummary;
	    storage_by_tag: LibraryStatsBucket[];
	    storage_by_directory: LibraryStatsBucket[];
	    storage_by_resolution: LibraryStatsBucket[];
	    watch_heatmap: LibraryStatsWatchDay[];
	    rating_distribution: LibraryStatsRatingBucket[];
	    top_ai_tags: LibraryStatsBucket[];
	    total_play_events: number;
	    plays_by_source: Record<string, number>;
	
	    static createFrom(source: any = {}) {
	        return new LibraryStats(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.generated_at = source["generated_at"];
	        this.summary = this.convertValues(source["summary"], LibraryStatsSummary);
	        this.storage_by_tag = this.convertValues(source["storage_by_tag"], LibraryStatsBucket);
	        this.storage_by_directory = this.convertValues(source["storage_by_directory"], LibraryStatsBucket);
	        this.storage_by_resolution = this.convertValues(source["storage_by_resolution"], LibraryStatsBucket);
	        this.watch_heatmap = this.convertValues(source["watch_heatmap"], LibraryStatsWatchDay);
	        this.rating_distribution = this.convertValues(source["rating_distribution"], LibraryStatsRatingBucket);
	        this.top_ai_tags = this.convertValues(source["top_ai_tags"], LibraryStatsBucket);
	        this.total_play_events = source["total_play_events"];
	        this.plays_by_source = source["plays_by_source"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	
	
	export class LibrarySubtitleHit {
	    video_id: number;
	    segment: subtitleparser.Segment;
	
	    static createFrom(source: any = {}) {
	        return new LibrarySubtitleHit(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.segment = this.convertValues(source["segment"], subtitleparser.Segment);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class VersionGroupMember {
	    video_id: number;
	    label: string;
	    position: number;
	    display_title: string;
	    name: string;
	    resolution: string;
	    width: number;
	    height: number;
	    size: number;
	    duration: number;
	    is_watched: boolean;
	    watch_position_seconds: number;
	    personal_rating?: number;
	    is_stale: boolean;
	
	    static createFrom(source: any = {}) {
	        return new VersionGroupMember(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.label = source["label"];
	        this.position = source["position"];
	        this.display_title = source["display_title"];
	        this.name = source["name"];
	        this.resolution = source["resolution"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.size = source["size"];
	        this.duration = source["duration"];
	        this.is_watched = source["is_watched"];
	        this.watch_position_seconds = source["watch_position_seconds"];
	        this.personal_rating = source["personal_rating"];
	        this.is_stale = source["is_stale"];
	    }
	}
	export class VersionGroupSummary {
	    group_id: number;
	    title: string;
	    revision: number;
	    member_count: number;
	    watched_count: number;
	    rated_count: number;
	    min_rating?: number;
	    max_rating?: number;
	    members: VersionGroupMember[];
	
	    static createFrom(source: any = {}) {
	        return new VersionGroupSummary(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.group_id = source["group_id"];
	        this.title = source["title"];
	        this.revision = source["revision"];
	        this.member_count = source["member_count"];
	        this.watched_count = source["watched_count"];
	        this.rated_count = source["rated_count"];
	        this.min_rating = source["min_rating"];
	        this.max_rating = source["max_rating"];
	        this.members = this.convertValues(source["members"], VersionGroupMember);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LibraryVideoPage {
	    videos: models.Video[];
	    next_cursor?: LibraryVideoCursor;
	    automatic_override_kinds: Record<number, Array<string>>;
	    version_groups: Record<number, VersionGroupSummary>;
	
	    static createFrom(source: any = {}) {
	        return new LibraryVideoPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.videos = this.convertValues(source["videos"], models.Video);
	        this.next_cursor = this.convertValues(source["next_cursor"], LibraryVideoCursor);
	        this.automatic_override_kinds = source["automatic_override_kinds"];
	        this.version_groups = this.convertValues(source["version_groups"], VersionGroupSummary, true);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LibraryVideoPageRequest {
	    filter: LibraryFilter;
	    cursor?: LibraryVideoCursor;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new LibraryVideoPageRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.cursor = this.convertValues(source["cursor"], LibraryVideoCursor);
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LibraryWatchRootStatus {
	    directory_id: number;
	    state: string;
	    reason_code: string;
	    message: string;
	    watch_count: number;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new LibraryWatchRootStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory_id = source["directory_id"];
	        this.state = source["state"];
	        this.reason_code = source["reason_code"];
	        this.message = source["message"];
	        this.watch_count = source["watch_count"];
	        this.updated_at = source["updated_at"];
	    }
	}
	export class LibraryWatcherStatus {
	    running: boolean;
	    roots: LibraryWatchRootStatus[];
	
	    static createFrom(source: any = {}) {
	        return new LibraryWatcherStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.roots = this.convertValues(source["roots"], LibraryWatchRootStatus);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataResolution {
	    normalized_name: string;
	    mode: string;
	    entity_id: number;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataResolution(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.normalized_name = source["normalized_name"];
	        this.mode = source["mode"];
	        this.entity_id = source["entity_id"];
	    }
	}
	export class LocalMetadataApplyRequest {
	    video_id: number;
	    manifest_sha256: string;
	    current_sha256: string;
	    selected_fields: string[];
	    overwrite_fields: string[];
	    people_resolutions: LocalMetadataResolution[];
	    collection_resolutions: LocalMetadataResolution[];
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataApplyRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.manifest_sha256 = source["manifest_sha256"];
	        this.current_sha256 = source["current_sha256"];
	        this.selected_fields = source["selected_fields"];
	        this.overwrite_fields = source["overwrite_fields"];
	        this.people_resolutions = this.convertValues(source["people_resolutions"], LocalMetadataResolution);
	        this.collection_resolutions = this.convertValues(source["collection_resolutions"], LocalMetadataResolution);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataApplyResult {
	    video_id: number;
	    manifest_sha256: string;
	    applied_fields: string[];
	    status: string;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataApplyResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.manifest_sha256 = source["manifest_sha256"];
	        this.applied_fields = source["applied_fields"];
	        this.status = source["status"];
	    }
	}
	export class LocalMetadataArtworkDiff {
	    field: string;
	    has_current: boolean;
	    source_name: string;
	    change_type: string;
	    default_selected: boolean;
	    requires_overwrite: boolean;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataArtworkDiff(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.field = source["field"];
	        this.has_current = source["has_current"];
	        this.source_name = source["source_name"];
	        this.change_type = source["change_type"];
	        this.default_selected = source["default_selected"];
	        this.requires_overwrite = source["requires_overwrite"];
	    }
	}
	export class LocalMetadataFailure {
	    video_id: number;
	    error_code: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.error_code = source["error_code"];
	        this.message = source["message"];
	    }
	}
	export class LocalMetadataBackfillStatus {
	    running: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    total: number;
	    processed: number;
	    succeeded: number;
	    skipped: number;
	    failed: number;
	    current_video_id: number;
	    started_at?: string;
	    updated_at?: string;
	    failures: LocalMetadataFailure[];
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataBackfillStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.current_video_id = source["current_video_id"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.failures = this.convertValues(source["failures"], LocalMetadataFailure);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataBatchApplyRequest {
	    requests: LocalMetadataApplyRequest[];
	    batch_resolutions: Record<string, LocalMetadataResolution>;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataBatchApplyRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.requests = this.convertValues(source["requests"], LocalMetadataApplyRequest);
	        this.batch_resolutions = this.convertValues(source["batch_resolutions"], LocalMetadataResolution, true);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataEntity {
	    id: number;
	    name: string;
	    normalized_name: string;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataEntity(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.normalized_name = source["normalized_name"];
	    }
	}
	export class LocalMetadataBatchPersonDecision {
	    source_name: string;
	    normalized_name: string;
	    matches: LocalMetadataEntity[];
	    default_mode: string;
	    default_entity_id: number;
	    video_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataBatchPersonDecision(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.source_name = source["source_name"];
	        this.normalized_name = source["normalized_name"];
	        this.matches = this.convertValues(source["matches"], LocalMetadataEntity);
	        this.default_mode = source["default_mode"];
	        this.default_entity_id = source["default_entity_id"];
	        this.video_ids = source["video_ids"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataEntityCandidate {
	    source_name: string;
	    normalized_name: string;
	    matches: LocalMetadataEntity[];
	    default_mode: string;
	    default_entity_id: number;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataEntityCandidate(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.source_name = source["source_name"];
	        this.normalized_name = source["normalized_name"];
	        this.matches = this.convertValues(source["matches"], LocalMetadataEntity);
	        this.default_mode = source["default_mode"];
	        this.default_entity_id = source["default_entity_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataRelationDiff {
	    field: string;
	    current: LocalMetadataEntity[];
	    source: LocalMetadataEntityCandidate[];
	    change_type: string;
	    default_selected: boolean;
	    requires_overwrite: boolean;
	    added: string[];
	    removed: string[];
	    kept: string[];
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataRelationDiff(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.field = source["field"];
	        this.current = this.convertValues(source["current"], LocalMetadataEntity);
	        this.source = this.convertValues(source["source"], LocalMetadataEntityCandidate);
	        this.change_type = source["change_type"];
	        this.default_selected = source["default_selected"];
	        this.requires_overwrite = source["requires_overwrite"];
	        this.added = source["added"];
	        this.removed = source["removed"];
	        this.kept = source["kept"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataScalarDiff {
	    field: string;
	    current_value: string;
	    source_value: string;
	    change_type: string;
	    default_selected: boolean;
	    requires_overwrite: boolean;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataScalarDiff(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.field = source["field"];
	        this.current_value = source["current_value"];
	        this.source_value = source["source_value"];
	        this.change_type = source["change_type"];
	        this.default_selected = source["default_selected"];
	        this.requires_overwrite = source["requires_overwrite"];
	    }
	}
	export class LocalMetadataDiff {
	    video_id: number;
	    video_name: string;
	    video_path: string;
	    manifest_sha256: string;
	    current_sha256: string;
	    status: string;
	    title: LocalMetadataScalarDiff;
	    original_title: LocalMetadataScalarDiff;
	    description: LocalMetadataScalarDiff;
	    year: LocalMetadataScalarDiff;
	    people: LocalMetadataRelationDiff;
	    collection: LocalMetadataRelationDiff;
	    poster: LocalMetadataArtworkDiff;
	    fanart: LocalMetadataArtworkDiff;
	    warnings: string[];
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataDiff(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.video_name = source["video_name"];
	        this.video_path = source["video_path"];
	        this.manifest_sha256 = source["manifest_sha256"];
	        this.current_sha256 = source["current_sha256"];
	        this.status = source["status"];
	        this.title = this.convertValues(source["title"], LocalMetadataScalarDiff);
	        this.original_title = this.convertValues(source["original_title"], LocalMetadataScalarDiff);
	        this.description = this.convertValues(source["description"], LocalMetadataScalarDiff);
	        this.year = this.convertValues(source["year"], LocalMetadataScalarDiff);
	        this.people = this.convertValues(source["people"], LocalMetadataRelationDiff);
	        this.collection = this.convertValues(source["collection"], LocalMetadataRelationDiff);
	        this.poster = this.convertValues(source["poster"], LocalMetadataArtworkDiff);
	        this.fanart = this.convertValues(source["fanart"], LocalMetadataArtworkDiff);
	        this.warnings = source["warnings"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataBatchPreview {
	    requested: number;
	    diffs: LocalMetadataDiff[];
	    failures: LocalMetadataFailure[];
	    people_decisions: LocalMetadataBatchPersonDecision[];
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataBatchPreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.requested = source["requested"];
	        this.diffs = this.convertValues(source["diffs"], LocalMetadataDiff);
	        this.failures = this.convertValues(source["failures"], LocalMetadataFailure);
	        this.people_decisions = this.convertValues(source["people_decisions"], LocalMetadataBatchPersonDecision);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataBatchResult {
	    requested: number;
	    succeeded: number;
	    failed: number;
	    results: LocalMetadataApplyResult[];
	    failures: LocalMetadataFailure[];
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataBatchResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.requested = source["requested"];
	        this.succeeded = source["succeeded"];
	        this.failed = source["failed"];
	        this.results = this.convertValues(source["results"], LocalMetadataApplyResult);
	        this.failures = this.convertValues(source["failures"], LocalMetadataFailure);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	
	export class LocalMetadataExportRequest {
	    filter: LibraryFilter;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataExportRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LocalMetadataExportStatus {
	    running: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    total: number;
	    processed: number;
	    succeeded: number;
	    failed: number;
	    current_video_id: number;
	    started_at?: string;
	    updated_at?: string;
	    failures: LocalMetadataFailure[];
	    failures_truncated: number;
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataExportStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.failed = source["failed"];
	        this.current_video_id = source["current_video_id"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.failures = this.convertValues(source["failures"], LocalMetadataFailure);
	        this.failures_truncated = source["failures_truncated"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class LocalMetadataNFOExportResult {
	    nfo_path: string;
	    created: boolean;
	    size: number;
	    warnings: string[];
	
	    static createFrom(source: any = {}) {
	        return new LocalMetadataNFOExportResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.nfo_path = source["nfo_path"];
	        this.created = source["created"];
	        this.size = source["size"];
	        this.warnings = source["warnings"];
	    }
	}
	
	
	
	export class LostMediaItemOutcome {
	    id: number;
	    outcome: string;
	    reason: string;
	
	    static createFrom(source: any = {}) {
	        return new LostMediaItemOutcome(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.outcome = source["outcome"];
	        this.reason = source["reason"];
	    }
	}
	export class LostMediaBatchResult {
	    done: number;
	    skipped: number;
	    failed: number;
	    cancelled: boolean;
	    items: LostMediaItemOutcome[];
	
	    static createFrom(source: any = {}) {
	        return new LostMediaBatchResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.done = source["done"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.cancelled = source["cancelled"];
	        this.items = this.convertValues(source["items"], LostMediaItemOutcome);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LostMediaItem {
	    id: number;
	    name: string;
	    path: string;
	    directory: string;
	    size: number;
	    source: string;
	    reason: string;
	    purgeable: boolean;
	
	    static createFrom(source: any = {}) {
	        return new LostMediaItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.path = source["path"];
	        this.directory = source["directory"];
	        this.size = source["size"];
	        this.source = source["source"];
	        this.reason = source["reason"];
	        this.purgeable = source["purgeable"];
	    }
	}
	export class LostMediaDirectoryGroup {
	    directory: string;
	    count: number;
	    size: number;
	    purgeable: number;
	    reasons: Record<string, number>;
	    samples: LostMediaItem[];
	
	    static createFrom(source: any = {}) {
	        return new LostMediaDirectoryGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = source["directory"];
	        this.count = source["count"];
	        this.size = source["size"];
	        this.purgeable = source["purgeable"];
	        this.reasons = source["reasons"];
	        this.samples = this.convertValues(source["samples"], LostMediaItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class LostMediaItemPage {
	    items: LostMediaItem[];
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new LostMediaItemPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], LostMediaItem);
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LostMediaItemQuery {
	    kind: string;
	    directory: string;
	    after_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new LostMediaItemQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.directory = source["directory"];
	        this.after_id = source["after_id"];
	        this.limit = source["limit"];
	    }
	}
	export class LostMediaRootGroup {
	    root: string;
	    label: string;
	    state: string;
	    count: number;
	    size: number;
	    purgeable: number;
	    reasons: Record<string, number>;
	    directories: LostMediaDirectoryGroup[];
	
	    static createFrom(source: any = {}) {
	        return new LostMediaRootGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.root = source["root"];
	        this.label = source["label"];
	        this.state = source["state"];
	        this.count = source["count"];
	        this.size = source["size"];
	        this.purgeable = source["purgeable"];
	        this.reasons = source["reasons"];
	        this.directories = this.convertValues(source["directories"], LostMediaDirectoryGroup);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LostMediaReport {
	    kind: string;
	    total: number;
	    total_size: number;
	    purgeable: number;
	    reasons: Record<string, number>;
	    roots: LostMediaRootGroup[];
	
	    static createFrom(source: any = {}) {
	        return new LostMediaReport(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.total = source["total"];
	        this.total_size = source["total_size"];
	        this.purgeable = source["purgeable"];
	        this.reasons = source["reasons"];
	        this.roots = this.convertValues(source["roots"], LostMediaRootGroup);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class LostPurgePreview {
	    kind: string;
	    ids: number[];
	    count: number;
	    size: number;
	    not_purgeable: number;
	    skipped: Record<string, number>;
	    play_events: number;
	    image_view_events: number;
	    tag_links: number;
	    person_links: number;
	    collection_links: number;
	    version_groups_dissolved: number;
	    version_groups_shrunk: number;
	    bookmarks: number;
	    diary_entries: number;
	    derived_bytes: number;
	
	    static createFrom(source: any = {}) {
	        return new LostPurgePreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.ids = source["ids"];
	        this.count = source["count"];
	        this.size = source["size"];
	        this.not_purgeable = source["not_purgeable"];
	        this.skipped = source["skipped"];
	        this.play_events = source["play_events"];
	        this.image_view_events = source["image_view_events"];
	        this.tag_links = source["tag_links"];
	        this.person_links = source["person_links"];
	        this.collection_links = source["collection_links"];
	        this.version_groups_dissolved = source["version_groups_dissolved"];
	        this.version_groups_shrunk = source["version_groups_shrunk"];
	        this.bookmarks = source["bookmarks"];
	        this.diary_entries = source["diary_entries"];
	        this.derived_bytes = source["derived_bytes"];
	    }
	}
	export class LostPurgeRequest {
	    kind: string;
	    ids: number[];
	    confirm: string;
	
	    static createFrom(source: any = {}) {
	        return new LostPurgeRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.ids = source["ids"];
	        this.confirm = source["confirm"];
	    }
	}
	export class LostRelinkPair {
	    id: number;
	    new_path: string;
	
	    static createFrom(source: any = {}) {
	        return new LostRelinkPair(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.new_path = source["new_path"];
	    }
	}
	export class LostRelinkApplyRequest {
	    kind: string;
	    pairs: LostRelinkPair[];
	
	    static createFrom(source: any = {}) {
	        return new LostRelinkApplyRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.pairs = this.convertValues(source["pairs"], LostRelinkPair);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LostRelinkCandidate {
	    id: number;
	    name: string;
	    old_path: string;
	    size: number;
	    new_path: string;
	    new_size: number;
	    match: string;
	    outside_roots: boolean;
	    occupied: boolean;
	    selectable: boolean;
	    selected: boolean;
	    candidates: string[];
	
	    static createFrom(source: any = {}) {
	        return new LostRelinkCandidate(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.old_path = source["old_path"];
	        this.size = source["size"];
	        this.new_path = source["new_path"];
	        this.new_size = source["new_size"];
	        this.match = source["match"];
	        this.outside_roots = source["outside_roots"];
	        this.occupied = source["occupied"];
	        this.selectable = source["selectable"];
	        this.selected = source["selected"];
	        this.candidates = source["candidates"];
	    }
	}
	export class LostRelinkMoveRequest {
	    kind: string;
	    old_directory: string;
	    new_directory: string;
	
	    static createFrom(source: any = {}) {
	        return new LostRelinkMoveRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.old_directory = source["old_directory"];
	        this.new_directory = source["new_directory"];
	    }
	}
	
	export class LostRelinkPreview {
	    kind: string;
	    items: LostRelinkCandidate[];
	    unmatched: number;
	
	    static createFrom(source: any = {}) {
	        return new LostRelinkPreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.items = this.convertValues(source["items"], LostRelinkCandidate);
	        this.unmatched = source["unmatched"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class LostRelinkSearchRequest {
	    kind: string;
	    directory: string;
	    item_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new LostRelinkSearchRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.directory = source["directory"];
	        this.item_ids = source["item_ids"];
	    }
	}
	export class MapTilePolicyRequest {
	    enabled: boolean;
	    confirmed: boolean;
	    generation: string;
	
	    static createFrom(source: any = {}) {
	        return new MapTilePolicyRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.enabled = source["enabled"];
	        this.confirmed = source["confirmed"];
	        this.generation = source["generation"];
	    }
	}
	export class MapTileStatus {
	    cache_error: string;
	    enabled: boolean;
	    provider: string;
	    generation: string;
	    cache_bytes: number;
	    budget_bytes: number;
	    cache_full: boolean;
	
	    static createFrom(source: any = {}) {
	        return new MapTileStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.cache_error = source["cache_error"];
	        this.enabled = source["enabled"];
	        this.provider = source["provider"];
	        this.generation = source["generation"];
	        this.cache_bytes = source["cache_bytes"];
	        this.budget_bytes = source["budget_bytes"];
	        this.cache_full = source["cache_full"];
	    }
	}
	export class MapTileStatusResult {
	    status: string;
	    data?: MapTileStatus;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new MapTileStatusResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], MapTileStatus);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class MediaMetadataMergeOptions {
	    skip_playback_state: boolean;
	    skip_subtitle: boolean;
	
	    static createFrom(source: any = {}) {
	        return new MediaMetadataMergeOptions(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.skip_playback_state = source["skip_playback_state"];
	        this.skip_subtitle = source["skip_subtitle"];
	    }
	}
	export class MediaMetadataMergeResult {
	    kind: string;
	    keeper_id: number;
	    source_ids: number[];
	    tags_added: number;
	    people_added: number;
	    collections_added: number;
	    favorite_changed: boolean;
	    liked_changed: boolean;
	    rating_changed: boolean;
	    progress_changed: boolean;
	    watched_changed: boolean;
	    subtitle_moved: boolean;
	    warnings: string[];
	
	    static createFrom(source: any = {}) {
	        return new MediaMetadataMergeResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.keeper_id = source["keeper_id"];
	        this.source_ids = source["source_ids"];
	        this.tags_added = source["tags_added"];
	        this.people_added = source["people_added"];
	        this.collections_added = source["collections_added"];
	        this.favorite_changed = source["favorite_changed"];
	        this.liked_changed = source["liked_changed"];
	        this.rating_changed = source["rating_changed"];
	        this.progress_changed = source["progress_changed"];
	        this.watched_changed = source["watched_changed"];
	        this.subtitle_moved = source["subtitle_moved"];
	        this.warnings = source["warnings"];
	    }
	}
	export class MediaProcessingRequest {
	    kind: string;
	    media_id: number;
	    operation: string;
	    parent_id: string;
	    png_base64: string;
	    profile: string;
	    x: number;
	    y: number;
	    width: number;
	    height: number;
	    start_seconds: number;
	    duration_seconds: number;
	
	    static createFrom(source: any = {}) {
	        return new MediaProcessingRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.media_id = source["media_id"];
	        this.operation = source["operation"];
	        this.parent_id = source["parent_id"];
	        this.png_base64 = source["png_base64"];
	        this.profile = source["profile"];
	        this.x = source["x"];
	        this.y = source["y"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.start_seconds = source["start_seconds"];
	        this.duration_seconds = source["duration_seconds"];
	    }
	}
	export class MediaProcessingView {
	    id: string;
	    state: string;
	    error: string;
	    name: string;
	    width: number;
	    height: number;
	    source_bytes: number;
	    output_bytes: number;
	    source_url: string;
	    result_url: string;
	    comparison_url: string;
	    format: string;
	
	    static createFrom(source: any = {}) {
	        return new MediaProcessingView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.state = source["state"];
	        this.error = source["error"];
	        this.name = source["name"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.source_bytes = source["source_bytes"];
	        this.output_bytes = source["output_bytes"];
	        this.source_url = source["source_url"];
	        this.result_url = source["result_url"];
	        this.comparison_url = source["comparison_url"];
	        this.format = source["format"];
	    }
	}
	export class MergePeopleResult {
	    target: PersonListItem;
	    merged_count: number;
	    video_links_moved: number;
	    image_links_moved: number;
	    warnings: string[];
	
	    static createFrom(source: any = {}) {
	        return new MergePeopleResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.target = this.convertValues(source["target"], PersonListItem);
	        this.merged_count = source["merged_count"];
	        this.video_links_moved = source["video_links_moved"];
	        this.image_links_moved = source["image_links_moved"];
	        this.warnings = source["warnings"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class MergeTagsResult {
	    target_tag_id: number;
	    merged_tag_count: number;
	    video_links_moved: number;
	    image_links_moved: number;
	
	    static createFrom(source: any = {}) {
	        return new MergeTagsResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.target_tag_id = source["target_tag_id"];
	        this.merged_tag_count = source["merged_tag_count"];
	        this.video_links_moved = source["video_links_moved"];
	        this.image_links_moved = source["image_links_moved"];
	    }
	}
	export class MetadataBatchOpCount {
	    field: string;
	    action: string;
	    value?: number;
	    ids: number[];
	    names: string[];
	    changes: number;
	
	    static createFrom(source: any = {}) {
	        return new MetadataBatchOpCount(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.field = source["field"];
	        this.action = source["action"];
	        this.value = source["value"];
	        this.ids = source["ids"];
	        this.names = source["names"];
	        this.changes = source["changes"];
	    }
	}
	export class MetadataBatchEditSummary {
	    scope: string;
	    target_count: number;
	    changed_count: number;
	    ops: MetadataBatchOpCount[];
	    cancelled: boolean;
	
	    static createFrom(source: any = {}) {
	        return new MetadataBatchEditSummary(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.scope = source["scope"];
	        this.target_count = source["target_count"];
	        this.changed_count = source["changed_count"];
	        this.ops = this.convertValues(source["ops"], MetadataBatchOpCount);
	        this.cancelled = source["cancelled"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class MetadataBatchEditListItem {
	    id: number;
	    kind: string;
	    created_at: string;
	    undone_at?: string;
	    item_count: number;
	    summary: MetadataBatchEditSummary;
	    undoable: boolean;
	
	    static createFrom(source: any = {}) {
	        return new MetadataBatchEditListItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.kind = source["kind"];
	        this.created_at = source["created_at"];
	        this.undone_at = source["undone_at"];
	        this.item_count = source["item_count"];
	        this.summary = this.convertValues(source["summary"], MetadataBatchEditSummary);
	        this.undoable = source["undoable"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class MetadataBatchEditPreview {
	    kind: string;
	    target_count: number;
	    changed_count: number;
	    ops: MetadataBatchOpCount[];
	
	    static createFrom(source: any = {}) {
	        return new MetadataBatchEditPreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.target_count = source["target_count"];
	        this.changed_count = source["changed_count"];
	        this.ops = this.convertValues(source["ops"], MetadataBatchOpCount);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class MetadataBatchOp {
	    field: string;
	    action: string;
	    value?: number;
	    ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new MetadataBatchOp(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.field = source["field"];
	        this.action = source["action"];
	        this.value = source["value"];
	        this.ids = source["ids"];
	    }
	}
	export class MetadataBatchEditTarget {
	    ids: number[];
	    filter?: LibraryFilter;
	    image_filter?: ImageFilter;
	
	    static createFrom(source: any = {}) {
	        return new MetadataBatchEditTarget(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.ids = source["ids"];
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.image_filter = this.convertValues(source["image_filter"], ImageFilter);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class MetadataBatchEditRequest {
	    kind: string;
	    target: MetadataBatchEditTarget;
	    ops: MetadataBatchOp[];
	
	    static createFrom(source: any = {}) {
	        return new MetadataBatchEditRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.target = this.convertValues(source["target"], MetadataBatchEditTarget);
	        this.ops = this.convertValues(source["ops"], MetadataBatchOp);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class MetadataBatchEditResult {
	    batch_id: number;
	    kind: string;
	    target_count: number;
	    processed: number;
	    changed_count: number;
	    ops: MetadataBatchOpCount[];
	    cancelled: boolean;
	
	    static createFrom(source: any = {}) {
	        return new MetadataBatchEditResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.batch_id = source["batch_id"];
	        this.kind = source["kind"];
	        this.target_count = source["target_count"];
	        this.processed = source["processed"];
	        this.changed_count = source["changed_count"];
	        this.ops = this.convertValues(source["ops"], MetadataBatchOpCount);
	        this.cancelled = source["cancelled"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	
	
	export class MetadataBatchUndoResult {
	    batch_id: number;
	    restored: number;
	    changed_since: number;
	    cancelled: boolean;
	
	    static createFrom(source: any = {}) {
	        return new MetadataBatchUndoResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.batch_id = source["batch_id"];
	        this.restored = source["restored"];
	        this.changed_since = source["changed_since"];
	        this.cancelled = source["cancelled"];
	    }
	}
	export class MetadataCompletenessItem {
	    field: string;
	    missing: number;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new MetadataCompletenessItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.field = source["field"];
	        this.missing = source["missing"];
	        this.total = source["total"];
	    }
	}
	export class MetadataCompleteness {
	    video_total: number;
	    videos: MetadataCompletenessItem[];
	    video_pending: MetadataCompletenessItem[];
	    image_total: number;
	    image_exif_unparsed: number;
	    images: MetadataCompletenessItem[];
	
	    static createFrom(source: any = {}) {
	        return new MetadataCompleteness(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_total = source["video_total"];
	        this.videos = this.convertValues(source["videos"], MetadataCompletenessItem);
	        this.video_pending = this.convertValues(source["video_pending"], MetadataCompletenessItem);
	        this.image_total = source["image_total"];
	        this.image_exif_unparsed = source["image_exif_unparsed"];
	        this.images = this.convertValues(source["images"], MetadataCompletenessItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class MetadataCompletenessDirectory {
	    directory: string;
	    missing: number;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new MetadataCompletenessDirectory(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = source["directory"];
	        this.missing = source["missing"];
	        this.total = source["total"];
	    }
	}
	
	export class MoveTargetCheck {
	    in_scan_roots: boolean;
	
	    static createFrom(source: any = {}) {
	        return new MoveTargetCheck(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.in_scan_roots = source["in_scan_roots"];
	    }
	}
	export class MovieChartBackfill {
	    pending: number;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new MovieChartBackfill(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.pending = source["pending"];
	        this.total = source["total"];
	    }
	}
	export class MovieChartCacheState {
	    last_refreshed_at?: string;
	    last_failure: string;
	    refreshing: boolean;
	
	    static createFrom(source: any = {}) {
	        return new MovieChartCacheState(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.last_refreshed_at = source["last_refreshed_at"];
	        this.last_failure = source["last_failure"];
	        this.refreshing = source["refreshing"];
	    }
	}
	export class MovieChartItemView {
	    douban_id: string;
	    title: string;
	    original_title: string;
	    card_subtitle: string;
	    release_date: string;
	    release_scope: string;
	    rating: number;
	    rating_count: number;
	    has_poster: boolean;
	    mark: string;
	    detail_status: string;
	    detail_error: string;
	
	    static createFrom(source: any = {}) {
	        return new MovieChartItemView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.douban_id = source["douban_id"];
	        this.title = source["title"];
	        this.original_title = source["original_title"];
	        this.card_subtitle = source["card_subtitle"];
	        this.release_date = source["release_date"];
	        this.release_scope = source["release_scope"];
	        this.rating = source["rating"];
	        this.rating_count = source["rating_count"];
	        this.has_poster = source["has_poster"];
	        this.mark = source["mark"];
	        this.detail_status = source["detail_status"];
	        this.detail_error = source["detail_error"];
	    }
	}
	export class MovieChartMarkResult {
	    mark: string;
	    watchlist_created: boolean;
	    watchlist_conflict: boolean;
	
	    static createFrom(source: any = {}) {
	        return new MovieChartMarkResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.mark = source["mark"];
	        this.watchlist_created = source["watchlist_created"];
	        this.watchlist_conflict = source["watchlist_conflict"];
	    }
	}
	export class MovieChartPage {
	    year: number;
	    sort: string;
	    page: number;
	    page_size: number;
	    total: number;
	    items: MovieChartItemView[];
	    cache: MovieChartCacheState;
	    backfill: MovieChartBackfill;
	
	    static createFrom(source: any = {}) {
	        return new MovieChartPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.year = source["year"];
	        this.sort = source["sort"];
	        this.page = source["page"];
	        this.page_size = source["page_size"];
	        this.total = source["total"];
	        this.items = this.convertValues(source["items"], MovieChartItemView);
	        this.cache = this.convertValues(source["cache"], MovieChartCacheState);
	        this.backfill = this.convertValues(source["backfill"], MovieChartBackfill);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class NativeOwner {
	    owner_id: string;
	    owner_token: string;
	
	    static createFrom(source: any = {}) {
	        return new NativeOwner(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.owner_id = source["owner_id"];
	        this.owner_token = source["owner_token"];
	    }
	}
	export class NativeOwnerRequest {
	    window_epoch: number;
	    component_nonce: string;
	
	    static createFrom(source: any = {}) {
	        return new NativeOwnerRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.window_epoch = source["window_epoch"];
	        this.component_nonce = source["component_nonce"];
	    }
	}
	export class NativeOwnerRequestRef {
	    owner_id: string;
	    owner_token: string;
	
	    static createFrom(source: any = {}) {
	        return new NativeOwnerRequestRef(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.owner_id = source["owner_id"];
	        this.owner_token = source["owner_token"];
	    }
	}
	export class NativePlaybackCapability {
	    window_epoch: number;
	    window_ready: boolean;
	    available: boolean;
	    runtime_version: string;
	    platform: string;
	    reason_code: string;
	    reason_message: string;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackCapability(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.window_epoch = source["window_epoch"];
	        this.window_ready = source["window_ready"];
	        this.available = source["available"];
	        this.runtime_version = source["runtime_version"];
	        this.platform = source["platform"];
	        this.reason_code = source["reason_code"];
	        this.reason_message = source["reason_message"];
	    }
	}
	export class NativePlaybackCloseRequest {
	    owner_id: string;
	    owner_token: string;
	    session_id: string;
	    reason: string;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackCloseRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.owner_id = source["owner_id"];
	        this.owner_token = source["owner_token"];
	        this.session_id = source["session_id"];
	        this.reason = source["reason"];
	    }
	}
	export class NativePlaybackCommand {
	    owner_id: string;
	    owner_token: string;
	    session_id: string;
	    seq: number;
	    kind: string;
	    value?: any;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackCommand(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.owner_id = source["owner_id"];
	        this.owner_token = source["owner_token"];
	        this.session_id = source["session_id"];
	        this.seq = source["seq"];
	        this.kind = source["kind"];
	        this.value = source["value"];
	    }
	}
	export class NativePlaybackCommandResult {
	    accepted_seq: number;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackCommandResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.accepted_seq = source["accepted_seq"];
	    }
	}
	export class NativePlaybackOpenRequest {
	    request_id: string;
	    owner_id: string;
	    owner_token: string;
	    video_id: number;
	    source_version: string;
	    queue_token: string;
	    start_ms: number;
	    paused: boolean;
	    muted?: boolean;
	    volume?: number;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackOpenRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.request_id = source["request_id"];
	        this.owner_id = source["owner_id"];
	        this.owner_token = source["owner_token"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.queue_token = source["queue_token"];
	        this.start_ms = source["start_ms"];
	        this.paused = source["paused"];
	        this.muted = source["muted"];
	        this.volume = source["volume"];
	    }
	}
	export class NativePlaybackRef {
	    owner_id: string;
	    owner_token: string;
	    session_id: string;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackRef(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.owner_id = source["owner_id"];
	        this.owner_token = source["owner_token"];
	        this.session_id = source["session_id"];
	    }
	}
	export class NativePlaybackRevision {
	    applied_revision: number;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackRevision(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.applied_revision = source["applied_revision"];
	    }
	}
	export class NativePlaybackSource {
	    video_id: number;
	    source_version: string;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackSource(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	    }
	}
	export class NativePlaybackState {
	    session_id: string;
	    seq: number;
	    video_id: number;
	    source_version: string;
	    state: string;
	    position_ms: number;
	    duration_ms: number;
	    buffered_start_ms?: number;
	    buffered_end_ms?: number;
	    buffering?: boolean;
	    buffering_percent?: number;
	    video_width: number;
	    video_height: number;
	    paused: boolean;
	    muted: boolean;
	    volume: number;
	    rate: number;
	    seekable: boolean;
	    error_code?: string;
	    error_message?: string;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackState(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.session_id = source["session_id"];
	        this.seq = source["seq"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.state = source["state"];
	        this.position_ms = source["position_ms"];
	        this.duration_ms = source["duration_ms"];
	        this.buffered_start_ms = source["buffered_start_ms"];
	        this.buffered_end_ms = source["buffered_end_ms"];
	        this.buffering = source["buffering"];
	        this.buffering_percent = source["buffering_percent"];
	        this.video_width = source["video_width"];
	        this.video_height = source["video_height"];
	        this.paused = source["paused"];
	        this.muted = source["muted"];
	        this.volume = source["volume"];
	        this.rate = source["rate"];
	        this.seekable = source["seekable"];
	        this.error_code = source["error_code"];
	        this.error_message = source["error_message"];
	    }
	}
	export class NativePlaybackSubtitleResult {
	    applied_revision: number;
	    status: string;
	    subtitle_fingerprint: string;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackSubtitleResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.applied_revision = source["applied_revision"];
	        this.status = source["status"];
	        this.subtitle_fingerprint = source["subtitle_fingerprint"];
	    }
	}
	export class NativeSubtitlePreferences {
	    size: string;
	    background: string;
	    position: string;
	
	    static createFrom(source: any = {}) {
	        return new NativeSubtitlePreferences(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.size = source["size"];
	        this.background = source["background"];
	        this.position = source["position"];
	    }
	}
	export class NativePlaybackSubtitles {
	    owner_id: string;
	    owner_token: string;
	    session_id: string;
	    revision: number;
	    subtitle_fingerprint: string;
	    enabled: boolean;
	    offset_ms: number;
	    preferences: NativeSubtitlePreferences;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackSubtitles(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.owner_id = source["owner_id"];
	        this.owner_token = source["owner_token"];
	        this.session_id = source["session_id"];
	        this.revision = source["revision"];
	        this.subtitle_fingerprint = source["subtitle_fingerprint"];
	        this.enabled = source["enabled"];
	        this.offset_ms = source["offset_ms"];
	        this.preferences = this.convertValues(source["preferences"], NativeSubtitlePreferences);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class NativePlaybackViewport {
	    owner_id: string;
	    owner_token: string;
	    session_id: string;
	    revision: number;
	    x: number;
	    y: number;
	    width: number;
	    height: number;
	    visible: boolean;
	    occluded: boolean;
	
	    static createFrom(source: any = {}) {
	        return new NativePlaybackViewport(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.owner_id = source["owner_id"];
	        this.owner_token = source["owner_token"];
	        this.session_id = source["session_id"];
	        this.revision = source["revision"];
	        this.x = source["x"];
	        this.y = source["y"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.visible = source["visible"];
	        this.occluded = source["occluded"];
	    }
	}
	
	export class OrphanFileLocation {
	    key: string;
	    label: string;
	    files: number;
	    bytes: number;
	
	    static createFrom(source: any = {}) {
	        return new OrphanFileLocation(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.key = source["key"];
	        this.label = source["label"];
	        this.files = source["files"];
	        this.bytes = source["bytes"];
	    }
	}
	export class OrphanFileReport {
	    locations: OrphanFileLocation[];
	    total_files: number;
	    total_bytes: number;
	
	    static createFrom(source: any = {}) {
	        return new OrphanFileReport(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.locations = this.convertValues(source["locations"], OrphanFileLocation);
	        this.total_files = source["total_files"];
	        this.total_bytes = source["total_bytes"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class OrphanReclaimResult {
	    files: number;
	    bytes: number;
	    failed: number;
	    cancelled: boolean;
	
	    static createFrom(source: any = {}) {
	        return new OrphanReclaimResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.files = source["files"];
	        this.bytes = source["bytes"];
	        this.failed = source["failed"];
	        this.cancelled = source["cancelled"];
	    }
	}
	export class ParseLibraryQueryRequest {
	    request_id: string;
	    text: string;
	    mode: string;
	    provider_revision: string;
	
	    static createFrom(source: any = {}) {
	        return new ParseLibraryQueryRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.request_id = source["request_id"];
	        this.text = source["text"];
	        this.mode = source["mode"];
	        this.provider_revision = source["provider_revision"];
	    }
	}
	export class ParsedLibraryQueryPage {
	    filter: LibraryFilter;
	    page?: LibraryVideoPage;
	    next_cursor?: LibraryQueryCursor;
	
	    static createFrom(source: any = {}) {
	        return new ParsedLibraryQueryPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.page = this.convertValues(source["page"], LibraryVideoPage);
	        this.next_cursor = this.convertValues(source["next_cursor"], LibraryQueryCursor);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ParsedLibraryQueryResult {
	    status: string;
	    data?: ParsedLibraryQueryPage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ParsedLibraryQueryResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], ParsedLibraryQueryPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class PerceptualHashFailure {
	    video_id: number;
	    name: string;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new PerceptualHashFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.name = source["name"];
	        this.error = source["error"];
	    }
	}
	export class PerceptualHashStatus {
	    running: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    total: number;
	    processed: number;
	    succeeded: number;
	    skipped: number;
	    reused: number;
	    out_of_scope: number;
	    failed: number;
	    current_video_id: number;
	    started_at?: string;
	    updated_at?: string;
	    failures: PerceptualHashFailure[];
	    gate: TaskGateState;
	
	    static createFrom(source: any = {}) {
	        return new PerceptualHashStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.reused = source["reused"];
	        this.out_of_scope = source["out_of_scope"];
	        this.failed = source["failed"];
	        this.current_video_id = source["current_video_id"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.failures = this.convertValues(source["failures"], PerceptualHashFailure);
	        this.gate = this.convertValues(source["gate"], TaskGateState);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PersonDeletionImpact {
	    video_count: number;
	    image_count: number;
	    face_cluster_count: number;
	
	    static createFrom(source: any = {}) {
	        return new PersonDeletionImpact(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_count = source["video_count"];
	        this.image_count = source["image_count"];
	        this.face_cluster_count = source["face_cluster_count"];
	    }
	}
	export class PersonDetail {
	    person: PersonListItem;
	    videos: models.Video[];
	    next_video_id: number;
	    images: models.Image[];
	    next_image_id: number;
	
	    static createFrom(source: any = {}) {
	        return new PersonDetail(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.person = this.convertValues(source["person"], PersonListItem);
	        this.videos = this.convertValues(source["videos"], models.Video);
	        this.next_video_id = source["next_video_id"];
	        this.images = this.convertValues(source["images"], models.Image);
	        this.next_image_id = source["next_image_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PersonImagePage {
	    images: models.Image[];
	    next_image_id: number;
	
	    static createFrom(source: any = {}) {
	        return new PersonImagePage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.images = this.convertValues(source["images"], models.Image);
	        this.next_image_id = source["next_image_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class PhotoBounds {
	    west: number;
	    south: number;
	    east: number;
	    north: number;
	
	    static createFrom(source: any = {}) {
	        return new PhotoBounds(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.west = source["west"];
	        this.south = source["south"];
	        this.east = source["east"];
	        this.north = source["north"];
	    }
	}
	export class PhotoMapCluster {
	    key: string;
	    center_lat: number;
	    center_lon: number;
	    count: number;
	    sample_image_id: number;
	
	    static createFrom(source: any = {}) {
	        return new PhotoMapCluster(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.key = source["key"];
	        this.center_lat = source["center_lat"];
	        this.center_lon = source["center_lon"];
	        this.count = source["count"];
	        this.sample_image_id = source["sample_image_id"];
	    }
	}
	export class PhotoMapImage {
	    deleted_by: string;
	    id: number;
	    name: string;
	    path: string;
	    directory: string;
	    size: number;
	    width: number;
	    height: number;
	    format: string;
	    is_stale: boolean;
	    is_favorite: boolean;
	    favorited_at?: string;
	    is_liked: boolean;
	    personal_rating?: number;
	    perceptual_hash: string;
	    hash_source_size: number;
	    hash_source_mod_time_ns: number;
	    view_count: number;
	    last_viewed_at?: string;
	    taken_at?: string;
	    camera_make: string;
	    camera_model: string;
	    lens_model: string;
	    iso: number;
	    f_number: number;
	    exposure_time: string;
	    focal_length: number;
	    exif_orientation: number;
	    gps_latitude?: number;
	    gps_longitude?: number;
	    exif_parsed_at?: string;
	    tags: models.Tag[];
	    created_at: string;
	    updated_at: string;
	    taken_date: string;
	
	    static createFrom(source: any = {}) {
	        return new PhotoMapImage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.deleted_by = source["deleted_by"];
	        this.id = source["id"];
	        this.name = source["name"];
	        this.path = source["path"];
	        this.directory = source["directory"];
	        this.size = source["size"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.format = source["format"];
	        this.is_stale = source["is_stale"];
	        this.is_favorite = source["is_favorite"];
	        this.favorited_at = source["favorited_at"];
	        this.is_liked = source["is_liked"];
	        this.personal_rating = source["personal_rating"];
	        this.perceptual_hash = source["perceptual_hash"];
	        this.hash_source_size = source["hash_source_size"];
	        this.hash_source_mod_time_ns = source["hash_source_mod_time_ns"];
	        this.view_count = source["view_count"];
	        this.last_viewed_at = source["last_viewed_at"];
	        this.taken_at = source["taken_at"];
	        this.camera_make = source["camera_make"];
	        this.camera_model = source["camera_model"];
	        this.lens_model = source["lens_model"];
	        this.iso = source["iso"];
	        this.f_number = source["f_number"];
	        this.exposure_time = source["exposure_time"];
	        this.focal_length = source["focal_length"];
	        this.exif_orientation = source["exif_orientation"];
	        this.gps_latitude = source["gps_latitude"];
	        this.gps_longitude = source["gps_longitude"];
	        this.exif_parsed_at = source["exif_parsed_at"];
	        this.tags = this.convertValues(source["tags"], models.Tag);
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	        this.taken_date = source["taken_date"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoMapImagePage {
	    items: PhotoMapImage[];
	    next_cursor: string;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new PhotoMapImagePage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], PhotoMapImage);
	        this.next_cursor = source["next_cursor"];
	        this.total = source["total"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoMapImagesResult {
	    status: string;
	    data?: PhotoMapImagePage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new PhotoMapImagesResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], PhotoMapImagePage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoMapRequest {
	    bounds: PhotoBounds;
	    zoom: number;
	    person_ids: number[];
	    date_from: string;
	    date_to: string;
	
	    static createFrom(source: any = {}) {
	        return new PhotoMapRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.bounds = this.convertValues(source["bounds"], PhotoBounds);
	        this.zoom = source["zoom"];
	        this.person_ids = source["person_ids"];
	        this.date_from = source["date_from"];
	        this.date_to = source["date_to"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoMapPageRequest {
	    query: PhotoMapRequest;
	    cell_key: string;
	    cursor: string;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new PhotoMapPageRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.query = this.convertValues(source["query"], PhotoMapRequest);
	        this.cell_key = source["cell_key"];
	        this.cursor = source["cursor"];
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class PhotoMapResult {
	    clusters: PhotoMapCluster[];
	    matched_count: number;
	    missing_gps_count: number;
	    undated_count: number;
	    unprojectable_count: number;
	    grid_level: number;
	
	    static createFrom(source: any = {}) {
	        return new PhotoMapResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.clusters = this.convertValues(source["clusters"], PhotoMapCluster);
	        this.matched_count = source["matched_count"];
	        this.missing_gps_count = source["missing_gps_count"];
	        this.undated_count = source["undated_count"];
	        this.unprojectable_count = source["unprojectable_count"];
	        this.grid_level = source["grid_level"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoMapResultEnvelope {
	    status: string;
	    data?: PhotoMapResult;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new PhotoMapResultEnvelope(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], PhotoMapResult);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoPersonRef {
	    id: number;
	    name: string;
	
	    static createFrom(source: any = {}) {
	        return new PhotoPersonRef(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	    }
	}
	export class PhotoSelection {
	    person_ids: number[];
	    date_from: string;
	    date_to: string;
	
	    static createFrom(source: any = {}) {
	        return new PhotoSelection(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.person_ids = source["person_ids"];
	        this.date_from = source["date_from"];
	        this.date_to = source["date_to"];
	    }
	}
	export class PhotoRecapImagesRequest {
	    selection: PhotoSelection;
	    cursor: string;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new PhotoRecapImagesRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.selection = this.convertValues(source["selection"], PhotoSelection);
	        this.cursor = source["cursor"];
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoRecapInput {
	    id: number;
	    expected_revision: number;
	    name: string;
	    selection: PhotoSelection;
	
	    static createFrom(source: any = {}) {
	        return new PhotoRecapInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.expected_revision = source["expected_revision"];
	        this.name = source["name"];
	        this.selection = this.convertValues(source["selection"], PhotoSelection);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoRecapView {
	    people: PhotoPersonRef[];
	    recap: models.PhotoRecap;
	    selection: PhotoSelection;
	    invalid_person_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new PhotoRecapView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.people = this.convertValues(source["people"], PhotoPersonRef);
	        this.recap = this.convertValues(source["recap"], models.PhotoRecap);
	        this.selection = this.convertValues(source["selection"], PhotoSelection);
	        this.invalid_person_ids = source["invalid_person_ids"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoRecapPage {
	    items: PhotoRecapView[];
	    next_cursor: number;
	
	    static createFrom(source: any = {}) {
	        return new PhotoRecapPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], PhotoRecapView);
	        this.next_cursor = source["next_cursor"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PhotoRecapListResult {
	    status: string;
	    data?: PhotoRecapPage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new PhotoRecapListResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], PhotoRecapPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class PhotoRecapQuery {
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new PhotoRecapQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class PhotoRecapResult {
	    status: string;
	    data?: PhotoRecapView;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new PhotoRecapResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], PhotoRecapView);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class PlaybackReconcileResult {
	    video_id: number;
	    reason?: string;
	    did_mark_stale: boolean;
	    did_relocate: boolean;
	    did_refresh_metadata: boolean;
	    needs_reload: boolean;
	    updated_video?: models.Video;
	    reason_code?: string;
	
	    static createFrom(source: any = {}) {
	        return new PlaybackReconcileResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.reason = source["reason"];
	        this.did_mark_stale = source["did_mark_stale"];
	        this.did_relocate = source["did_relocate"];
	        this.did_refresh_metadata = source["did_refresh_metadata"];
	        this.needs_reload = source["needs_reload"];
	        this.updated_video = this.convertValues(source["updated_video"], models.Video);
	        this.reason_code = source["reason_code"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PlaybackAttemptResult {
	    video?: models.Video;
	    dispatch_succeeded: boolean;
	    stats_warning?: string;
	    user_message?: string;
	    reason_code?: string;
	    reason?: string;
	    selection_reason?: string;
	    reconcile_result?: PlaybackReconcileResult;
	    reroll_token?: string;
	
	    static createFrom(source: any = {}) {
	        return new PlaybackAttemptResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], models.Video);
	        this.dispatch_succeeded = source["dispatch_succeeded"];
	        this.stats_warning = source["stats_warning"];
	        this.user_message = source["user_message"];
	        this.reason_code = source["reason_code"];
	        this.reason = source["reason"];
	        this.selection_reason = source["selection_reason"];
	        this.reconcile_result = this.convertValues(source["reconcile_result"], PlaybackReconcileResult);
	        this.reroll_token = source["reroll_token"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class UnconfirmedPlayback {
	    id: number;
	    video_id: number;
	    played_at: string;
	    source: string;
	    created_at: string;
	    title: string;
	    source_available: boolean;
	
	    static createFrom(source: any = {}) {
	        return new UnconfirmedPlayback(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.played_at = source["played_at"];
	        this.source = source["source"];
	        this.created_at = source["created_at"];
	        this.title = source["title"];
	        this.source_available = source["source_available"];
	    }
	}
	export class PlaybackHistoryPage {
	    items: UnconfirmedPlayback[];
	    has_more: boolean;
	    cursor_id: number;
	
	    static createFrom(source: any = {}) {
	        return new PlaybackHistoryPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], UnconfirmedPlayback);
	        this.has_more = source["has_more"];
	        this.cursor_id = source["cursor_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PlaybackProxyItemResult {
	    video_id: number;
	    name: string;
	    code: string;
	    strategy: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new PlaybackProxyItemResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.name = source["name"];
	        this.code = source["code"];
	        this.strategy = source["strategy"];
	        this.message = source["message"];
	    }
	}
	export class PlaybackProxyStatus {
	    running: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    auto_only: boolean;
	    queued: number;
	    queued_video_ids: number[];
	    total: number;
	    processed: number;
	    succeeded: number;
	    skipped: number;
	    failed: number;
	    current_video_id: number;
	    current_video_name: string;
	    started_at?: string;
	    updated_at?: string;
	    results: PlaybackProxyItemResult[];
	
	    static createFrom(source: any = {}) {
	        return new PlaybackProxyStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.auto_only = source["auto_only"];
	        this.queued = source["queued"];
	        this.queued_video_ids = source["queued_video_ids"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.current_video_id = source["current_video_id"];
	        this.current_video_name = source["current_video_name"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.results = this.convertValues(source["results"], PlaybackProxyItemResult);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PlaybackProxyUsage {
	    total_bytes: number;
	    count: number;
	    limit_bytes: number;
	    orphan_count: number;
	    orphan_bytes: number;
	    foreign_files: number;
	
	    static createFrom(source: any = {}) {
	        return new PlaybackProxyUsage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.total_bytes = source["total_bytes"];
	        this.count = source["count"];
	        this.limit_bytes = source["limit_bytes"];
	        this.orphan_count = source["orphan_count"];
	        this.orphan_bytes = source["orphan_bytes"];
	        this.foreign_files = source["foreign_files"];
	    }
	}
	export class PlaybackProxyView {
	    video_id: number;
	    strategy: string;
	    status: string;
	    output_size: number;
	    last_used_at: string;
	    last_error: string;
	    created_at: string;
	
	    static createFrom(source: any = {}) {
	        return new PlaybackProxyView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.strategy = source["strategy"];
	        this.status = source["status"];
	        this.output_size = source["output_size"];
	        this.last_used_at = source["last_used_at"];
	        this.last_error = source["last_error"];
	        this.created_at = source["created_at"];
	    }
	}
	
	export class PlaybackSubtitleCue {
	    start_ms: number;
	    end_ms: number;
	    text: string;
	
	    static createFrom(source: any = {}) {
	        return new PlaybackSubtitleCue(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.text = source["text"];
	    }
	}
	export class SubtitleFingerprint {
	    size: number;
	    mod_time_ns: number;
	    sha256: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleFingerprint(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.size = source["size"];
	        this.mod_time_ns = source["mod_time_ns"];
	        this.sha256 = source["sha256"];
	    }
	}
	export class PlaybackSubtitle {
	    subtitle_token?: string;
	    status: string;
	    subtitle_fingerprint: SubtitleFingerprint;
	    cues: PlaybackSubtitleCue[];
	
	    static createFrom(source: any = {}) {
	        return new PlaybackSubtitle(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.subtitle_token = source["subtitle_token"];
	        this.status = source["status"];
	        this.subtitle_fingerprint = this.convertValues(source["subtitle_fingerprint"], SubtitleFingerprint);
	        this.cues = this.convertValues(source["cues"], PlaybackSubtitleCue);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class PlaybackSubtitleRequest {
	    video_id: number;
	    source_version: string;
	    queue_token?: string;
	
	    static createFrom(source: any = {}) {
	        return new PlaybackSubtitleRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.queue_token = source["queue_token"];
	    }
	}
	export class PrepareChapterRequest {
	    video_id: number;
	    scope: ChapterScope;
	    input_mode?: string;
	    prefer_analysis_seeds?: boolean;
	
	    static createFrom(source: any = {}) {
	        return new PrepareChapterRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.scope = this.convertValues(source["scope"], ChapterScope);
	        this.input_mode = source["input_mode"];
	        this.prefer_analysis_seeds = source["prefer_analysis_seeds"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class PrepareContentAnalysisRequest {
	    video_id: number;
	    quality_tier?: string;

	    static createFrom(source: any = {}) {
	        return new PrepareContentAnalysisRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.quality_tier = source["quality_tier"];
	    }
	}
	export class PrepareVideoQARequest {
	    video_id: number;

	    static createFrom(source: any = {}) {
	        return new PrepareVideoQARequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	    }
	}
	export class PreviewExternalAction {
	    action_id: string;
	    button_label: string;
	    hint: string;
	
	    static createFrom(source: any = {}) {
	        return new PreviewExternalAction(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.action_id = source["action_id"];
	        this.button_label = source["button_label"];
	        this.hint = source["hint"];
	    }
	}
	export class PreviewProxyDescriptor {
	    strategy: string;
	    size: number;
	
	    static createFrom(source: any = {}) {
	        return new PreviewProxyDescriptor(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.strategy = source["strategy"];
	        this.size = source["size"];
	    }
	}
	export class SeekSpriteDescriptor {
	    locator_value: string;
	    frame_width: number;
	    frame_height: number;
	    columns: number;
	    rows: number;
	    frame_count: number;
	    interval_seconds: number;
	
	    static createFrom(source: any = {}) {
	        return new SeekSpriteDescriptor(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.locator_value = source["locator_value"];
	        this.frame_width = source["frame_width"];
	        this.frame_height = source["frame_height"];
	        this.columns = source["columns"];
	        this.rows = source["rows"];
	        this.frame_count = source["frame_count"];
	        this.interval_seconds = source["interval_seconds"];
	    }
	}
	export class PreviewSourceDescriptor {
	    locator_strategy: string;
	    locator_value: string;
	    mime: string;
	
	    static createFrom(source: any = {}) {
	        return new PreviewSourceDescriptor(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.locator_strategy = source["locator_strategy"];
	        this.locator_value = source["locator_value"];
	        this.mime = source["mime"];
	    }
	}
	export class PreviewSession {
	    native_source?: NativePlaybackSource;
	    video_id: number;
	    mode: string;
	    display_name: string;
	    source_version?: string;
	    inline_source?: PreviewSourceDescriptor;
	    seek_sprite?: SeekSpriteDescriptor;
	    external_action?: PreviewExternalAction;
	    reason_code?: string;
	    reason_message?: string;
	    proxy?: PreviewProxyDescriptor;
	
	    static createFrom(source: any = {}) {
	        return new PreviewSession(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.native_source = this.convertValues(source["native_source"], NativePlaybackSource);
	        this.video_id = source["video_id"];
	        this.mode = source["mode"];
	        this.display_name = source["display_name"];
	        this.source_version = source["source_version"];
	        this.inline_source = this.convertValues(source["inline_source"], PreviewSourceDescriptor);
	        this.seek_sprite = this.convertValues(source["seek_sprite"], SeekSpriteDescriptor);
	        this.external_action = this.convertValues(source["external_action"], PreviewExternalAction);
	        this.reason_code = source["reason_code"];
	        this.reason_message = source["reason_message"];
	        this.proxy = this.convertValues(source["proxy"], PreviewProxyDescriptor);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class QueueCapability {
	    player: string;
	    available: boolean;
	    autoplay: boolean;
	    reason: string;
	
	    static createFrom(source: any = {}) {
	        return new QueueCapability(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.player = source["player"];
	        this.available = source["available"];
	        this.autoplay = source["autoplay"];
	        this.reason = source["reason"];
	    }
	}
	export class QueueEdit {
	    expected_revision: number;
	    action: string;
	    video_ids: number[];
	    collection_id: number;
	    start_video_id: number;
	    start_after: boolean;
	    entry_id: number;
	    before_entry_id: number;
	    player: string;
	    autoplay?: boolean;
	
	    static createFrom(source: any = {}) {
	        return new QueueEdit(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.expected_revision = source["expected_revision"];
	        this.action = source["action"];
	        this.video_ids = source["video_ids"];
	        this.collection_id = source["collection_id"];
	        this.start_video_id = source["start_video_id"];
	        this.start_after = source["start_after"];
	        this.entry_id = source["entry_id"];
	        this.before_entry_id = source["before_entry_id"];
	        this.player = source["player"];
	        this.autoplay = source["autoplay"];
	    }
	}
	export class QueueEnding {
	    token: string;
	    view_cycle: number;
	    video_id: number;
	    source_version: string;
	    reason: string;
	
	    static createFrom(source: any = {}) {
	        return new QueueEnding(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.token = source["token"];
	        this.view_cycle = source["view_cycle"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.reason = source["reason"];
	    }
	}
	export class QueueEntryDTO {
	    entry_kind: string;
	    clip_start_ms?: number;
	    clip_end_ms?: number;
	    origin_bookmark_id?: number;
	    preview_batch_id?: string;
	    preview_position?: number;
	    preview_count?: number;
	    id: number;
	    video_id: number;
	    title: string;
	    position: number;
	    created_at: string;
	    source_available: boolean;
	
	    static createFrom(source: any = {}) {
	        return new QueueEntryDTO(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.entry_kind = source["entry_kind"];
	        this.clip_start_ms = source["clip_start_ms"];
	        this.clip_end_ms = source["clip_end_ms"];
	        this.origin_bookmark_id = source["origin_bookmark_id"];
	        this.preview_batch_id = source["preview_batch_id"];
	        this.preview_position = source["preview_position"];
	        this.preview_count = source["preview_count"];
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.position = source["position"];
	        this.created_at = source["created_at"];
	        this.source_available = source["source_available"];
	    }
	}
	export class QueueQuery {
	    revision: number;
	    cursor_position: number;
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new QueueQuery(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.revision = source["revision"];
	        this.cursor_position = source["cursor_position"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class QueueSession {
	    media_mode: string;
	    native_source?: NativePlaybackSource;
	    entry_kind: string;
	    clip_start_ms?: number;
	    clip_end_ms?: number;
	    token: string;
	    video_id: number;
	    source_version: string;
	    locator: string;
	    mime: string;
	    start_seconds: number;
	    duration: number;
	    view_cycle: number;
	    desired_paused: boolean;
	    control_sequence: number;
	
	    static createFrom(source: any = {}) {
	        return new QueueSession(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.media_mode = source["media_mode"];
	        this.native_source = this.convertValues(source["native_source"], NativePlaybackSource);
	        this.entry_kind = source["entry_kind"];
	        this.clip_start_ms = source["clip_start_ms"];
	        this.clip_end_ms = source["clip_end_ms"];
	        this.token = source["token"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.locator = source["locator"];
	        this.mime = source["mime"];
	        this.start_seconds = source["start_seconds"];
	        this.duration = source["duration"];
	        this.view_cycle = source["view_cycle"];
	        this.desired_paused = source["desired_paused"];
	        this.control_sequence = source["control_sequence"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class QueueSnapshot {
	    ending?: QueueEnding;
	    has_clips: boolean;
	    state: models.PlaybackQueueState;
	    items: QueueEntryDTO[];
	    current?: QueueEntryDTO;
	    total: number;
	    has_more: boolean;
	    cursor_position: number;
	    cursor_id: number;
	    sequence: number;
	    session?: QueueSession;
	    capabilities: QueueCapability[];
	    warning: string;
	
	    static createFrom(source: any = {}) {
	        return new QueueSnapshot(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.ending = this.convertValues(source["ending"], QueueEnding);
	        this.has_clips = source["has_clips"];
	        this.state = this.convertValues(source["state"], models.PlaybackQueueState);
	        this.items = this.convertValues(source["items"], QueueEntryDTO);
	        this.current = this.convertValues(source["current"], QueueEntryDTO);
	        this.total = source["total"];
	        this.has_more = source["has_more"];
	        this.cursor_position = source["cursor_position"];
	        this.cursor_id = source["cursor_id"];
	        this.sequence = source["sequence"];
	        this.session = this.convertValues(source["session"], QueueSession);
	        this.capabilities = this.convertValues(source["capabilities"], QueueCapability);
	        this.warning = source["warning"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RandomPlayRequest {
	    filter: LibraryFilter;
	    watch_state: string;
	    favorites_only: boolean;
	    max_duration_seconds: number;
	    exclude_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new RandomPlayRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.watch_state = source["watch_state"];
	        this.favorites_only = source["favorites_only"];
	        this.max_duration_seconds = source["max_duration_seconds"];
	        this.exclude_ids = source["exclude_ids"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RankedSearchPage {
	    items: SearchResultHit[];
	    coverage: SceneCoverage;
	    notices: string[];
	    extent: string;
	    truncated: boolean;
	
	    static createFrom(source: any = {}) {
	        return new RankedSearchPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], SearchResultHit);
	        this.coverage = this.convertValues(source["coverage"], SceneCoverage);
	        this.notices = source["notices"];
	        this.extent = source["extent"];
	        this.truncated = source["truncated"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RankedSearchResult {
	    status: string;
	    data?: RankedSearchPage;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new RankedSearchResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], RankedSearchPage);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapComparison {
	    label: string;
	    start: string;
	    end: string;
	    plays: number;
	    videos: number;
	    image_views: number;
	    plays_change?: number;
	    videos_change?: number;
	    image_views_change?: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapComparison(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.label = source["label"];
	        this.start = source["start"];
	        this.end = source["end"];
	        this.plays = source["plays"];
	        this.videos = source["videos"];
	        this.image_views = source["image_views"];
	        this.plays_change = source["plays_change"];
	        this.videos_change = source["videos_change"];
	        this.image_views_change = source["image_views_change"];
	    }
	}
	export class RecapDayBucket {
	    date: string;
	    plays: number;
	    views: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapDayBucket(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.date = source["date"];
	        this.plays = source["plays"];
	        this.views = source["views"];
	    }
	}
	export class RecapDiaryRated {
	    id: number;
	    title: string;
	    rating: number;
	    watched_on: string;
	    video_id?: number;
	    video_available: boolean;
	
	    static createFrom(source: any = {}) {
	        return new RecapDiaryRated(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.title = source["title"];
	        this.rating = source["rating"];
	        this.watched_on = source["watched_on"];
	        this.video_id = source["video_id"];
	        this.video_available = source["video_available"];
	    }
	}
	export class RecapEntity {
	    id: number;
	    name: string;
	    image_url: string;
	
	    static createFrom(source: any = {}) {
	        return new RecapEntity(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.image_url = source["image_url"];
	    }
	}
	export class RecapEntityRank {
	    entity: RecapEntity;
	    weight: number;
	    videos: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapEntityRank(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.entity = this.convertValues(source["entity"], RecapEntity);
	        this.weight = source["weight"];
	        this.videos = source["videos"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapRelatedImage {
	    image: RecapImage;
	    shared: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapRelatedImage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image = this.convertValues(source["image"], RecapImage);
	        this.shared = source["shared"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapTag {
	    id: number;
	    name: string;
	    color: string;
	
	    static createFrom(source: any = {}) {
	        return new RecapTag(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.color = source["color"];
	    }
	}
	export class RecapImage {
	    id: number;
	    name: string;
	    width: number;
	    height: number;
	    directory: string;
	    available: boolean;
	
	    static createFrom(source: any = {}) {
	        return new RecapImage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.directory = source["directory"];
	        this.available = source["available"];
	    }
	}
	export class RecapFavoriteImage {
	    image: RecapImage;
	    count: number;
	    last_at: string;
	    tags: RecapTag[];
	    people: RecapEntity[];
	    related: RecapRelatedImage[];
	
	    static createFrom(source: any = {}) {
	        return new RecapFavoriteImage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image = this.convertValues(source["image"], RecapImage);
	        this.count = source["count"];
	        this.last_at = source["last_at"];
	        this.tags = this.convertValues(source["tags"], RecapTag);
	        this.people = this.convertValues(source["people"], RecapEntity);
	        this.related = this.convertValues(source["related"], RecapRelatedImage);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapRelatedVideo {
	    video: RecapVideo;
	    shared: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapRelatedVideo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], RecapVideo);
	        this.shared = source["shared"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapVideo {
	    id: number;
	    title: string;
	    name: string;
	    duration: number;
	    personal_rating?: number;
	    available: boolean;
	
	    static createFrom(source: any = {}) {
	        return new RecapVideo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.title = source["title"];
	        this.name = source["name"];
	        this.duration = source["duration"];
	        this.personal_rating = source["personal_rating"];
	        this.available = source["available"];
	    }
	}
	export class RecapFavoriteVideo {
	    video: RecapVideo;
	    count: number;
	    last_at: string;
	    tags: RecapTag[];
	    people: RecapEntity[];
	    collections: RecapEntity[];
	    related: RecapRelatedVideo[];
	
	    static createFrom(source: any = {}) {
	        return new RecapFavoriteVideo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], RecapVideo);
	        this.count = source["count"];
	        this.last_at = source["last_at"];
	        this.tags = this.convertValues(source["tags"], RecapTag);
	        this.people = this.convertValues(source["people"], RecapEntity);
	        this.collections = this.convertValues(source["collections"], RecapEntity);
	        this.related = this.convertValues(source["related"], RecapRelatedVideo);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapFeedItem {
	    kind: string;
	    id: number;
	    title: string;
	    source: string;
	    at: string;
	    available: boolean;
	
	    static createFrom(source: any = {}) {
	        return new RecapFeedItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.id = source["id"];
	        this.title = source["title"];
	        this.source = source["source"];
	        this.at = source["at"];
	        this.available = source["available"];
	    }
	}
	export class RecapNewFavorite {
	    kind: string;
	    id: number;
	    title: string;
	    favorited_at: string;
	    available: boolean;
	
	    static createFrom(source: any = {}) {
	        return new RecapNewFavorite(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.id = source["id"];
	        this.title = source["title"];
	        this.favorited_at = source["favorited_at"];
	        this.available = source["available"];
	    }
	}
	export class RecapFreshness {
	    new_videos: number;
	    rewatched_videos: number;
	    new_samples: RecapVideo[];
	    rewatched_samples: RecapVideo[];
	    new_favorite_videos: number;
	    new_favorite_images: number;
	    new_favorite_samples: RecapNewFavorite[];
	    diary_rated: number;
	    diary_rated_samples: RecapDiaryRated[];
	
	    static createFrom(source: any = {}) {
	        return new RecapFreshness(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.new_videos = source["new_videos"];
	        this.rewatched_videos = source["rewatched_videos"];
	        this.new_samples = this.convertValues(source["new_samples"], RecapVideo);
	        this.rewatched_samples = this.convertValues(source["rewatched_samples"], RecapVideo);
	        this.new_favorite_videos = source["new_favorite_videos"];
	        this.new_favorite_images = source["new_favorite_images"];
	        this.new_favorite_samples = this.convertValues(source["new_favorite_samples"], RecapNewFavorite);
	        this.diary_rated = source["diary_rated"];
	        this.diary_rated_samples = this.convertValues(source["diary_rated_samples"], RecapDiaryRated);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapSourceShare {
	    kind: string;
	    source: string;
	    count: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapSourceShare(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.source = source["source"];
	        this.count = source["count"];
	    }
	}
	export class RecapHourBucket {
	    hour: number;
	    plays: number;
	    views: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapHourBucket(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.hour = source["hour"];
	        this.plays = source["plays"];
	        this.views = source["views"];
	    }
	}
	export class RecapHabits {
	    total: number;
	    hours: RecapHourBucket[];
	    days: RecapDayBucket[];
	    busiest_day?: RecapDayBucket;
	    peak_hour: number;
	    peak_slot: string;
	    weekend_count: number;
	    weekend_share: number;
	    late_night_count: number;
	    late_night_share: number;
	    sources: RecapSourceShare[];
	
	    static createFrom(source: any = {}) {
	        return new RecapHabits(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.total = source["total"];
	        this.hours = this.convertValues(source["hours"], RecapHourBucket);
	        this.days = this.convertValues(source["days"], RecapDayBucket);
	        this.busiest_day = this.convertValues(source["busiest_day"], RecapDayBucket);
	        this.peak_hour = source["peak_hour"];
	        this.peak_slot = source["peak_slot"];
	        this.weekend_count = source["weekend_count"];
	        this.weekend_share = source["weekend_share"];
	        this.late_night_count = source["late_night_count"];
	        this.late_night_share = source["late_night_share"];
	        this.sources = this.convertValues(source["sources"], RecapSourceShare);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class RecapImageRank {
	    image: RecapImage;
	    count: number;
	    last_at: string;
	
	    static createFrom(source: any = {}) {
	        return new RecapImageRank(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image = this.convertValues(source["image"], RecapImage);
	        this.count = source["count"];
	        this.last_at = source["last_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapTagRank {
	    tag: RecapTag;
	    weight: number;
	    videos: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapTagRank(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.tag = this.convertValues(source["tag"], RecapTag);
	        this.weight = source["weight"];
	        this.videos = source["videos"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapVideoRank {
	    video: RecapVideo;
	    count: number;
	    last_at: string;
	
	    static createFrom(source: any = {}) {
	        return new RecapVideoRank(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], RecapVideo);
	        this.count = source["count"];
	        this.last_at = source["last_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapListPage {
	    kind: string;
	    total: number;
	    offset: number;
	    has_more: boolean;
	    videos: RecapVideo[];
	    video_ranks: RecapVideoRank[];
	    image_ranks: RecapImageRank[];
	    favorites: RecapNewFavorite[];
	    diary: RecapDiaryRated[];
	    feed: RecapFeedItem[];
	    tags: RecapTagRank[];
	    entities: RecapEntityRank[];
	
	    static createFrom(source: any = {}) {
	        return new RecapListPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.total = source["total"];
	        this.offset = source["offset"];
	        this.has_more = source["has_more"];
	        this.videos = this.convertValues(source["videos"], RecapVideo);
	        this.video_ranks = this.convertValues(source["video_ranks"], RecapVideoRank);
	        this.image_ranks = this.convertValues(source["image_ranks"], RecapImageRank);
	        this.favorites = this.convertValues(source["favorites"], RecapNewFavorite);
	        this.diary = this.convertValues(source["diary"], RecapDiaryRated);
	        this.feed = this.convertValues(source["feed"], RecapFeedItem);
	        this.tags = this.convertValues(source["tags"], RecapTagRank);
	        this.entities = this.convertValues(source["entities"], RecapEntityRank);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapListRequest {
	    date?: string;
	    period: string;
	    year: number;
	    month: number;
	    kind: string;
	    offset: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapListRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.date = source["date"];
	        this.period = source["period"];
	        this.year = source["year"];
	        this.month = source["month"];
	        this.kind = source["kind"];
	        this.offset = source["offset"];
	        this.limit = source["limit"];
	    }
	}
	export class RecapMonthBest {
	    month: number;
	    best?: RecapVideoRank;
	
	    static createFrom(source: any = {}) {
	        return new RecapMonthBest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.month = source["month"];
	        this.best = this.convertValues(source["best"], RecapVideoRank);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapMonthBucket {
	    month: number;
	    plays: number;
	    views: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapMonthBucket(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.month = source["month"];
	        this.plays = source["plays"];
	        this.views = source["views"];
	    }
	}
	
	export class RecapNowPlaying {
	    video: RecapVideo;
	    basis: string;
	    source: string;
	    at: string;
	
	    static createFrom(source: any = {}) {
	        return new RecapNowPlaying(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], RecapVideo);
	        this.basis = source["basis"];
	        this.source = source["source"];
	        this.at = source["at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapOverview {
	    plays: number;
	    legacy_plays: number;
	    videos: number;
	    image_views: number;
	    images: number;
	    active_days: number;
	    longest_streak: number;
	    previous: RecapComparison;
	
	    static createFrom(source: any = {}) {
	        return new RecapOverview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.plays = source["plays"];
	        this.legacy_plays = source["legacy_plays"];
	        this.videos = source["videos"];
	        this.image_views = source["image_views"];
	        this.images = source["images"];
	        this.active_days = source["active_days"];
	        this.longest_streak = source["longest_streak"];
	        this.previous = this.convertValues(source["previous"], RecapComparison);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecapQuarterTags {
	    quarter: number;
	    tags: RecapTagRank[];
	
	    static createFrom(source: any = {}) {
	        return new RecapQuarterTags(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.quarter = source["quarter"];
	        this.tags = this.convertValues(source["tags"], RecapTagRank);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class RecapRequest {
	    period: string;
	    year: number;
	    month: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.period = source["period"];
	        this.year = source["year"];
	        this.month = source["month"];
	    }
	}
	export class RecapTitle {
	    key: string;
	    name: string;
	    detail: string;
	
	    static createFrom(source: any = {}) {
	        return new RecapTitle(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.key = source["key"];
	        this.name = source["name"];
	        this.detail = source["detail"];
	    }
	}
	export class RecapResult {
	    period: string;
	    year: number;
	    month: number;
	    label: string;
	    start: string;
	    end: string;
	    in_progress: boolean;
	    generated_at: string;
	    empty: boolean;
	    overview: RecapOverview;
	    favorite?: RecapFavoriteVideo;
	    favorite_image?: RecapFavoriteImage;
	    top_videos: RecapVideoRank[];
	    top_tags: RecapTagRank[];
	    top_people: RecapEntityRank[];
	    top_collections: RecapEntityRank[];
	    top_images: RecapImageRank[];
	    habits: RecapHabits;
	    freshness: RecapFreshness;
	    titles: RecapTitle[];
	    months: RecapMonthBucket[];
	    month_best: RecapMonthBest[];
	    quarter_tags: RecapQuarterTags[];
	    feed: RecapFeedItem[];
	    week: RecapDayBucket[];
	    now_playing?: RecapNowPlaying;
	    top_tags_total: number;
	    top_people_total: number;
	    top_collections_total: number;
	
	    static createFrom(source: any = {}) {
	        return new RecapResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.period = source["period"];
	        this.year = source["year"];
	        this.month = source["month"];
	        this.label = source["label"];
	        this.start = source["start"];
	        this.end = source["end"];
	        this.in_progress = source["in_progress"];
	        this.generated_at = source["generated_at"];
	        this.empty = source["empty"];
	        this.overview = this.convertValues(source["overview"], RecapOverview);
	        this.favorite = this.convertValues(source["favorite"], RecapFavoriteVideo);
	        this.favorite_image = this.convertValues(source["favorite_image"], RecapFavoriteImage);
	        this.top_videos = this.convertValues(source["top_videos"], RecapVideoRank);
	        this.top_tags = this.convertValues(source["top_tags"], RecapTagRank);
	        this.top_people = this.convertValues(source["top_people"], RecapEntityRank);
	        this.top_collections = this.convertValues(source["top_collections"], RecapEntityRank);
	        this.top_images = this.convertValues(source["top_images"], RecapImageRank);
	        this.habits = this.convertValues(source["habits"], RecapHabits);
	        this.freshness = this.convertValues(source["freshness"], RecapFreshness);
	        this.titles = this.convertValues(source["titles"], RecapTitle);
	        this.months = this.convertValues(source["months"], RecapMonthBucket);
	        this.month_best = this.convertValues(source["month_best"], RecapMonthBest);
	        this.quarter_tags = this.convertValues(source["quarter_tags"], RecapQuarterTags);
	        this.feed = this.convertValues(source["feed"], RecapFeedItem);
	        this.week = this.convertValues(source["week"], RecapDayBucket);
	        this.now_playing = this.convertValues(source["now_playing"], RecapNowPlaying);
	        this.top_tags_total = source["top_tags_total"];
	        this.top_people_total = source["top_people_total"];
	        this.top_collections_total = source["top_collections_total"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	
	
	
	
	export class RecommendationFeedbackItem {
	    id: number;
	    target_kind: string;
	    target_id: number;
	    effect: string;
	    expires_at?: string;
	    revision: number;
	    label: string;
	    active: boolean;
	
	    static createFrom(source: any = {}) {
	        return new RecommendationFeedbackItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.target_kind = source["target_kind"];
	        this.target_id = source["target_id"];
	        this.effect = source["effect"];
	        this.expires_at = source["expires_at"];
	        this.revision = source["revision"];
	        this.label = source["label"];
	        this.active = source["active"];
	    }
	}
	export class RecommendationFeedbackRequest {
	    target_kind: string;
	    target_id: number;
	    id: number;
	    expected_revision: number;
	
	    static createFrom(source: any = {}) {
	        return new RecommendationFeedbackRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.target_kind = source["target_kind"];
	        this.target_id = source["target_id"];
	        this.id = source["id"];
	        this.expected_revision = source["expected_revision"];
	    }
	}
	export class RecommendationPreferenceState {
	    preference?: RecommendationFeedbackItem;
	
	    static createFrom(source: any = {}) {
	        return new RecommendationPreferenceState(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.preference = this.convertValues(source["preference"], RecommendationFeedbackItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class RecommendationPreferenceResult {
	    status: string;
	    data?: RecommendationPreferenceState;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new RecommendationPreferenceResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], RecommendationPreferenceState);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class RecommendationTagPreferenceRequest {
	    tag_id: number;
	    effect: string;
	    id: number;
	    expected_revision: number;
	
	    static createFrom(source: any = {}) {
	        return new RecommendationTagPreferenceRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.tag_id = source["tag_id"];
	        this.effect = source["effect"];
	        this.id = source["id"];
	        this.expected_revision = source["expected_revision"];
	    }
	}
	export class RelaunchResult {
	    relaunched: boolean;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new RelaunchResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.relaunched = source["relaunched"];
	        this.message = source["message"];
	    }
	}
	export class ResolveAnalysisPointRequest {
	    video_id: number;
	    analysis_id?: number;
	    start_ms: number;
	    source_version: string;

	    static createFrom(source: any = {}) {
	        return new ResolveAnalysisPointRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.analysis_id = source["analysis_id"];
	        this.start_ms = source["start_ms"];
	        this.source_version = source["source_version"];
	    }
	}
	export class ResolveChapterRequest {
	    set_id: string;
	    chapter_id: number;
	    revision: number;
	
	    static createFrom(source: any = {}) {
	        return new ResolveChapterRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.set_id = source["set_id"];
	        this.chapter_id = source["chapter_id"];
	        this.revision = source["revision"];
	    }
	}
	export class ResumeContentAnalysisRequest {
	    job_id: number;
	    request_id: string;
	    purpose_revision: string;
	    allow_partial?: boolean;

	    static createFrom(source: any = {}) {
	        return new ResumeContentAnalysisRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.job_id = source["job_id"];
	        this.request_id = source["request_id"];
	        this.purpose_revision = source["purpose_revision"];
	        this.allow_partial = source["allow_partial"];
	    }
	}
	export class ReviewApprovalOutcome {
	    id: number;
	    media_id: number;
	    tag_id: number;
	    state: string;
	    code: string;
	
	    static createFrom(source: any = {}) {
	        return new ReviewApprovalOutcome(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.media_id = source["media_id"];
	        this.tag_id = source["tag_id"];
	        this.state = source["state"];
	        this.code = source["code"];
	    }
	}
	export class ReviewApprovalPreview {
	    token: string;
	    scope: string;
	    matched: number;
	    eligible: number;
	    media_count: number;
	    link_count: number;
	    excluded: number;
	    expires_at: string;
	
	    static createFrom(source: any = {}) {
	        return new ReviewApprovalPreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.token = source["token"];
	        this.scope = source["scope"];
	        this.matched = source["matched"];
	        this.eligible = source["eligible"];
	        this.media_count = source["media_count"];
	        this.link_count = source["link_count"];
	        this.excluded = source["excluded"];
	        this.expires_at = source["expires_at"];
	    }
	}
	export class ReviewSearchRequest {
	    media_id: number;
	    keyword: string;
	    tag_id: number;
	    candidate_kind?: string;
	    suggested_namespace?: string;
	    confidence: string;
	    status: string;
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new ReviewSearchRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.media_id = source["media_id"];
	        this.keyword = source["keyword"];
	        this.tag_id = source["tag_id"];
	        this.candidate_kind = source["candidate_kind"];
	        this.suggested_namespace = source["suggested_namespace"];
	        this.confidence = source["confidence"];
	        this.status = source["status"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class ReviewApprovalRequest {
	    scope: string;
	    ids: number[];
	    filter: ReviewSearchRequest;
	
	    static createFrom(source: any = {}) {
	        return new ReviewApprovalRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.scope = source["scope"];
	        this.ids = source["ids"];
	        this.filter = this.convertValues(source["filter"], ReviewSearchRequest);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ReviewApprovalState {
	    token: string;
	    state: string;
	    total: number;
	    processed: number;
	    succeeded: number;
	    skipped: number;
	    failed: number;
	    remaining: number;
	    started_at?: string;
	    finished_at?: string;
	    code: string;
	    results: ReviewApprovalOutcome[];
	    next_after: number;
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new ReviewApprovalState(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.token = source["token"];
	        this.state = source["state"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.remaining = source["remaining"];
	        this.started_at = source["started_at"];
	        this.finished_at = source["finished_at"];
	        this.code = source["code"];
	        this.results = this.convertValues(source["results"], ReviewApprovalOutcome);
	        this.next_after = source["next_after"];
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ReviewCandidateRefresh {
	    video_items: AITaggingReviewItem[];
	    image_items: ImageAITaggingReviewItem[];
	
	    static createFrom(source: any = {}) {
	        return new ReviewCandidateRefresh(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_items = this.convertValues(source["video_items"], AITaggingReviewItem);
	        this.image_items = this.convertValues(source["image_items"], ImageAITaggingReviewItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class ReviewedTagMergeResult {
	    status: string;
	    data?: MergeTagsResult;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new ReviewedTagMergeResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], MergeTagsResult);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SaveChaptersRequest {
	    video_id: number;
	    expected_revision: number;
	    source_version: string;
	    chapters: ChapterInput[];
	    clear: boolean;
	
	    static createFrom(source: any = {}) {
	        return new SaveChaptersRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.expected_revision = source["expected_revision"];
	        this.source_version = source["source_version"];
	        this.chapters = this.convertValues(source["chapters"], ChapterInput);
	        this.clear = source["clear"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SaveVideoQABookmarkRequest {
	    session_id: string;
	    turn_id: string;
	    citation_index: number;
	    title?: string;
	    note?: string;
	    tags?: string[];

	    static createFrom(source: any = {}) {
	        return new SaveVideoQABookmarkRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.session_id = source["session_id"];
	        this.turn_id = source["turn_id"];
	        this.citation_index = source["citation_index"];
	        this.title = source["title"];
	        this.note = source["note"];
	        this.tags = source["tags"];
	    }
	}
	export class SavedLibraryViewInput {
	    name: string;
	    watch_state: string;
	    favorites_only: boolean;
	    min_duration_seconds: number;
	    max_duration_seconds: number;
	    video_id?: number;
	    search_mode: string;
	    keyword: string;
	    directory_keyword: string;
	    filename_keyword: string;
	    path_prefix: string;
	    smart_view: string;
	    tag_ids: number[];
	    person_ids: number[];
	    stale_reason: string;
	    min_size: number;
	    max_size: number;
	    min_height: number;
	    max_height: number;
	    min_rating?: number;
	    max_rating?: number;
	    missing: string;
	    sort_mode: string;
	    collapse_versions: boolean;
	
	    static createFrom(source: any = {}) {
	        return new SavedLibraryViewInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.name = source["name"];
	        this.watch_state = source["watch_state"];
	        this.favorites_only = source["favorites_only"];
	        this.min_duration_seconds = source["min_duration_seconds"];
	        this.max_duration_seconds = source["max_duration_seconds"];
	        this.video_id = source["video_id"];
	        this.search_mode = source["search_mode"];
	        this.keyword = source["keyword"];
	        this.directory_keyword = source["directory_keyword"];
	        this.filename_keyword = source["filename_keyword"];
	        this.path_prefix = source["path_prefix"];
	        this.smart_view = source["smart_view"];
	        this.tag_ids = source["tag_ids"];
	        this.person_ids = source["person_ids"];
	        this.stale_reason = source["stale_reason"];
	        this.min_size = source["min_size"];
	        this.max_size = source["max_size"];
	        this.min_height = source["min_height"];
	        this.max_height = source["max_height"];
	        this.min_rating = source["min_rating"];
	        this.max_rating = source["max_rating"];
	        this.missing = source["missing"];
	        this.sort_mode = source["sort_mode"];
	        this.collapse_versions = source["collapse_versions"];
	    }
	}
	export class ScanDirectoryValidation {
	    exists: boolean;
	    duplicate_of: string;
	    nested_in: string;
	    contains: string[];
	
	    static createFrom(source: any = {}) {
	        return new ScanDirectoryValidation(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.exists = source["exists"];
	        this.duplicate_of = source["duplicate_of"];
	        this.nested_in = source["nested_in"];
	        this.contains = source["contains"];
	    }
	}
	export class ScanSyncError {
	    operation: string;
	    directory?: string;
	    path?: string;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new ScanSyncError(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.operation = source["operation"];
	        this.directory = source["directory"];
	        this.path = source["path"];
	        this.error = source["error"];
	    }
	}
	export class ScanSyncResult {
	    directories: number;
	    scanned: number;
	    added: number;
	    deleted: number;
	    stale: number;
	    restored: number;
	    relocated: number;
	    metadata_refreshed: number;
	    skipped: number;
	    skip_breakdown: SkipBreakdown;
	    errors: ScanSyncError[];
	    added_video_ids: number[];
	    stale_video_ids?: number[];
	
	    static createFrom(source: any = {}) {
	        return new ScanSyncResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directories = source["directories"];
	        this.scanned = source["scanned"];
	        this.added = source["added"];
	        this.deleted = source["deleted"];
	        this.stale = source["stale"];
	        this.restored = source["restored"];
	        this.relocated = source["relocated"];
	        this.metadata_refreshed = source["metadata_refreshed"];
	        this.skipped = source["skipped"];
	        this.skip_breakdown = this.convertValues(source["skip_breakdown"], SkipBreakdown);
	        this.errors = this.convertValues(source["errors"], ScanSyncError);
	        this.added_video_ids = source["added_video_ids"];
	        this.stale_video_ids = source["stale_video_ids"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class SceneHit {
	    video_id: number;
	    title: string;
	    start_ms: number;
	    end_ms: number;
	    source: string;
	    score: number;
	    text: string;
	    context_before: string;
	    context_after: string;
	
	    static createFrom(source: any = {}) {
	        return new SceneHit(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.source = source["source"];
	        this.score = source["score"];
	        this.text = source["text"];
	        this.context_before = source["context_before"];
	        this.context_after = source["context_after"];
	    }
	}
	export class SceneImageSearchRequest {
	    image_base64: string;
	    video_id: number;
	    at_ms: number;
	    filter?: LibraryFilter;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new SceneImageSearchRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.image_base64 = source["image_base64"];
	        this.video_id = source["video_id"];
	        this.at_ms = source["at_ms"];
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SceneIndexCleanupResult {
	    deleted_segments: number;
	    deleted_states: number;
	    model_id: string;
	
	    static createFrom(source: any = {}) {
	        return new SceneIndexCleanupResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.deleted_segments = source["deleted_segments"];
	        this.deleted_states = source["deleted_states"];
	        this.model_id = source["model_id"];
	    }
	}
	export class SceneIndexFailure {
	    video_id: number;
	    name: string;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new SceneIndexFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.name = source["name"];
	        this.error = source["error"];
	    }
	}
	export class SceneIndexRequest {
	    video_ids: number[];
	    filter?: LibraryFilter;
	    provider: string;
	
	    static createFrom(source: any = {}) {
	        return new SceneIndexRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_ids = source["video_ids"];
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.provider = source["provider"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SceneIndexStatus {
	    running: boolean;
	    preparing: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    provider: string;
	    model_id: string;
	    total: number;
	    processed: number;
	    succeeded: number;
	    skipped: number;
	    failed: number;
	    current_video_id: number;
	    current_video_name: string;
	    started_at?: string;
	    updated_at?: string;
	    failures: SceneIndexFailure[];
	
	    static createFrom(source: any = {}) {
	        return new SceneIndexStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.preparing = source["preparing"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.provider = source["provider"];
	        this.model_id = source["model_id"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.current_video_id = source["current_video_id"];
	        this.current_video_name = source["current_video_name"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.failures = this.convertValues(source["failures"], SceneIndexFailure);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SceneSearchRequest {
	    query: string;
	    mode: string;
	    filter?: LibraryFilter;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new SceneSearchRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.query = source["query"];
	        this.mode = source["mode"];
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SceneSearchResult {
	    hits: SceneHit[];
	    coverage: SceneCoverage;
	    notices: string[];
	    truncated: boolean;
	
	    static createFrom(source: any = {}) {
	        return new SceneSearchResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.hits = this.convertValues(source["hits"], SceneHit);
	        this.coverage = this.convertValues(source["coverage"], SceneCoverage);
	        this.notices = source["notices"];
	        this.truncated = source["truncated"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SearchClipInput {
	    video_id: number;
	    title: string;
	    start_ms: number;
	    end_ms: number;
	    source_version: string;
	
	    static createFrom(source: any = {}) {
	        return new SearchClipInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.source_version = source["source_version"];
	    }
	}
	export class SearchClipRequest {
	    items: SearchClipInput[];
	    queue_revision: number;
	
	    static createFrom(source: any = {}) {
	        return new SearchClipRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], SearchClipInput);
	        this.queue_revision = source["queue_revision"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SearchParsedLibraryQueryRequest {
	    draft_id: string;
	    resolved_conditions: LibraryQueryResolution[];
	    acknowledged_removals: string[];
	    cursor?: LibraryQueryCursor;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new SearchParsedLibraryQueryRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.draft_id = source["draft_id"];
	        this.resolved_conditions = this.convertValues(source["resolved_conditions"], LibraryQueryResolution);
	        this.acknowledged_removals = source["acknowledged_removals"];
	        this.cursor = this.convertValues(source["cursor"], LibraryQueryCursor);
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class SemanticIndexBuildRequest {
	    rebuild: boolean;
	
	    static createFrom(source: any = {}) {
	        return new SemanticIndexBuildRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.rebuild = source["rebuild"];
	    }
	}
	export class SemanticIndexFailure {
	    video_id: number;
	    name: string;
	    code: string;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new SemanticIndexFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.name = source["name"];
	        this.code = source["code"];
	        this.error = source["error"];
	    }
	}
	export class SemanticIndexStatus {
	    available: boolean;
	    running: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    needs_rebuild: boolean;
	    model: string;
	    dimension: number;
	    generation: number;
	    total: number;
	    processed: number;
	    succeeded: number;
	    skipped: number;
	    failed: number;
	    current_video_id: number;
	    started_at?: string;
	    updated_at?: string;
	    failures: SemanticIndexFailure[];
	    unavailable: string;
	
	    static createFrom(source: any = {}) {
	        return new SemanticIndexStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.available = source["available"];
	        this.running = source["running"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.needs_rebuild = source["needs_rebuild"];
	        this.model = source["model"];
	        this.dimension = source["dimension"];
	        this.generation = source["generation"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.current_video_id = source["current_video_id"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.failures = this.convertValues(source["failures"], SemanticIndexFailure);
	        this.unavailable = source["unavailable"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SemanticSearchCoverage {
	    indexed: number;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new SemanticSearchCoverage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.indexed = source["indexed"];
	        this.total = source["total"];
	    }
	}
	export class SemanticSearchHit {
	    video: models.Video;
	    score: number;
	
	    static createFrom(source: any = {}) {
	        return new SemanticSearchHit(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], models.Video);
	        this.score = source["score"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SemanticSearchPage {
	    hits: SemanticSearchHit[];
	    coverage: SemanticSearchCoverage;
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new SemanticSearchPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.hits = this.convertValues(source["hits"], SemanticSearchHit);
	        this.coverage = this.convertValues(source["coverage"], SemanticSearchCoverage);
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SemanticSearchRequest {
	    query: string;
	    filter: LibraryFilter;
	    offset: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new SemanticSearchRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.query = source["query"];
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.offset = source["offset"];
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SemanticSimilarRequest {
	    video_id: number;
	    filter: LibraryFilter;
	    offset: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new SemanticSimilarRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.filter = this.convertValues(source["filter"], LibraryFilter);
	        this.offset = source["offset"];
	        this.limit = source["limit"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ShortVideoMergeClipInfo {
	    video_id: number;
	    name: string;
	    duration_seconds: number;
	    size_bytes: number;
	    width: number;
	    height: number;
	    display_width: number;
	    display_height: number;
	    rotation: number;
	    orientation: string;
	    codec: string;
	    frame_rate: string;
	    hdr: boolean;
	    recorded_at: string;
	    mod_time: string;
	    chapter_title: string;

	    static createFrom(source: any = {}) {
	        return new ShortVideoMergeClipInfo(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.name = source["name"];
	        this.duration_seconds = source["duration_seconds"];
	        this.size_bytes = source["size_bytes"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.display_width = source["display_width"];
	        this.display_height = source["display_height"];
	        this.rotation = source["rotation"];
	        this.orientation = source["orientation"];
	        this.codec = source["codec"];
	        this.frame_rate = source["frame_rate"];
	        this.hdr = source["hdr"];
	        this.recorded_at = source["recorded_at"];
	        this.mod_time = source["mod_time"];
	        this.chapter_title = source["chapter_title"];
	    }
	}
	export class ShortVideoMergeGroupPreview {
	    group_key: string;
	    label: string;
	    suggested_title: string;
	    suggested_output_name: string;
	    suggested_mode: string;
	    orientation: string;
	    hdr: boolean;
	    width: number;
	    height: number;
	    frame_rate: string;
	    video_ids: number[];
	    total_duration_seconds: number;
	    total_size_bytes: number;
	    fast_eligible: boolean;
	    fast_ineligible_reason: string;

	    static createFrom(source: any = {}) {
	        return new ShortVideoMergeGroupPreview(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.group_key = source["group_key"];
	        this.label = source["label"];
	        this.suggested_title = source["suggested_title"];
	        this.suggested_output_name = source["suggested_output_name"];
	        this.suggested_mode = source["suggested_mode"];
	        this.orientation = source["orientation"];
	        this.hdr = source["hdr"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.frame_rate = source["frame_rate"];
	        this.video_ids = source["video_ids"];
	        this.total_duration_seconds = source["total_duration_seconds"];
	        this.total_size_bytes = source["total_size_bytes"];
	        this.fast_eligible = source["fast_eligible"];
	        this.fast_ineligible_reason = source["fast_ineligible_reason"];
	    }
	}
	export class ShortVideoMergeDirPreview {
	    directory: string;
	    dir_name: string;
	    sort_by: string;
	    descending: boolean;
	    group_mode: string;
	    clips: ShortVideoMergeClipInfo[];
	    groups: ShortVideoMergeGroupPreview[];
	    ungrouped_video_ids: number[];

	    static createFrom(source: any = {}) {
	        return new ShortVideoMergeDirPreview(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = source["directory"];
	        this.dir_name = source["dir_name"];
	        this.sort_by = source["sort_by"];
	        this.descending = source["descending"];
	        this.group_mode = source["group_mode"];
	        this.clips = this.convertValues(source["clips"], ShortVideoMergeClipInfo);
	        this.groups = this.convertValues(source["groups"], ShortVideoMergeGroupPreview);
	        this.ungrouped_video_ids = source["ungrouped_video_ids"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ShortVideoMergeDirPreviewRequest {
	    directory: string;
	    max_duration_seconds: number;
	    sort_by: string;
	    descending: boolean;
	    group_mode: string;

	    static createFrom(source: any = {}) {
	        return new ShortVideoMergeDirPreviewRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = source["directory"];
	        this.max_duration_seconds = source["max_duration_seconds"];
	        this.sort_by = source["sort_by"];
	        this.descending = source["descending"];
	        this.group_mode = source["group_mode"];
	    }
	}
	export class ShortVideoMergeDirSummary {
	    directory: string;
	    name: string;
	    video_count: number;
	    total_duration_seconds: number;
	    total_size_bytes: number;
	    landscape_count: number;
	    portrait_count: number;
	    square_count: number;
	    unknown_orientation_count: number;

	    static createFrom(source: any = {}) {
	        return new ShortVideoMergeDirSummary(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = source["directory"];
	        this.name = source["name"];
	        this.video_count = source["video_count"];
	        this.total_duration_seconds = source["total_duration_seconds"];
	        this.total_size_bytes = source["total_size_bytes"];
	        this.landscape_count = source["landscape_count"];
	        this.portrait_count = source["portrait_count"];
	        this.square_count = source["square_count"];
	        this.unknown_orientation_count = source["unknown_orientation_count"];
	    }
	}
	export class ShortVideoMergeDiscoveryRequest {
	    max_duration_seconds: number;
	    min_count: number;
	    keyword: string;

	    static createFrom(source: any = {}) {
	        return new ShortVideoMergeDiscoveryRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.max_duration_seconds = source["max_duration_seconds"];
	        this.min_count = source["min_count"];
	        this.keyword = source["keyword"];
	    }
	}
	export class ShortVideoMergeDiscoveryResult {
	    max_duration_seconds: number;
	    min_count: number;
	    directories: ShortVideoMergeDirSummary[];

	    static createFrom(source: any = {}) {
	        return new ShortVideoMergeDiscoveryResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.max_duration_seconds = source["max_duration_seconds"];
	        this.min_count = source["min_count"];
	        this.directories = this.convertValues(source["directories"], ShortVideoMergeDirSummary);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}


	export class SortEditMergeSourcesRequest {
	    video_ids: number[];
	    sort_by: string;
	    descending: boolean;
	
	    static createFrom(source: any = {}) {
	        return new SortEditMergeSourcesRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_ids = source["video_ids"];
	        this.sort_by = source["sort_by"];
	        this.descending = source["descending"];
	    }
	}
	export class StagedSourceFailure {
	    id: number;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new StagedSourceFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.error = source["error"];
	    }
	}
	export class StagedSourceDeleteResult {
	    cleaned: number;
	    failed: StagedSourceFailure[];
	
	    static createFrom(source: any = {}) {
	        return new StagedSourceDeleteResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.cleaned = source["cleaned"];
	        this.failed = this.convertValues(source["failed"], StagedSourceFailure);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class StartChapterRequest {
	    request_id: string;
	    video_id: number;
	    input_mode?: string;
	    source_version: string;
	    subtitle_fingerprint: string;
	    analysis_id?: number;
	    analysis_fingerprint?: string;
	    reuse_analysis_seeds?: boolean;
	    expected_chapter_revision: number;
	    provider_revision: string;
	    scope: ChapterScope;
	    confirmed_scope: boolean;
	
	    static createFrom(source: any = {}) {
	        return new StartChapterRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.request_id = source["request_id"];
	        this.video_id = source["video_id"];
	        this.input_mode = source["input_mode"];
	        this.source_version = source["source_version"];
	        this.subtitle_fingerprint = source["subtitle_fingerprint"];
	        this.analysis_id = source["analysis_id"];
	        this.analysis_fingerprint = source["analysis_fingerprint"];
	        this.reuse_analysis_seeds = source["reuse_analysis_seeds"];
	        this.expected_chapter_revision = source["expected_chapter_revision"];
	        this.provider_revision = source["provider_revision"];
	        this.scope = this.convertValues(source["scope"], ChapterScope);
	        this.confirmed_scope = source["confirmed_scope"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class StartContentAnalysisRequest {
	    request_id: string;
	    video_id: number;
	    source_version: string;
	    subtitle_fingerprint: string;
	    quality_tier?: string;
	    purpose_revision: string;
	    confirmed_scope: boolean;
	    force_reanalyze?: boolean;

	    static createFrom(source: any = {}) {
	        return new StartContentAnalysisRequest(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.request_id = source["request_id"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.subtitle_fingerprint = source["subtitle_fingerprint"];
	        this.quality_tier = source["quality_tier"];
	        this.purpose_revision = source["purpose_revision"];
	        this.confirmed_scope = source["confirmed_scope"];
	        this.force_reanalyze = source["force_reanalyze"];
	    }
	}
	export class StorageGoalItem {
	    kind: string;
	    id: number;
	    title: string;
	    bytes: number;
	    reason: string;
	    reason_kind: string;
	    keeper_id: number;
	    keeper_title: string;
	    suggested: boolean;
	    is_favorite: boolean;
	    personal_rating?: number;
	
	    static createFrom(source: any = {}) {
	        return new StorageGoalItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.id = source["id"];
	        this.title = source["title"];
	        this.bytes = source["bytes"];
	        this.reason = source["reason"];
	        this.reason_kind = source["reason_kind"];
	        this.keeper_id = source["keeper_id"];
	        this.keeper_title = source["keeper_title"];
	        this.suggested = source["suggested"];
	        this.is_favorite = source["is_favorite"];
	        this.personal_rating = source["personal_rating"];
	    }
	}
	export class StorageGoalPlan {
	    epoch: string;
	    volume_id: string;
	    target_bytes: number;
	    available_bytes: number;
	    potential_bytes: number;
	    shortfall_bytes: number;
	    count: number;
	    items: StorageGoalItem[];
	    notices: string[];
	    truncated: boolean;
	    generated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new StorageGoalPlan(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.epoch = source["epoch"];
	        this.volume_id = source["volume_id"];
	        this.target_bytes = source["target_bytes"];
	        this.available_bytes = source["available_bytes"];
	        this.potential_bytes = source["potential_bytes"];
	        this.shortfall_bytes = source["shortfall_bytes"];
	        this.count = source["count"];
	        this.items = this.convertValues(source["items"], StorageGoalItem);
	        this.notices = source["notices"];
	        this.truncated = source["truncated"];
	        this.generated_at = source["generated_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class StorageReviewCandidate {
	    id: number;
	    kind: string;
	    keeper_id: number;
	
	    static createFrom(source: any = {}) {
	        return new StorageReviewCandidate(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.kind = source["kind"];
	        this.keeper_id = source["keeper_id"];
	    }
	}
	export class StorageReviewSnapshot {
	    analysis_key: string;
	    locked_ids: number[];
	    candidates: StorageReviewCandidate[];
	
	    static createFrom(source: any = {}) {
	        return new StorageReviewSnapshot(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.analysis_key = source["analysis_key"];
	        this.locked_ids = source["locked_ids"];
	        this.candidates = this.convertValues(source["candidates"], StorageReviewCandidate);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class StorageGoalRequest {
	    epoch: string;
	    volume_id: string;
	    target_bytes: number;
	    video_review?: StorageReviewSnapshot;
	    image_review?: StorageReviewSnapshot;
	
	    static createFrom(source: any = {}) {
	        return new StorageGoalRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.epoch = source["epoch"];
	        this.volume_id = source["volume_id"];
	        this.target_bytes = source["target_bytes"];
	        this.video_review = this.convertValues(source["video_review"], StorageReviewSnapshot);
	        this.image_review = this.convertValues(source["image_review"], StorageReviewSnapshot);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class StorageGoalVolume {
	    id: string;
	    label: string;
	    available_bytes: number;
	    media_bytes: number;
	    count: number;
	
	    static createFrom(source: any = {}) {
	        return new StorageGoalVolume(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.label = source["label"];
	        this.available_bytes = source["available_bytes"];
	        this.media_bytes = source["media_bytes"];
	        this.count = source["count"];
	    }
	}
	export class StorageGoalVolumes {
	    epoch: string;
	    items: StorageGoalVolume[];
	    sampled_at: string;
	
	    static createFrom(source: any = {}) {
	        return new StorageGoalVolumes(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.epoch = source["epoch"];
	        this.items = this.convertValues(source["items"], StorageGoalVolume);
	        this.sampled_at = source["sampled_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class StorageProbeCoverage {
	    probed: number;
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new StorageProbeCoverage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.probed = source["probed"];
	        this.total = source["total"];
	    }
	}
	export class StorageVideoItem {
	    id: number;
	    title: string;
	    path: string;
	    directory: string;
	    size: number;
	    duration: number;
	    width: number;
	    height: number;
	    codec: string;
	    bit_rate: number;
	    last_watched_at?: string;
	    added_at: string;
	    is_favorite: boolean;
	    personal_rating?: number;
	    estimated_size: number;
	    estimated_savings: number;
	
	    static createFrom(source: any = {}) {
	        return new StorageVideoItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.title = source["title"];
	        this.path = source["path"];
	        this.directory = source["directory"];
	        this.size = source["size"];
	        this.duration = source["duration"];
	        this.width = source["width"];
	        this.height = source["height"];
	        this.codec = source["codec"];
	        this.bit_rate = source["bit_rate"];
	        this.last_watched_at = source["last_watched_at"];
	        this.added_at = source["added_at"];
	        this.is_favorite = source["is_favorite"];
	        this.personal_rating = source["personal_rating"];
	        this.estimated_size = source["estimated_size"];
	        this.estimated_savings = source["estimated_savings"];
	    }
	}
	export class StorageVideoList {
	    count: number;
	    bytes: number;
	    savings: number;
	    items: StorageVideoItem[];
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new StorageVideoList(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.count = source["count"];
	        this.bytes = source["bytes"];
	        this.savings = source["savings"];
	        this.items = this.convertValues(source["items"], StorageVideoItem);
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class StorageUnwatchedCriteria {
	    min_bytes: number;
	    months: number;
	    cutoff: string;
	
	    static createFrom(source: any = {}) {
	        return new StorageUnwatchedCriteria(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.min_bytes = source["min_bytes"];
	        this.months = source["months"];
	        this.cutoff = source["cutoff"];
	    }
	}
	export class StorageTotals {
	    count: number;
	    bytes: number;
	
	    static createFrom(source: any = {}) {
	        return new StorageTotals(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.count = source["count"];
	        this.bytes = source["bytes"];
	    }
	}
	export class StorageReport {
	    generated_at: string;
	    videos: StorageTotals;
	    images: StorageTotals;
	    probe: StorageProbeCoverage;
	    by_codec: LibraryStatsBucket[];
	    by_resolution: LibraryStatsBucket[];
	    by_directory: LibraryStatsBucket[];
	    unwatched_criteria: StorageUnwatchedCriteria;
	    unwatched: StorageVideoList;
	    transcode: StorageVideoList;
	
	    static createFrom(source: any = {}) {
	        return new StorageReport(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.generated_at = source["generated_at"];
	        this.videos = this.convertValues(source["videos"], StorageTotals);
	        this.images = this.convertValues(source["images"], StorageTotals);
	        this.probe = this.convertValues(source["probe"], StorageProbeCoverage);
	        this.by_codec = this.convertValues(source["by_codec"], LibraryStatsBucket);
	        this.by_resolution = this.convertValues(source["by_resolution"], LibraryStatsBucket);
	        this.by_directory = this.convertValues(source["by_directory"], LibraryStatsBucket);
	        this.unwatched_criteria = this.convertValues(source["unwatched_criteria"], StorageUnwatchedCriteria);
	        this.unwatched = this.convertValues(source["unwatched"], StorageVideoList);
	        this.transcode = this.convertValues(source["transcode"], StorageVideoList);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class StorageReportRequest {
	    unwatched_min_bytes: number;
	    unwatched_months: number;
	    unwatched_limit: number;
	    transcode_limit: number;
	
	    static createFrom(source: any = {}) {
	        return new StorageReportRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.unwatched_min_bytes = source["unwatched_min_bytes"];
	        this.unwatched_months = source["unwatched_months"];
	        this.unwatched_limit = source["unwatched_limit"];
	        this.transcode_limit = source["transcode_limit"];
	    }
	}
	
	
	
	
	
	
	export class SubtitleBackup {
	    id: string;
	    created_at: string;
	    size: number;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleBackup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.created_at = source["created_at"];
	        this.size = source["size"];
	    }
	}
	export class SubtitleConvertResult {
	    encoding: string;
	    backup_id?: string;
	    fingerprint?: SubtitleFingerprint;
	    warnings?: string[];
	    error_code?: string;
	    message?: string;
	    detected_encoding?: string;
	    candidates?: subtitleparser.EncodingCandidate[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleConvertResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.encoding = source["encoding"];
	        this.backup_id = source["backup_id"];
	        this.fingerprint = this.convertValues(source["fingerprint"], SubtitleFingerprint);
	        this.warnings = source["warnings"];
	        this.error_code = source["error_code"];
	        this.message = source["message"];
	        this.detected_encoding = source["detected_encoding"];
	        this.candidates = this.convertValues(source["candidates"], subtitleparser.EncodingCandidate);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SubtitleEditDocument {
	    video_id: number;
	    fingerprint: SubtitleFingerprint;
	    entries: subtitleparser.EditorSegment[];
	    issues: subtitleparser.DocumentIssue[];
	    error_code?: string;
	    message?: string;
	    detected_encoding?: string;
	    candidates?: subtitleparser.EncodingCandidate[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleEditDocument(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.fingerprint = this.convertValues(source["fingerprint"], SubtitleFingerprint);
	        this.entries = this.convertValues(source["entries"], subtitleparser.EditorSegment);
	        this.issues = this.convertValues(source["issues"], subtitleparser.DocumentIssue);
	        this.error_code = source["error_code"];
	        this.message = source["message"];
	        this.detected_encoding = source["detected_encoding"];
	        this.candidates = this.convertValues(source["candidates"], subtitleparser.EncodingCandidate);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SubtitleEngineStatus {
	    engine: string;
	    display_name: string;
	    supported: boolean;
	    available: boolean;
	    needs_prepare: boolean;
	    prepare_mode: string;
	    reason_code: string;
	    source_lang_mode: string;
	    reason_message: string;
	    prepare_hint: string;
	    languages: AppleLanguage[];
	    translation_languages: AppleLanguage[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleEngineStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.engine = source["engine"];
	        this.display_name = source["display_name"];
	        this.supported = source["supported"];
	        this.available = source["available"];
	        this.needs_prepare = source["needs_prepare"];
	        this.prepare_mode = source["prepare_mode"];
	        this.reason_code = source["reason_code"];
	        this.source_lang_mode = source["source_lang_mode"];
	        this.reason_message = source["reason_message"];
	        this.prepare_hint = source["prepare_hint"];
	        this.languages = this.convertValues(source["languages"], AppleLanguage);
	        this.translation_languages = this.convertValues(source["translation_languages"], AppleLanguage);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SubtitleExtractConfirm {
	    token: string;
	    video_id: number;
	    source_version: string;
	    track_index: number;
	    target_fingerprint: SubtitleFingerprint;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleExtractConfirm(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.token = source["token"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.track_index = source["track_index"];
	        this.target_fingerprint = this.convertValues(source["target_fingerprint"], SubtitleFingerprint);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SubtitleExtractPreview {
	    token: string;
	    video_id: number;
	    source_version: string;
	    track_index: number;
	    target_fingerprint: SubtitleFingerprint;
	    entries: subtitleparser.EditorSegment[];
	    expires_at: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleExtractPreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.token = source["token"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.track_index = source["track_index"];
	        this.target_fingerprint = this.convertValues(source["target_fingerprint"], SubtitleFingerprint);
	        this.entries = this.convertValues(source["entries"], subtitleparser.EditorSegment);
	        this.expires_at = source["expires_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SubtitleExtractRequest {
	    video_id: number;
	    source_version: string;
	    track_index: number;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleExtractRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.track_index = source["track_index"];
	    }
	}
	
	export class SubtitleGenerateRequest {
	    video_id: number;
	    video_name?: string;
	    engine: string;
	    source_lang: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleGenerateRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.video_name = source["video_name"];
	        this.engine = source["engine"];
	        this.source_lang = source["source_lang"];
	    }
	}
	export class SubtitleGenerateResult {
	    status: string;
	    video_id: number;
	    path?: string;
	    message?: string;
	    validation_code?: string;
	    force_eligible?: boolean;
	    engine?: string;
	    source_lang?: string;
	    warnings?: string[];
	    translation_status?: string;
	    error_code?: string;
	    pending_retained?: boolean;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleGenerateResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.video_id = source["video_id"];
	        this.path = source["path"];
	        this.message = source["message"];
	        this.validation_code = source["validation_code"];
	        this.force_eligible = source["force_eligible"];
	        this.engine = source["engine"];
	        this.source_lang = source["source_lang"];
	        this.warnings = source["warnings"];
	        this.translation_status = source["translation_status"];
	        this.error_code = source["error_code"];
	        this.pending_retained = source["pending_retained"];
	    }
	}
	export class SubtitleIndexSyncStatus {
	    running: boolean;
	    last_synced_at?: string;
	    checked: number;
	    error?: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleIndexSyncStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.last_synced_at = source["last_synced_at"];
	        this.checked = source["checked"];
	        this.error = source["error"];
	    }
	}
	export class SubtitleInterruptedJobs {
	    count: number;
	    job_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleInterruptedJobs(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.count = source["count"];
	        this.job_ids = source["job_ids"];
	    }
	}
	export class SubtitleJobResolveResult {
	    job_id: number;
	    action: string;
	    status: string;
	    error_code?: string;
	    message?: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleJobResolveResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.job_id = source["job_id"];
	        this.action = source["action"];
	        this.status = source["status"];
	        this.error_code = source["error_code"];
	        this.message = source["message"];
	    }
	}
	export class SubtitleOverwriteSharedVideo {
	    id: number;
	    name: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleOverwriteSharedVideo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.name = source["name"];
	    }
	}
	export class SubtitleOverwriteInfo {
	    exists: boolean;
	    shared_with: SubtitleOverwriteSharedVideo[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleOverwriteInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.exists = source["exists"];
	        this.shared_with = this.convertValues(source["shared_with"], SubtitleOverwriteSharedVideo);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class SubtitleQueueTask {
	    task_id: number;
	    video_id: number;
	    video_name: string;
	    engine: string;
	    source_lang: string;
	    status: string;
	    position: number;
	    force_generate: boolean;
	    can_cancel: boolean;
	    enqueued_at: string;
	    started_at?: string;
	    finished_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleQueueTask(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.task_id = source["task_id"];
	        this.video_id = source["video_id"];
	        this.video_name = source["video_name"];
	        this.engine = source["engine"];
	        this.source_lang = source["source_lang"];
	        this.status = source["status"];
	        this.position = source["position"];
	        this.force_generate = source["force_generate"];
	        this.can_cancel = source["can_cancel"];
	        this.enqueued_at = source["enqueued_at"];
	        this.started_at = source["started_at"];
	        this.finished_at = source["finished_at"];
	    }
	}
	export class SubtitleQueueSnapshot {
	    active_task?: SubtitleQueueTask;
	    queued_tasks: SubtitleQueueTask[];
	    total: number;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleQueueSnapshot(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.active_task = this.convertValues(source["active_task"], SubtitleQueueTask);
	        this.queued_tasks = this.convertValues(source["queued_tasks"], SubtitleQueueTask);
	        this.total = source["total"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class SubtitleRestoreResult {
	    backup_id?: string;
	    warnings?: string[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleRestoreResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.backup_id = source["backup_id"];
	        this.warnings = source["warnings"];
	    }
	}
	export class SubtitleRetranslateEntry {
	    client_id: string;
	    text: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleRetranslateEntry(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.client_id = source["client_id"];
	        this.text = source["text"];
	    }
	}
	export class SubtitleRetranslateRequest {
	    video_id: number;
	    source_lang: string;
	    target_lang: string;
	    mode: string;
	    entries: SubtitleRetranslateEntry[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleRetranslateRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.source_lang = source["source_lang"];
	        this.target_lang = source["target_lang"];
	        this.mode = source["mode"];
	        this.entries = this.convertValues(source["entries"], SubtitleRetranslateEntry);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SubtitleRetranslateResult {
	    entries: SubtitleRetranslateEntry[];
	    warnings?: string[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleRetranslateResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.entries = this.convertValues(source["entries"], SubtitleRetranslateEntry);
	        this.warnings = source["warnings"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SubtitleSaveRequest {
	    video_id: number;
	    fingerprint: SubtitleFingerprint;
	    entries: subtitleparser.EditorSegment[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleSaveRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.fingerprint = this.convertValues(source["fingerprint"], SubtitleFingerprint);
	        this.entries = this.convertValues(source["entries"], subtitleparser.EditorSegment);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SubtitleSaveResult {
	    status: string;
	    fingerprint?: SubtitleFingerprint;
	    issues?: subtitleparser.EditorValidationIssue[];
	    first_issue_entry_index?: number;
	    first_issue_client_id?: string;
	    error_code?: string;
	    message?: string;
	    backup_id?: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleSaveResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.fingerprint = this.convertValues(source["fingerprint"], SubtitleFingerprint);
	        this.issues = this.convertValues(source["issues"], subtitleparser.EditorValidationIssue);
	        this.first_issue_entry_index = source["first_issue_entry_index"];
	        this.first_issue_client_id = source["first_issue_client_id"];
	        this.error_code = source["error_code"];
	        this.message = source["message"];
	        this.backup_id = source["backup_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class SubtitleTranslateRequest {
	    video_id: number;
	    source_lang: string;
	    target_lang: string;
	    mode: string;
	
	    static createFrom(source: any = {}) {
	        return new SubtitleTranslateRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.source_lang = source["source_lang"];
	        this.target_lang = source["target_lang"];
	        this.mode = source["mode"];
	    }
	}
	export class SubtitleTranslateResult {
	    video_id: number;
	    path: string;
	    mode: string;
	    target_lang: string;
	    entries: number;
	    warnings?: string[];
	    backup_id?: string;
	    error_code?: string;
	    message?: string;
	    detected_encoding?: string;
	    candidates?: subtitleparser.EncodingCandidate[];
	
	    static createFrom(source: any = {}) {
	        return new SubtitleTranslateResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.path = source["path"];
	        this.mode = source["mode"];
	        this.target_lang = source["target_lang"];
	        this.entries = source["entries"];
	        this.warnings = source["warnings"];
	        this.backup_id = source["backup_id"];
	        this.error_code = source["error_code"];
	        this.message = source["message"];
	        this.detected_encoding = source["detected_encoding"];
	        this.candidates = this.convertValues(source["candidates"], subtitleparser.EncodingCandidate);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TagMergePreferencePreview {
	    token: string;
	    effect: string;
	    has_feedback: boolean;
	
	    static createFrom(source: any = {}) {
	        return new TagMergePreferencePreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.token = source["token"];
	        this.effect = source["effect"];
	        this.has_feedback = source["has_feedback"];
	    }
	}
	export class TagMergePreviewResult {
	    status: string;
	    data?: TagMergePreferencePreview;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new TagMergePreviewResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], TagMergePreferencePreview);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TagPersonConversionPreview {
	    tag_id: number;
	    tag_name: string;
	    video_count: number;
	    image_count: number;
	    people: models.Person[];
	
	    static createFrom(source: any = {}) {
	        return new TagPersonConversionPreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.tag_id = source["tag_id"];
	        this.tag_name = source["tag_name"];
	        this.video_count = source["video_count"];
	        this.image_count = source["image_count"];
	        this.people = this.convertValues(source["people"], models.Person);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TagPersonConversionRecord {
	    id: number;
	    tag_id: number;
	    tag_name: string;
	    person_id: number;
	    person_name: string;
	    person_created: boolean;
	    video_count: number;
	    image_count: number;
	    state: string;
	    undoable: boolean;
	    created_at: string;
	    undone_at?: string;
	
	    static createFrom(source: any = {}) {
	        return new TagPersonConversionRecord(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.tag_id = source["tag_id"];
	        this.tag_name = source["tag_name"];
	        this.person_id = source["person_id"];
	        this.person_name = source["person_name"];
	        this.person_created = source["person_created"];
	        this.video_count = source["video_count"];
	        this.image_count = source["image_count"];
	        this.state = source["state"];
	        this.undoable = source["undoable"];
	        this.created_at = source["created_at"];
	        this.undone_at = source["undone_at"];
	    }
	}
	export class TagPersonConversionRequest {
	    tag_id: number;
	    tag_name: string;
	    target_person_id: number;
	    create_new: boolean;
	
	    static createFrom(source: any = {}) {
	        return new TagPersonConversionRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.tag_id = source["tag_id"];
	        this.tag_name = source["tag_name"];
	        this.target_person_id = source["target_person_id"];
	        this.create_new = source["create_new"];
	    }
	}
	export class TagPersonConversionResult {
	    conversion_id: number;
	    person: models.Person;
	    video_count: number;
	    image_count: number;
	
	    static createFrom(source: any = {}) {
	        return new TagPersonConversionResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.conversion_id = source["conversion_id"];
	        this.person = this.convertValues(source["person"], models.Person);
	        this.video_count = source["video_count"];
	        this.image_count = source["image_count"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TagPersonConversionUndoResult {
	    conversion_id: number;
	    tag: models.Tag;
	    video_count: number;
	    image_count: number;
	    person_deleted: boolean;
	
	    static createFrom(source: any = {}) {
	        return new TagPersonConversionUndoResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.conversion_id = source["conversion_id"];
	        this.tag = this.convertValues(source["tag"], models.Tag);
	        this.video_count = source["video_count"];
	        this.image_count = source["image_count"];
	        this.person_deleted = source["person_deleted"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TaskFailureListRequest {
	    task_key: string;
	    run_id: number;
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new TaskFailureListRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.task_key = source["task_key"];
	        this.run_id = source["run_id"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class TaskFailurePage {
	    item_states?: Record<number, string>;
	    active_total: number;
	    items: models.TaskFailureItem[];
	    total: number;
	    next_cursor: number;
	    records_complete: boolean;
	
	    static createFrom(source: any = {}) {
	        return new TaskFailurePage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.item_states = source["item_states"];
	        this.active_total = source["active_total"];
	        this.items = this.convertValues(source["items"], models.TaskFailureItem);
	        this.total = source["total"];
	        this.next_cursor = source["next_cursor"];
	        this.records_complete = source["records_complete"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TaskFailureRetryItemResult {
	    item_id: number;
	    media_id: number;
	    status: string;
	    reason: string;
	
	    static createFrom(source: any = {}) {
	        return new TaskFailureRetryItemResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.item_id = source["item_id"];
	        this.media_id = source["media_id"];
	        this.status = source["status"];
	        this.reason = source["reason"];
	    }
	}
	export class TaskFailureRetryPage {
	    operation_id: string;
	    state: string;
	    total: number;
	    accepted: number;
	    skipped: number;
	    failed: number;
	    items: TaskFailureRetryItemResult[];
	    next_offset: number;
	
	    static createFrom(source: any = {}) {
	        return new TaskFailureRetryPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.operation_id = source["operation_id"];
	        this.state = source["state"];
	        this.total = source["total"];
	        this.accepted = source["accepted"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.items = this.convertValues(source["items"], TaskFailureRetryItemResult);
	        this.next_offset = source["next_offset"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TaskFailureRetryPreview {
	    token: string;
	    eligible_count: number;
	    skipped_count: number;
	    expires_at: string;
	
	    static createFrom(source: any = {}) {
	        return new TaskFailureRetryPreview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.token = source["token"];
	        this.eligible_count = source["eligible_count"];
	        this.skipped_count = source["skipped_count"];
	        this.expires_at = source["expires_at"];
	    }
	}
	export class TaskFailureRetryRequest {
	    run_id: number;
	    item_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new TaskFailureRetryRequest(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.run_id = source["run_id"];
	        this.item_ids = source["item_ids"];
	    }
	}
	
	export class TechnicalBackfillFailure {
	    video_id: number;
	    name: string;
	    error: string;
	
	    static createFrom(source: any = {}) {
	        return new TechnicalBackfillFailure(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.name = source["name"];
	        this.error = source["error"];
	    }
	}
	export class TechnicalBackfillStatus {
	    running: boolean;
	    preparing: boolean;
	    cancelled: boolean;
	    completed: boolean;
	    total: number;
	    processed: number;
	    succeeded: number;
	    skipped: number;
	    failed: number;
	    current_video_id: number;
	    current_video_name: string;
	    started_at?: string;
	    updated_at?: string;
	    failures: TechnicalBackfillFailure[];
	    gate: TaskGateState;
	
	    static createFrom(source: any = {}) {
	        return new TechnicalBackfillStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.running = source["running"];
	        this.preparing = source["preparing"];
	        this.cancelled = source["cancelled"];
	        this.completed = source["completed"];
	        this.total = source["total"];
	        this.processed = source["processed"];
	        this.succeeded = source["succeeded"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.current_video_id = source["current_video_id"];
	        this.current_video_name = source["current_video_name"];
	        this.started_at = source["started_at"];
	        this.updated_at = source["updated_at"];
	        this.failures = this.convertValues(source["failures"], TechnicalBackfillFailure);
	        this.gate = this.convertValues(source["gate"], TaskGateState);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TechnicalSnapshotStatus {
	    state: string;
	    is_stale: boolean;
	    has_error: boolean;
	
	    static createFrom(source: any = {}) {
	        return new TechnicalSnapshotStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.state = source["state"];
	        this.is_stale = source["is_stale"];
	        this.has_error = source["has_error"];
	    }
	}
	export class TextAIStatus {
	    query_enabled: boolean;
	    summary_enabled: boolean;
	    available: boolean;
	    provider: string;
	    model: string;
	    provider_revision: string;
	    summary_revision: string;
	    reason: string;
	
	    static createFrom(source: any = {}) {
	        return new TextAIStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.query_enabled = source["query_enabled"];
	        this.summary_enabled = source["summary_enabled"];
	        this.available = source["available"];
	        this.provider = source["provider"];
	        this.model = source["model"];
	        this.provider_revision = source["provider_revision"];
	        this.summary_revision = source["summary_revision"];
	        this.reason = source["reason"];
	    }
	}
	export class TextAIStatusResult {
	    status: string;
	    data?: TextAIStatus;
	    error?: ExperienceError;
	
	    static createFrom(source: any = {}) {
	        return new TextAIStatusResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], TextAIStatus);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class TimelineEventView {
	    event_seq: number;
	    start_ms: number;
	    end_ms: number;
	    representative_ms: number;
	    title: string;
	    description: string;
	    visual_facts: string[];
	    ocr_texts: string[];
	    audio_cues: string[];
	    scene_setting: string;
	    mood: string;
	    importance: number;
	    is_highlight: boolean;
	    highlight_reason: string;
	    chapter_boundary_hint: boolean;
	    zoom_refined: boolean;

	    static createFrom(source: any = {}) {
	        return new TimelineEventView(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.event_seq = source["event_seq"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.representative_ms = source["representative_ms"];
	        this.title = source["title"];
	        this.description = source["description"];
	        this.visual_facts = source["visual_facts"];
	        this.ocr_texts = source["ocr_texts"];
	        this.audio_cues = source["audio_cues"];
	        this.scene_setting = source["scene_setting"];
	        this.mood = source["mood"];
	        this.importance = source["importance"];
	        this.is_highlight = source["is_highlight"];
	        this.highlight_reason = source["highlight_reason"];
	        this.chapter_boundary_hint = source["chapter_boundary_hint"];
	        this.zoom_refined = source["zoom_refined"];
	    }
	}
	export class TonightSuggestion {
	    video: models.Video;
	    reasons: string[];
	
	    static createFrom(source: any = {}) {
	        return new TonightSuggestion(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], models.Video);
	        this.reasons = source["reasons"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TrashEntryView {
	    id: number;
	    kind: string;
	    entity_id: number;
	    name: string;
	    original_path: string;
	    trash_path: string;
	    file_moved: boolean;
	    file_size: number;
	    state: string;
	    mode: string;
	    deleted_by: string;
	    delete_batch_id: string;
	    last_error: string;
	    created_at: string;
	    put_back: boolean;
	    claimed_by_active: boolean;
	    original_symlink: boolean;
	    actions: string[];
	
	    static createFrom(source: any = {}) {
	        return new TrashEntryView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.kind = source["kind"];
	        this.entity_id = source["entity_id"];
	        this.name = source["name"];
	        this.original_path = source["original_path"];
	        this.trash_path = source["trash_path"];
	        this.file_moved = source["file_moved"];
	        this.file_size = source["file_size"];
	        this.state = source["state"];
	        this.mode = source["mode"];
	        this.deleted_by = source["deleted_by"];
	        this.delete_batch_id = source["delete_batch_id"];
	        this.last_error = source["last_error"];
	        this.created_at = source["created_at"];
	        this.put_back = source["put_back"];
	        this.claimed_by_active = source["claimed_by_active"];
	        this.original_symlink = source["original_symlink"];
	        this.actions = source["actions"];
	    }
	}
	export class TrashFilter {
	    kind: string;
	    mode: string;
	    deleted_by: string;
	    query: string;
	    cursor_id: number;
	    limit: number;
	
	    static createFrom(source: any = {}) {
	        return new TrashFilter(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.kind = source["kind"];
	        this.mode = source["mode"];
	        this.deleted_by = source["deleted_by"];
	        this.query = source["query"];
	        this.cursor_id = source["cursor_id"];
	        this.limit = source["limit"];
	    }
	}
	export class TrashKindUsage {
	    count: number;
	    bytes_in_trash: number;
	    gone_count: number;
	    legacy_count: number;
	    legacy_bytes: number;
	
	    static createFrom(source: any = {}) {
	        return new TrashKindUsage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.count = source["count"];
	        this.bytes_in_trash = source["bytes_in_trash"];
	        this.gone_count = source["gone_count"];
	        this.legacy_count = source["legacy_count"];
	        this.legacy_bytes = source["legacy_bytes"];
	    }
	}
	export class TrashPage {
	    items: TrashEntryView[];
	    next_cursor: number;
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new TrashPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], TrashEntryView);
	        this.next_cursor = source["next_cursor"];
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TrashStagedUsage {
	    count: number;
	    bytes: number;
	
	    static createFrom(source: any = {}) {
	        return new TrashStagedUsage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.count = source["count"];
	        this.bytes = source["bytes"];
	    }
	}
	export class TrashUsage {
	    video: TrashKindUsage;
	    image: TrashKindUsage;
	    staged: TrashStagedUsage;
	
	    static createFrom(source: any = {}) {
	        return new TrashUsage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], TrashKindUsage);
	        this.image = this.convertValues(source["image"], TrashKindUsage);
	        this.staged = this.convertValues(source["staged"], TrashStagedUsage);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class VersionGroupDetail {
	    group_id: number;
	    title: string;
	    revision: number;
	    member_count: number;
	    watched_count: number;
	    rated_count: number;
	    min_rating?: number;
	    max_rating?: number;
	    members: VersionGroupMember[];
	    deleted_member_count: number;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new VersionGroupDetail(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.group_id = source["group_id"];
	        this.title = source["title"];
	        this.revision = source["revision"];
	        this.member_count = source["member_count"];
	        this.watched_count = source["watched_count"];
	        this.rated_count = source["rated_count"];
	        this.min_rating = source["min_rating"];
	        this.max_rating = source["max_rating"];
	        this.members = this.convertValues(source["members"], VersionGroupMember);
	        this.deleted_member_count = source["deleted_member_count"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class VersionGroupPage {
	    items: VersionGroupDetail[];
	    has_more: boolean;
	    next_cursor_id: number;
	
	    static createFrom(source: any = {}) {
	        return new VersionGroupPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], VersionGroupDetail);
	        this.has_more = source["has_more"];
	        this.next_cursor_id = source["next_cursor_id"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VersionGroupSuggestion {
	    video_ids: number[];
	    members: VersionGroupMember[];
	    latest_relation_at: string;
	
	    static createFrom(source: any = {}) {
	        return new VersionGroupSuggestion(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_ids = source["video_ids"];
	        this.members = this.convertValues(source["members"], VersionGroupMember);
	        this.latest_relation_at = source["latest_relation_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class VideoArtworkStatus {
	    has_poster: boolean;
	    has_fanart: boolean;
	
	    static createFrom(source: any = {}) {
	        return new VideoArtworkStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.has_poster = source["has_poster"];
	        this.has_fanart = source["has_fanart"];
	    }
	}
	
	export class VideoContentAnalysisView {
	    id: number;
	    video_id: number;
	    revision: number;
	    freshness: string;
	    source_version: string;
	    subtitle_fingerprint: string;
	    analysis_fingerprint: string;
	    duration_ms: number;
	    analysis_mode: string;
	    quality_tier: string;
	    pipeline_version: string;
	    vision_model: string;
	    text_model: string;
	    one_line_summary: string;
	    full_summary: string;
	    key_takeaways: string[];
	    events: TimelineEventView[];
	    highlights: TimelineEventView[];
	    chapter_seeds: ContentChapterSeed[];
	    facets: ContentFacetView[];
	    tag_evidence: ContentTagEvidence[];
	    is_partial: boolean;
	    coverage_ratio: number;
	    missing_ranges: TimeIntervalMS[];
	    warnings: string[];
	    analyzed_at: string;

	    static createFrom(source: any = {}) {
	        return new VideoContentAnalysisView(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_id = source["video_id"];
	        this.revision = source["revision"];
	        this.freshness = source["freshness"];
	        this.source_version = source["source_version"];
	        this.subtitle_fingerprint = source["subtitle_fingerprint"];
	        this.analysis_fingerprint = source["analysis_fingerprint"];
	        this.duration_ms = source["duration_ms"];
	        this.analysis_mode = source["analysis_mode"];
	        this.quality_tier = source["quality_tier"];
	        this.pipeline_version = source["pipeline_version"];
	        this.vision_model = source["vision_model"];
	        this.text_model = source["text_model"];
	        this.one_line_summary = source["one_line_summary"];
	        this.full_summary = source["full_summary"];
	        this.key_takeaways = source["key_takeaways"];
	        this.events = this.convertValues(source["events"], TimelineEventView);
	        this.highlights = this.convertValues(source["highlights"], TimelineEventView);
	        this.chapter_seeds = this.convertValues(source["chapter_seeds"], ContentChapterSeed);
	        this.facets = this.convertValues(source["facets"], ContentFacetView);
	        this.tag_evidence = this.convertValues(source["tag_evidence"], ContentTagEvidence);
	        this.is_partial = source["is_partial"];
	        this.coverage_ratio = source["coverage_ratio"];
	        this.missing_ranges = this.convertValues(source["missing_ranges"], TimeIntervalMS);
	        this.warnings = source["warnings"];
	        this.analyzed_at = source["analyzed_at"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VideoContentAnalysisResult {
	    status: string;
	    data?: VideoContentAnalysisView;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new VideoContentAnalysisResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], VideoContentAnalysisView);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

	export class VideoDetails {
	    video: models.Video;
	    effective_title: string;
	    people: PersonListItem[];
	    collections: CollectionListItem[];
	    technical_metadata?: models.VideoTechnicalMetadata;
	    streams: models.MediaStream[];
	    external_subtitle?: ExternalSubtitleDetails;
	    technical_status: TechnicalSnapshotStatus;
	    artwork: VideoArtworkStatus;
	
	    static createFrom(source: any = {}) {
	        return new VideoDetails(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], models.Video);
	        this.effective_title = source["effective_title"];
	        this.people = this.convertValues(source["people"], PersonListItem);
	        this.collections = this.convertValues(source["collections"], CollectionListItem);
	        this.technical_metadata = this.convertValues(source["technical_metadata"], models.VideoTechnicalMetadata);
	        this.streams = this.convertValues(source["streams"], models.MediaStream);
	        this.external_subtitle = this.convertValues(source["external_subtitle"], ExternalSubtitleDetails);
	        this.technical_status = this.convertValues(source["technical_status"], TechnicalSnapshotStatus);
	        this.artwork = this.convertValues(source["artwork"], VideoArtworkStatus);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VideoDetailsUpdate {
	    video_id: number;
	    display_title: string;
	    original_title: string;
	    description: string;
	    personal_rating?: number;
	    year?: number;
	    person_ids: number[];
	    collection_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new VideoDetailsUpdate(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.display_title = source["display_title"];
	        this.original_title = source["original_title"];
	        this.description = source["description"];
	        this.personal_rating = source["personal_rating"];
	        this.year = source["year"];
	        this.person_ids = source["person_ids"];
	        this.collection_ids = source["collection_ids"];
	    }
	}
	export class VideoEditStatus {
	    worker_running: boolean;
	    current_project_id: number;
	    current_item_id: number;
	    analyzing_project_id: number;
	    analysis_progress: number;
	    queued_items: number;
	    running_items: number;
	
	    static createFrom(source: any = {}) {
	        return new VideoEditStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.worker_running = source["worker_running"];
	        this.current_project_id = source["current_project_id"];
	        this.current_item_id = source["current_item_id"];
	        this.analyzing_project_id = source["analyzing_project_id"];
	        this.analysis_progress = source["analysis_progress"];
	        this.queued_items = source["queued_items"];
	        this.running_items = source["running_items"];
	    }
	}
	export class VideoQAZoomSuggestion {
	    start_ms: number;
	    end_ms: number;
	    reason?: string;

	    static createFrom(source: any = {}) {
	        return new VideoQAZoomSuggestion(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.reason = source["reason"];
	    }
	}
	export class VideoQACitation {
	    ref_type: string;
	    ref_id: number;
	    start_ms: number;
	    end_ms: number;
	    label: string;
	    clamped?: boolean;
	    frame_url: string;

	    static createFrom(source: any = {}) {
	        return new VideoQACitation(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.ref_type = source["ref_type"];
	        this.ref_id = source["ref_id"];
	        this.start_ms = source["start_ms"];
	        this.end_ms = source["end_ms"];
	        this.label = source["label"];
	        this.clamped = source["clamped"];
	        this.frame_url = source["frame_url"];
	    }
	}
	export class VideoQAAnswer {
	    request_id: string;
	    session_id: string;
	    turn_id: string;
	    video_id: number;
	    source_version: string;
	    answer: string;
	    grounded: boolean;
	    citations: VideoQACitation[];
	    dropped_citations?: number;
	    needs_visual_zoom: boolean;
	    suggested_zoom_ranges?: VideoQAZoomSuggestion[];
	    estimated_zoom_frames?: number;
	    used_visual_zoom: boolean;
	    visual_frames_sent?: number;
	    model: string;
	    notices?: string[];
	    created_at: string;

	    static createFrom(source: any = {}) {
	        return new VideoQAAnswer(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.request_id = source["request_id"];
	        this.session_id = source["session_id"];
	        this.turn_id = source["turn_id"];
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	        this.answer = source["answer"];
	        this.grounded = source["grounded"];
	        this.citations = this.convertValues(source["citations"], VideoQACitation);
	        this.dropped_citations = source["dropped_citations"];
	        this.needs_visual_zoom = source["needs_visual_zoom"];
	        this.suggested_zoom_ranges = this.convertValues(source["suggested_zoom_ranges"], VideoQAZoomSuggestion);
	        this.estimated_zoom_frames = source["estimated_zoom_frames"];
	        this.used_visual_zoom = source["used_visual_zoom"];
	        this.visual_frames_sent = source["visual_frames_sent"];
	        this.model = source["model"];
	        this.notices = source["notices"];
	        this.created_at = source["created_at"];
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VideoQAAnswerResult {
	    status: string;
	    data?: VideoQAAnswer;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new VideoQAAnswerResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], VideoQAAnswer);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VideoQABookmarkResult {
	    status: string;
	    data?: BookmarkDTO;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new VideoQABookmarkResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], BookmarkDTO);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VideoQACancelState {
	    request_id: string;
	    status: string;

	    static createFrom(source: any = {}) {
	        return new VideoQACancelState(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.request_id = source["request_id"];
	        this.status = source["status"];
	    }
	}
	export class VideoQACancelResult {
	    status: string;
	    data?: VideoQACancelState;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new VideoQACancelResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], VideoQACancelState);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}


	export class VideoQAPreparation {
	    video_id: number;
	    title: string;
	    duration_ms: number;
	    source_version: string;
	    can_ask: boolean;
	    unavailable_reason?: string;
	    context_mode: string;
	    has_saved_analysis: boolean;
	    analysis_stale: boolean;
	    analysis_id?: number;
	    analysis_fingerprint?: string;
	    subtitle_fingerprint?: string;
	    event_count: number;
	    subtitle_segment_count: number;
	    estimated_context_chars: number;
	    provider: string;
	    model: string;
	    provider_revision: string;
	    vision_zoom_available: boolean;
	    vision_provider?: string;
	    vision_model?: string;
	    vision_revision?: string;

	    static createFrom(source: any = {}) {
	        return new VideoQAPreparation(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.title = source["title"];
	        this.duration_ms = source["duration_ms"];
	        this.source_version = source["source_version"];
	        this.can_ask = source["can_ask"];
	        this.unavailable_reason = source["unavailable_reason"];
	        this.context_mode = source["context_mode"];
	        this.has_saved_analysis = source["has_saved_analysis"];
	        this.analysis_stale = source["analysis_stale"];
	        this.analysis_id = source["analysis_id"];
	        this.analysis_fingerprint = source["analysis_fingerprint"];
	        this.subtitle_fingerprint = source["subtitle_fingerprint"];
	        this.event_count = source["event_count"];
	        this.subtitle_segment_count = source["subtitle_segment_count"];
	        this.estimated_context_chars = source["estimated_context_chars"];
	        this.provider = source["provider"];
	        this.model = source["model"];
	        this.provider_revision = source["provider_revision"];
	        this.vision_zoom_available = source["vision_zoom_available"];
	        this.vision_provider = source["vision_provider"];
	        this.vision_model = source["vision_model"];
	        this.vision_revision = source["vision_revision"];
	    }
	}
	export class VideoQAPreparationResult {
	    status: string;
	    data?: VideoQAPreparation;
	    error?: ExperienceError;

	    static createFrom(source: any = {}) {
	        return new VideoQAPreparationResult(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.status = source["status"];
	        this.data = this.convertValues(source["data"], VideoQAPreparation);
	        this.error = this.convertValues(source["error"], ExperienceError);
	    }

		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}


	export class VideoRecommendationItem {
	    video: models.Video;
	    shared_tags: string[];
	
	    static createFrom(source: any = {}) {
	        return new VideoRecommendationItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video = this.convertValues(source["video"], models.Video);
	        this.shared_tags = source["shared_tags"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VideoRecommendations {
	    directory: VideoRecommendationItem[];
	    tags: VideoRecommendationItem[];
	
	    static createFrom(source: any = {}) {
	        return new VideoRecommendations(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.directory = this.convertValues(source["directory"], VideoRecommendationItem);
	        this.tags = this.convertValues(source["tags"], VideoRecommendationItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VideoSameSourceReviewItem {
	    id: number;
	    video_a_id: number;
	    video_a?: models.Video;
	    video_a_deleted: boolean;
	    video_b_id: number;
	    video_b?: models.Video;
	    video_b_deleted: boolean;
	    status: string;
	    confidence: string;
	    reasoning: string;
	    is_unread: boolean;
	    created_at: string;
	    updated_at: string;
	
	    static createFrom(source: any = {}) {
	        return new VideoSameSourceReviewItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.video_a_id = source["video_a_id"];
	        this.video_a = this.convertValues(source["video_a"], models.Video);
	        this.video_a_deleted = source["video_a_deleted"];
	        this.video_b_id = source["video_b_id"];
	        this.video_b = this.convertValues(source["video_b"], models.Video);
	        this.video_b_deleted = source["video_b_deleted"];
	        this.status = source["status"];
	        this.confidence = source["confidence"];
	        this.reasoning = source["reasoning"];
	        this.is_unread = source["is_unread"];
	        this.created_at = source["created_at"];
	        this.updated_at = source["updated_at"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class ViewingYearReview {
	    year: number;
	    total: number;
	    automatic: number;
	    historical: number;
	    manual: number;
	    days: number;
	    months: number[];
	    rated_count: number;
	    average_rating?: number;
	    most_watched: DiaryRepeat[];
	
	    static createFrom(source: any = {}) {
	        return new ViewingYearReview(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.year = source["year"];
	        this.total = source["total"];
	        this.automatic = source["automatic"];
	        this.historical = source["historical"];
	        this.manual = source["manual"];
	        this.days = source["days"];
	        this.months = source["months"];
	        this.rated_count = source["rated_count"];
	        this.average_rating = source["average_rating"];
	        this.most_watched = this.convertValues(source["most_watched"], DiaryRepeat);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class VisiblePlaybackSource {
	    video_id: number;
	    source_version: string;
	
	    static createFrom(source: any = {}) {
	        return new VisiblePlaybackSource(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.video_id = source["video_id"];
	        this.source_version = source["source_version"];
	    }
	}
	export class WallpaperPreflight {
	    eligible: boolean;
	    reason_code: string;
	    message: string;
	    width: number;
	    height: number;
	
	    static createFrom(source: any = {}) {
	        return new WallpaperPreflight(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.eligible = source["eligible"];
	        this.reason_code = source["reason_code"];
	        this.message = source["message"];
	        this.width = source["width"];
	        this.height = source["height"];
	    }
	}
	export class WallpaperStatus {
	    supported: boolean;
	    state: string;
	    video_id: number;
	    display_name: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new WallpaperStatus(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.supported = source["supported"];
	        this.state = source["state"];
	        this.video_id = source["video_id"];
	        this.display_name = source["display_name"];
	        this.message = source["message"];
	    }
	}
	export class WatchedMovieView {
	    douban_id: string;
	    title: string;
	    has_poster: boolean;
	    marked_at: string;
	    linked_video_ids: number[];
	
	    static createFrom(source: any = {}) {
	        return new WatchedMovieView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.douban_id = source["douban_id"];
	        this.title = source["title"];
	        this.has_poster = source["has_poster"];
	        this.marked_at = source["marked_at"];
	        this.linked_video_ids = source["linked_video_ids"];
	    }
	}
	export class WatchedMovieYearGroup {
	    year: number;
	    items: WatchedMovieView[];
	
	    static createFrom(source: any = {}) {
	        return new WatchedMovieYearGroup(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.year = source["year"];
	        this.items = this.convertValues(source["items"], WatchedMovieView);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class WatchlistCandidateView {
	    source_name: string;
	    source_item_id: string;
	    title: string;
	    original_title: string;
	    year: number;
	    overview: string;
	    rating: number;
	
	    static createFrom(source: any = {}) {
	        return new WatchlistCandidateView(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.source_name = source["source_name"];
	        this.source_item_id = source["source_item_id"];
	        this.title = source["title"];
	        this.original_title = source["original_title"];
	        this.year = source["year"];
	        this.overview = source["overview"];
	        this.rating = source["rating"];
	    }
	}
	export class WatchlistInLibraryItem {
	    entry_id: number;
	    entry_title: string;
	    kind: string;
	    year: number;
	    has_poster: boolean;
	    video_id: number;
	    video_title: string;
	    origin: string;
	    linked_at: string;
	
	    static createFrom(source: any = {}) {
	        return new WatchlistInLibraryItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.entry_id = source["entry_id"];
	        this.entry_title = source["entry_title"];
	        this.kind = source["kind"];
	        this.year = source["year"];
	        this.has_poster = source["has_poster"];
	        this.video_id = source["video_id"];
	        this.video_title = source["video_title"];
	        this.origin = source["origin"];
	        this.linked_at = source["linked_at"];
	    }
	}
	export class WatchlistInLibraryPage {
	    items: WatchlistInLibraryItem[];
	    total: number;
	    has_more: boolean;
	
	    static createFrom(source: any = {}) {
	        return new WatchlistInLibraryPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.items = this.convertValues(source["items"], WatchlistInLibraryItem);
	        this.total = source["total"];
	        this.has_more = source["has_more"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class WatchlistMetadataProbeInput {
	    source: string;
	    proxy_url: string;
	    tmdb_api_key: string;
	    bangumi_access_token: string;
	
	    static createFrom(source: any = {}) {
	        return new WatchlistMetadataProbeInput(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.source = source["source"];
	        this.proxy_url = source["proxy_url"];
	        this.tmdb_api_key = source["tmdb_api_key"];
	        this.bangumi_access_token = source["bangumi_access_token"];
	    }
	}
	export class WatchlistMetadataProbeResult {
	    ok: boolean;
	    source: string;
	    failure: string;
	    proxy_url: string;
	    http_status: number;
	    latency_ms: number;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new WatchlistMetadataProbeResult(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.ok = source["ok"];
	        this.source = source["source"];
	        this.failure = source["failure"];
	        this.proxy_url = source["proxy_url"];
	        this.http_status = source["http_status"];
	        this.latency_ms = source["latency_ms"];
	        this.message = source["message"];
	    }
	}
	export class WatchlistPage {
	    entries: models.WatchlistEntry[];
	    next_id: number;
	    origins: Record<number, string>;
	
	    static createFrom(source: any = {}) {
	        return new WatchlistPage(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.entries = this.convertValues(source["entries"], models.WatchlistEntry);
	        this.next_id = source["next_id"];
	        this.origins = source["origins"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}

}

export namespace subtitleparser {
	
	export class DocumentIssue {
	    index: number;
	    kind: string;
	
	    static createFrom(source: any = {}) {
	        return new DocumentIssue(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.index = source["index"];
	        this.kind = source["kind"];
	    }
	}
	export class EditorSegment {
	    index?: number;
	    client_id: string;
	    start_time_ms: number;
	    end_time_ms: number;
	    text: string;
	
	    static createFrom(source: any = {}) {
	        return new EditorSegment(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.index = source["index"];
	        this.client_id = source["client_id"];
	        this.start_time_ms = source["start_time_ms"];
	        this.end_time_ms = source["end_time_ms"];
	        this.text = source["text"];
	    }
	}
	export class EditorValidationIssue {
	    entry_index?: number;
	    client_id?: string;
	    code: string;
	    message: string;
	
	    static createFrom(source: any = {}) {
	        return new EditorValidationIssue(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.entry_index = source["entry_index"];
	        this.client_id = source["client_id"];
	        this.code = source["code"];
	        this.message = source["message"];
	    }
	}
	export class EncodingCandidate {
	    encoding: string;
	    preview: string;
	
	    static createFrom(source: any = {}) {
	        return new EncodingCandidate(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.encoding = source["encoding"];
	        this.preview = source["preview"];
	    }
	}
	export class Segment {
	    index: number;
	    start_time_ms: number;
	    end_time_ms: number;
	    text: string;
	    lines: string[];
	
	    static createFrom(source: any = {}) {
	        return new Segment(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.index = source["index"];
	        this.start_time_ms = source["start_time_ms"];
	        this.end_time_ms = source["end_time_ms"];
	        this.text = source["text"];
	        this.lines = source["lines"];
	    }
	}

}

