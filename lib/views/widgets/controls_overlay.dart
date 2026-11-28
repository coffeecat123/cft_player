// views/widgets/controls_overlay.dart

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:window_manager/window_manager.dart';

import '../../controllers/player_controller.dart';
import '../../controllers/danmu_controller.dart';
import 'custom_seekbar.dart';

class ControlsOverlay extends StatelessWidget {
  final PlayerController playerCtrl;
  final DanmuController danmuCtrl;
  final bool isSidebarOpen;
  final bool showSidebarToggle;
  final bool compact; // 直式手機：縮小間距與按鈕
  final VoidCallback onToggleSidebar;
  final VoidCallback onToggleDanmuSettings;
  final VoidCallback? onInteraction;
  // 滑鼠進入 / 離開上下列 (用來暫停自動隱藏計時器)
  final ValueChanged<bool>? onHoverBarChanged;

  const ControlsOverlay({
    super.key,
    required this.playerCtrl,
    required this.danmuCtrl,
    required this.isSidebarOpen,
    this.showSidebarToggle = true,
    this.compact = false,
    required this.onToggleSidebar,
    required this.onToggleDanmuSettings,
    this.onInteraction,
    this.onHoverBarChanged,
  });

  String _format(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? "$h:$m:$s" : "$m:$s";
  }

  bool get _isDesktop {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux;
  }

