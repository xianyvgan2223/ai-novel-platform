<script setup lang="ts">
import { computed, nextTick, onUnmounted, ref, watch } from 'vue';
import { ElMessage, ElMessageBox } from 'element-plus';
import { Check, CopyDocument, Promotion, VideoPause } from '@element-plus/icons-vue';
import RichText from '@/components/RichText.vue';
import { api } from '@/api';
import type { BiliTranscriptDetail } from '@/api';
import { biliSummaryRequestSettings } from '@/views/bili/biliSettings';

const props = defineProps<{
  transcriptId: string;
  title: string;
}>();

const emit = defineEmits<{ saved: [BiliTranscriptDetail] }>();

interface AiTurn {
  role: 'user' | 'assistant';
  content: string;
  /** 模型返回的 reasoning_content；生成时展开，结束后收起 */
  thinking?: string;
  thinkingOpen?: boolean;
  thinkingCollapseScheduled?: boolean;
  streaming?: boolean;
  error?: string;
  saved?: boolean;
}

const turns = ref<AiTurn[]>([]);
const prompt = ref('');
const streaming = ref(false);
const controller = ref<AbortController | null>(null);
const chatBox = ref<HTMLElement | null>(null);
const autoFollow = ref(true);

const suggestions = [
  '用 5 条要点总结这篇文稿的核心观点',
  '提取文稿里提到的所有书单 / 人名 / 工具',
  '整理成一份可以直接执行的行动清单',
  '这篇文稿有哪些前后矛盾或没有展开的地方？',
];

const canSend = computed(() => Boolean(props.transcriptId) && Boolean(prompt.value.trim()) && !streaming.value);

function scrollChat(force = false): void {
  if (!force && !autoFollow.value) return;
  void nextTick(() => {
    const box = chatBox.value;
    if (box) box.scrollTop = box.scrollHeight;
  });
}

/** 用户往上翻时暂停跟随；回到底部附近后恢复 */
function onChatScroll(): void {
  const box = chatBox.value;
  if (!box) return;
  autoFollow.value = box.scrollHeight - box.scrollTop - box.clientHeight < 80;
}

function resetChat(): void {
  controller.value?.abort();
  controller.value = null;
  streaming.value = false;
  turns.value = [];
  prompt.value = '';
  autoFollow.value = true;
}

/** 生成结束后稍等再收起，避免快模型时气泡刚出现就消失；用户仍可点击展开。 */
function collapseThinkingSoon(turn: AiTurn): void {
  if (!turn.thinking || turn.thinkingCollapseScheduled) return;
  turn.thinkingCollapseScheduled = true;
  // 快模型可能在思考事件到达的同一帧就结束：先强制展开一帧，再延时收起
  turn.thinkingOpen = true;
  window.setTimeout(() => {
    turn.thinkingOpen = false;
  }, 1100);
}

/** 把当前对话写回服务端，重新打开这条文稿时能看到之前的聊天。 */
function persistHistory(): void {
  const id = props.transcriptId;
  if (!id) return;
  const payload = turns.value
    .filter((turn) => turn.content.trim())
    .map((turn) => ({ role: turn.role, content: turn.content }));
  void api.bili.saveChatHistory(id, payload).catch(() => {
    // 写回失败不影响当前对话，下次发送时会再写一次
  });
}

async function loadHistory(id: string): Promise<void> {
  resetChat();
  if (!id) return;
  try {
    const res = await api.bili.chatHistory(id);
    if (props.transcriptId !== id || streaming.value) return;
    const restored: AiTurn[] = [];
    for (const turn of res.turns ?? []) {
      const content = String(turn.content ?? '').trim();
      if (!content) continue;
      restored.push({ role: turn.role === 'assistant' ? 'assistant' : 'user', content });
    }
    turns.value = restored;
    autoFollow.value = true;
    scrollChat(true);
  } catch {
    // 没有历史记录或读取失败时保持空白，不影响新对话
  }
}

