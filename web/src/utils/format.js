export function formatDuration(seconds) {
  const s = Math.max(0, Math.floor(Number(seconds) || 0))
  const h = Math.floor(s / 3600)
  const m = Math.floor((s % 3600) / 60)
  const sec = s % 60
  const pad = (n) => String(n).padStart(2, '0')
  return h > 0 ? `${h}:${pad(m)}:${pad(sec)}` : `${m}:${pad(sec)}`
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

export function resolutionBadge(width, height) {
  const h = Math.max(Number(height) || 0, 0)
  const w = Math.max(Number(width) || 0, 0)
  if (h >= 2000 || w >= 3600) return '4K'
  if (h >= 1000 || w >= 1800) return '1080p'
  if (h >= 700 || w >= 1200) return '720p'
  return ''
}

export function videoDisplayTitle(video) {
  if (!video) return ''
  return (video.title || video.name || `视频 #${video.id || ''}`).trim()
}

export function watchProgressPercent(video) {
  if (!video || !video.duration || video.duration <= 0) return 0
  if (video.watched) return 100
  const pos = Number(video.watch_position) || 0
  if (pos <= 0) return 0
  return Math.min(100, Math.max(2, Math.round((pos / video.duration) * 100)))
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