  @override
  Widget build(BuildContext context) {
    // 💥 統一的圓形深灰半透明按鈕樣式 (對齊 toggleSidebar)
    final gap = compact ? 6.0 : 16.0; // 按鈕間距
    final iconSize = compact ? 20.0 : 28.0;
    final circularBtnStyle = IconButton.styleFrom(
      backgroundColor: const Color(0xFF323232),
      shape: const CircleBorder(),
      padding: EdgeInsets.all(compact ? 4 : 8),
      minimumSize: compact ? const Size(32, 32) : null,
      tapTargetSize: compact ? MaterialTapTargetSize.shrinkWrap : null,
      visualDensity: compact ? VisualDensity.compact : null,
    );

    return ListenableBuilder(
      listenable: Listenable.merge([playerCtrl, danmuCtrl]),
      builder: (context, _) {
        final player = playerCtrl.player;

        Widget topBarContent = Container(
          padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 16,
              vertical: compact ? 4 : 12,
            ),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black87, Colors.transparent],
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  playerCtrl.currentVideo?.displayName ?? "Select a video to play",
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (showSidebarToggle)
              IconButton(
                tooltip: "Playlist (J)",
                style: circularBtnStyle,
                icon: AnimatedRotation(
                  turns: isSidebarOpen ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  child: SvgPicture.asset(
                    'assets/icons/toggle_sidebar.svg',
                    width: 32,
                    height: 32,
                    colorFilter: const ColorFilter.mode(
                      Colors.white,
                      BlendMode.srcIn,
                    ),
                  ),
                ),
                onPressed: onToggleSidebar,
              ),
              // 視窗按鈕已移到畫面右上角 (WindowButtons)，側欄關閉時預留空間避免重疊
              if (_isDesktop && !isSidebarOpen) const SizedBox(width: 12 + 46 * 3),
            ],
          ),
        );

        return Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // ================= Top Bar =================
            MouseRegion(
              onEnter: (_) => onHoverBarChanged?.call(true),
              onExit: (_) => onHoverBarChanged?.call(false),
              child: _isDesktop
                  ? DragToMoveArea(child: topBarContent)
                  : topBarContent,
            ),

            // ================= Bottom Bar =================
            MouseRegion(
              onEnter: (_) => onHoverBarChanged?.call(true),
              onExit: (_) => onHoverBarChanged?.call(false),
              child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 10 : 16,
                vertical: compact ? 4 : 20,
              ),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Colors.black87, Colors.transparent],
                ),
              ),
              child: StreamBuilder<Duration>(
                stream: player.stream.position,
                builder: (context, snapshot) {
                  final pos = snapshot.data ?? player.state.position;
                  final dur = player.state.duration;

                  return Column(
                    children: [
                      // 進度條
                      CustomSeekBar(
                        position: pos,
                        duration: dur,
                        danmus: danmuCtrl.allDanmus,
                        onSeek: (target) => player.seek(target),
                        videoPath: playerCtrl.currentVideo?.playablePath,
                        // 手機不開預覽縮圖 (省解碼器與耗電)，只顯示時間氣泡；
                        // 桌面與平板 (最短邊 >= 600) 才開
                        thumbnails:
                            (_isDesktop ||
                                MediaQuery.sizeOf(context).shortestSide >= 600)
                            ? playerCtrl.thumbnails
                            : null,
                      ),
                      Row(
                        children: [
                          // 💥 1. 播放 / 暫停按鈕 (帶圓形底色)
                          IconButton(
                            tooltip: player.state.playing
                                ? "Pause (Space)"
                                : "Play (Space)",
                            style: circularBtnStyle,
                            icon: Icon(
                              player.state.playing
                                  ? Icons.pause
                                  : Icons.play_arrow,
                              color: Colors.white,
                              size: iconSize,
                            ),
                            onPressed: () => player.playOrPause(),
                          ),

                          SizedBox(width: gap),

                          // 💥 2. 播放倍速選單 (固定寬度 56px 膠囊造型，字數變動絕不抖動！)
                          _SpeedMenu(player: player, compact: compact),

                          SizedBox(width: gap),

                          // 💥 3. 彈幕開關按鈕 (帶圓形底色)
                          IconButton(
                            tooltip: danmuCtrl.isDanmuEnabled
                                ? "Hide danmaku (D)"
                                : "Show danmaku (D)",
                            style: circularBtnStyle,
                            icon: SvgPicture.asset(
                              danmuCtrl.isDanmuEnabled
                                  ? 'assets/icons/danmu_on.svg'
                                  : 'assets/icons/danmu_off.svg',
                              width: iconSize,
                              height: iconSize,
                              colorFilter: danmuCtrl.isDanmuEnabled
                                  ? null
                                  : const ColorFilter.mode(
                                      Colors.white70,
                                      BlendMode.srcIn,
                                    ),
                            ),
                            onPressed: danmuCtrl.toggleDanmu,
                          ),

                          SizedBox(width: gap),

                          // 💥 4. 彈幕設定按鈕 (帶圓形底色)
                          IconButton(
                            tooltip: "Danmaku Settings",
                            style: circularBtnStyle,
                            icon: SvgPicture.asset(
                              'assets/icons/danmu_settings.svg',
                              width: iconSize,
                              height: iconSize,
                              colorFilter: const ColorFilter.mode(
                                Colors.white,
                                BlendMode.srcIn,
                              ),
                            ),
                            onPressed: onToggleDanmuSettings,
                          ),

                          SizedBox(width: gap),

                          // 💥 5. 音量控制區塊 (帶圓形底色 + 展開滑桿)
                          _VolumeControl(
                            player: player,
                            onInteraction: onInteraction,
                            buttonStyle: circularBtnStyle,
                            iconSize: iconSize,
                          ),

                          const Spacer(),

                          // 6. 實時時間更新 (00:00 / 03:45)
                          Text(
                            "${_format(pos)} / ${_format(dur)}",
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white70,
                            ),
                          ),

                          SizedBox(width: gap),

                          // 💥 7. 全螢幕切換按鈕 (帶圓形底色)
                          IconButton(
                            tooltip: playerCtrl.isFullScreen
                                ? "Exit full screen (F)"
                                : "Full screen (F)",
                            style: circularBtnStyle,
                            icon: SvgPicture.asset(
                              playerCtrl.isFullScreen
                                  ? 'assets/icons/fullscreen_exit.svg'
                                  : 'assets/icons/fullscreen_enter.svg',
                              width: iconSize,
                              height: iconSize,
                              colorFilter: const ColorFilter.mode(
                                Colors.white,
                                BlendMode.srcIn,
                              ),
                            ),
                            onPressed: playerCtrl.toggleFullScreen,
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
            ),
          ],
        );
      },
    );
  }
}

// ================= 💥 音量控制組件 =================
class _VolumeControl extends StatefulWidget {
  final dynamic player;
  final VoidCallback? onInteraction;
  final ButtonStyle buttonStyle;
  final double iconSize;