/** 新对话：清空界面，同时清掉服务端保存的历史。 */
function newChat(): void {
  resetChat();
  persistHistory();
}

watch(() => props.transcriptId, (id) => void loadHistory(id), { immediate: true });

async function ask(text?: string): Promise<void> {
  if (streaming.value) return;
  if (!props.transcriptId) {
    ElMessage.warning('完成一次提取并保存后，才能用 AI 总结');
    return;
  }
  const question = (text ?? prompt.value).trim();
  if (!question) return;

  turns.value.push({ role: 'user', content: question });
  turns.value.push({ role: 'assistant', content: '', thinking: '', thinkingOpen: false, streaming: true });
  // 必须拿数组里的响应式代理：直接改 push 进去的原始对象不会触发渲染
  const answer = turns.value[turns.value.length - 1];
  prompt.value = '';
  streaming.value = true;
  autoFollow.value = true;
  controller.value = new AbortController();
  scrollChat(true);

  const history = turns.value
    .filter((turn) => !turn.streaming && turn.content.trim())
    .map((turn) => ({ role: turn.role, content: turn.content }));
  let finished = false;
  try {
    await api.bili.chat(
      props.transcriptId,
      history,
      biliSummaryRequestSettings(),
      {
        onEvent: (event) => {
          if (event.type === 'done') finished = true;
          if (event.type === 'thinking' && event.text) {
            const first = !answer.thinking;
            answer.thinking = (answer.thinking ?? '') + String(event.text);
            if (first) answer.thinkingOpen = true;
            scrollChat();
          }
        },
        onDelta: (delta) => {
          answer.content += delta;
          scrollChat();
        },
        onDone: () => {
          answer.streaming = false;
          collapseThinkingSoon(answer);
          streaming.value = false;
          scrollChat();
        },
      },
      controller.value.signal,
    );
    persistHistory();
  } catch (err) {
    if ((err as Error).name === 'AbortError') {
      ElMessage.info('已停止，保留已经生成的内容');
    } else {
      answer.error = err instanceof Error ? err.message : String(err);
      if (!answer.content) ElMessage.error(answer.error);
    }
  } finally {
    answer.streaming = false;
    collapseThinkingSoon(answer);
    streaming.value = false;
    controller.value = null;
    if (!finished && !answer.error && !answer.content) {
      answer.error = '没有收到返回，请重试';
    }
    scrollChat();
  }
}

function stop(): void {
  controller.value?.abort();
}

async function saveTurn(turn: AiTurn, index: number): Promise<void> {
  if (!props.transcriptId || !turn.content.trim() || turn.streaming) return;
  const defaultTitle = (props.title || 'B站视频') + ' · AI 总结';
  let title = defaultTitle;
  try {
    const result = await ElMessageBox.prompt('保存为一条独立的 AI 总结，可以稍后在下方文件夹里整理。', '保存 AI 总结', {
      inputValue: defaultTitle,
      confirmButtonText: '保存',
      cancelButtonText: '取消',
      inputValidator: (value: string) => Boolean(value.trim()) || '请填写标题',
    });
    title = String(result.value ?? '').trim() || defaultTitle;
  } catch {
    return;
  }

  const history = turns.value
    .slice(0, index + 1)
    .filter((item) => item.content.trim())
    .map((item) => ({ role: item.role, content: item.content }));
  try {
    const saved = await api.bili.saveSummary({
      sourceId: props.transcriptId,
      title,
      content: turn.content,
      promptHistory: history,
    });
    turn.saved = true;
    ElMessage.success('已保存到下方文稿区');
    emit('saved', saved);
  } catch (err) {
    ElMessage.error(err instanceof Error ? err.message : String(err));
  }
}

async function copyTurn(turn: AiTurn): Promise<void> {
  try {
    await navigator.clipboard.writeText(turn.content);
    ElMessage.success('已复制');
  } catch {
    ElMessage.warning('浏览器没有允许复制');
  }
}

