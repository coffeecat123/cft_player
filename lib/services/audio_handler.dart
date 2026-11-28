// services/audio_handler.dart

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:permission_handler/permission_handler.dart';

import '../controllers/player_controller.dart';

/// 手機背景播放：把 media_kit 的 Player 橋接到系統媒體會話
/// (Android 前景服務通知 / iOS 鎖定畫面與控制中心)。
class PlayerAudioHandler extends BaseAudioHandler with SeekHandler {
  final PlayerController ctrl;
  final List<StreamSubscription> _subs = [];
  String? _lastPath;

  Player get _p => ctrl.player;

  static PlayerAudioHandler? _instance;

  /// 每個行程只能 init 一次；重複呼叫回傳同一個 handler。
  static Future<PlayerAudioHandler> init(PlayerController ctrl) async {
    final existing = _instance;
    if (existing != null) return existing;
    // Android 13+ 需要通知權限，媒體通知 (背景播放控制) 才會顯示
    if (defaultTargetPlatform == TargetPlatform.android) {
      await Permission.notification.request();
    }
    // 音訊會話：iOS 背景播放必須是 playback 類別；也用來處理來電、拔耳機
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    final handler = await AudioService.init(
      builder: () => PlayerAudioHandler._(ctrl),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.example.cft_player.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false, // 暫停時保留通知與服務，行程不易被殺
      ),
    );
    _instance = handler;
    return handler;
  }

  PlayerAudioHandler._(this.ctrl) {
    final s = _p.stream;
    _subs.addAll([
      s.playing.listen((_) => _broadcast()),
      s.buffering.listen((_) => _broadcast()),
      s.completed.listen((_) => _broadcast()),
      s.rate.listen((_) => _broadcast()),
      // 位置更新不必太頻繁，系統會自己外插
      s.position.listen((_) {
        if (_p.state.playing == false) _broadcast();
      }),
      s.duration.listen((_) => _updateMediaItem(force: true)),
    ]);
    ctrl.addListener(_onController);
    _onController();
    _broadcast();
    _setupAudioSession();
  }

  Future<void> _setupAudioSession() async {
    final session = await AudioSession.instance;
    // 開始播放時啟用音訊會話 (不論是按 App 內按鈕或通知列)
    _subs.add(
      _p.stream.playing.listen((playing) {
        if (playing) session.setActive(true);
      }),
    );
    // 來電 / 其他 App 搶音訊：暫停；結束後若原本在播就恢復
    var pausedByInterruption = false;
    _subs.add(
      session.interruptionEventStream.listen((e) {
        if (e.begin) {
          if (_p.state.playing) {
            pausedByInterruption = true;
            _p.pause();
          }
        } else if (pausedByInterruption) {
          pausedByInterruption = false;
          _p.play();
        }
      }),
    );
    // 拔耳機：暫停
    _subs.add(becomingNoisyEvent(session));
  }

  StreamSubscription becomingNoisyEvent(AudioSession session) =>
      session.becomingNoisyEventStream.listen((_) => _p.pause());

  void _onController() {
    _updateMediaItem();
    _broadcast();
  }

  void _updateMediaItem({bool force = false}) {
    final v = ctrl.currentVideo;
    if (v == null) {
      if (_lastPath != null) {
        _lastPath = null;
        mediaItem.add(null);
      }
      return;
    }
    final path = v.videoFile.path;
    if (path == _lastPath && !force) return;
    _lastPath = path;
    final dur = _p.state.duration;
    mediaItem.add(
      MediaItem(
        id: path,
        title: v.displayName,
        album: ctrl.currentFolder?.name,
        duration: dur > Duration.zero ? dur : null,
      ),
    );
  }

  void _broadcast() {
    final st = _p.state;
    final hasVideo = ctrl.currentVideo != null;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          st.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: !hasVideo
            ? AudioProcessingState.idle
            : st.buffering
            ? AudioProcessingState.buffering
            : st.completed
            ? AudioProcessingState.completed
            : AudioProcessingState.ready,
        playing: st.playing,
        updatePosition: st.position,
        bufferedPosition: st.buffer,
        speed: st.rate,
      ),
    );
  }

  @override
  Future<void> play() => _p.play();

  @override
  Future<void> pause() => _p.pause();

  @override
  Future<void> seek(Duration position) => _p.seek(position);

  @override
  Future<void> skipToNext() async => ctrl.playNext();

  @override
  Future<void> skipToPrevious() async => ctrl.playPrevious();

  @override
  Future<void> stop() async {
    await _p.pause();
    await super.stop();
  }

  void disposeHandler() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    ctrl.removeListener(_onController);
  }
}

bool get isMobilePlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);