const API_BASE = '/api/ios/v1'

export class ApiError extends Error {
  constructor(status, code, message) {
    super(message || '请求失败')
    this.name = 'ApiError'
    this.status = status
    this.code = code || 'request_failed'
  }
}

async function request(path, options = {}) {
  const { method = 'GET', body, params } = options
  let url = `${API_BASE}${path}`
  if (params) {
    const qs = new URLSearchParams()
    for (const [k, v] of Object.entries(params)) {
      if (v !== undefined && v !== null && v !== '') {
        qs.set(k, String(v))
      }
    }
    const str = qs.toString()
    if (str) url += `?${str}`
  }

  const headers = {}
  const init = {
    method,
    credentials: 'include',
    headers,
  }
  if (body !== undefined) {
    headers['Content-Type'] = 'application/json'
    init.body = JSON.stringify(body)
  }

  const res = await fetch(url, init)
  const contentType = res.headers.get('content-type') || ''
  let data = null
  if (contentType.includes('application/json')) {
    data = await res.json().catch(() => null)
  } else {
    data = await res.text().catch(() => null)
  }

  if (!res.ok) {
    const code = data?.error?.code || data?.code || `http_${res.status}`
    const msg =
      data?.error?.message ||
      data?.message ||
      (typeof data === 'string' && data.trim()) ||
      `请求失败 (${res.status})`
    if (res.status === 401 && path !== '/auth' && path !== '/auth/status' && typeof window !== 'undefined') {
      window.dispatchEvent(new CustomEvent('cineinsight:unauthorized', { detail: { code, message: msg } }))
    }
    throw new ApiError(res.status, code, msg)
  }
  return data
}

export const mediaUrl = {
  video: (id) => `${API_BASE}/media/video/${id}`,
  image: (id) => `${API_BASE}/media/image/${id}`,
  videoPoster: (id, kind = 'poster') => `${API_BASE}/thumb/video/${id}?kind=${encodeURIComponent(kind)}`,
  videoFrame: (id, ms, w = 320) => `${API_BASE}/videos/${id}/frame?ms=${Math.max(0, Math.round(ms || 0))}&w=${w}`,
  imageThumb: (id) => `${API_BASE}/thumb/image/${id}`,
  personThumb: (id) => `${API_BASE}/thumb/person/${id}`,
  collectionThumb: (id) => `${API_BASE}/thumb/collection/${id}`,
  chartPoster: (doubanId) => `${API_BASE}/thumb/chart/${encodeURIComponent(doubanId)}`,
  watchlistPoster: (id) => `${API_BASE}/thumb/watchlist/${id}`,
  btPoster: (token) => `${API_BASE}/bt/poster/${encodeURIComponent(token)}`,
}

