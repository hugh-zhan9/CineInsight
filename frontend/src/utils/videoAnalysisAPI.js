// 视频内容分析、视频内问答与外部 AI 模型能力路由的统一前端适配层。
// 所有 Wails 体验域接口统一经 experienceData 解包；仅 TestAICapabilityConnection 直接返回探测结果。
import {
  AskVideo,
  CancelAllContentAnalyses,
  CancelContentAnalysis,
  CancelVideoQA,
  DeleteVideoContentAnalysis,
  GetAIRoutingStatus,
  GetVideoContentAnalysis,
  ListContentAnalysisJobs,
  PrepareContentAnalysis,
  PrepareVideoQA,
  ResolveContentAnalysisPoint,
  ResumeContentAnalysis,
  SaveVideoQAToBookmark,
  StartContentAnalysis,
  TestAICapabilityConnection
} from '../../wailsjs/go/app/App';
import { experienceData } from './experienceResult.js';

function unwrapMaybeExperience(result) {
  if (result && typeof result === 'object' && typeof result.status === 'string' && ('data' in result || 'error' in result)) {
    return experienceData(result);
  }
  return result;
}

export const videoAnalysisAPI = {
  routingStatus: async () => experienceData(await GetAIRoutingStatus()),
  testCapabilityConnection: async input => unwrapMaybeExperience(await TestAICapabilityConnection(input)),
  getAnalysis: async videoID => experienceData(await GetVideoContentAnalysis(videoID)),
  listJobs: async request => experienceData(await ListContentAnalysisJobs(request)),
  prepareAnalysis: async request => experienceData(await PrepareContentAnalysis(request)),
  startAnalysis: async request => experienceData(await StartContentAnalysis(request)),
  resumeAnalysis: async request => experienceData(await ResumeContentAnalysis(request)),
  cancelAnalysis: async (jobID, expectedRevision = 0) => experienceData(await CancelContentAnalysis(jobID, expectedRevision)),
  cancelAll: async () => experienceData(await CancelAllContentAnalyses()),
  deleteAnalysis: async videoID => experienceData(await DeleteVideoContentAnalysis(videoID)),
  resolvePoint: async request => experienceData(await ResolveContentAnalysisPoint(request)),
  prepareQA: async request => experienceData(await PrepareVideoQA(request)),
  askVideo: async request => experienceData(await AskVideo(request)),
  cancelQA: async requestID => experienceData(await CancelVideoQA(requestID)),
  saveQAToBookmark: async request => experienceData(await SaveVideoQAToBookmark(request))
};

export function newRequestID() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, ch => {
    const rand = Math.floor(Math.random() * 16);
    const val = ch === 'x' ? rand : (rand & 0x3) | 0x8;
    return val.toString(16);
  });
}

export function formatAnalysisTimestamp(ms) {
  const numeric = Number(ms);
  if (!Number.isFinite(numeric) || numeric < 0) return '00:00';
  const totalSeconds = Math.floor(numeric / 1000);
  const hours = Math.floor(totalSeconds / 3600);
  const minutes = Math.floor((totalSeconds % 3600) / 60);
  const seconds = totalSeconds % 60;
  const mm = String(minutes).padStart(2, '0');
  const ss = String(seconds).padStart(2, '0');
  return hours > 0 ? `${hours}:${mm}:${ss}` : `${mm}:${ss}`;
}

export function formatAnalysisRange(startMS, endMS) {
  const start = formatAnalysisTimestamp(startMS);
  const end = Number(endMS) > Number(startMS) ? formatAnalysisTimestamp(endMS) : '';
  return end ? `${start} – ${end}` : start;
}

export const CONTENT_ANALYSIS_STATUS_LABELS = {
  queued: '排队中',
  running: '分析中',
  ready: '已完成',
  failed: '分析失败',
  cancelled: '已取消',
  interrupted: '已中断',
  obsolete: '原片已变化',
  job_compacted: '历史请求已处理'
};

export const CONTENT_ANALYSIS_PHASE_LABELS = {
  planning: '规划采样',
  extracting: '抽帧与合成接触表',
  mapping: '视觉分片理解',
  zooming: '高能局部补帧',
  reducing: '汇总全片摘要',
  committing: '写入分析结果'
};

export const CONTENT_ANALYSIS_TIER_LABELS = {
  economy: '省流',
  balanced: '均衡',
  detailed: '精细'
};

export const AI_OUTPUT_LANGUAGE_OPTIONS = [
  { value: 'zh-CN', label: '简体中文（默认）' },
  { value: 'zh-TW', label: '繁體中文' },
  { value: 'en', label: 'English' },
  { value: 'ja', label: '日本語' },
  { value: 'ko', label: '한국어' }
];

