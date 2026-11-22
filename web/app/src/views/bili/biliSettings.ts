/** B站 AI 总结的模型设置：保存在 deepseek.bili_summary_settings 单行表 */
import { reactive } from 'vue';
import { api } from '@/api';
import type { Row } from '@/api';
import { MODEL_OPTIONS, REASONING_OPTIONS } from '@/views/writing/novelSettings';

export { MODEL_OPTIONS, REASONING_OPTIONS };

export interface BiliSummarySettings {
  id: number | null;
  model: string;
  temperature: number;
  maxTokens: number;
  systemPrompt: string;
  enableThinking: boolean;
  reasoningEffort: string;
}

export const biliSummarySettings = reactive<BiliSummarySettings>({
  id: null,
  model: 'deepseek-flash',
  temperature: 0.3,
  maxTokens: 32768,
  systemPrompt: '',
  enableThinking: true,
  reasoningEffort: 'high',
});

function num(value: unknown, fallback: number): number {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : fallback;
}

function bool(value: unknown, fallback: boolean): boolean {
  if (value === null || value === undefined) return fallback;
  return Number(value) === 1 || value === true || value === '1';
}

function apply(row: Row | undefined): void {
  if (!row) return;
  biliSummarySettings.id = Number(row.id);
  biliSummarySettings.model = String(row.model || 'deepseek-flash');
  biliSummarySettings.temperature = num(row.temperature, 0.3);
  biliSummarySettings.maxTokens = num(row.max_tokens, 32768);
  biliSummarySettings.systemPrompt = String(row.system_prompt ?? '');
  biliSummarySettings.enableThinking = bool(row.enable_thinking, true);
  biliSummarySettings.reasoningEffort = String(row.reasoning_effort || 'high');
}

export async function loadBiliSummarySettings(): Promise<void> {
  try {
    const res = await api.listRows('deepseek', 'bili_summary_settings', { page: 1, pageSize: 1 });
    apply(res.data[0]);
  } catch {
    // 首次使用没有设置行时保持默认值
  }
}

export async function saveBiliSummarySettings(): Promise<void> {
  const payload = {
    model: biliSummarySettings.model,
    temperature: biliSummarySettings.temperature,
    max_tokens: biliSummarySettings.maxTokens,
    system_prompt: biliSummarySettings.systemPrompt,
    enable_thinking: biliSummarySettings.enableThinking ? 1 : 0,
    reasoning_effort: biliSummarySettings.reasoningEffort,
  };
  if (biliSummarySettings.id) {
    await api.updateRow('deepseek', 'bili_summary_settings', biliSummarySettings.id, payload);
  } else {
    const created = await api.createRow('deepseek', 'bili_summary_settings', payload);
    biliSummarySettings.id = Number(created.pk);
  }
}

export function biliSummaryRequestSettings() {
  return {
    model: biliSummarySettings.model,
    temperature: biliSummarySettings.temperature,
    maxTokens: biliSummarySettings.maxTokens,
    systemPrompt: biliSummarySettings.systemPrompt,
    enableThinking: biliSummarySettings.enableThinking,
    reasoningEffort: biliSummarySettings.reasoningEffort,
  };
}