// views/player_screen.dart

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart'; 
import 'package:flutter_svg/flutter_svg.dart';
import 'package:media_kit/media_kit.dart' show VideoTrack;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:desktop_drop/desktop_drop.dart';

import '../controllers/player_controller.dart';
import '../controllers/danmu_controller.dart';
import '../services/audio_handler.dart';
import '../services/danmu_parser.dart';
import '../painters/danmu_painter.dart';
import 'widgets/controls_overlay.dart';
import 'widgets/playlist_drawer.dart';
import 'widgets/danmu_settings_panel.dart';
import 'widgets/video_info_dialog.dart';
import 'widgets/window_buttons.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final playerCtrl = PlayerController();
  final danmuCtrl = DanmuController();

  late final Ticker _ticker;
  final Stopwatch _stopwatch = Stopwatch();

  bool showControls = true;
  bool isSidebarOpen = false;
  bool isDanmuSettingsOpen = false;
  bool isVideoInfoOpen = false;
  Timer? hideControlsTimer;
  bool _hoverBar = false; // 滑鼠在上/下列時不倒數隱藏
  Orientation? _lastOrientation;
  String? _lastVideoPath;
  PlayerAudioHandler? _audioHandler;

  Duration _lastElapsed = Duration.zero;
  double _lastPosSec = 0.0;
  // 1. 鍵盤防止重複觸發集合 (防 repeat)
  final Set<PhysicalKeyboardKey> _downKeys = {};

  // 💥 2. 右方向鍵 3 倍速長按邏輯變數
  Timer? _arrowRightTimer;
  double? _prevPlaybackRate;

  // 3. 指針類型判斷 (區分 Mouse 或 Touch)
  PointerDeviceKind _lastPointerKind = PointerDeviceKind.mouse;

  // 4. 滑動快進 (Touch 專屬)
  double? dragStartX;
  // 滑動快進的方向判定：先累積位移超過閾值，再看是否「明顯橫向」才啟動
  Offset? _panStart;
  int _panMode = 0; // 0 = 未判定, 1 = 橫向快進, 2 = 忽略 (斜向 / 縱向)
  static const double _swipeThreshold = 24.0; // 位移超過這個距離才判定方向
  static const double _swipeHorizontalRatio = 2.0; // |dx| 至少要是 |dy| 的幾倍
  Duration? dragStartTime;
  Duration? dragTargetTime;
  String skipDisplay = "";
 bool get _isTouchUser {
    // 1. 如果是 Android 或 iOS 手機，一律強制走「手機觸控手勢」！
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
         defaultTargetPlatform == TargetPlatform.iOS)) {
      return true;
    }
    // 2. 桌面端 (Windows) 只有在真正使用觸控螢幕時才走觸控手勢
    return _lastPointerKind == PointerDeviceKind.touch;
  }
  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? "$h:$m:$s" : "$m:$s";
  }

  @override
  void initState() {
    super.initState();

    // 📱 手機背景播放：註冊系統媒體會話 (Android 前景服務 / iOS 鎖定畫面控制)
    WidgetsBinding.instance.addObserver(this);
    if (isMobilePlatform) {
      _initAudioHandler();
    }

    // 💥 1. 預加載所有 SVG 圖示進記憶體快取，點擊按鈕 0 延遲，徹底告別「卡一下」！
    Future.microtask(() async {
      if (!mounted) return;

      const icons = [
        'assets/icons/danmu_on.svg',
        'assets/icons/danmu_off.svg',
        'assets/icons/danmu_settings.svg',
        'assets/icons/fullscreen_enter.svg',
        'assets/icons/fullscreen_exit.svg',
        'assets/icons/toggle_sidebar.svg',
        'assets/icons/volume_max.svg',
        'assets/icons/volume_mid.svg',
        'assets/icons/volume_mute.svg',
      ];

      // 💥 flutter_svg 2.x+ 最新官方預加載寫法：
      for (final iconPath in icons) {
        final loader = SvgAssetLoader(iconPath);
        await svg.cache.putIfAbsent(
          loader.cacheKey(null),
          () => loader.loadBytes(null),
        );
      }
    });

    playerCtrl.player.stream.position.listen((pos) {
      _stopwatch.reset();
      if (playerCtrl.player.state.playing) {
        _stopwatch.start();
      }
    });

    playerCtrl.player.stream.playing.listen((playing) {
      if (playing) {
        _stopwatch.start();
        // 開始播放 / 暫停後繼續：啟動自動隱藏計時器
        resetHideTimer();
      } else {
        _stopwatch.stop();
        // 暫停：同樣顯示控制列並啟動自動隱藏計時器
        resetHideTimer();
      }
    });

    // 💥 2. 只要影片在播，Ticker 就持續運行，讓現有彈幕平滑飄完！
    _ticker = createTicker((elapsed) {
      if (playerCtrl.player.state.playing) {
        final rawDt = (elapsed - _lastElapsed).inMicroseconds / 1000000.0;
        final dt = rawDt.clamp(0.0, 0.05);
        _lastElapsed = elapsed;

        final currentSec =
            playerCtrl.player.state.position.inMilliseconds / 1000.0;

        if ((currentSec - _lastPosSec).abs() > 1.5) {
          danmuCtrl.onSeek(currentSec);
        }
        _lastPosSec = currentSec;

        danmuCtrl.tick(dt, currentSec);
      } else {
        _lastElapsed = elapsed;
      }
    });
    _ticker.start();

    playerCtrl.addListener(_onVideoChanged);
    playerCtrl.importNotice.addListener(_onImportNotice);
  }

  void _finishSwipe() {
    if (!_isTouchUser) return;
    if (_panMode == 1 && dragTargetTime != null) {
      playerCtrl.player.seek(dragTargetTime!);
    }
    _cancelSwipe();
  }

  void _cancelSwipe() {
    _panStart = null;
    _panMode = 0;
    if (skipDisplay.isEmpty && dragStartX == null) return;
    setState(() {
      skipDisplay = "";
      dragStartX = null;
      dragStartTime = null;
      dragTargetTime = null;
    });
  }

  Future<void> _initAudioHandler() async {
    try {
      _audioHandler = await PlayerAudioHandler.init(playerCtrl);
    } catch (e) {
      debugPrint('AudioService init failed: $e');
    }
  }

  // 📱 退到背景時關閉視訊輸出 (只留聲音)，回到前景再恢復。
  // 否則 iOS 不允許在背景繼續渲染畫面，可能造成卡死或被系統終止。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!isMobilePlatform) return;
    switch (state) {
      case AppLifecycleState.resumed:
        playerCtrl.player.setVideoTrack(VideoTrack.auto());
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        playerCtrl.player.setVideoTrack(VideoTrack.no());
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  void _onImportNotice() {
    final msg = playerCtrl.importNotice.value;
    if (msg == null || !mounted) return;
    playerCtrl.importNotice.value = null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: SelectableText(msg),
        behavior: SnackBarBehavior.floating,
        // 除錯訊息停久一點，方便截圖 / 複製
        duration: Duration(seconds: msg.startsWith('[DEBUG]') ? 30 : 4),
        showCloseIcon: true,
      ),
    );
  }

  void _onVideoChanged() async {
    final cur = playerCtrl.currentVideo;
    // 沒有影片 (被移除) 或檔案已遺失：關閉彈幕
    if (cur == null || cur.isMissing) {
      if (_lastVideoPath != null) {
        _lastVideoPath = null;
        danmuCtrl.clear();
      }
      return;
    }
    if (cur.videoFile.path == _lastVideoPath) return;
    _lastVideoPath = cur.videoFile.path;

    // 💥 核心修復：換影片的第一瞬間，立刻秒清空舊彈幕！
    danmuCtrl.clear();

    // 如果這部新影片有 XML 檔才去解析載入
    if (cur.xmlFile != null && mounted) {
      final danmus = await DanmuParser.parseXml(cur.xmlFile!);
      // 防禦：確認解析完時使用者沒有又切換到別部影片
      if (mounted &&
          playerCtrl.currentVideo?.videoFile.path == cur.videoFile.path) {
        danmuCtrl.init(
          danmus,
          Size(danmuCtrl.containerWidth, danmuCtrl.containerHeight),
        );
      }
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _stopwatch.stop();
    _arrowRightTimer?.cancel();
    playerCtrl.removeListener(_onVideoChanged);
    playerCtrl.importNotice.removeListener(_onImportNotice);
    WidgetsBinding.instance.removeObserver(this);
    _audioHandler?.disposeHandler();
    playerCtrl.dispose();
    danmuCtrl.dispose();
    hideControlsTimer?.cancel();
    super.dispose();
  }

  void _onHoverBarChanged(bool hovering) {
    _hoverBar = hovering;
    if (hovering) {
      hideControlsTimer?.cancel();
    } else {
      resetHideTimer();
    }
  }

  void resetHideTimer() {
    if (!showControls) {
      setState(() => showControls = true);
    }
    hideControlsTimer?.cancel();
    // 滑鼠停在上/下列時不啟動計時器；離開時才重新倒數
    if (_hoverBar) return;
    hideControlsTimer = Timer(const Duration(milliseconds: 1000), () {
      if (mounted) {
        setState(() {
          showControls = false;
          _hoverBar = false;
          isDanmuSettingsOpen = false; // 💥 4. 控制列隱藏時，自動把彈幕面板一起收起！
        });
      }
    });
  }

  // 💥 鍵盤事件（精準處理短按 +5 秒與長按 3 倍速）
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
      // 💥 改用 physicalKey 進行記錄與比對
      if (_downKeys.contains(event.physicalKey)) {
        return KeyEventResult.handled;
      }
      _downKeys.add(event.physicalKey);

      // 💥 核心魔法：使用 event.physicalKey（直接抓取實體按鍵，徹底免疫任何中文輸入法！）
      final pKey = event.physicalKey;

      // 1. 空白鍵 (Space)
      if (pKey == PhysicalKeyboardKey.space) {
        playerCtrl.player.playOrPause();
        return KeyEventResult.handled;
      }
      // 2. 全螢幕 (F)
      else if (pKey == PhysicalKeyboardKey.keyF) {
        playerCtrl.toggleFullScreen();
        return KeyEventResult.handled;
      }
      // 3. 彈幕開關 (D)
      else if (pKey == PhysicalKeyboardKey.keyD) {
        danmuCtrl.toggleDanmu();
        return KeyEventResult.handled;
      }
      // 4. 側邊欄 (J)
      else if (pKey == PhysicalKeyboardKey.keyJ) {
        setState(() => isSidebarOpen = !isSidebarOpen);
        return KeyEventResult.handled;
      }
      // 5. 影片資訊 (I)
      else if (pKey == PhysicalKeyboardKey.keyI) {
        setState(() => isVideoInfoOpen = !isVideoInfoOpen);
        return KeyEventResult.handled;
      }
      // 6. 靜音 (M)
      else if (pKey == PhysicalKeyboardKey.keyM) {
        final curVol = playerCtrl.player.state.volume;
        playerCtrl.player.setVolume(curVol > 0 ? 0.0 : 100.0);
        return KeyEventResult.handled;
      }
      // 7. 倍速調整 (Q / W / E / R)
      else if (pKey == PhysicalKeyboardKey.keyW) {
        final curRate = playerCtrl.player.state.rate;
        final newRate = (curRate - 0.1).clamp(0.1, 10.0);
        playerCtrl.player.setRate(double.parse(newRate.toStringAsFixed(2)));
        return KeyEventResult.handled;
      } else if (pKey == PhysicalKeyboardKey.keyE) {
        final curRate = playerCtrl.player.state.rate;
        final newRate = (curRate + 0.1).clamp(0.1, 10.0);
        playerCtrl.player.setRate(double.parse(newRate.toStringAsFixed(2)));
        return KeyEventResult.handled;
      } else if (pKey == PhysicalKeyboardKey.keyQ) {
        final curRate = playerCtrl.player.state.rate;
        final newRate = (curRate - 1.0).clamp(0.1, 10.0);
        playerCtrl.player.setRate(double.parse(newRate.toStringAsFixed(2)));
        return KeyEventResult.handled;
      } else if (pKey == PhysicalKeyboardKey.keyR) {
        final curRate = playerCtrl.player.state.rate;
        final newRate = (curRate + 1.0).clamp(0.1, 10.0);
        playerCtrl.player.setRate(double.parse(newRate.toStringAsFixed(2)));
        return KeyEventResult.handled;
      }
      // 8. 音量方向鍵 (↑ / ↓)
      else if (pKey == PhysicalKeyboardKey.arrowUp) {
        final curVol = playerCtrl.player.state.volume;
        playerCtrl.player.setVolume((curVol + 5.0).clamp(0.0, 100.0));
        return KeyEventResult.handled;
      } else if (pKey == PhysicalKeyboardKey.arrowDown) {
        final curVol = playerCtrl.player.state.volume;
        playerCtrl.player.setVolume((curVol - 5.0).clamp(0.0, 100.0));
        return KeyEventResult.handled;
      }
      // 9. 快進快退方向鍵 (← / →)
      else if (pKey == PhysicalKeyboardKey.arrowLeft) {
        playerCtrl.player.seek(
          playerCtrl.player.state.position - const Duration(seconds: 5),
        );
        return KeyEventResult.handled;
      } else if (pKey == PhysicalKeyboardKey.arrowRight) {
        if (!playerCtrl.player.state.playing) {
          playerCtrl.player.seek(
            playerCtrl.player.state.position + const Duration(seconds: 5),
          );
        } else {
          _arrowRightTimer?.cancel();
          _arrowRightTimer = Timer(const Duration(milliseconds: 200), () {
            _arrowRightTimer = null;
            _prevPlaybackRate = playerCtrl.player.state.rate;
            playerCtrl.player.setRate(3.0);
          });
        }
        return KeyEventResult.handled;
      }
      // 10. 上一首 / 下一首 ([ / ])
      else if (pKey == PhysicalKeyboardKey.bracketRight) {
        playerCtrl.playNext();
        return KeyEventResult.handled;
      } else if (pKey == PhysicalKeyboardKey.bracketLeft) {
        playerCtrl.playPrevious();
        return KeyEventResult.handled;
      }
    } else if (event is KeyUpEvent) {
      _downKeys.remove(event.physicalKey);

      if (event.physicalKey == PhysicalKeyboardKey.arrowRight) {
        if (_arrowRightTimer != null && _arrowRightTimer!.isActive) {
          _arrowRightTimer!.cancel();
          _arrowRightTimer = null;
          playerCtrl.player.seek(
            playerCtrl.player.state.position + const Duration(seconds: 5),
          );
        } else if (_prevPlaybackRate != null) {
          final original = _prevPlaybackRate!;
          _prevPlaybackRate = null;
          playerCtrl.player.setRate(original);
        }
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  bool get _isDesktop =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux);

  bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  // 影片 + 彈幕 + 手勢 + 控制列舞台 (橫式/直式共用)
  Widget _buildStage({bool showSidebarToggle = true}) {
    return Stack(
      children: [
                      // 1.1 影片層
                      Center(
                        child: Video(
                          controller: playerCtrl.videoController,
                          controls: NoVideoControls,
                        ),
                      ),

                      // 1.2 彈幕層
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ClipRect(
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                danmuCtrl.resize(constraints.biggest);
                                return CustomPaint(
                                  painter: DanmuPainter(controller: danmuCtrl),
                                );
                              },
                            ),
                          ),
                        ),
                      ),

                      // 1.3 手勢分流 (Mouse vs Touch)
                      Positioned.fill(
                        child: Listener(
                          onPointerDown: (e) => _lastPointerKind = e.kind,
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            // 💥 1. 單擊點選：
                            onTap: () {
                              if (_isTouchUser) {
                                // 📱 手機：單擊只「切換顯示/隱藏控制列」，絕不暫停！
                                if (showControls) {
                                  hideControlsTimer?.cancel();
                                  setState(() {
                                    showControls = false;
                                    isDanmuSettingsOpen = false;
                                  });
                                } else {
                                  // 顯示後同樣啟動自動隱藏計時器
                                  resetHideTimer();
                                }
                              } else {
                                // 💻 電腦滑鼠：單擊直接暫停/播放
                                playerCtrl.player.playOrPause();
                                resetHideTimer();
                              }
                            },
                            // 💥 2. 雙擊點選：
                            onDoubleTap: () {
                              if (_isTouchUser) {
                                // 📱 手機：雙擊才是「暫停 / 播放」！
                                playerCtrl.player.playOrPause();
                              } else {
                                // 💻 電腦滑鼠：雙擊快速切換全螢幕
                                //playerCtrl.toggleFullScreen();
                              }
                            },
                            // 💥 3. 滑動快進：只有觸控手機才允許滑動！
                            onPanStart: (details) {
                              if (!_isTouchUser) return;
                              _panStart = details.localPosition;
                              _panMode = 0;
                            },
                            onPanUpdate: (details) {
                              if (!_isTouchUser || _panStart == null) return;
                              if (_panMode == 2) return;

                              if (_panMode == 0) {
                                final d = details.localPosition - _panStart!;
                                if (d.distance < _swipeThreshold) return;
                                // 明顯橫向才算快進；斜向或縱向一律忽略到手指放開
                                if (d.dx.abs() >= d.dy.abs() * _swipeHorizontalRatio) {
                                  _panMode = 1;
                                  // 從判定當下開始算位移，避免一啟動就跳一大段
                                  dragStartX = details.localPosition.dx;
                                  dragStartTime = playerCtrl.player.state.position;
                                } else {
                                  _panMode = 2;
                                  return;
                                }
                              }

                              if (dragStartX == null || dragStartTime == null) return;

                              final deltaX = details.localPosition.dx - dragStartX!;
                              final offsetSec = (deltaX / 10).toInt();
                              final total = playerCtrl.player.state.duration;

                              var target = dragStartTime! + Duration(seconds: offsetSec);
                              if (target < Duration.zero) target = Duration.zero;
                              if (target > total) target = total;

                              dragTargetTime = target;

                              final sign = offsetSec >= 0 ? '+' : '-';
                              final absOffset = Duration(seconds: offsetSec.abs());
                              setState(() {
                                skipDisplay =
                                    "${_formatDuration(target)} / ${_formatDuration(total)}\n$sign${_formatDuration(absOffset)}";
                              });
                            },
                            onPanEnd: (_) => _finishSwipe(),
                            onPanCancel: _cancelSwipe,
                          ),
                        ),
                      ),

                      // 1.4 跳轉提示 HUD
                      if (skipDisplay.isNotEmpty)
                        Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black87,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.white12,
                                width: 1,
                              ),
                            ),
                            child: Text(
                              skipDisplay,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                                height: 1.4,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ),

                      // 1.5 控制層 (淡入淡出動畫)
                      Listener(
                        // 觸控/點擊控制列任何地方（含拖動進度條）都重設計時器
                        behavior: HitTestBehavior.deferToChild,
                        onPointerDown: (_) => resetHideTimer(),
                        onPointerMove: (_) => resetHideTimer(),
                        onPointerUp: (_) => resetHideTimer(),
                        child: AnimatedOpacity(
                        opacity: showControls ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 300),
                        child: IgnorePointer(
                          ignoring: !showControls,
                          child: ControlsOverlay(
                            playerCtrl: playerCtrl,
                            danmuCtrl: danmuCtrl,
                            isSidebarOpen: isSidebarOpen,
                            showSidebarToggle: showSidebarToggle,
                            compact: !showSidebarToggle,
                            onToggleSidebar: () =>
                                setState(() => isSidebarOpen = !isSidebarOpen),
                            onToggleDanmuSettings: () => setState(
                              () => isDanmuSettingsOpen = !isDanmuSettingsOpen,
                            ),
                            onInteraction: resetHideTimer,
                            onHoverBarChanged: _onHoverBarChanged,
                          ),
                        ),
                        ),
                      ),

                      // 1.6 彈幕設定面板
                      if (isDanmuSettingsOpen && showControls)
                        if (!showSidebarToggle)
                          // 📱 直式：影片區只有 16:9 高度，面板限制在影片區內並可捲動
                          Positioned(
                            left: 8,
                            top: 4,
                            bottom: 48, // 留給底部控制列
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: SingleChildScrollView(
                                child: DanmuSettingsPanel(
                                  danmuCtrl: danmuCtrl,
                                  onClose: () =>
                                      setState(() => isDanmuSettingsOpen = false),
                                  onInteraction: resetHideTimer,
                                ),
                              ),
                            ),
                          )
                        else
                          Positioned(
                            left: 20,
                            bottom: 100,
                            child: DanmuSettingsPanel(
                              danmuCtrl: danmuCtrl,
                              onClose: () =>
                                  setState(() => isDanmuSettingsOpen = false),
                              onInteraction: resetHideTimer,
                            ),
                          ),
                      // 💥 1.7 影片資訊面板 (按下 I 鍵顯示)
                      if (isVideoInfoOpen)
                        Positioned.fill(
                          child: Container(
                            color: Colors.black45, // 半透明背景遮罩
                            child: VideoInfoDialog(
                              playerCtrl: playerCtrl,
                              onClose: () =>
                                  setState(() => isVideoInfoOpen = false),
                            ),
                          ),
                        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final orientation = MediaQuery.orientationOf(context);
    final isPortraitMobile =
        _isMobilePlatform && orientation == Orientation.portrait;

    // 📱 方向改變（手動旋轉或按鈕觸發）時，同步全螢幕狀態
    if (_isMobilePlatform && _lastOrientation != orientation) {
      final isFirst = _lastOrientation == null;
      _lastOrientation = orientation;
      if (!isFirst) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            playerCtrl.syncMobileFullScreen(
              orientation == Orientation.landscape,
            );
          }
        });
      }
    }
    final drawerWidth = (MediaQuery.sizeOf(context).width * 0.3).clamp(
      360.0, // 👈 這裡就是 minWidth！
      520.0, // 👈 這裡就是 maxWidth！
    );

    return DropTarget(
      onDragDone: (details) {
        playerCtrl.addFiles(details.files);
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: MouseRegion(
          cursor: showControls
              ? SystemMouseCursors.basic
              : SystemMouseCursors.none,
          onHover: (_) => resetHideTimer(),
          child: Scaffold(
            backgroundColor: Colors.black,
            body: isPortraitMobile
                ? SafeArea(
                    child: Column(
                      children: [
                        // 上方：固定 16:9 影片區
                        SizedBox(
                          width: double.infinity,
                          // 高度固定 = 螢幕寬度 / 16 * 9
                          height: MediaQuery.sizeOf(context).width / 16 * 9,
                          child: _buildStage(showSidebarToggle: false),
                        ),
                        // 下方：播放清單
                        Expanded(
                          child: PlaylistDrawer(
                            controller: playerCtrl,
                            onClose: () {},
                          ),
                        ),
                      ],
                    ),
                  )
                : Stack(
              children: [
                // ================= 1. 影片 + 彈幕 + 控制列舞台 (可被側欄擠壓縮回) =================
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  top: 0,
                  bottom: 0,
                  left: 0,
                  right: isSidebarOpen ? drawerWidth : 0, // 💥 側欄打開時，右邊自動內縮
                  child: _buildStage(),
                ),

                // ================= 2. 側邊抽屜本體 (💥 AnimatedPositioned 必須是 Stack 直屬子元件) =================
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  top: 0,
                  bottom: 0,
                  right: isSidebarOpen ? 0 : -drawerWidth,
                  width: drawerWidth,
                  child: PlaylistDrawer(
                    controller: playerCtrl,
                    topInset: _isDesktop ? WindowButtons.height : 0,
                    onClose: () => setState(() => isSidebarOpen = false),
                  ),
                ),

                // ================= 3. 右上角視窗按鈕 (桌面版，跟隨控制列淡入淡出) =================
                if (_isDesktop)
                  Positioned(
                    top: 0,
                    right: 0,
                    child: AnimatedOpacity(
                      opacity: showControls ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 300),
                      child: IgnorePointer(
                        ignoring: !showControls,
                        child: MouseRegion(
                          onEnter: (_) => _onHoverBarChanged(true),
                          onExit: (_) => _onHoverBarChanged(false),
                          child: WindowButtons(playerCtrl: playerCtrl),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}