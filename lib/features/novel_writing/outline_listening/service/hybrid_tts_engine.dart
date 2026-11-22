import 'package:flutter/foundation.dart';

import 'tts_engine.dart';
import 'tts_engine_fallback.dart';

/// TTS 引擎组合：系统 TTS 优先，系统不可用时自动落到 App 内置离线语音。
///
/// DeepSeek 官方 TTS 已移除（在线 TTS 依赖 api.deepseek.com 的额外接口/网络，
/// 稳定性不佳，且与系统 TTS 的断句、后台播放语义冲突）。现在只保留本机链路。
class HybridTtsEngine implements TtsEngine {
  HybridTtsEngine({FallbackTtsEngine? system})
    : _system = system ?? FallbackTtsEngine();

  final FallbackTtsEngine _system;

  String _selected = TtsEngineOption.autoId;
  bool _systemReady = false;
  bool _disposed = false;
  String _error = '';

  bool get usingBuiltinVoice => _system.usingLocal;

  @override
  bool get isAvailable => _system.isAvailable;

  @override
  bool get isSpeaking => _system.isSpeaking;

  @override
  String get errorMessage => _error.isNotEmpty ? _error : _system.errorMessage;

  @override
  String get selectedEngineId => _selected;

  @override
  void setCallbacks({
    required VoidCallback onDone,
    void Function(String message)? onError,
  }) {
    _system.setCallbacks(
      onDone: onDone,
      onError: (message) {
        _error = message;
        onError?.call(message);
      },
    );
  }

  @override
  Future<bool> init({String language = 'zh-CN'}) async {
    _systemReady = await _system.init(language: language);
    _error = _systemReady ? '' : _system.errorMessage;
    return _systemReady;
  }

  @override
  Future<bool> speak(TtsSpeechRequest request) async {
    _error = '';
    if (!_system.isAvailable) {
      _systemReady = await _system.init(language: request.language);
      if (!_systemReady) {
        _error = _system.errorMessage;
        return false;
      }
    }
    return _system.speak(request);
  }

  @override
  Future<void> stop() async {
    await _system.stop();
  }

  @override
  Future<void> setBackgroundPlayback(bool enabled) async {
    await _system.setBackgroundPlayback(enabled);
  }

  @override
  Future<TtsEngineStatus> diagnose() async {
    if (!_systemReady) _systemReady = await _system.init();
    return _system.diagnose();
  }

  @override
  Future<void> reset() async {
    await _system.reset();
    _systemReady = false;
  }

  @override
  Future<bool> openTtsSettings() => _system.openTtsSettings();

  @override
  Future<bool> openVoiceEngineStore({String query = '语音引擎'}) =>
      _system.openVoiceEngineStore(query: query);

  @override
  Future<List<TtsEngineOption>> availableEngines() =>
      _system.availableEngines();

  @override
  Future<void> selectEngine(String engineId) async {
    if (engineId == TtsEngineOption.autoId ||
        engineId == TtsEngineOption.builtinId) {
      await _system.selectEngine(engineId);
      _selected = engineId;
      return;
    }
    // 旧版本保存过 DeepSeek 音色（deepseek:stella / deepseek:tide）；
    // 现在统一迁回系统默认，避免设置里残留一个无法启动的引擎。
    if (engineId.startsWith('deepseek:')) {
      await _system.selectEngine(TtsEngineOption.autoId);
      _selected = TtsEngineOption.autoId;
      return;
    }
    final systemOptions = await _system.availableEngines();
    if (!systemOptions.any((o) => o.id == engineId)) {
      await _system.selectEngine(TtsEngineOption.autoId);
      _selected = TtsEngineOption.autoId;
      return;
    }
    await _system.selectEngine(engineId);
    _selected = engineId;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _system.dispose();
  }
}
