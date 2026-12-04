<script setup lang="ts">
defineOptions({ name: 'BiliTranscriptView' });
import { computed, nextTick, onActivated, onMounted, ref, watch } from 'vue';
import { ElMessage, ElMessageBox } from 'element-plus';
import {
  CopyDocument, Delete, Download, Edit, Folder, FolderAdd, Link, Rank, Refresh, Setting, Switch, VideoPlay, VideoPause,
} from '@element-plus/icons-vue';
import { api, formatTime } from '@/api';
import type {
  BiliExtractDoneInfo, BiliFolder, BiliSettingsInfo, BiliSubtitle, BiliTranscriptDetail,
  BiliTranscriptSummary, BiliVideoInfo,
} from '@/api';
import PageHeader from '@/components/PageHeader.vue';
import RichText from '@/components/RichText.vue';
import BiliAiSummary from '@/components/bili/BiliAiSummary.vue';
import BiliMergeDownloadDialog from '@/components/bili/BiliMergeDownloadDialog.vue';
import BiliWordReplaceDialog from '@/components/bili/BiliWordReplaceDialog.vue';
import BiliSummarySettingsDrawer from '@/components/bili/BiliSummarySettingsDrawer.vue';
import { loadBiliSummarySettings } from '@/views/bili/biliSettings';

/* ── 视频解析 ── */

const input = ref('');
const resolving = ref(false);
const video = ref<BiliVideoInfo | null>(null);
const pageIndex = ref(0);
const PAGE_LIST_SIZE = 9;
const pageListPage = ref(1);
const pageListCount = computed(() =>
  Math.max(1, Math.ceil((video.value?.pages.length ?? 0) / PAGE_LIST_SIZE)),
);
const pagedPages = computed(() => {
  const pages = video.value?.pages ?? [];
  const start = (pageListPage.value - 1) * PAGE_LIST_SIZE;
  return pages.slice(start, start + PAGE_LIST_SIZE).map((page, offset) => ({
    page,
    index: start + offset,
  }));
});
const pageRangeLabel = computed(() => {
  const pages = video.value?.pages ?? [];
  if (!pages.length) return '';
  const start = (pageListPage.value - 1) * PAGE_LIST_SIZE + 1;
  const end = Math.min(pages.length, pageListPage.value * PAGE_LIST_SIZE);
  return `P${start}-${end} / ${pages.length}`;
});
const subtitles = ref<BiliSubtitle[]>([]);
const loadingSubtitles = ref(false);
const selectedLan = ref('');

const currentPage = computed(() => video.value?.pages[pageIndex.value] ?? null);
const multiPage = computed(() => (video.value?.pages.length ?? 0) > 1);

async function resolveVideo() {
  if (resolving.value) return;
  if (!input.value.trim()) {
    ElMessage.warning('先粘贴一个B站视频链接或 BV 号');
    return;
  }
  resolving.value = true;
  stopExtract();
  video.value = null;
  subtitles.value = [];
  selectedLan.value = '';
  result.value = '';
  doneInfo.value = null;
  summaryViewer.value = false;
  summaryDetail.value = null;
  try {
    const raw = input.value.trim();
    const info = await api.bili.resolve(raw);
    video.value = info;
    pageIndex.value = 0;
    pageListPage.value = 1;
    subtitles.value = info.subtitles;
    selectedLan.value = info.subtitles[0]?.lan ?? '';
    rememberResolved(info, raw);
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    resolving.value = false;
  }
}

/* ── 解析历史（BV 号，保存在浏览器本地）── */

const RESOLVE_HISTORY_KEY = 'bili.resolveHistory.v1';
const RESOLVE_HISTORY_LIMIT = 8;
interface ResolveHistoryItem {
  bvid: string;
  title: string;
  input: string;
  at: number;
}
const resolveHistory = ref<ResolveHistoryItem[]>([]);

function loadResolveHistory(): void {
  try {
    const parsed = JSON.parse(localStorage.getItem(RESOLVE_HISTORY_KEY) ?? '[]');
    if (!Array.isArray(parsed)) return;
    resolveHistory.value = parsed
      .filter((item): item is ResolveHistoryItem => Boolean(item) && typeof item.bvid === 'string')
      .slice(0, RESOLVE_HISTORY_LIMIT);
  } catch {
    resolveHistory.value = [];
  }
}

function rememberResolved(info: BiliVideoInfo, rawInput: string): void {
  const entry: ResolveHistoryItem = {
    bvid: info.bvid,
    title: info.title,
    input: rawInput,
    at: Date.now(),
  };
  const next = [entry, ...resolveHistory.value.filter((item) => item.bvid !== entry.bvid)]
    .slice(0, RESOLVE_HISTORY_LIMIT);
  resolveHistory.value = next;
  try {
    localStorage.setItem(RESOLVE_HISTORY_KEY, JSON.stringify(next));
  } catch {
    // 隐私模式 / 存储已满时忽略，不影响解析
  }
}

function useHistory(item: ResolveHistoryItem): void {
  if (resolving.value || extracting.value) return;
  input.value = item.bvid;
  void resolveVideo();
}

function clearResolveHistory(): void {
  resolveHistory.value = [];
  try {
    localStorage.removeItem(RESOLVE_HISTORY_KEY);
  } catch {
    // 忽略
  }
}

/** 切换分P：重新查该P的字幕 */
async function selectPage(index: number) {
  if (loadingSubtitles.value || extracting.value) return;
  const info = video.value;
  const page = info?.pages[index];
  if (!info || !page) return;
  pageIndex.value = index;
  loadingSubtitles.value = true;
  subtitles.value = [];
  selectedLan.value = '';
  try {
    const res = await api.bili.subtitles(info.aid, page.cid);
    subtitles.value = res.subtitles;
    selectedLan.value = res.subtitles[0]?.lan ?? '';
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    loadingSubtitles.value = false;
  }
}

/* ── 提取（SSE）── */

const extracting = ref(false);
const stageLabel = ref('');
const percent = ref<number | null>(null);
const progressText = ref('');
const result = ref('');
const doneInfo = ref<BiliExtractDoneInfo | null>(null);

/* ── 提取记录（每次完整提取自动保存）── */
const transcriptList = ref<BiliTranscriptSummary[]>([]);
const transcriptsLoading = ref(false);
const transcriptBusyId = ref('');
const viewingTranscriptId = ref('');
const viewingTitle = ref('');

/* ── 文稿文件夹 / 多选 / 拖动分类 ── */
const folders = ref<BiliFolder[]>([]);
const activeFolderId = ref<'all' | string | null>('all');
const kindFilter = ref<'all' | 'transcript' | 'summary'>('all');
const selectedIds = ref<string[]>([]);
const moveTarget = ref('');
const moving = ref(false);
const draggingIds = ref<string[]>([]);
const dragOverFolderId = ref<string | null | undefined>(undefined);

/* ── AI 总结结果预览 ── */
const summaryViewer = ref(false);
const summaryDetail = ref<BiliTranscriptDetail | null>(null);
const transcriptViewer = ref(false);
const transcriptDetail = ref<BiliTranscriptDetail | null>(null);
const biliSettingsVisible = ref(false);

