import 'package:just_audio/just_audio.dart';

/// Ensures only one voice message plays at a time across the chat UI.
class VoicePlaybackCoordinator {
  VoicePlaybackCoordinator._();

  static final VoicePlaybackCoordinator instance = VoicePlaybackCoordinator._();

  AudioPlayer? _activePlayer;

  Future<void> registerActive(AudioPlayer player) async {
    if (_activePlayer != null && _activePlayer != player) {
      await _activePlayer!.stop();
    }
    _activePlayer = player;
  }

  void unregister(AudioPlayer player) {
    if (_activePlayer == player) {
      _activePlayer = null;
    }
  }
}
