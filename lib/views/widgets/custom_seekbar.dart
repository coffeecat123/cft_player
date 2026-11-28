// views/widgets/custom_seekbar.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../models/danmu_item.dart';
import '../../painters/waveform_painter.dart';
import '../../services/thumbnail_service.dart';

class CustomSeekBar extends StatefulWidget {
  final Duration position;
  final Duration duration;
  final List<DanmuItem> danmus;
  final ValueChanged<Duration> onSeek;
  final String? videoPath;
  final ThumbnailService? thumbnails;

  const CustomSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.danmus,
    required this.onSeek,
    this.videoPath,
    this.thumbnails,
  });

  @override
  State<CustomSeekBar> createState() => _CustomSeekBarState();
}

class _CustomSeekBarState extends State<CustomSeekBar> {
  // 記錄使用者拖動中的毫秒數
  double? _dragValue;

  // 💥 需求 1：拖動時的實時節流計時器 (類似 setTimeout)
  Timer? _throttleTimer;
  Duration? _pendingSeekTime;

  // hover 預覽 (滑鼠停留位置，毫秒)
  double? _hoverMs;

  static const double _trackInset = 14; // 與 Slider overlay 半徑一致
  static const double _thumbW = 160;
  static const double _thumbH = 90;
  static const double _chipW = 64;

  double get _maxMs => widget.duration.inMilliseconds.toDouble();

  void _onHover(PointerEvent e, double width) {
    if (_maxMs <= 0) return;
    final frac = ((e.localPosition.dx - _trackInset) / (width - _trackInset * 2))
        .clamp(0.0, 1.0);
    final ms = frac * _maxMs;
    setState(() => _hoverMs = ms);
    _seekPreview(ms);
  }

  /// 節流 seek 預覽 Player 到指定時間 (節流在 ThumbnailService 內)
  void _seekPreview(double ms) {
    final path = widget.videoPath;
    if (path == null) return;
    widget.thumbnails?.seek(path, Duration(milliseconds: ms.toInt()));
  }

  void _clearPreview() {
    _hoverMs = null;
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? "$h:$m:$s" : "$m:$s";
  }

  List<Widget> _buildPreview(double width, double previewMs) {
    final frac = (_maxMs > 0 ? previewMs / _maxMs : 0.0).clamp(0.0, 1.0);
    final x = _trackInset + frac * (width - _trackInset * 2);
    final chipLeft = (x - _chipW / 2).clamp(0.0, width - _chipW);
    final thumbLeft = (x - _thumbW / 2).clamp(0.0, width - _thumbW);
    const chipBottom = 64.0; // 高於波形山峰
    final time = _fmt(Duration(milliseconds: previewMs.toInt()));

    return [
      // 縮圖 (在時間氣泡上方)
      if (widget.thumbnails != null)
      Positioned(
        left: thumbLeft,
        bottom: chipBottom + 24 + 4,
        child: IgnorePointer(
          child: Container(
            width: _thumbW,
            height: _thumbH,
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.white54, width: 1),
            ),
            clipBehavior: Clip.antiAlias,
            child: Video(
              controller: widget.thumbnails!.controller,
              controls: NoVideoControls,
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
      // 時間氣泡 (在進度條上方)
      Positioned(
        left: chipLeft,
        bottom: chipBottom,
        child: IgnorePointer(
          child: Container(
            width: _chipW,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xE6222222),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white24, width: 1),
            ),
            child: Text(
              time,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ),
      ),
    ];
  }

  @override
  void dispose() {
    _throttleTimer?.cancel();
    super.dispose();
  }

  void _onDragging(double val) {
    setState(() => _dragValue = val);
    _seekPreview(val);
    _pendingSeekTime = Duration(milliseconds: val.toInt());

    // 💥 類似 setTimeout 節流機制：
    // 每 60ms 內只會向播放器發送一次 seek 請求，既能實時預覽畫面，又絕對不卡死！
    if (_throttleTimer == null || !_throttleTimer!.isActive) {
      _throttleTimer = Timer(const Duration(milliseconds: 60), () {
        if (_pendingSeekTime != null && mounted) {
          widget.onSeek(_pendingSeekTime!);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxMs = widget.duration.inMilliseconds.toDouble() > 0
        ? widget.duration.inMilliseconds.toDouble()
        : 1.0;

    final currentMs =
        _dragValue ??
        widget.position.inMilliseconds
            .clamp(0, widget.duration.inMilliseconds)
            .toDouble();

    final safeValue = currentMs.clamp(0.0, maxMs);

    // 預覽時間：拖曳中用拖曳值，否則用 hover 位置
    final previewMs = _dragValue ?? _hoverMs;

    return LayoutBuilder(
      builder: (context, constraints) => MouseRegion(
        onHover: (e) => _onHover(e, constraints.maxWidth),
        onExit: (_) => setState(_clearPreview),
        child: _buildBar(context, safeValue, maxMs, constraints.maxWidth, previewMs),
      ),
    );
  }

  Widget _buildBar(
    BuildContext context,
    double safeValue,
    double maxMs,
    double width,
    double? previewMs,
  ) {
    return SizedBox(
      // 💥 1. 容器高度直接從 56 壓扁到 24！一口氣減少 20px 以上的巨大間距！
      height: 36,
      child: Stack(
        // 💥 2. 關鍵：允許山峰向上衝出容器，高度絕不被裁切！
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: [
          if (previewMs != null && _maxMs > 0) ..._buildPreview(width, previewMs),
          // 💥 3. top 設為負數（-24），山峰向上生長，底部完美貼齊進度條
          Positioned(
            top: -26,
            bottom: 21,
            left: 14,
            right: 14,
            child: CustomPaint(
              painter: WaveformPainter(
                danmus: widget.danmus,
                duration: widget.duration.inSeconds.toDouble(),
                maxWaveHeight: 34.0, // 山峰高度完全不受影響，依然高聳！
              ),
            ),
          ),

          // 4. 進度條本體 (現在緊緊貼在底部)
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              activeTrackColor: Colors.redAccent,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.redAccent,
            ),
            child: Slider(
              value: safeValue,
              max: maxMs,
              onChangeStart: (val) {
                setState(() => _dragValue = val);
              },
              onChanged: _onDragging,
              onChangeEnd: (val) {
                _throttleTimer?.cancel();
                _throttleTimer = null;
                widget.onSeek(Duration(milliseconds: val.toInt()));
                setState(() {
                  _dragValue = null;
                  // 拖完若滑鼠不在進度條上就收起預覽 (hover 仍在則維持)
                });
              },
            ),
          ),
        ],
      ),
    );
  }
}