  const _VolumeControl({
    required this.player,
    this.onInteraction,
    required this.buttonStyle,
    this.iconSize = 28,
  });

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  bool _isHovered = false;
  double _lastVolume = 100.0;

  String _getVolumeIcon(double volume) {
    if (volume <= 0) return 'assets/icons/volume_mute.svg';
    if (volume < 50) return 'assets/icons/volume_mid.svg';
    return 'assets/icons/volume_max.svg';
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<double>(
      stream: widget.player.stream.volume,
      initialData: widget.player.state.volume,
      builder: (context, snapshot) {
        final volume = (snapshot.data ?? 100.0).clamp(0.0, 100.0);

        return MouseRegion(
          onEnter: (_) {
            setState(() => _isHovered = true);
            widget.onInteraction?.call();
          },
          onHover: (_) => widget.onInteraction?.call(),
          onExit: (_) => setState(() => _isHovered = false),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 💥 帶統一圓形背景的喇叭按鈕
              IconButton(
                tooltip: volume <= 0 ? "Unmute (M)" : "Mute (M)",
                style: widget.buttonStyle,
                icon: SvgPicture.asset(
                  _getVolumeIcon(volume),
                  width: widget.iconSize,
                  height: widget.iconSize,
                  colorFilter: const ColorFilter.mode(
                    Colors.white,
                    BlendMode.srcIn,
                  ),
                ),
                onPressed: () {
                  widget.onInteraction?.call();
                  if (volume > 0) {
                    _lastVolume = volume;
                    widget.player.setVolume(0.0);
                  } else {
                    widget.player.setVolume(
                      _lastVolume > 0 ? _lastVolume : 100.0,
                    );
                  }
                },
              ),

              // 展開滑桿
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: _isHovered ? 80 : 0,
                child: ClipRect(
                  child: SliderTheme(
                    data: const SliderThemeData(
                      trackHeight: 3,
                      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5),
                      overlayShape: RoundSliderOverlayShape(overlayRadius: 10),
                      activeTrackColor: Colors.white,
                      inactiveTrackColor: Colors.white24,
                      thumbColor: Colors.white,
                    ),
                    child: Slider(
                      value: volume,
                      min: 0.0,
                      max: 100.0,
                      onChangeStart: (_) => widget.onInteraction?.call(),
                      onChanged: (val) {
                        widget.player.setVolume(val);
                        widget.onInteraction?.call();
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ================= 💥 倍速選單組件 (固定寬度防抖動) =================
class _SpeedMenu extends StatelessWidget {
  final dynamic player;
  final bool compact;

  const _SpeedMenu({required this.player, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<double>(
      stream: player.stream.rate,
      initialData: player.state.rate,
      builder: (context, snapshot) {
        final currentRate = snapshot.data ?? 1.0;
        final speedText =
            "${currentRate.toStringAsFixed(currentRate % 1 == 0 ? 1 : 2)}x";

        return PopupMenuButton<double>(
          tooltip: "Playback Speed",
          initialValue: currentRate,
          color: const Color(0xEE222222),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: const BorderSide(color: Colors.white12),
          ),
          onSelected: (rate) => player.setRate(rate),
          itemBuilder: (context) =>
              [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0].map((rate) {
                final isSelected = (rate - currentRate).abs() < 0.01;
                return PopupMenuItem<double>(
                  value: rate,
                  height: 36,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "${rate}x",
                        style: TextStyle(
                          color: isSelected ? Colors.redAccent : Colors.white,
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                      if (isSelected)
                        const Icon(
                          Icons.check,
                          color: Colors.redAccent,
                          size: 16,
                        ),
                    ],
                  ),
                );
              }).toList(),
          // 💥 核心修正：固定寬度 56px 膠囊造型，統一深色背景，字數變動絕不抖動！
          child: Container(
            width: compact ? 46 : 56,
            height: compact ? 32 : 40, // 👈 高度對齊圓形按鈕直徑
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF323232), // 👈 與按鈕相同的深灰半透明背景
              borderRadius: BorderRadius.circular(10), // 👈 圓角膠囊造形
            ),
            child: Text(
              speedText,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 12 : 13,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        );
      },
    );
  }
}

// ================= 💥 自訂視窗按鈕 (最小化 / 最大化 / 關閉) =================