onUnmounted(() => controller.value?.abort());
</script>

<template>
  <section class="card ai-card">
    <div class="card-head">
      <h3>AI 总结</h3>
      <div class="ai-head-right">
        <span class="ai-meta">基于当前文字稿 · 支持多轮追问 · 结果单独保存</span>
        <el-button text size="small" :disabled="!turns.length && !streaming" @click="newChat">新对话</el-button>
      </div>
    </div>

    <div v-if="!transcriptId" class="ai-disabled">
      完成一次提取并保存文字稿后，就可以在这里输入提示词让 AI 总结。
    </div>

    <template v-else>
      <div ref="chatBox" class="ai-chat" @scroll="onChatScroll">
        <div v-if="!turns.length" class="ai-empty">
          输入一个问题或总结要求，AI 只根据上面的文字稿回答；可以连续追问，最后把满意的结果保存到下方。
        </div>

        <div v-for="(turn, index) in turns" :key="index" class="ai-turn" :class="turn.role">
          <div class="ai-who">{{ turn.role === 'user' ? '你' : 'AI' }}</div>
          <div class="ai-bubble">
            <template v-if="turn.role === 'user'">{{ turn.content }}</template>
            <template v-else>
              <div v-if="turn.thinking" class="ai-thinking">
                <button
                  type="button"
                  class="ai-thinking-head"
                  @click="turn.thinkingOpen = !turn.thinkingOpen"
                >
                  <span>思考过程</span>
                  <span class="ai-thinking-toggle">{{ turn.thinkingOpen ? '收起' : '展开' }}</span>
                </button>
                <div v-if="turn.thinkingOpen" class="ai-thinking-body">{{ turn.thinking }}</div>
              </div>
              <RichText v-if="turn.content" :text="turn.content" />
              <span v-if="turn.streaming" class="caret" />
              <p v-if="turn.error" class="ai-error">{{ turn.error }}</p>
              <div v-if="turn.content" class="ai-turn-actions">
                <el-button text size="small" :icon="CopyDocument" @click="copyTurn(turn)">复制</el-button>
                <el-button
                  text
                  size="small"
                  type="primary"
                  :icon="turn.saved ? Check : Promotion"
                  :disabled="turn.streaming || turn.saved"
                  @click="saveTurn(turn, index)"
                >
                  {{ turn.saved ? '已保存' : '保存这条结果' }}
                </el-button>
              </div>
            </template>
          </div>
        </div>
      </div>

      <div v-if="!autoFollow" class="ai-follow-row">
        <button type="button" @click="scrollChat(true)">↓ 回到底部跟随</button>
      </div>

      <div class="ai-suggestions">
        <button v-for="item in suggestions" :key="item" type="button" @click="ask(item)">
          {{ item }}
        </button>
      </div>

      <div class="ai-input">
        <el-input
          v-model="prompt"
          type="textarea"
          :rows="2"
          resize="vertical"
          placeholder="例如：用 5 条要点总结核心观点；再列出文稿提到的书单…"
          @keydown.ctrl.enter.prevent="ask()"
        />
        <div class="ai-input-actions">
          <span class="ai-hint">Ctrl + Enter 发送</span>
          <el-button v-if="!streaming" type="primary" :icon="Promotion" :disabled="!canSend" @click="ask()">
            发送
          </el-button>
          <el-button v-else type="danger" plain :icon="VideoPause" @click="stop">停止</el-button>
        </div>
      </div>
    </template>
  </section>
</template>

<style scoped>
.ai-card {
  margin-bottom: 18px;
}

.ai-meta {
  font-size: 11px;
  color: var(--ink-4);
}

.ai-head-right {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.ai-thinking {
  margin-bottom: 9px;
  border: 1px solid var(--line);
  border-radius: 8px;
  background: var(--bg-soft);
  overflow: hidden;
}

.ai-thinking-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  width: 100%;
  padding: 7px 10px;
  border: none;
  background: transparent;
  color: var(--ink-3);
  font-size: 11px;
  cursor: pointer;
}