function kindOf(item: BiliTranscriptSummary): 'transcript' | 'summary' {
  return item.kind === 'summary' ? 'summary' : 'transcript';
}

const currentList = computed(() =>
  transcriptList.value.filter((item) => {
    if (kindFilter.value !== 'all' && kindOf(item) !== kindFilter.value) return false;
    if (activeFolderId.value === 'all') return true;
    if (activeFolderId.value === null) return !item.folderId;
    return item.folderId === activeFolderId.value;
  }),
);

const folderCounts = computed(() => {
  const map = new Map<string, number>();
  let uncategorized = 0;
  for (const item of transcriptList.value) {
    if (!item.folderId) {
      uncategorized++;
    } else {
      map.set(item.folderId, (map.get(item.folderId) ?? 0) + 1);
    }
  }
  return { map, uncategorized };
});

const selectedCount = computed(() => selectedIds.value.length);

const allVisibleSelected = computed(
  () => currentList.value.length > 0 && currentList.value.every((item) => selectedIds.value.includes(item.id)),
);

const someVisibleSelected = computed(
  () => selectedIds.value.length > 0 && !allVisibleSelected.value,
);

const aiTranscriptId = computed(() => viewingTranscriptId.value || doneInfo.value?.transcriptId || '');
const aiTranscriptTitle = computed(() => viewingTitle.value || video.value?.title || '');

function isSelected(id: string): boolean {
  return selectedIds.value.includes(id);
}

function toggleSelect(id: string, checked: boolean): void {
  const next = new Set(selectedIds.value);
  if (checked) next.add(id);
  else next.delete(id);
  selectedIds.value = [...next];
}

function toggleSelectAll(checked: boolean): void {
  selectedIds.value = checked ? currentList.value.map((item) => item.id) : [];
}

function folderName(id: string | null | undefined): string {
  if (!id) return '未分类';
  return folders.value.find((folder) => folder.id === id)?.name ?? '未分类';
}

async function loadTranscripts() {
  transcriptsLoading.value = true;
  try {
    const res = await api.bili.transcripts();
    transcriptList.value = res.transcripts ?? [];
    const ids = new Set(transcriptList.value.map((item) => item.id));
    selectedIds.value = selectedIds.value.filter((id) => ids.has(id));
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    transcriptsLoading.value = false;
  }
}

async function loadFolders() {
  try {
    const res = await api.bili.folders();
    folders.value = res.folders ?? [];
    if (activeFolderId.value !== 'all' && activeFolderId.value !== null
        && !folders.value.some((folder) => folder.id === activeFolderId.value)) {
      activeFolderId.value = 'all';
    }
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  }
}

async function createFolder() {
  let name = '';
  try {
    const result = await ElMessageBox.prompt('新建一个文件夹，用来分类原文稿和 AI 总结。', '新建文件夹', {
      confirmButtonText: '创建',
      cancelButtonText: '取消',
      inputPlaceholder: '例如：读书笔记、项目调研',
      inputValidator: (value: string) => {
        const text = String(value ?? '').trim();
        if (!text) return '请输入文件夹名称';
        if (text.length > 40) return '名称不能超过 40 个字';
        return true;
      },
    });
    name = String(result.value ?? '').trim();
  } catch {
    return;
  }
  try {
    const folder = await api.bili.createFolder(name);
    folders.value.push(folder);
    activeFolderId.value = folder.id;
    ElMessage.success('已创建文件夹「' + folder.name + '」');
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  }
}

async function renameFolder(folder: BiliFolder): Promise<void> {
  let name = folder.name;
  try {
    const result = await ElMessageBox.prompt('修改文件夹名称', '重命名文件夹', {
      inputValue: folder.name,
      confirmButtonText: '保存',
      cancelButtonText: '取消',
      inputValidator: (value: string) => Boolean(String(value ?? '').trim()) || '请输入名称',
    });
    name = String(result.value ?? '').trim();
  } catch {
    return;
  }
  try {
    const updated = await api.bili.renameFolder(folder.id, name);
    folder.name = updated.name;
    ElMessage.success('已重命名');
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  }
}

async function removeFolder(folder: BiliFolder): Promise<void> {
  try {
    await ElMessageBox.confirm(
      `删除文件夹「${folder.name}」？里面的 ${folderCounts.value.map.get(folder.id) ?? 0} 条文稿会回到「未分类」，不会删除正文。`,
      '删除文件夹',
      { type: 'warning', confirmButtonText: '删除', cancelButtonText: '取消' },
    );
  } catch {
    return;
  }
  try {
    const res = await api.bili.deleteFolder(folder.id);
    folders.value = folders.value.filter((item) => item.id !== folder.id);
    for (const item of transcriptList.value) {
      if (item.folderId === folder.id) item.folderId = null;
    }
    if (activeFolderId.value === folder.id) activeFolderId.value = 'all';
    ElMessage.success('已删除文件夹，' + res.movedToUncategorized + ' 条文稿回到未分类');
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  }
}

async function moveRecords(ids: string[], folderId: string | null): Promise<void> {
  const unique = [...new Set(ids)].filter(Boolean);
  if (!unique.length || moving.value) return;
  moving.value = true;
  try {
    const res = await api.bili.moveTranscripts(unique, folderId);
    for (const item of transcriptList.value) {
      if (unique.includes(item.id)) item.folderId = folderId;
    }
    selectedIds.value = [];
    ElMessage.success(`已移动 ${res.moved} 条文稿到「${folderName(folderId)}」`);
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    moving.value = false;
  }
}

async function applyMoveTarget(): Promise<void> {
  if (!moveTarget.value || !selectedIds.value.length) return;
  const target = moveTarget.value === '__none__' ? null : moveTarget.value;
  moveTarget.value = '';
  await moveRecords(selectedIds.value, target);
}

function onDragStart(item: BiliTranscriptSummary, event: DragEvent): void {
  if (transcriptBusyId.value) return;
  const ids = selectedIds.value.includes(item.id) ? [...selectedIds.value] : [item.id];
  if (!selectedIds.value.includes(item.id)) selectedIds.value = [item.id];
  draggingIds.value = ids;
  event.dataTransfer?.setData('text/plain', JSON.stringify(ids));
  if (event.dataTransfer) event.dataTransfer.effectAllowed = 'move';
}

function draggedIds(event: DragEvent): string[] {
  const raw = event.dataTransfer?.getData('text/plain');
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed)) return parsed.map(String);
    } catch {
      /* 忽略非法拖拽数据 */
    }
  }
  return draggingIds.value;
}

function onFolderDragOver(folderId: string | null, event: DragEvent): void {
  event.preventDefault();
  if (event.dataTransfer) event.dataTransfer.dropEffect = 'move';
  dragOverFolderId.value = folderId;
}

function onFolderDrop(folderId: string | null, event: DragEvent): void {
  event.preventDefault();
  const ids = draggedIds(event);
  dragOverFolderId.value = undefined;
  draggingIds.value = [];
  void moveRecords(ids, folderId);
}

async function openSummary(item: BiliTranscriptSummary): Promise<void> {
  if (transcriptBusyId.value) return;
  transcriptBusyId.value = item.id;
  try {
    summaryDetail.value = await api.bili.transcript(item.id);
    summaryViewer.value = true;
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    transcriptBusyId.value = '';
  }
}

