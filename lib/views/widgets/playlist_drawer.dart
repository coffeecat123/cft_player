// views/widgets/playlist_drawer.dart

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../controllers/player_controller.dart';
import '../../models/video_folder.dart';
import '../../models/video_item.dart';

// 💥 扁平化項目類型抽象
sealed class _DrawerRowItem {}

class _FolderHeaderRow extends _DrawerRowItem {
  final VideoFolder folder;
  _FolderHeaderRow(this.folder);
}

class _VideoItemRow extends _DrawerRowItem {
  final VideoFolder folder;
  final VideoItem video;
  _VideoItemRow(this.folder, this.video);
}

class PlaylistDrawer extends StatefulWidget {
  final PlayerController controller;
  final VoidCallback onClose;
  final double topInset; // 桌面版右上角視窗按鈕要留的高度

  const PlaylistDrawer({
    super.key,
    required this.controller,
    required this.onClose,
    this.topInset = 0,
  });

  @override
  State<PlaylistDrawer> createState() => _PlaylistDrawerState();
}

class _PlaylistDrawerState extends State<PlaylistDrawer> {
  bool isAscending = true;
  bool _showSettings = false; // true 時側欄整個換成設定頁

  final ScrollController _scrollController = ScrollController();
  static const double _rowHeight = 48.0; // 💥 每行固定 48px，極致流暢與精確定位

