// views/widgets/window_buttons.dart

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../controllers/player_controller.dart';

/// 右上角視窗控制按鈕（最小化 / 最大化還原 / 關閉）
class WindowButtons extends StatelessWidget {
  final PlayerController playerCtrl;

  const WindowButtons({super.key, required this.playerCtrl});

  static const double width = 46 * 3;
  static const double height = 36;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: playerCtrl,
      builder: (context, _) {
        final isMax = playerCtrl.isFullScreen;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _WindowButton(
              icon: Icons.remove,
              tooltip: "Minimize",
              onPressed: () => windowManager.minimize(),
            ),
            _WindowButton(
              icon: isMax ? Icons.filter_none : Icons.crop_square,
              iconSize: isMax ? 16 : 20,
              tooltip: isMax ? "Restore" : "Maximize",
              onPressed: playerCtrl.toggleFullScreen,
            ),
            _WindowButton(
              icon: Icons.close,
              tooltip: "Close",
              isClose: true,
              onPressed: playerCtrl.exitApp,
            ),
          ],
        );
      },
    );
  }
}

class _WindowButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool isClose;
  final double iconSize;

  const _WindowButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isClose = false,
    this.iconSize = 20,
  });

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final hoverColor =
        widget.isClose ? const Color(0xFFE81123) : Colors.white24;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 46,
            height: 36,
            decoration: BoxDecoration(
              color: _hover ? hoverColor : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(widget.icon, color: Colors.white, size: widget.iconSize),
          ),
        ),
      ),
    );
  }
}