async function onSummarySaved(record: BiliTranscriptDetail): Promise<void> {
  transcriptViewer.value = false;
  await Promise.all([loadTranscripts(), loadFolders()]);
  kindFilter.value = 'summary';
  activeFolderId.value = 'all';
  selectedIds.value = [];
  try {
    summaryDetail.value = await api.bili.transcript(record.id);
    summaryViewer.value = true;
  } catch {
    /* 保存成功后打不开预览不影响文稿已经落盘 */
  }
}

async function refreshLibrary(): Promise<void> {
  await Promise.all([loadTranscripts(), loadFolders()]);
}

async function openSummarySource(): Promise<void> {
  const sourceId = summaryDetail.value?.sourceId;
  if (!sourceId) return;
  const item = transcriptList.value.find((row) => row.id === sourceId);
  if (!item) {
    ElMessage.warning('来源原文稿可能已经被删除');
    return;
  }
  summaryViewer.value = false;
  await openTranscript(item);
}

function downloadSummary(): void {
  if (!summaryDetail.value) return;
  saveTextFile(summaryDetail.value.title || 'AI总结', summaryDetail.value.text || '');
}

function openRecord(item: BiliTranscriptSummary): void {
  if (kindOf(item) === 'summary') {
    void openSummary(item);
  } else {
    void openTranscript(item);
  }
}

async function openTranscript(item: BiliTranscriptSummary) {
  if (transcriptBusyId.value) return;
  transcriptBusyId.value = item.id;
  try {
    transcriptDetail.value = await api.bili.transcript(item.id);
    transcriptViewer.value = true;
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    transcriptBusyId.value = '';
  }
}

async function copyViewerTranscript(): Promise<void> {
  const text = transcriptDetail.value?.text ?? '';
  if (!text) return;
  try {
    await navigator.clipboard.writeText(text);
    ElMessage.success('已复制文稿全文');
  } catch {
    ElMessage.warning('浏览器没有允许复制，请手动选中文本');
  }
}

function downloadViewerTranscript(): void {
  const detail = transcriptDetail.value;
  if (!detail) return;
  saveTextFile(detail.title || 'bilibili-转写', detail.text || '');
}

async function deleteTranscript(item: BiliTranscriptSummary) {
  try {
    await ElMessageBox.confirm(
      `删除《${item.title || '未命名文稿'}》${item.part ? ' · ' + item.part : ''}？删除后服务端文稿一起移除。`,
      '删除文稿',
      { type: 'warning', confirmButtonText: '删除', cancelButtonText: '取消' },
    );
  } catch {
    return;
  }
  try {
    await api.bili.deleteTranscript(item.id);
    transcriptList.value = transcriptList.value.filter((row) => row.id !== item.id);
    selectedIds.value = selectedIds.value.filter((id) => id !== item.id);
    if (viewingTranscriptId.value === item.id) {
      viewingTranscriptId.value = '';
      viewingTitle.value = '';
      result.value = '';
      doneInfo.value = null;
    }
    if (summaryDetail.value?.id === item.id) {
      summaryViewer.value = false;
      summaryDetail.value = null;
    }
    if (transcriptDetail.value?.id === item.id) {
      transcriptViewer.value = false;
      transcriptDetail.value = null;
    }
    ElMessage.success('已删除文稿');
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  }
}

