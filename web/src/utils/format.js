const MEDIA_EXT_RE = /\.(mp4|mkv|mov|avi|webm|m4v|ts|flv|wmv|mpg|mpeg|rmvb|rm|3gp|jpg|jpeg|png|webp|heic|heif|gif|bmp|tiff|jxl)$/i

export function detectPhotoFormat(photo) {
  if (!photo) return ''
  const rawFmt = String(photo.format || '')
    .trim()
    .replace(/^\.+/, '')
    .toLowerCase()
  if (rawFmt) return rawFmt
  const name = String(photo.name || '').trim()
  const dot = name.lastIndexOf('.')
  if (dot <= 0 || dot === name.length - 1) return ''
  return name.slice(dot + 1).toLowerCase()
}

export function cleanMediaTitle(text) {
  const raw = String(text || '').trim()
  if (!raw) return ''
  return raw.replace(MEDIA_EXT_RE, '') || raw
}

export function formatDuration(seconds) {
  const s = Math.max(0, Math.floor(Number(seconds) || 0))
  const h = Math.floor(s / 3600)
  const m = Math.floor((s % 3600) / 60)
  const sec = s % 60
  const pad = (n) => String(n).padStart(2, '0')
  return h > 0 ? `${h}:${pad(m)}:${pad(sec)}` : `${pad(m)}:${pad(sec)}`
}

export function formatTimestampMs(ms) {
  return formatDuration((Number(ms) || 0) / 1000)
}

export function formatBytes(bytes) {
  const n = Number(bytes) || 0
  if (n <= 0) return '0 B'
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  const i = Math.min(units.length - 1, Math.floor(Math.log(n) / Math.log(1024)))
  const val = n / Math.pow(1024, i)
  return `${val >= 100 || i === 0 ? val.toFixed(0) : val.toFixed(1)} ${units[i]}`
}

export function formatDate(iso) {
  if (!iso) return ''
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return String(iso)
  const y = d.getFullYear()
  const m = String(d.getMonth() + 1).padStart(2, '0')
  const day = String(d.getDate()).padStart(2, '0')
  return `${y}-${m}-${day}`
}

export function formatDateTime(iso) {
  if (!iso) return ''
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return String(iso)
  const hh = String(d.getHours()).padStart(2, '0')
  const mm = String(d.getMinutes()).padStart(2, '0')
  return `${formatDate(iso)} ${hh}:${mm}`
}

export function resolutionBadge(width, height, hdOnly = false) {
  const h = Math.max(Number(height) || 0, 0)
  const w = Math.max(Number(width) || 0, 0)
  if (h >= 4000 || w >= 7200) return '8K'
  if (h >= 2000 || w >= 3600) return '4K'
  if (h >= 1350 || w >= 2400) return '2K'
  if (h >= 1000 || w >= 1800) return '1080p'
  if (!hdOnly && (h >= 700 || w >= 1200)) return '720p'
  return ''
}

export function videoDisplayTitle(video) {
  if (!video) return ''
  const raw = (video.display_title || video.title || video.name || `视频 #${video.id || ''}`).trim()
  return raw.replace(MEDIA_EXT_RE, '') || raw
}

export function cleanVideoTags(video) {
  if (!Array.isArray(video?.tags)) return []
  return video.tags.filter((t) => t && t.name && t.name !== '低清')
}

export function isVideoResumable(video) {
  if (!video || video.watched || video.is_watched) return false
  return Boolean(video.resumable) || Number(video.watch_position) > 0.5
}

export function watchProgressPercent(video) {
  if (!video) return 0
  if (video.watched || video.is_watched) return 0
  const dur = Number(video.duration) || 0
  const pos = Number(video.watch_position) || 0
  if (!isVideoResumable(video) || dur <= 0) return 0
  return Math.min(100, Math.max(3, Math.round((pos / dur) * 100)))
}

export function resumeSubtitleText(video) {
  const pos = Number(video?.watch_position) || 0
  const dur = Number(video?.duration) || 0
  const posText = formatDuration(pos)
  if (dur > pos && dur > 0) {
    return `已看至 ${posText} · 剩余 ${formatDuration(dur - pos)}`
  }
  return `已看至 ${posText}`
}

export function heroTargetMs(video) {
  if (!video) return 0
  const dur = Number(video.duration) || 0
  const pos = Number(video.watch_position) || 0
  let sec = 0
  if (!video.watched && pos > 3) {
    sec = pos
  } else if (dur > 12) {
    sec = Math.min(dur * 0.22, Math.max(4, dur - 2))
  } else {
    sec = Math.max(0, dur * 0.25)
  }
  return Math.max(0, Math.round(sec * 1000))
}

function vttTime(ms) {
  const total = Math.max(0, Math.floor(Number(ms) || 0))
  const h = Math.floor(total / 3600000)
  const m = Math.floor((total % 3600000) / 60000)
  const s = Math.floor((total % 60000) / 1000)
  const rem = total % 1000
  return (
    `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:` +
    `${String(s).padStart(2, '0')}.${String(rem).padStart(3, '0')}`
  )
}

export function cuesToWebVTT(cues) {
  if (!Array.isArray(cues) || cues.length === 0) return ''
  const lines = ['WEBVTT', '']
  for (const cue of cues) {
    if (!cue || !cue.text) continue
    lines.push(`${vttTime(cue.start_ms)} --> ${vttTime(cue.end_ms)}`)
    lines.push(String(cue.text).trim())
    lines.push('')
  }
  return lines.join('\n')
}
