// services/thumbnail_service.dart

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// 進度條預覽：用一個獨立、靜音、暫停的 Player 開同一支影片，
/// hover / 拖曳時節流 seek，畫面直接用 [controller] 顯示 (不截圖、不快取)。
class ThumbnailService {
  static const Duration _throttle = Duration(milliseconds: 60);

  Player? _player;
  VideoController? _controller;
  String? _path; // 目前想預覽的影片
  String? _openedPath; // 預覽 Player 實際開著的影片
  bool _opening = false;
  bool _disposed = false;

  Timer? _timer;
  Duration? _pending;

  /// 供 Video widget 使用；第一次呼叫才建立 Player。
  VideoController get controller {
    if (_controller == null) {
      final p = Player();
      p.setVolume(0);
      _player = p;
      _controller = VideoController(p);
    }
    return _controller!;
  }

  /// 換片時呼叫；實際開檔延後到下次 seek。
  void setVideo(String? path) {
    if (path == _path) return;
    _path = path;
    _pending = null;
    _timer?.cancel();
  }

  /// 節流 seek：[_throttle] 內最多送出一次，且一定會 seek 到最新位置。
  void seek(String path, Duration at) {
    if (_disposed) return;
    setVideo(path);
    _pending = at;
    if (_timer?.isActive ?? false) return;
    _timer = Timer(_throttle, _fire);
  }

  Future<void> _fire() async {
    final at = _pending;
    final path = _path;
    _pending = null;
    if (_disposed || at == null || path == null) return;
    controller; // 確保 Player 已建立
    final p = _player!;

    if (_openedPath != path) {
      if (_opening) {
        // 開檔中：記住最新位置，開完後再 seek
        _pending = at;
        return;
      }
      _opening = true;
      try {
        await p.open(Media(path, start: at), play: false);
        _openedPath = path;
      } catch (e) {
        debugPrint('Preview open failed: $e');
      } finally {
        _opening = false;
      }
      // 開檔期間若又有新位置，補一次 seek
      final latest = _pending;
      if (latest != null && !_disposed && _path == path) {
        _pending = null;
        await p.seek(latest);
      }
      return;
    }
    await p.seek(at);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _player?.dispose();
    _player = null;
    _controller = null;
  }
}