export const api = {
  // Auth
  getAuthStatus: () => request('/auth/status'),
  authenticate: (payload) => request('/auth', { method: 'POST', body: payload }),

  // Home
  getHome: () => request('/home'),
  refreshTonight: (excludeIds = [], limit = 9) =>
    request('/home/tonight/refresh', {
      method: 'POST',
      body: { exclude_ids: excludeIds, limit },
    }),

  // Library — Videos & Images & Tags
  queryVideos: (payload) => request('/videos/query', { method: 'POST', body: payload }),
  queryImages: (payload) => request('/images/query', { method: 'POST', body: payload }),
  getTags: () => request('/tags'),
  createTag: (payload) => request('/tags', { method: 'POST', body: payload }),

  getVideoDetail: (id) => request(`/videos/${id}`),
  patchVideo: (id, payload) => request(`/videos/${id}`, { method: 'PATCH', body: payload }),
  reportProgress: (id, payload) => request(`/videos/${id}/progress`, { method: 'POST', body: payload }),
  trashVideo: (id, deleteFile = false, sourceVersion = '') =>
    request(`/videos/${id}/trash`, {
      method: 'POST',
      body: { delete_file: deleteFile, source_version: sourceVersion },
    }),
  getVideoSubtitle: (id) => request(`/videos/${id}/subtitle`),
  getSubtitleGenStatus: (id) => request(`/videos/${id}/subtitle-generate`),
  triggerSubtitleGen: (id, action = 'start', sourceLang = 'auto') =>
    request(`/videos/${id}/subtitle-generate`, {
      method: 'POST',
      body: { action, source_lang: sourceLang },
    }),
  addVideoTag: (id, tagId) => request(`/videos/${id}/tags`, { method: 'POST', body: { tag_id: tagId } }),
  removeVideoTag: (id, tagId) => request(`/videos/${id}/tags/${tagId}`, { method: 'DELETE' }),
  actVideoAITags: (id, action, candidateId = 0) =>
    request(`/videos/${id}/ai-tags`, {
      method: 'POST',
      body: candidateId ? { action, candidate_id: candidateId } : { action },
    }),
  addVideoPerson: (id, personId) => request(`/videos/${id}/people`, { method: 'POST', body: { person_id: personId } }),
  removeVideoPerson: (id, personId) => request(`/videos/${id}/people/${personId}`, { method: 'DELETE' }),
  addVideoCollection: (id, collectionId) =>
    request(`/videos/${id}/collections`, { method: 'POST', body: { collection_id: collectionId } }),
  removeVideoCollection: (id, collectionId) =>
    request(`/videos/${id}/collections/${collectionId}`, { method: 'DELETE' }),

  // Content Analysis
  getContentAnalysis: (id) => request(`/videos/${id}/content-analysis`),
  startContentAnalysis: (id, qualityTier = 'balanced') =>
    request(`/videos/${id}/content-analysis`, {
      method: 'POST',
      body: { action: 'start', quality_tier: qualityTier },
    }),
  resumeContentAnalysis: (id, jobId, allowPartial = false) =>
    request(`/videos/${id}/content-analysis`, {
      method: 'POST',
      body: { action: 'resume', job_id: jobId, allow_partial: allowPartial },
    }),
  cancelContentAnalysis: (id, jobId, revision) =>
    request(`/videos/${id}/content-analysis`, {
      method: 'POST',
      body: { action: 'cancel', job_id: jobId, revision },
    }),
  deleteContentAnalysis: (id) =>
    request(`/videos/${id}/content-analysis`, {
      method: 'POST',
      body: { action: 'delete' },
    }),

  // Video QA
  getVideoQA: (id) => request(`/videos/${id}/qa`),
  askVideoQA: (id, payload) =>
    request(`/videos/${id}/qa`, {
      method: 'POST',
      body: payload,
    }),
  cancelVideoQA: (id, requestId) =>
    request(`/videos/${id}/qa`, {
      method: 'POST',
      body: { action: 'cancel', request_id: requestId },
    }),

  // Images
  patchImage: (id, payload) => request(`/images/${id}`, { method: 'PATCH', body: payload }),
  rotateImage: (id, degrees = 90) => request(`/images/${id}/rotate`, { method: 'POST', body: { degrees } }),
  trashImage: (id, deleteFile = false) =>
    request(`/images/${id}/trash`, { method: 'POST', body: { delete_file: deleteFile } }),

  // Lossless Image Compression & JXL
  getLosslessStatus: () => request('/images/lossless/status'),
  previewLossless: (payload) => request('/images/lossless/preview', { method: 'POST', body: payload }),
  startLossless: (payload) => request('/images/lossless/start', { method: 'POST', body: payload }),
  cancelLossless: () => request('/images/lossless/cancel', { method: 'POST', body: {} }),
  singleImageLossless: (payload) => request('/images/lossless/single', { method: 'POST', body: payload }),

  // Explore & Short Feed
  openExplore: (scope = 'all') => request('/explore/open', { params: { scope } }),
  fetchExploreItems: (payload) => request('/explore/items', { method: 'POST', body: payload }),
  updateExplore: (payload) => request('/explore/update', { method: 'POST', body: payload }),
  getShortFeedNext: (params = {}) => request('/short-feed/next', { params }),

  // People & Collections
  listPeople: (params = {}) => request('/people', { params }),
  getPersonDetail: (id) => request(`/people/${id}`),
  createPerson: (payload) => request('/people', { method: 'POST', body: payload }),
  updatePerson: (id, payload) => request(`/people/${id}`, { method: 'PATCH', body: payload }),
  listCollections: (params = {}) => request('/collections', { params }),
  getCollectionDetail: (id) => request(`/collections/${id}`),
  createCollection: (payload) => request('/collections', { method: 'POST', body: payload }),
  updateCollection: (id, payload) => request(`/collections/${id}`, { method: 'PATCH', body: payload }),

  // Discover & Downloads
  getWatchlist: (params = {}) => request('/watchlist', { params }),
  addWatchlist: (title, kind = 'movie') => request('/watchlist', { method: 'POST', body: { title, kind } }),
  deleteWatchlist: (id) => request(`/watchlist/${id}`, { method: 'DELETE' }),
  retryWatchlist: (id) => request(`/watchlist/${id}/retry`, { method: 'POST' }),
  getCharts: (params = {}) => request('/charts', { params }),
  refreshCharts: (year) => request('/charts/refresh', { method: 'POST', body: { year } }),
  cancelChartsRefresh: () => request('/charts/cancel', { method: 'POST' }),
  markChart: (doubanId, mark) =>
    request(`/charts/${encodeURIComponent(doubanId)}/mark`, { method: 'POST', body: { mark } }),
  getWatched: () => request('/watched'),
  getBTStatus: () => request('/bt/status'),
  searchBT: (q, indexerIds = []) =>
    request('/bt/search', {
      params: { q, indexer_ids: indexerIds.length ? indexerIds.join(',') : '' },
    }),
  getBTDetail: (token) => request(`/bt/detail/${encodeURIComponent(token)}`),
  submitBT: (token) => request('/bt/submit', { method: 'POST', body: { token } }),
  getDownloads: () => request('/downloads'),
  controlBT: (payload) => request('/bt/control', { method: 'POST', body: payload }),

  // Inbox, Cleanup, Tasks & Trash
  getTasks: () => request('/tasks'),
  triggerTaskAction: (payload) => request('/tasks/action', { method: 'POST', body: payload }),
  getInbox: () => request('/inbox'),
  actInboxAITags: (payload) => request('/inbox/ai-tags', { method: 'POST', body: payload }),
  getCleanupStatus: () => request('/cleanup/status'),
  startCleanup: (kind) => request('/cleanup/start', { method: 'POST', body: { kind } }),
  cancelCleanup: (kind) => request('/cleanup/cancel', { method: 'POST', body: { kind } }),
  dismissCleanup: (payload) => request('/cleanup/dismiss', { method: 'POST', body: payload }),
  executeCleanup: (payload) => request('/cleanup/execute', { method: 'POST', body: payload }),
  getTrash: (kind = 'video') => request('/trash', { params: { kind, limit: 60 } }),
  restoreTrash: (kind, ids) => request('/trash/restore', { method: 'POST', body: { kind, ids } }),

  // Settings, Directories, FS Browser, Pairing & Backups
  getSettings: () => request('/settings'),
  updateSettings: (patch) => request('/settings', { method: 'PUT', body: patch }),
  probeAI: (input) => request('/ai/probe', { method: 'POST', body: input }),
  getDirectories: () => request('/directories'),
  addDirectory: (payload) => request('/directories', { method: 'POST', body: payload }),
  deleteDirectory: (id, kind = 'video') => request(`/directories/${id}`, { method: 'DELETE', params: { kind } }),
  browseFS: (path = '') => request('/fs/browse', { params: path ? { path } : {} }),
  updateMobileAccess: (payload) => request('/mobile-access', { method: 'POST', body: payload }),
  createBackup: () => request('/backups', { method: 'POST', body: { action: 'create' } }),
}

export function connectEvents({ onTasks, onMediaState } = {}) {
  let es = null
  let closed = false
  let retryTimer = null

  const open = () => {
    if (closed || typeof EventSource === 'undefined') return
    es = new EventSource(`${API_BASE}/events`, { withCredentials: true })
    es.addEventListener('tasks', (ev) => {
      try {
        onTasks?.(JSON.parse(ev.data))
      } catch {
        // ignore malformed frame
      }
    })
    es.addEventListener('media_state', (ev) => {
      try {
        onMediaState?.(JSON.parse(ev.data))
      } catch {
        // ignore malformed frame
      }
    })
    es.onerror = () => {
      es?.close()
      es = null
      if (!closed) {
        retryTimer = window.setTimeout(open, 5000)
      }
    }
  }

  open()
  return () => {
    closed = true
    if (retryTimer) window.clearTimeout(retryTimer)
    es?.close()
  }
}