.ai-thinking-head:hover { color: var(--ink-1); }

.ai-thinking-toggle {
  font-size: 10px;
  color: var(--ink-4);
}

.ai-thinking-body {
  max-height: 220px;
  overflow: auto;
  margin: 0 8px 8px;
  padding: 8px 9px;
  border-radius: 6px;
  background: var(--bg-card);
  font-size: 11.5px;
  line-height: 1.75;
  color: var(--ink-3);
  white-space: pre-wrap;
  word-break: break-word;
}

.ai-follow-row {
  display: flex;
  justify-content: center;
  padding: 0 20px 6px;
}

.ai-follow-row button {
  padding: 3px 10px;
  border: 1px solid var(--line);
  border-radius: 999px;
  background: var(--bg-card);
  color: var(--ink-3);
  font-size: 10.5px;
  cursor: pointer;
}

.ai-follow-row button:hover {
  border-color: var(--line-strong);
  color: var(--ink-1);
}

.ai-disabled {
  padding: 18px 20px 20px;
  font-size: 12px;
  color: var(--ink-4);
}

.ai-chat {
  max-height: 430px;
  overflow-y: auto;
  padding: 16px 20px 6px;
}

.ai-empty {
  padding: 8px 0 14px;
  font-size: 12px;
  line-height: 1.75;
  color: var(--ink-4);
}

.ai-turn {
  display: flex;
  align-items: flex-start;
  gap: 9px;
  margin-bottom: 14px;
}

.ai-turn.user {
  flex-direction: row-reverse;
}

.ai-who {
  flex: 0 0 auto;
  width: 24px;
  height: 24px;
  border-radius: 6px;
  background: var(--bg-soft);
  border: 1px solid var(--line);
  color: var(--ink-3);
  font-size: 10px;
  line-height: 22px;
  text-align: center;
}

.ai-turn.user .ai-who {
  background: var(--brand-soft);
  color: var(--brand);
  border-color: transparent;
}

.ai-bubble {
  max-width: min(760px, 88%);
  padding: 10px 13px;
  border: 1px solid var(--line);
  border-radius: 9px;
  background: var(--bg-card);
  font-size: 13px;
  line-height: 1.75;
  color: var(--ink-1);
  word-break: break-word;
  white-space: pre-wrap;
}

.ai-turn.user .ai-bubble {
  background: var(--brand-soft);
  border-color: transparent;
}

.ai-turn.assistant .ai-bubble {
  white-space: normal;
}

.ai-error {
  margin: 8px 0 0;
  color: var(--danger);
  font-size: 11.5px;
}

.ai-turn-actions {
  display: flex;
  justify-content: flex-end;
  margin-top: 4px;
}

.ai-suggestions {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  padding: 4px 20px 0;
}

.ai-suggestions button {
  padding: 4px 9px;
  border: 1px solid var(--line);
  border-radius: 999px;
  background: var(--bg-card);
  color: var(--ink-3);
  font-size: 11px;
  cursor: pointer;
}

.ai-suggestions button:hover {
  border-color: var(--line-strong);
  color: var(--ink-1);
}

.ai-input {
  padding: 12px 20px 16px;
}

.ai-input-actions {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 10px;
  margin-top: 8px;
}

.ai-hint {
  margin-right: auto;
  font-size: 10.5px;
  color: var(--ink-4);
}

.ai-caret,
.caret {
  display: inline-block;
  width: 2px;
  height: 14px;
  margin-left: 2px;
  background: var(--brand);
  vertical-align: -2px;
  animation: blink 0.9s steps(1) infinite;
}

@keyframes blink {
  50% { opacity: 0; }
}

@media (max-width: 760px) {
  .ai-bubble { max-width: 92%; }
}
</style>