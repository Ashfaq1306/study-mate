import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

final mimiVoiceProvider = Provider<MimiVoice>((ref) {
  final voice = MimiVoice();
  ref.onDispose(voice.dispose);
  return voice;
});

/// Mimi's voice: the phone's own text-to-speech, tuned to sound young and cheerful (a higher pitch
/// and a calm pace). Runs on the phone, so nothing extra is sent anywhere and it works offline.
/// Bangla replies use a Bangla voice when the phone has one.
class MimiVoice {
  /// Pass a [FlutterTts] in tests; the phone's engine is used otherwise.
  MimiVoice([this._tts]);

  static const _mutedKey = 'mimi_muted';

  /// A bright, friendly voice: higher than normal, a little slower than normal.
  static const pitch = 1.35;
  static const rate = 0.47;

  FlutterTts? _tts;
  bool _ready = false;
  bool muted = false;

  /// True while Mimi is speaking (the avatar's mouth moves).
  final speaking = ValueNotifier<bool>(false);

  Future<void> _init() async {
    if (_ready) return;
    _ready = true;
    try {
      muted = await SharedPreferencesAsync().getBool(_mutedKey) ?? false;
    } catch (_) {}
    final tts = _tts ??= FlutterTts();
    try {
      await tts.awaitSpeakCompletion(true);
      await tts.setPitch(pitch);
      await tts.setSpeechRate(rate);
      tts
        ..setStartHandler(() => speaking.value = true)
        ..setCompletionHandler(() => speaking.value = false)
        ..setCancelHandler(() => speaking.value = false)
        ..setErrorHandler((_) => speaking.value = false);
    } catch (_) {
      // No text-to-speech engine on this phone: Mimi still writes her replies.
    }
  }

  /// Reads [text] aloud, unless muted. Stops anything she was already saying.
  Future<void> say(String text) async {
    await _init();
    if (muted || text.trim().isEmpty) return;
    final tts = _tts!;
    try {
      await tts.stop();
      await tts.setLanguage(isBangla(text) ? 'bn-BD' : 'en-US');
      speaking.value = true;
      await tts.speak(spokenText(text));
    } catch (_) {
      speaking.value = false;
    }
  }

  Future<void> stop() async {
    speaking.value = false;
    try {
      await _tts?.stop();
    } catch (_) {}
  }

  Future<void> setMuted(bool value) async {
    await _init();
    muted = value;
    if (value) await stop();
    try {
      await SharedPreferencesAsync().setBool(_mutedKey, value);
    } catch (_) {}
  }

  void dispose() {
    unawaited(stop());
    speaking.dispose();
  }

  /// Mostly Bangla letters: speak with a Bangla voice.
  @visibleForTesting
  static bool isBangla(String text) {
    final letters = text.runes.where((r) => (r >= 0x41 && r <= 0x7A) || (r >= 0x0980 && r <= 0x09FF)).toList();
    if (letters.isEmpty) return false;
    return letters.where((r) => r >= 0x0980).length * 2 > letters.length;
  }

  /// Text tidied for speaking: list markers and symbols a voice would read out are dropped.
  @visibleForTesting
  static String spokenText(String text) => text
      .replaceAll(RegExp(r'[*_#`>|~]'), '')
      .replaceAll(RegExp(r'^\s*[-•]\s+', multiLine: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