export const AI_OUTPUT_LANGUAGE_LABELS = {
  'zh-CN': '简体中文',
  'zh-TW': '繁體中文',
  en: 'English',
  ja: '日本語',
  ko: '한국어'
};

export function normalizeAIOutputLanguage(value) {
  const key = String(value || '').trim().replace(/_/g, '-').toLowerCase();
  if (['zh-tw', 'zh-hk', 'zh-mo', 'zh-hant'].includes(key)) return 'zh-TW';
  if (['en', 'en-us', 'en-gb'].includes(key)) return 'en';
  if (['ja', 'ja-jp', 'jp'].includes(key)) return 'ja';
  if (['ko', 'ko-kr', 'kr'].includes(key)) return 'ko';
  return 'zh-CN';
}

export const CONTENT_ANALYSIS_MODE_LABELS = {
  visual_only: '纯画面',
  audiovisual_hybrid: '音画混合'
};

export const CONTENT_ANALYSIS_FRESHNESS_LABELS = {
  fresh: '与当前原片一致',
  stale_subtitle: '同名字幕已更新',
  stale_source: '原片已变化',
  source_unavailable: '原片当前不可用'
};

export const FACET_KEY_LABELS = {
  genre: '题材',
  setting: '场景',
  mood: '氛围',
  subject_traits: '人物特征',
  content_highlight: '内容看点',
  visual_style: '画质特征'
};

export const STRUCTURED_FACET_NAMESPACES = ['题材', '场景', '氛围', '人物特征', '内容看点', '画质特征'];

export const VIDEO_QA_UNAVAILABLE_LABELS = {
  qa_disabled: '视频内问答尚未启用',
  provider_unavailable: '尚未配置可用的文本模型',
  analysis_and_subtitle_missing: '本片尚无内容分析结果或同名 SRT 字幕',
  source_unavailable: '原片当前离线或不可访问，无法发起问答'
};

export const CONTENT_ANALYSIS_ERROR_LABELS = {
  content_analysis_disabled: '外部 AI 视频内容分析尚未开启，请先前往 AI 设置开启。',
  content_analysis_unavailable: '尚未配置可用的视觉或文本模型，请检查 AI 设置。',
  content_analysis_config_changed: '模型配置或用途授权已变化，请重新预览确认后再发起。',
  content_analysis_source_changed: '视频原片已变化，旧定位已失效；请刷新后重新核对。',
  content_analysis_request_used: '该请求编号已被其他参数使用，请重新预览并确认。',
  content_analysis_busy: '当前已有分析任务在执行，请等待完成或先取消。',
  content_analysis_output_invalid: '模型输出未通过结构化校验，请稍后重试或切换更稳定的模型。',
  content_analysis_timeout: '外部模型响应超时，已完成的时间窗检查点已保留，可手动续跑。',
  content_analysis_conflict: '任务状态已更新，请刷新当前面板后重试。',
  content_analysis_not_found: '尚未找到该视频的内容分析记录。',
  chapter_analysis_unavailable: '该视频尚未生成内容分析结果，请先分析视频内容。',
  chapter_analysis_stale: '原片已变化，已有内容分析已过期，请重新分析视频内容。',
  chapter_input_unavailable: '当前视频既无同名 SRT 字幕，也无可用的内容分析结果。',
  video_qa_disabled: '视频内问答尚未开启，请先前往 AI 设置开启。',
  video_qa_unavailable: '当前文本模型不可用，或该视频缺少可用的分析/字幕上下文。',
  video_qa_request_used: '该问答请求编号已被其他内容使用，请重新发起提问。',
  video_qa_session_expired: '当前问答会话已过期，请直接重新提问以建立新会话。',
  video_qa_invalid: '问答参数无效或回答未通过本地校验。',
  video_qa_zoom_invalid: '局部补帧请求超出范围限制或未勾选发送图片确认。',
  source_unavailable: '原片当前离线或不可访问。',
  source_changed: '视频原片已变化，请刷新后重新核对。',
  cancelled: '操作已取消。'
};

export function formatContentAnalysisError(err, fallback = '操作未完成，请稍后重试') {
  const code = String(err?.code || '').trim();
  if (code && CONTENT_ANALYSIS_ERROR_LABELS[code]) return CONTENT_ANALYSIS_ERROR_LABELS[code];
  const raw = String(err?.message || err || '').trim();
  if (!raw) return fallback;
  for (const [key, label] of Object.entries(CONTENT_ANALYSIS_ERROR_LABELS)) {
    if (raw === key || raw.startsWith(`${key}:`)) return label;
  }
  return raw;
}