  VideoItem? _lastScrolledVideo;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onVideoChanged);
    _scrollToActive(animated: false);
  }

  @override
  void didUpdateWidget(PlaylistDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onVideoChanged);
      widget.controller.addListener(_onVideoChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onVideoChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _onVideoChanged() {
    final cur = widget.controller.currentVideo;
    if (cur != null && cur != _lastScrolledVideo) {
      _lastScrolledVideo = cur;
      _scrollToActive(animated: true);
    }
  }

  // 💥 完美修復：扁平化精確置中滾動（絕不偏位、絕不卡在半路！）
  void _scrollToActive({bool animated = true}) {
    final curFolder = widget.controller.currentFolder;
    final curVideo = widget.controller.currentVideo;
    if (curFolder == null || curVideo == null) return;

    // 如果所在資料夾收合了，自動展開
    if (!curFolder.isExpanded) {
      setState(() => curFolder.isExpanded = true);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;

      // 1. 在展開的扁平清單中找出精確的行索引
      int rowIndex = 0;
      int targetRowIndex = -1;

      for (var f in widget.controller.folders) {
        rowIndex++; // 資料夾標題佔 1 行
        if (f.isExpanded) {
          for (var v in f.videos) {
            if (v == curVideo) {
              targetRowIndex = rowIndex;
              break;
            }
            rowIndex++;
          }
        }
        if (targetRowIndex != -1) break;
      }

      if (targetRowIndex == -1) return;

      // 2. 像素級精準置中！
      final viewportHeight = _scrollController.position.viewportDimension;
      final targetOffset =
          (targetRowIndex * _rowHeight) -
          (viewportHeight / 2) +
          (_rowHeight / 2);
      final maxScroll = _scrollController.position.maxScrollExtent;
      final safeOffset = targetOffset.clamp(0.0, maxScroll);

      if (animated) {
        _scrollController.animateTo(
          safeOffset,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOut,
        );
      } else {
        _scrollController.jumpTo(safeOffset);
      }
    });
  }

  String _fmtSec(double sec) {
    final d = Duration(seconds: sec.round());
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? "$h:$m:$s" : "$m:$s";
  }

  // 相對時間：Just now / 5 min ago / 3 hr ago / Yesterday / 3 days ago / 日期
  String _ago(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final diff = now.difference(t);
    if (diff.inMinutes < 1) return "Just now";
    if (diff.inMinutes < 60) return "${diff.inMinutes} min ago";
    if (diff.inHours < 24 && t.day == now.day) return "${diff.inHours} hr ago";
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(t.year, t.month, t.day))
        .inDays;
    if (days == 1) return "Yesterday";
    if (days < 7) return "$days days ago";
    final mm = t.month.toString().padLeft(2, '0');
    final dd = t.day.toString().padLeft(2, '0');
    return "${t.year}-$mm-$dd";
  }

  // 清單小字：播放進度與最後觀看時間 (沒有紀錄或關閉顯示時回傳 null)
  String? _progressText(VideoItem video) {
    if (video.isMissing) return "File missing";
    if (!widget.controller.showProgressText) return null;
    final p = widget.controller.progressOf(video);
    if (p == null || p.time <= 0) return null;
    final base =
        "${_fmtSec(p.time)} / ${_fmtSec(p.duration)} · ${(p.ratio * 100).floor()}%";
    return p.updatedAt > 0 ? "$base · ${_ago(p.updatedAt)}" : base;
  }

  void _openSettings() => setState(() => _showSettings = true);

  void _closeSettings() {
    setState(() => _showSettings = false);
    // 回到清單後，捲動位置會重置，重新定位到目前播放的影片
    _scrollToActive(animated: false);
  }

  // 設定頁：整個取代 Library 介面，左上角返回
  Widget _settingSwitch({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      title: Text(title, style: const TextStyle(color: Colors.white)),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: Colors.white54, fontSize: 12),
      ),
      value: value,
      activeThumbColor: Colors.redAccent,
      onChanged: onChanged,
    );
  }

  Widget _buildSettingsPage(BuildContext context) {
    return Material(
      color: const Color(0xEE1E1E1E),
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 12 + widget.topInset, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  icon: const Icon(
                    Icons.arrow_back,
                    color: Colors.white,
                    size: 32,
                  ),
                  tooltip: "Back",
                  onPressed: _closeSettings,
                ),
                const SizedBox(width: 4),
                const Text(
                  "Settings",
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Divider(color: Colors.white24, height: 1),
            Expanded(
              child: ListView(
                children: [
                  _settingSwitch(
                    title: "Show progress info",
                    subtitle:
                        "Show watched time, percentage and last watched time under each video",
                    value: widget.controller.showProgressText,
                    onChanged: widget.controller.setShowProgressText,
                  ),
                  _settingSwitch(
                    title: "Auto-play on startup",
                    subtitle: "Start playing the last video when the app opens",
                    value: widget.controller.autoPlayOnStart,
                    onChanged: widget.controller.setAutoPlayOnStart,
                  ),
                  _settingSwitch(
                    title: "Always start from beginning",
                    subtitle: "Ignore the saved position and play from 0:00",
                    value: widget.controller.startFromBeginning,
                    onChanged: widget.controller.setStartFromBeginning,
                  ),
                  const Divider(color: Colors.white24, height: 24),
                  ListTile(
                    leading: const Icon(
                      Icons.delete_sweep_outlined,
                      color: Colors.redAccent,
                    ),
                    title: const Text(
                      "Clear all folders",
                      style: TextStyle(color: Colors.redAccent),
                    ),
                    subtitle: const Text(
                      "Remove every folder and video from the playlist",
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    enabled: widget.controller.folders.isNotEmpty,
                    onTap: () => _showClearAllConfirm(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showClearAllConfirm(BuildContext context) {
    if (widget.controller.folders.isEmpty) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xEE252525),
        title: const Text(
          "Clear All Folders?",
          style: TextStyle(color: Colors.white, fontSize: 18),
        ),
        content: const Text(
          "This will remove all playlists and videos.",
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            child: const Text(
              "Cancel",
              style: TextStyle(color: Colors.white60),
            ),
            onPressed: () => Navigator.pop(ctx),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text("Clear All"),
            onPressed: () {
              Navigator.pop(ctx);
              widget.controller.clearAllFolders();
            },
          ),
        ],
      ),
    );
  }

  // 💥 拖移排序：rows 為目前的扁平列表，oldIndex / newIndex 為 ReorderableListView 原始索引
  void _onReorder(List<_DrawerRowItem> rows, int oldIndex, int newIndex) {
    final moved = rows[oldIndex];
    final ctrl = widget.controller;

    if (moved is _FolderHeaderRow) {
      // 找出「其他資料夾」各自的區塊 [start, end)，依落點決定插入位置
      var insertAt = 0;
      var i = 0;
      while (i < rows.length) {
        final row = rows[i];
        var end = i + 1;
        while (end < rows.length && rows[end] is _VideoItemRow) {
          end++;
        }
        if (row is _FolderHeaderRow && row.folder != moved.folder) {
          final before =
              newIndex >= end ||
              // 落在該資料夾區塊內：往下拖視為放在它後面，往上拖視為放在它前面
              (newIndex > i && newIndex < end && newIndex > oldIndex);
          if (before) insertAt++;
        }
        i = end;
      }
      ctrl.moveFolder(moved.folder, insertAt);
      return;
    }

    if (moved is _VideoItemRow) {
      // 往落點上方找第一個「不是被拖的那列」：是標題 -> 放該資料夾最前；是影片 -> 放它後面
      VideoFolder? target;
      VideoItem? after;
      for (var i = newIndex - 1; i >= 0; i--) {
        final row = rows[i];
        if (i == oldIndex) continue;
        if (row is _FolderHeaderRow) {
          target = row.folder;
          break;
        }
        if (row is _VideoItemRow) {
          target = row.folder;
          after = row.video;
          break;
        }
      }
      target ??= ctrl.folders.first;
      ctrl.moveVideo(moved.video, target, after: after);
    }
  }

  void _showRemoveMissingConfirm(BuildContext context) {
    final n = widget.controller.missingVideosCount;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xEE252525),
        title: const Text(
          "Remove missing files?",
          style: TextStyle(color: Colors.white, fontSize: 18),
        ),
        content: Text(
          "Remove $n missing item(s) from the playlist? "
          "Files themselves are not touched.",
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            child: const Text(
              "Cancel",
              style: TextStyle(color: Colors.white60),
            ),
            onPressed: () => Navigator.pop(ctx),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text("Remove"),
            onPressed: () {
              Navigator.pop(ctx);
              widget.controller.removeMissing();
            },
          ),
        ],
      ),
    );
  }

  void _showRenameFolderDialog(BuildContext context, VideoFolder folder) {
    final textCtrl = TextEditingController(text: folder.name);
    textCtrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: textCtrl.text.length,
    );

    void submit(BuildContext ctx) {
      if (widget.controller.renameFolder(folder, textCtrl.text)) {
        Navigator.pop(ctx);
      }
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xEE252525),
        title: const Text(
          "Rename folder",
          style: TextStyle(color: Colors.white, fontSize: 18),
        ),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          cursorColor: Colors.redAccent,
          decoration: const InputDecoration(
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.white38),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.redAccent),
            ),
          ),
          onSubmitted: (_) => submit(ctx),
        ),
        actions: [
          TextButton(
            child: const Text(
              "Cancel",
              style: TextStyle(color: Colors.white60),
            ),
            onPressed: () => Navigator.pop(ctx),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text("Rename"),
            onPressed: () => submit(ctx),
          ),
        ],
      ),
    ).whenComplete(textCtrl.dispose);
  }

  void _showDeleteFolderConfirm(BuildContext context, VideoFolder folder) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xEE252525),
        title: Text(
          "Remove \"${folder.name}\"?",
          style: const TextStyle(color: Colors.white, fontSize: 18),
        ),
        content: Text(
          "Remove this folder (${folder.videos.length} items) from playlist?",
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            child: const Text(
              "Cancel",
              style: TextStyle(color: Colors.white60),
            ),
            onPressed: () => Navigator.pop(ctx),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text("Remove"),
            onPressed: () {
              Navigator.pop(ctx);
              widget.controller.removeFolder(folder);
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.controller.progressRevision,
      ]),
      builder: (context, _) {
        if (_showSettings) return _buildSettingsPage(context);

        // 💥 核心機制：動態生成目前的扁平化渲染列表
        final List<_DrawerRowItem> displayRows = [];
        for (var f in widget.controller.folders) {
          displayRows.add(_FolderHeaderRow(f));
          if (f.isExpanded) {
            for (var v in f.videos) {
              displayRows.add(_VideoItemRow(f, v));
            }
          }
        }

        return Material(
          color: const Color(0xEE1E1E1E),
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, 12 + widget.topInset, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ================= 頂部工具列 (按鈕統一 size 32) =================
                Row(
                  children: [
                    // 新增檔案
                    IconButton(
                      icon: SvgPicture.asset(
                        'assets/icons/upload_files.svg',
                        width: 32,
                        height: 32,
                        colorFilter: const ColorFilter.mode(
                          Colors.white,
                          BlendMode.srcIn,
                        ),
                      ),
                      tooltip: "Add files",
                      onPressed: () => widget.controller.pickFiles(),
                    ),

                    // 新增資料夾
                    IconButton(
                      icon: const Icon(
                        Icons.create_new_folder_outlined,
                        color: Colors.white,
                        size: 32,
                      ),
                      tooltip: "Add folder",
                      onPressed: () => widget.controller.pickFolder(),
                    ),
                    const Spacer(),

                    // 循環模式 (Repeat: Folder / One / Off)
                    IconButton(
                      icon: Icon(
                        widget.controller.loopMode == LoopMode.one
                            ? Icons.repeat_one
                            : Icons.repeat,
                        size: 32,
                        color: widget.controller.loopMode == LoopMode.off
                            ? Colors.white38
                            : Colors.redAccent,
                      ),
                      tooltip: switch (widget.controller.loopMode) {
                        LoopMode.folder => "Repeat: Current Folder",
                        LoopMode.one => "Repeat: One",
                        LoopMode.off => "Repeat: Off",
                      },
                      onPressed: () => widget.controller.cycleLoopMode(),
                    ),

                    // 排序按鈕 (只排內部集數)
                    IconButton(
                      icon: SvgPicture.asset(
                        isAscending
                            ? 'assets/icons/sort_asc.svg'
                            : 'assets/icons/sort_desc.svg',
                        width: 32,
                        height: 32,
                        colorFilter: const ColorFilter.mode(
                          Colors.white,
                          BlendMode.srcIn,
                        ),
                      ),
                      tooltip: isAscending
                          ? "Sort: Ascending"
                          : "Sort: Descending",
                      onPressed: () {
                        setState(() => isAscending = !isAscending);
                        widget.controller.sortLibrary(isAscending);
                        _scrollToActive();
                      },
                    ),

                    // 隨機按鈕 (偽隨機抽播)
                    IconButton(
                      icon: SvgPicture.asset(
                        'assets/icons/shuffle.svg',
                        width: 32,
                        height: 32,
                        colorFilter: ColorFilter.mode(
                          widget.controller.isShuffle
                              ? Colors.redAccent
                              : Colors.white38,
                          BlendMode.srcIn,
                        ),
                      ),
                      tooltip: widget.controller.isShuffle
                          ? "Shuffle: ON"
                          : "Shuffle: OFF",
                      onPressed: () {
                        widget.controller.toggleShuffle();
                        _scrollToActive();
                      },
                    ),

                    // 設定
                    IconButton(
                      icon: const Icon(
                        Icons.settings_outlined,
                        color: Colors.white70,
                        size: 32,
                      ),
                      tooltip: "Settings",
                      onPressed: _openSettings,
                    ),
                  ],
                ),

                // 標題列
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      const Text(
                        "Library",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          " (${widget.controller.folders.length} folders, ${widget.controller.totalVideosCount} files)",
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.grey,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      // 重新檢查檔案是否還在
                      IconButton(
                        icon: const Icon(
                          Icons.refresh,
                          color: Colors.white54,
                          size: 20,
                        ),
                        tooltip: "Re-check files",
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        onPressed: widget.controller.refreshMissing,
                      ),
                      // 有遺失檔案時才顯示：一鍵移除
                      if (widget.controller.missingVideosCount > 0)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.amberAccent,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 32),
                          ),
                          icon: const Icon(Icons.error_outline, size: 16),
                          label: Text(
                            "${widget.controller.missingVideosCount} missing",
                            style: const TextStyle(fontSize: 12),
                          ),
                          onPressed: () =>
                              _showRemoveMissingConfirm(context),
                        ),
                    ],
                  ),
                ),

                const Divider(color: Colors.white24, height: 1),

                // ================= 💥 完美滾動條 + 扁平虛擬清單 =================
                Expanded(
                  child: Scrollbar(
                    controller: _scrollController,
                    thumbVisibility: true, // 💥 常駐顯示 Windows 桌面級滾動條
                    radius: const Radius.circular(8),
                    thickness: 6,
                    // 💥 修正：ListTile 的選取高亮 (ink) 預設畫在外層 Material 上，
                    // 不受捲動裁切，會蓋到頂部按鈕。這裡包一層自己的 Material 並裁切。
                    child: Material(
                      type: MaterialType.transparency,
                      clipBehavior: Clip.hardEdge,
                      child: ReorderableListView.builder(
                      scrollController: _scrollController,
                      itemCount:
                          displayRows.length, // 💥 真實扁平項目數量，滾動條比例 100% 精準！
                      itemExtent: _rowHeight, // 💥 嚴格鎖定 48px，徹底杜絕抽搐與跳動！
                      // 長按整列即可拖移 (資料夾調整順序；影片可在資料夾內 / 跨資料夾移動)
                      buildDefaultDragHandles: false,
                      proxyDecorator: (child, index, animation) => Material(
                        color: const Color(0xFF3A3A3A),
                        elevation: 6,
                        borderRadius: BorderRadius.circular(6),
                        child: child,
                      ),
                      // onReorderItem 的 newIndex 已扣掉被拖的那一項；
                      // _onReorder 使用的是未調整的「插入位置」，所以這裡還原
                      onReorderItem: (oldIndex, newIndex) => _onReorder(
                        displayRows,
                        oldIndex,
                        newIndex > oldIndex ? newIndex + 1 : newIndex,
                      ),
                      itemBuilder: (context, index) {
                        final item = displayRows[index];
                        final rowKey = ObjectKey(
                          item is _FolderHeaderRow
                              ? item.folder
                              : (item as _VideoItemRow).video,
                        );
                        Widget buildInner() {

                        // 1. 渲染資料夾標題行
                        if (item is _FolderHeaderRow) {
                          final folder = item.folder;
                          return InkWell(
                            onTap: () {
                              setState(
                                () => folder.isExpanded = !folder.isExpanded,
                              );
                            },
                            hoverColor: Colors.white10,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    folder.isExpanded
                                        ? Icons.keyboard_arrow_down
                                        : Icons.keyboard_arrow_right,
                                    color: Colors.white70,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.folder,
                                    color: Colors.amberAccent,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      folder.name,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    " (${folder.videos.length})",
                                    style: const TextStyle(
                                      color: Colors.grey,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  PopupMenuButton<String>(
                                    icon: const Icon(
                                      Icons.more_horiz,
                                      color: Colors.white54,
                                      size: 20,
                                    ),
                                    tooltip: "Folder options",
                                    padding: EdgeInsets.zero,
                                    color: const Color(0xFF2A2A2A),
                                    onSelected: (v) {
                                      switch (v) {
                                        case 'rename':
                                          _showRenameFolderDialog(
                                            context,
                                            folder,
                                          );
                                        case 'missing':
                                          widget.controller.removeMissing(
                                            folder: folder,
                                          );
                                        case 'delete':
                                          _showDeleteFolderConfirm(
                                            context,
                                            folder,
                                          );
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      const PopupMenuItem(
                                        value: 'rename',
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.edit_outlined,
                                              color: Colors.white70,
                                              size: 18,
                                            ),
                                            SizedBox(width: 10),
                                            Text(
                                              "Rename",
                                              style: TextStyle(
                                                color: Colors.white,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (folder.videos.any((v) => v.isMissing))
                                        const PopupMenuItem(
                                          value: 'missing',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.error_outline,
                                                color: Colors.amberAccent,
                                                size: 18,
                                              ),
                                              SizedBox(width: 10),
                                              Text(
                                                "Remove missing files",
                                                style: TextStyle(
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      const PopupMenuItem(
                                        value: 'delete',
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.delete_outline,
                                              color: Colors.redAccent,
                                              size: 18,
                                            ),
                                            SizedBox(width: 10),
                                            Text(
                                              "Remove folder",
                                              style: TextStyle(
                                                color: Colors.redAccent,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        // 2. 渲染影片項目行
                        if (item is _VideoItemRow) {
                          final folder = item.folder;
                          final video = item.video;
                          final isPlaying =
                              widget.controller.currentVideo == video;

                          final subtitle = _progressText(video);
                          final titleColor = video.isMissing
                              ? Colors.white24
                              : isPlaying
                              ? Colors.redAccent
                              : (video.isFinished
                                    ? Colors.white38
                                    : Colors.white);

                          // 自訂列 (取代 ListTile)：標題 + 底下小字顯示播放進度
                          return Container(
                            color: isPlaying ? Colors.white12 : null,
                            child: InkWell(
                              hoverColor: Colors.white10,
                              onTap: () =>
                                  widget.controller.playVideo(folder, video),
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  left: 32,
                                  right: 8,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            video.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14,
                                              color: titleColor,
                                              decoration: video.isMissing
                                                  ? TextDecoration.lineThrough
                                                  : null,
                                            ),
                                          ),
                                          if (subtitle != null)
                                            Text(
                                              subtitle,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                height: 1.3,
                                                color: isPlaying
                                                    ? Colors.redAccent
                                                          .withValues(alpha: 0.7)
                                                    : Colors.white38,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (video.isMissing)
                                  const Tooltip(
                                    message: "File missing",
                                    child: Icon(
                                      Icons.error_outline,
                                      color: Colors.amberAccent,
                                      size: 18,
                                    ),
                                  )
                                else if (video.xmlFile != null)
                                  SvgPicture.asset(
                                    'assets/icons/danmu_on.svg',
                                    width: 16,
                                    height: 16,
                                  ),
                                PopupMenuButton<String>(
                                  icon: const Icon(
                                    Icons.more_horiz,
                                    color: Colors.white38,
                                    size: 18,
                                  ),
                                  tooltip: "Video options",
                                  padding: EdgeInsets.zero,
                                  color: const Color(0xFF2A2A2A),
                                  onSelected: (v) {
                                    if (v == 'remove') {
                                      widget.controller.removeVideo(
                                        folder,
                                        video,
                                      );
                                    }
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'remove',
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.delete_outline,
                                            color: Colors.redAccent,
                                            size: 18,
                                          ),
                                          SizedBox(width: 10),
                                          Text(
                                            "Remove from playlist",
                                            style: TextStyle(
                                              color: Colors.redAccent,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }

                        return const SizedBox();
                        }

                        return ReorderableDelayedDragStartListener(
                          key: rowKey,
                          index: index,
                          child: buildInner(),
                        );
                      },
                    ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}