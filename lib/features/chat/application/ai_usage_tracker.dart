import 'chat_context_budget.dart';

/// AI 对话页共用的 usage 统计：上下文占用、缓存命中、压缩状态。
///
/// 不负责发请求，只接收 API 返回的 usage 分片；各页面在自己的请求开始时
/// [beginRequest]、收到分片时 [capture]，UI 读 [snapshot]。
class AiUsageTracker {
  int _contextTokens = 0;
  int _cachedTokens = 0;
  int _completionTokens = 0;
  int _window = 0;
  int _totalPromptTokens = 0;
  int _totalCachedTokens = 0;
  int _estimatedTokens = 0;
  bool _receivedUsage = false;
  bool _isCompacting = false;
  int _lastCompactedCount = 0;

  int get contextTokens => _contextTokens;
  int get cachedTokens => _cachedTokens;
  int get completionTokens => _completionTokens;
  int get window => _window;
  int get totalPromptTokens => _totalPromptTokens;
  int get totalCachedTokens => _totalCachedTokens;
  int get estimatedTokens => _estimatedTokens;
  bool get isCompacting => _isCompacting;
  int get lastCompactedCount => _lastCompactedCount;

  int get displayContextTokens =>
      _contextTokens > 0 ? _contextTokens : _estimatedTokens;

  int? get cachePercent {
    if (_totalPromptTokens <= 0) return null;
    final value = (_totalCachedTokens * 100 / _totalPromptTokens).round();
    return value > 100 ? 100 : value;
  }

  int? get lastCachePercent {
    if (_contextTokens <= 0) return null;
    final value = (_cachedTokens * 100 / _contextTokens).round();
    return value > 100 ? 100 : value;
  }

  /// 每次请求前调用。不会清空会话累计值，只重置本次请求状态。
  void beginRequest({required int estimatedTokens, required int window}) {
    _estimatedTokens = estimatedTokens;
    _window = window > 0 ? window : ChatContextBudget.defaultWindow;
    _contextTokens = 0;
    _cachedTokens = 0;
    _completionTokens = 0;
    _receivedUsage = false;
  }

  /// 接收一个流式 / 非流式分片。usage 只应在一次请求里计一次。
  void capture(Map<String, dynamic> chunk) {
    final usage = chunk['usage'];
    if (usage is! Map) return;
    final prompt = usage['prompt_tokens'];
    final completion = usage['completion_tokens'];
    var cached = usage['prompt_cache_hit_tokens'];
    if (cached == null) {
      final details = usage['prompt_tokens_details'];
      if (details is Map) cached = details['cached_tokens'];
    }
    final promptTokens = prompt is num ? prompt.toInt() : null;
    final cachedTokens = cached is num ? cached.toInt() : null;

    if (promptTokens != null) {
      _contextTokens = promptTokens;
      _estimatedTokens = promptTokens;
      if (!_receivedUsage) _totalPromptTokens += promptTokens;
    }
    if (cachedTokens != null) {
      _cachedTokens = cachedTokens;
      if (!_receivedUsage) _totalCachedTokens += cachedTokens;
    }
    if (completion is num) _completionTokens = completion.toInt();
    if (promptTokens != null || cachedTokens != null) _receivedUsage = true;
  }

  /// 非流式响应：直接从 response['usage'] 取。
  void captureResponse(Map<String, dynamic> response) => capture(response);

  void setCompacting(bool value) {
    if (_isCompacting == value) return;
    _isCompacting = value;
  }

  void markCompacted(int count) {
    if (count <= 0) return;
    _lastCompactedCount = count;
    _contextTokens = 0;
    _estimatedTokens = 0;
  }

  /// 新对话 / 清空对话时重置全部累计值。
  void resetSession() {
    _contextTokens = 0;
    _cachedTokens = 0;
    _completionTokens = 0;
    _totalPromptTokens = 0;
    _totalCachedTokens = 0;
    _estimatedTokens = 0;
    _receivedUsage = false;
    _isCompacting = false;
    _lastCompactedCount = 0;
  }

  AiUsageSnapshot get snapshot => AiUsageSnapshot(
    tokens: displayContextTokens,
    window: _window,
    cache: cachePercent,
    compacted: _lastCompactedCount,
    compacting: _isCompacting,
  );
}

/// 用量条渲染用的一帧快照。
class AiUsageSnapshot {
  final int tokens;
  final int window;
  final int? cache;
  final int compacted;
  final bool compacting;

  const AiUsageSnapshot({
    required this.tokens,
    required this.window,
    required this.cache,
    required this.compacted,
    required this.compacting,
  });

  static const empty = AiUsageSnapshot(
    tokens: 0,
    window: 0,
    cache: null,
    compacted: 0,
    compacting: false,
  );

  bool get isEmpty =>
      tokens <= 0 && window <= 0 && compacted == 0 && !compacting;
}