function saveTextFile(name: string, text: string) {
  const blob = new Blob([text], { type: 'text/plain;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = name.replace(/[\\/:*?"<>|]/g, '_') + '.txt';
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
}

async function downloadTranscript(item: BiliTranscriptSummary) {
  try {
    const detail = await api.bili.transcript(item.id);
    saveTextFile(detail.title || item.title || 'bilibili-转写', String(detail.text ?? ''));
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  }
}

/** 合并下载：先在弹窗里调整顺序，再合成一个 txt */
const mergingDownload = ref(false);
const mergeDialogVisible = ref(false);
const mergeItems = ref<BiliTranscriptSummary[]>([]);

function fileStamp(date: Date): string {
  const pad = (value: number) => String(value).padStart(2, '0');
  return `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}`
    + `-${pad(date.getHours())}${pad(date.getMinutes())}`;
}

function openMergeDialog(): void {
  const source = selectedCount.value
    ? transcriptList.value.filter((item) => selectedIds.value.includes(item.id))
    : currentList.value;
  const summaries = source.filter((item) => kindOf(item) === 'summary');
  if (!summaries.length) {
    ElMessage.warning('没有可合并的 AI 总结：先勾选几条，或切到「AI 总结」筛选');
    return;
  }
  mergeItems.value = summaries;
  mergeDialogVisible.value = true;
}

async function runMergeDownload(items: BiliTranscriptSummary[]): Promise<void> {
  if (mergingDownload.value || !items.length) return;
  mergingDownload.value = true;
  try {
    const parts: string[] = [];
    for (const item of items) {
      const detail = await api.bili.transcript(item.id);
      const title = detail.title || item.title || 'AI 总结';
      parts.push(`【${title}】\n${String(detail.text ?? '').trim()}`);
    }
    const separator = '\n\n' + '-'.repeat(40) + '\n\n';
    saveTextFile(`AI总结合集-${fileStamp(new Date())}`, parts.join(separator));
    ElMessage.success(`已合并下载 ${items.length} 篇 AI 总结`);
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    mergingDownload.value = false;
  }
}

let controller: AbortController | null = null;
const resultBox = ref<HTMLElement | null>(null);
const resultAutoFollow = ref(true);

/** 用户往上翻时暂停自动跟随，回到底部附近后恢复 */
function onResultScroll(): void {
  const box = resultBox.value;
  if (!box) return;
  resultAutoFollow.value = box.scrollHeight - box.scrollTop - box.clientHeight < 80;
}

function followResult(): void {
  resultAutoFollow.value = true;
  const box = resultBox.value;
  if (box) box.scrollTop = box.scrollHeight;
}

const resultChars = computed(() => result.value.length);
const sourceLabel = computed(() => {
  if (doneInfo.value?.source === 'subtitle') return '官方字幕';
  if (doneInfo.value?.source === 'asr') return '本地转写';
  return '';
});
/** 没有字幕时给用户的提示：可能是 SESSDATA 未配置/过期 */
const noSubtitleHint = computed(() => {
  if (!video.value || loadingSubtitles.value || subtitles.value.length) return '';
  if (!video.value.sessdataConfigured) {
    return '未检测到字幕。B站字幕接口需要登录态（SESSDATA）：在下方「字幕登录配置」里粘贴一次即可获取 AI 字幕；也可以直接点「提取文字稿」用本地语音识别。';
  }
  return '未检测到字幕。可能是该视频确实没有字幕（直接用本地转写），或 SESSDATA 已过期（在下方重新粘贴一次）。';
});

watch(result, async () => {
  // 提取中只在用户位于底部附近时跟随；回看历史记录时回到开头
  await nextTick();
  const box = resultBox.value;
  if (!box) return;
  if (extracting.value) {
    if (resultAutoFollow.value) box.scrollTop = box.scrollHeight;
  } else {
    box.scrollTop = 0;
  }
});

async function extract() {
  const info = video.value;
  const page = currentPage.value;
  if (extracting.value || !info || !page) return;

  result.value = '';
  doneInfo.value = null;
  viewingTranscriptId.value = '';
  viewingTitle.value = '';
  stageLabel.value = '';
  percent.value = null;
  progressText.value = '';
  resultAutoFollow.value = true;
  extracting.value = true;
  controller = new AbortController();

  const chosen = subtitles.value.find((item) => item.lan === selectedLan.value);
  const startedAt = Date.now();
  try {
    await api.bili.extract(
      {
        bvid: info.bvid,
        aid: info.aid,
        cid: page.cid,
        mode: 'auto',
        duration: page.duration || info.duration,
        subtitleUrl: chosen?.url,
        title: info.title,
        owner: info.owner,
        page: page.page,
        part: page.part,
      },
      {
        onStage: (stage) => {
          stageLabel.value = stage.label;
        },
        onProgress: (progress) => {
          if (progress.percent !== undefined) {
            percent.value = Math.max(0, Math.min(100, progress.percent));
          }
          if (progress.text) {
            progressText.value = progress.text;
          }
        },
        onDelta: (delta) => {
          result.value += delta;
        },
        onDone: (info2) => {
          doneInfo.value = {
            source: (info2.source as BiliExtractDoneInfo['source']) ?? undefined,
            chars: Number(info2.chars ?? 0),
            elapsedMs: Number(info2.elapsedMs ?? Date.now() - startedAt),
            transcriptId: info2.transcriptId ? String(info2.transcriptId) : undefined,
          };
          if (info2.transcriptId) {
            viewingTranscriptId.value = String(info2.transcriptId);
            viewingTitle.value = info.title;
            void loadTranscripts();
          }
        },
      },
      controller.signal,
    );
  } catch (err) {
    if ((err as Error).name === 'AbortError') {
      ElMessage.info('已停止，保留已提取的内容');
    } else {
      ElMessage.error(err instanceof Error ? err.message : String(err));
    }
  } finally {
    extracting.value = false;
    controller = null;
  }
}

function stopExtract() {
  controller?.abort();
}

async function copyResult() {
  if (!result.value) return;
  try {
    await navigator.clipboard.writeText(result.value);
    ElMessage.success('已复制到剪贴板');
  } catch {
    ElMessage.warning('浏览器没有允许复制，请手动选中文本');
  }
}

function downloadTxt() {
  if (!result.value) return;
  const title = viewingTranscriptId.value
    ? (viewingTitle.value || video.value?.title || 'bilibili-转写')
    : (video.value?.title || 'bilibili-转写');
  saveTextFile(title, result.value);
}

/* ── 词替换 ── */

const replaceVisible = ref(false);
const replaceScope = ref<'result' | 'viewer'>('result');
const replaceText = computed(() =>
  replaceScope.value === 'viewer' ? (transcriptDetail.value?.text ?? '') : result.value,
);

function openReplace(scope: 'result' | 'viewer'): void {
  replaceScope.value = scope;
  replaceVisible.value = true;
}

/** 替换结果回写：当前结果区同时覆盖已保存的那条文稿 */
async function applyReplace(next: string): Promise<void> {
  if (replaceScope.value === 'viewer') {
    const detail = transcriptDetail.value;
    if (!detail) return;
    try {
      const saved = await api.bili.updateTranscriptText(detail.id, next);
      transcriptDetail.value = saved;
      if (viewingTranscriptId.value === detail.id) {
        result.value = next;
      }
      void loadTranscripts();
      ElMessage.success('已替换并保存');
    } catch (err) {
      ElMessage.error(err instanceof Error ? err.message : String(err));
    }
    return;
  }

  result.value = next;
  if (!viewingTranscriptId.value) {
    ElMessage.success('已替换；这条文稿还没有保存到服务端');
    return;
  }
  try {
    await api.bili.updateTranscriptText(viewingTranscriptId.value, next);
    void loadTranscripts();
    ElMessage.success('已替换并保存');
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  }
}

/* ── SESSDATA 设置 ── */

const settingsOpen = ref(false);
const settings = ref<BiliSettingsInfo | null>(null);
const sessdataInput = ref('');
const savingSettings = ref(false);

const settingsSummary = computed(() => {
  const info = settings.value;
  if (!info) return '加载中…';
  if (!info.configured) return '未配置';
  return info.source === 'env'
    ? '已配置（来自环境变量）'
    : '已配置 ' + (info.preview ?? '');
});

async function loadSettings() {
  try {
    settings.value = await api.bili.settings();
  } catch {
    settings.value = null;
  }
}

async function saveSessdata() {
  if (savingSettings.value) return;
  const value = sessdataInput.value.trim();
  savingSettings.value = true;
  try {
    const res = await api.bili.saveSettings(value);
    if (value && res.valid) {
      ElMessage.success('SESSDATA 已保存并校验通过' + (res.uname ? '：' + res.uname : ''));
      sessdataInput.value = '';
    } else if (!value) {
      ElMessage.success('已清除保存的 SESSDATA');
    }
    await loadSettings();
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  } finally {
    savingSettings.value = false;
  }
}

/* ── 小工具 ── */

function formatDuration(seconds: number): string {
  if (!seconds) return '-';
  if (seconds < 3600) {
    return Math.floor(seconds / 60) + '分' + (seconds % 60) + '秒';
  }
  return Math.floor(seconds / 3600) + '时' + Math.floor((seconds % 3600) / 60) + '分';
}

onMounted(() => {
  loadResolveHistory();
  void loadSettings();
  void loadTranscripts();
  void loadFolders();
  void loadBiliSummarySettings();
});

// KeepAlive 切回来时刷新文稿列表：否则新提取 / 别处保存的文稿不会出现
onActivated(() => {
  void loadTranscripts();
  void loadFolders();
  void loadBiliSummarySettings();
});
</script>

<template>
  <div class="page">
    <PageHeader
      title="B站视频转文字"
      desc="粘贴B站视频链接，优先提取官方字幕（含 AI 字幕）；没有字幕时自动下载音频用本地语音识别转写。提取后可用提示词让 AI 总结、多轮追问，结果与原文稿分开保存并支持文件夹分类。"
    >
      <template #actions>
        <el-button :icon="Setting" @click="biliSettingsVisible = true">AI 设置</el-button>
      </template>
    </PageHeader>

    <div class="bili-grid">
      <!-- 左：链接 + 视频信息 + 字幕源 -->
      <section class="card card-flush">
        <div class="card-head">
          <h3>视频链接</h3>
        </div>
        <div class="card-body">
          <div class="input-row">
            <el-input
              v-model="input"
              size="large"
              placeholder="https://www.bilibili.com/video/BV… 或直接粘贴 BV 号"
              clearable
              @keyup.enter="resolveVideo"
            >
              <template #prefix><el-icon><Link /></el-icon></template>
            </el-input>
            <el-button
              type="primary"
              size="large"
              :loading="resolving"
              :disabled="extracting"
              @click="resolveVideo"
            >
              解析
            </el-button>
          </div>

          <div v-if="resolveHistory.length" class="history-strip">
            <span class="history-label">最近搜索</span>
            <button
              v-for="item in resolveHistory"
              :key="item.bvid"
              type="button"
              class="chip history-chip"
              :title="item.title"
              :disabled="resolving || extracting"
              @click="useHistory(item)"
            >
              {{ item.bvid }}
            </button>
            <button type="button" class="history-clear" @click="clearResolveHistory">清空</button>
          </div>

          <template v-if="video">
            <div class="video-info">
              <div class="video-title" :title="video.title">{{ video.title }}</div>
              <div class="video-meta">
                <span>UP：{{ video.owner || '-' }}</span>
                <span>时长 {{ formatDuration(video.duration) }}</span>
                <span class="mono">{{ video.bvid }}</span>
              </div>
            </div>

            <!-- 分P -->
            <template v-if="multiPage">
              <div class="field-label">分P（{{ video.pages.length }} 个）</div>
              <div class="chips page-chips">
                <button
                  v-for="item in pagedPages"
                  :key="item.page.cid"
                  type="button"
                  class="chip"
                  :class="{ on: item.index === pageIndex }"
                  :disabled="extracting"
                  :title="item.page.part"
                  @click="selectPage(item.index)"
                >
                  P{{ item.page.page }} {{ item.page.part || '未命名' }}
                </button>
              </div>
              <div v-if="pageListCount > 1" class="page-pager">
                <button
                  type="button"
                  class="page-step"
                  :disabled="pageListPage <= 1"
                  @click="pageListPage = Math.max(1, pageListPage - 1)"
                >
                  ‹
                </button>
                <span>{{ pageRangeLabel }}</span>
                <button
                  type="button"
                  class="page-step"
                  :disabled="pageListPage >= pageListCount"
                  @click="pageListPage = Math.min(pageListCount, pageListPage + 1)"
                >
                  ›
                </button>
              </div>
            </template>

            <!-- 字幕源 -->
            <div class="field-label">字幕源</div>
            <div v-if="loadingSubtitles" class="field-note">正在查询字幕…</div>
            <div v-else-if="subtitles.length" class="chips">
              <button
                v-for="item in subtitles"
                :key="item.lan"
                type="button"
                class="chip"
                :class="{ on: item.lan === selectedLan }"
                :disabled="extracting"
                @click="selectedLan = item.lan"
              >
                {{ item.lanDoc }}<span v-if="item.ai" class="ai-tag">AI</span>
              </button>
            </div>
            <el-alert v-else-if="noSubtitleHint" type="warning" :closable="false" show-icon>
              {{ noSubtitleHint }}
            </el-alert>

            <div class="run-row">
              <el-button
                v-if="!extracting"
                type="primary"
                size="large"
                :icon="VideoPlay"
                @click="extract"
              >
                提取文字稿
              </el-button>
              <el-button v-else type="danger" size="large" plain :icon="VideoPause" @click="stopExtract">
                停止
              </el-button>
              <span class="text-muted run-hint">
                {{ subtitles.length ? '秒出稿，直接读字幕' : '无字幕时本地转写，速度取决于视频时长' }}
              </span>
            </div>
          </template>
          <div v-else class="empty-hint">粘贴链接点「解析」，确认视频和字幕后开始提取。</div>
        </div>
      </section>

      <!-- 右：结果 -->
      <section class="card card-flush result-card">
        <div class="card-head">
          <h3>文字稿</h3>
          <span class="result-meta">
            <template v-if="extracting">{{ stageLabel || '准备中' }}…</template>
            <template v-else-if="doneInfo">
              {{ sourceLabel }}<template v-if="resultChars"> · {{ resultChars }} 字</template><template v-if="doneInfo.elapsedMs"> · {{ (doneInfo.elapsedMs / 1000).toFixed(1) }}s</template>
            </template>
            <template v-else>等待提取</template>
          </span>
        </div>

        <!-- 进度 -->
        <div v-if="extracting && (percent !== null || progressText)" class="progress-block">
          <el-progress
            v-if="percent !== null"
            :percentage="percent"
            :stroke-width="8"
            :show-text="false"
          />
          <div class="progress-text">{{ progressText || stageLabel }}</div>
        </div>

        <div ref="resultBox" class="result-body" @scroll="onResultScroll">
          <div v-if="!result && !extracting" class="empty-hint">
            提取结果会显示在这里，边生成边更新。
          </div>
          <div v-else class="result-text">{{ result }}<span v-if="extracting" class="caret" /></div>
        </div>

        <div v-if="extracting && !resultAutoFollow" class="follow-row">
          <button type="button" @click="followResult">↓ 回到底部跟随</button>
        </div>

        <div v-if="result && !extracting" class="card-foot">
          <div class="row-gap">
            <el-button :icon="Switch" @click="openReplace('result')">词替换</el-button>
            <el-button :icon="CopyDocument" @click="copyResult">复制全文</el-button>
            <el-button :icon="Download" @click="downloadTxt">下载 txt</el-button>
          </div>
        </div>
      </section>
    </div>

    <!-- AI 总结：基于当前文字稿，支持多轮追问，结果单独保存 -->
    <BiliAiSummary
      v-if="result && !extracting && !transcriptViewer"
      :transcript-id="aiTranscriptId"
      :title="aiTranscriptTitle"
      @saved="onSummarySaved"
    />

    <!-- 已保存文稿：原文稿与 AI 总结分类管理 -->
    <section class="card history-card">
      <div class="panel-head history-head">
        <div>
          <h3>已保存文稿</h3>
          <p>原文稿和 AI 总结分开保存；可新建文件夹、多选移动，也可以把文稿直接拖到文件夹里。</p>
        </div>
        <div class="history-tools">
          <span class="text-muted history-count">{{ transcriptList.length }} 条</span>
          <el-button text :icon="Refresh" :loading="transcriptsLoading" @click="refreshLibrary">刷新</el-button>
        </div>
      </div>

      <div class="file-manager">
        <aside class="folder-side">
          <div class="folder-head">
            <span>文件夹</span>
            <el-button text size="small" :icon="FolderAdd" @click="createFolder">新建</el-button>
          </div>

          <div
            class="folder-item"
            :class="{ on: activeFolderId === 'all' }"
            @click="activeFolderId = 'all'"
          >
            <el-icon><Folder /></el-icon>
            <span class="folder-name">全部文稿</span>
            <span class="folder-count">{{ transcriptList.length }}</span>
          </div>

          <div
            class="folder-item"
            :class="{ on: activeFolderId === null, 'drop-on': dragOverFolderId === null }"
            @click="activeFolderId = null"
            @dragover="onFolderDragOver(null, $event)"
            @drop="onFolderDrop(null, $event)"
          >
            <el-icon><Folder /></el-icon>
            <span class="folder-name">未分类</span>
            <span class="folder-count">{{ folderCounts.uncategorized }}</span>
          </div>

          <div
            v-for="folder in folders"
            :key="folder.id"
            class="folder-item folder-real"
            :class="{ on: activeFolderId === folder.id, 'drop-on': dragOverFolderId === folder.id }"
            @click="activeFolderId = folder.id"
            @dragover="onFolderDragOver(folder.id, $event)"
            @drop="onFolderDrop(folder.id, $event)"
          >
            <el-icon><Folder /></el-icon>
            <span class="folder-name" :title="folder.name">{{ folder.name }}</span>
            <span class="folder-count">{{ folderCounts.map.get(folder.id) ?? 0 }}</span>
            <span class="folder-actions" @click.stop>
              <el-button text size="small" :icon="Edit" title="重命名" @click.stop="renameFolder(folder)" />
              <el-button text size="small" :icon="Delete" title="删除文件夹" @click.stop="removeFolder(folder)" />
            </span>
          </div>

          <p class="folder-hint">拖动文稿到文件夹即可分类；删除文件夹只会把文稿退回未分类。</p>
        </aside>

        <div class="file-main">
          <div class="file-toolbar">
            <el-checkbox
              :model-value="allVisibleSelected"
              :indeterminate="someVisibleSelected"
              :disabled="!currentList.length"
              @change="(value) => toggleSelectAll(Boolean(value))"
            >
              全选
            </el-checkbox>
            <span v-if="selectedCount" class="selected-count">已选 {{ selectedCount }} 条</span>
            <el-select
              v-model="moveTarget"
              size="small"
              placeholder="移动到文件夹"
              class="move-select"
              :disabled="!selectedCount || moving"
              @change="applyMoveTarget"
            >
              <el-option label="移到未分类" value="__none__" />
              <el-option v-for="folder in folders" :key="folder.id" :label="folder.name" :value="folder.id" />
            </el-select>

            <el-button
              size="small"
              :icon="Download"
              :loading="mergingDownload"
              title="调整顺序后把选中的 AI 总结合并成一个 txt；未勾选时合并当前列表里的全部 AI 总结"
              @click="openMergeDialog"
            >
              合并下载
            </el-button>

            <div class="kind-tabs">
              <button type="button" :class="{ on: kindFilter === 'all' }" @click="kindFilter = 'all'">全部</button>
              <button type="button" :class="{ on: kindFilter === 'transcript' }" @click="kindFilter = 'transcript'">原文稿</button>
              <button type="button" :class="{ on: kindFilter === 'summary' }" @click="kindFilter = 'summary'">AI 总结</button>
            </div>
          </div>

          <div v-loading="transcriptsLoading || moving" class="history-list">
            <div v-if="!transcriptList.length && !transcriptsLoading" class="empty-hint">
              还没有已保存文稿。完成一次提取，或在上面让 AI 总结并保存后，会出现在这里。
            </div>
            <div v-else-if="!currentList.length && !transcriptsLoading" class="empty-hint">
              当前文件夹 / 筛选条件下没有文稿。
            </div>

            <div
              v-for="item in currentList"
              :key="item.id"
              class="history-row"
              :class="{
                on: viewingTranscriptId === item.id || summaryDetail?.id === item.id,
                selected: isSelected(item.id),
              }"
              draggable="true"
              @click="openRecord(item)"
              @dragstart="onDragStart(item, $event)"
              @dragend="dragOverFolderId = undefined; draggingIds = []"
            >
              <el-checkbox
                class="row-check"
                :model-value="isSelected(item.id)"
                @click.stop
                @change="(value) => toggleSelect(item.id, Boolean(value))"
              />
              <span class="drag-handle" title="拖动到文件夹分类"><el-icon><Rank /></el-icon></span>

              <div class="history-body">
                <div class="history-title-row">
                  <span class="kind-badge" :class="kindOf(item)">{{ kindOf(item) === 'summary' ? 'AI 总结' : '原文稿' }}</span>
                  <span class="history-title">{{ item.title || '未命名文稿' }}</span>
                </div>
                <span class="history-meta">
                  <template v-if="kindOf(item) === 'summary'">
                    <span>来源：{{ item.sourceTitle || '原文稿' }}</span>
                  </template>
                  <template v-else>
                    <span>{{ item.source === 'asr' ? '本地转写' : '官方字幕' }}</span>
                  </template>
                  <span v-if="item.part"> · {{ item.part }}</span>
                  <span> · {{ item.chars }} 字</span>
                  <span> · {{ item.folderId ? folderName(item.folderId) : '未分类' }}</span>
                  <span> · {{ formatTime(item.createdAt) }}</span>
                </span>
              </div>

              <div class="history-actions">
                <el-button text size="small" :loading="transcriptBusyId === item.id" @click.stop="openRecord(item)">
                  查看
                </el-button>
                <el-button text size="small" :icon="Download" @click.stop="downloadTranscript(item)">下载</el-button>
                <el-button text size="small" type="danger" :icon="Delete" @click.stop="deleteTranscript(item)">
                  删除
                </el-button>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>

    <!-- 字幕登录配置（SESSDATA） -->
    <section class="card settings-card">
      <button type="button" class="settings-head" @click="settingsOpen = !settingsOpen">
        <span class="settings-title">字幕登录配置</span>
        <span class="settings-status" :class="{ ok: settings?.configured }">{{ settingsSummary }}</span>
        <span class="settings-arrow" :class="{ open: settingsOpen }">›</span>
      </button>

      <div v-if="settingsOpen" class="settings-body">
        <p class="field-note">
          B站的字幕（包括 AI 字幕）接口需要登录态。在电脑浏览器登录B站 → 按 F12 →
          「应用 / 存储」→ Cookie → 找到 <code>SESSDATA</code>，复制它的值粘贴到这里保存。
          服务端会先校验有效性再落盘；该值只存在你自己的服务端数据目录里。
        </p>
        <div class="input-row">
          <el-input
            v-model="sessdataInput"
            type="password"
            show-password
            placeholder="粘贴 SESSDATA 的值（留空提交 = 清除已保存的配置）"
            :disabled="savingSettings"
          />
          <el-button type="primary" :loading="savingSettings" @click="saveSessdata">
            保存并校验
          </el-button>
        </div>
        <div v-if="settings" class="env-status">
          <span :class="settings.pythonOk ? 'ok' : 'bad'">
            Python：{{ settings.pythonOk ? '正常' : '未找到' }}
          </span>
          <span :class="settings.whisperOk ? 'ok' : 'bad'">
            faster-whisper：{{ settings.whisperOk ? '已安装' : '未安装（无字幕视频将无法本地转写）' }}
          </span>
          <span class="mono text-muted">{{ settings.pythonPath }}</span>
        </div>
      </div>
    </section>

    <!-- 已保存原文稿预览：独立文本框，不占用当前 B站文字稿结果区 -->
    <el-drawer v-model="transcriptViewer" :title="transcriptDetail?.title || '原文稿'" size="860px">
      <template v-if="transcriptDetail">
        <div class="viewer-meta">
          <span>{{ transcriptDetail.source === 'asr' ? '本地转写' : '官方字幕' }}</span>
          <span v-if="transcriptDetail.part"> · {{ transcriptDetail.part }}</span>
          <span> · {{ transcriptDetail.chars }} 字</span>
          <span> · {{ formatTime(transcriptDetail.createdAt) }}</span>
        </div>
        <pre class="viewer-text">{{ transcriptDetail.text || '' }}</pre>
        <BiliAiSummary
          :transcript-id="transcriptDetail.id"
          :title="transcriptDetail.title || ''"
          @saved="onSummarySaved"
        />
      </template>
      <template #footer>
        <el-button :icon="Switch" @click="openReplace('viewer')">词替换</el-button>
        <el-button :icon="CopyDocument" @click="copyViewerTranscript">复制全文</el-button>
        <el-button :icon="Download" @click="downloadViewerTranscript">下载 txt</el-button>
        <el-button type="primary" @click="transcriptViewer = false">关闭</el-button>
      </template>
    </el-drawer>

    <!-- B站 AI 总结设置 -->
    <BiliSummarySettingsDrawer v-model="biliSettingsVisible" />

    <!-- AI 总结预览 -->
    <el-drawer v-model="summaryViewer" :title="summaryDetail?.title || 'AI 总结'" size="680px">
      <template v-if="summaryDetail">
        <div class="summary-meta">
          <span>来源：{{ summaryDetail.sourceTitle || '原文稿' }}</span>
          <span v-if="summaryDetail.part"> · {{ summaryDetail.part }}</span>
          <span> · {{ summaryDetail.chars }} 字</span>
          <span> · {{ formatTime(summaryDetail.createdAt) }}</span>
        </div>
        <div class="summary-content">
          <RichText :text="summaryDetail.text || ''" />
        </div>
      </template>
      <template #footer>
        <el-button v-if="summaryDetail?.sourceId" @click="openSummarySource">查看原文稿</el-button>
        <el-button :icon="Download" @click="downloadSummary">下载 txt</el-button>
        <el-button type="danger" plain :icon="Delete" @click="summaryDetail && deleteTranscript(summaryDetail)">
          删除
        </el-button>
        <el-button type="primary" @click="summaryViewer = false">关闭</el-button>
      </template>
    </el-drawer>

    <!-- 文字稿词替换 -->
    <BiliWordReplaceDialog v-model="replaceVisible" :text="replaceText" @apply="applyReplace" />

    <!-- 合并下载：调整顺序后合成一个 txt -->
    <BiliMergeDownloadDialog
      v-model="mergeDialogVisible"
      :items="mergeItems"
      @confirm="runMergeDownload"
    />
  </div>
</template>

<style scoped>
.bili-grid {
  display: grid;
  grid-template-columns: minmax(0, 5fr) minmax(0, 7fr);
  gap: 18px;
  align-items: stretch;
  margin-bottom: 18px;
}

.bili-grid > .card { height: 100%; }

@media (max-width: 1100px) {
  .bili-grid { grid-template-columns: minmax(0, 1fr); }
}

.input-row {
  display: flex;
  gap: 10px;
}

.input-row .el-input { flex: 1; }

.history-strip {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  margin-top: 10px;
}

.history-label {
  font-size: 11px;
  color: var(--ink-4);
}

.history-chip {
  padding: 3px 9px;
  font-size: 11px;
  font-family: var(--font-mono, monospace);
}

.history-clear {
  padding: 3px 6px;
  border: none;
  background: transparent;
  color: var(--ink-4);
  font-size: 11px;
  cursor: pointer;
}

.history-clear:hover { color: var(--ink-2); }

.video-info {
  margin-top: 18px;
  padding: 14px 16px;
  border-radius: 10px;
  background: var(--bg-soft);
  border: 1px solid var(--line);
}

.video-title {
  font-size: 15px;
  font-weight: 600;
  color: var(--ink-1);
  line-height: 1.5;
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  overflow: hidden;
}

.video-meta {
  display: flex;
  flex-wrap: wrap;
  gap: 14px;
  margin-top: 8px;
  font-size: 12px;
  color: var(--ink-3);
}

.field-label {
  margin: 16px 0 8px;
  font-size: 12px;
  font-weight: 600;
  letter-spacing: 0.3px;
  color: var(--ink-3);
}

.field-note {
  margin: 8px 0 0;
  font-size: 11.5px;
  color: var(--ink-4);
  line-height: 1.7;
}

.field-note code {
  padding: 1px 5px;
  border-radius: 4px;
  background: var(--bg-soft);
  font-family: var(--font-mono, monospace);
  font-size: 11px;
}

.chips {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.chip {
  padding: 6px 13px;
  border-radius: 999px;
  border: 1px solid var(--line-strong);
  background: var(--bg-card);
  font-size: 12.5px;
  color: var(--ink-2);
  cursor: pointer;
  transition: border-color 0.15s ease, background 0.15s ease, color 0.15s ease;
}

.chip:hover:not(:disabled) { border-color: var(--line-strong); }

.chip.on {
  border-color: var(--line-strong);
  background: var(--brand-soft);
  color: var(--brand);
  font-weight: 600;
}

.chip:disabled { opacity: 0.55; cursor: not-allowed; }

.page-chips .chip {
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.page-pager {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  margin-top: 9px;
  font-size: 10.5px;
  color: var(--ink-3);
}

.page-step {
  width: 24px;
  height: 24px;
  border: 1px solid var(--line);
  border-radius: 6px;
  background: var(--bg-card);
  color: var(--ink-2);
  font-size: 14px;
  line-height: 1;
  cursor: pointer;
}

.page-step:disabled { opacity: 0.35; cursor: not-allowed; }

.ai-tag {
  margin-left: 5px;
  padding: 0 5px;
  border-radius: 999px;
  background: var(--brand-soft);
  color: var(--brand);
  font-size: 10px;
  font-weight: 700;
  vertical-align: 1px;
}

.run-row {
  display: flex;
  align-items: center;
  gap: 14px;
  margin-top: 22px;
  flex-wrap: wrap;
}

.run-hint { font-size: 12px; }

.empty-hint {
  padding: 26px 6px;
  font-size: 12.5px;
  color: var(--ink-4);
  text-align: center;
}

.result-card { display: flex; flex-direction: column; }

.result-meta {
  font-size: 12px;
  color: var(--ink-3);
  font-variant-numeric: tabular-nums;
}

.progress-block {
  padding: 14px 22px 0;
}

.progress-text {
  margin-top: 6px;
  font-size: 12px;
  color: var(--ink-3);
  font-variant-numeric: tabular-nums;
}

.result-body {
  padding: 20px 22px;
  flex: 1;
  min-height: 420px;
  max-height: 560px;
  overflow-y: auto;
}

.result-text {
  white-space: pre-wrap;
  word-break: break-word;
  font-family: 'Source Han Serif SC', 'Songti SC', 'STSong', serif;
  font-size: 15px;
  line-height: 1.95;
  color: var(--ink-1);
}

.follow-row {
  display: flex;
  justify-content: center;
  padding: 0 0 10px;
}

.follow-row button {
  padding: 3px 10px;
  border: 1px solid var(--line);
  border-radius: 999px;
  background: var(--bg-card);
  color: var(--ink-3);
  font-size: 10.5px;
  cursor: pointer;
}

.follow-row button:hover {
  border-color: var(--line-strong);
  color: var(--ink-1);
}

.caret {
  display: inline-block;
  width: 7px;
  height: 16px;
  margin-left: 2px;
  vertical-align: -2px;
  border-radius: 1px;
  background: var(--brand);
  animation: blink 1s steps(2, start) infinite;
}

@keyframes blink { to { opacity: 0; } }

.row-gap { display: flex; gap: 10px; }

/* ── 设置卡片 ── */
.settings-card { margin-bottom: 18px; }

.settings-head {
  display: flex;
  align-items: center;
  gap: 12px;
  width: 100%;
  padding: 16px 20px;
  border: none;
  background: transparent;
  cursor: pointer;
  text-align: left;
}

.settings-title {
  font-size: 14.5px;
  font-weight: 600;
  color: var(--ink-1);
}

.settings-status {
  font-size: 12px;
  color: var(--ink-4);
}

.settings-status.ok { color: var(--brand); }

.settings-arrow {
  margin-left: auto;
  font-size: 18px;
  color: var(--ink-4);
  transform: rotate(90deg);
  transition: transform 0.15s ease;
}

.settings-arrow.open { transform: rotate(-90deg); }

.settings-body {
  padding: 0 20px 18px;
  border-top: 1px solid var(--line);
  padding-top: 14px;
}

.env-status {
  display: flex;
  flex-wrap: wrap;
  gap: 16px;
  margin-top: 12px;
  font-size: 12px;
  color: var(--ink-3);
}

.env-status .ok { color: var(--brand); }

.env-status .bad { color: var(--warn); }

/* ── 提取记录 ── */
.history-card { margin-bottom: 18px; }

.history-head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 14px;
  margin-bottom: 12px;
}

.history-head h3 {
  margin: 0;
  font-size: 15px;
  font-weight: 600;
  color: var(--ink-1);
}

.history-head p {
  margin: 6px 0 0;
  font-size: 12.5px;
  line-height: 1.6;
  color: var(--ink-3);
}

.history-tools { display: flex; align-items: center; gap: 8px; flex: 0 0 auto; }
.history-count { font-size: 11.5px; }

.history-list { display: flex; flex-direction: column; gap: 6px; }

.history-row {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 8px 10px;
  border: 1px solid var(--line);
  border-radius: 9px;
  background: var(--bg-card);
  transition: border-color 0.15s ease, background 0.15s ease;
}

.history-row:hover { background: var(--bg-soft); }
.history-row.on { border-color: var(--line-strong); background: var(--brand-soft); }

.history-main {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 3px;
  padding: 0;
  border: none;
  background: transparent;
  text-align: left;
  cursor: pointer;
}

.history-title {
  font-size: 13px;
  font-weight: 550;
  color: var(--ink-1);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.history-meta {
  font-size: 11px;
  color: var(--ink-3);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.history-actions { display: flex; align-items: center; gap: 2px; flex: 0 0 auto; }

/* ── 文稿文件夹 / 文件管理器 ── */
.file-manager {
  display: grid;
  grid-template-columns: 200px minmax(0, 1fr);
  gap: 14px;
  align-items: start;
}

.folder-side {
  min-width: 0;
  padding: 10px;
  border: 1px solid var(--line);
  border-radius: 10px;
  background: var(--bg-soft);
}

.folder-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding: 0 4px 7px;
  font-size: 12px;
  font-weight: 600;
  color: var(--ink-3);
}

.folder-item {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 7px 7px;
  border-radius: 7px;
  color: var(--ink-2);
  font-size: 12px;
  cursor: pointer;
  transition: background 0.15s ease, box-shadow 0.15s ease;
}

.folder-item:hover { background: var(--bg-card); }
.folder-item.on { background: var(--brand-soft); color: var(--brand); font-weight: 600; }

.folder-item.drop-on {
  outline: 2px dashed var(--brand);
  outline-offset: -2px;
  background: var(--brand-soft);
}

.folder-name {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.folder-count {
  flex: 0 0 auto;
  font-size: 10px;
  color: var(--ink-4);
  font-variant-numeric: tabular-nums;
}

.folder-actions {
  display: none;
  align-items: center;
  gap: 0;
  flex: 0 0 auto;
}

.folder-real:hover .folder-actions { display: flex; }

.folder-hint {
  margin: 10px 4px 2px;
  padding-top: 9px;
  border-top: 1px solid var(--line);
  font-size: 10.5px;
  line-height: 1.6;
  color: var(--ink-4);
}

.file-main { min-width: 0; }

.file-toolbar {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
  margin-bottom: 9px;
}

.selected-count { font-size: 11px; color: var(--ink-3); }
.move-select { width: 150px; }

.kind-tabs {
  display: inline-flex;
  gap: 2px;
  margin-left: auto;
  padding: 2px;
  border: 1px solid var(--line);
  border-radius: 8px;
  background: var(--bg-soft);
}

.kind-tabs button {
  padding: 3px 8px;
  border: none;
  border-radius: 6px;
  background: transparent;
  color: var(--ink-3);
  font-size: 10.5px;
  cursor: pointer;
}

.kind-tabs button.on {
  background: var(--bg-card);
  color: var(--ink-1);
  font-weight: 600;
}

.history-row { cursor: pointer; }

.history-row.selected {
  border-color: var(--brand);
  background: var(--brand-soft);
}

.row-check { flex: 0 0 auto; }
.row-check :deep(.el-checkbox__label) { display: none; }

.drag-handle {
  flex: 0 0 auto;
  display: flex;
  color: var(--ink-4);
  cursor: grab;
}

.drag-handle:active { cursor: grabbing; }

.history-body {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 3px;
}

.history-title-row {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
}

.kind-badge {
  flex: 0 0 auto;
  padding: 1px 5px;
  border: 1px solid var(--line);
  border-radius: 4px;
  font-size: 9.5px;
  line-height: 1.6;
  color: var(--ink-3);
  background: var(--bg-soft);
}

.kind-badge.summary {
  border-color: transparent;
  background: var(--brand-soft);
  color: var(--brand);
}

.history-title { min-width: 0; }

.summary-meta {
  margin-bottom: 14px;
  font-size: 11.5px;
  color: var(--ink-3);
}

.viewer-meta {
  margin-bottom: 12px;
  font-size: 11.5px;
  color: var(--ink-3);
}

.viewer-text {
  margin: 0;
  max-height: 320px;
  overflow: auto;
  padding: 14px 16px;
  border: 1px solid var(--line);
  border-radius: 9px;
  background: var(--bg-soft);
  font-family: 'Source Han Serif SC', 'Songti SC', 'STSong', serif;
  font-size: 14px;
  line-height: 1.95;
  color: var(--ink-1);
  white-space: pre-wrap;
  word-break: break-word;
}

.summary-content {
  font-size: 13.5px;
  line-height: 1.85;
  color: var(--ink-1);
  word-break: break-word;
}

@media (max-width: 1000px) {
  .file-manager { grid-template-columns: 1fr; }
  .folder-side { display: flex; flex-wrap: wrap; gap: 4px; align-items: center; }
  .folder-head { width: 100%; padding-bottom: 2px; }
  .folder-item { flex: 0 0 auto; }
  .folder-actions { display: flex; }
  .folder-hint { width: 100%; margin: 4px; border-top: none; padding-top: 0; }
  .kind-tabs { margin-left: 0; }
}

@media (max-width: 760px) {
  .history-row { align-items: flex-start; flex-wrap: wrap; }
  .history-actions { width: 100%; justify-content: flex-end; }
  .file-toolbar { align-items: flex-start; }
  .move-select { width: 100%; }
}
</style>
