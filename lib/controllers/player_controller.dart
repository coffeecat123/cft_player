// controllers/player_controller.dart

import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:media_kit/media_kit.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import '../models/video_item.dart';
import '../models/video_folder.dart';
import '../services/storage_service.dart';
import '../services/thumbnail_service.dart';

/// 單一影片的播放進度紀錄 (秒)
class PlayProgress {
  final double time;
  final double duration;
  final int updatedAt; // 最後觀看時間 (毫秒時間戳)，0 = 未知
  const PlayProgress(this.time, this.duration, [this.updatedAt = 0]);

  double get ratio => duration > 0 ? (time / duration).clamp(0.0, 1.0) : 0.0;
  bool get isFinished => ratio >= 0.95;
}

enum LoopMode {
  folder, // 💥 在同一個資料夾內循環 (最常用)
  one, // 單曲循環
  off, // 播完即停
}

class PlayerController extends ChangeNotifier with WindowListener {
  late final Player player;
  late final VideoController videoController;
  // 進度條 hover / 拖曳預覽縮圖
  final ThumbnailService thumbnails = ThumbnailService();
  // 匯入失敗 / 沒有可匯入影片時的提示 (由畫面層顯示 SnackBar)
  final ValueNotifier<String?> importNotice = ValueNotifier(null);

  // 播放進度快取 (key = 影片路徑)，清單小字顯示用；變動時遞增 progressRevision 通知清單重繪
  final Map<String, PlayProgress> _progress = {};
  final ValueNotifier<int> progressRevision = ValueNotifier(0);

  // ===== 設定 (持久化) =====
  bool showProgressText = true; // 清單顯示播放進度小字
  bool autoPlayOnStart = false; // 啟動時自動播放上次的影片
  bool startFromBeginning = false; // 一律從頭播放 (忽略上次進度)

  Future<void> _loadSettings() async {
    showProgressText = await StorageService.loadBool('showProgress', true);
    autoPlayOnStart = await StorageService.loadBool('autoPlayOnStart', false);
    startFromBeginning = await StorageService.loadBool(
      'startFromBeginning',
      false,
    );
  }

  void setShowProgressText(bool v) {
    showProgressText = v;
    StorageService.saveBool('showProgress', v);
    notifyListeners();
  }

  void setAutoPlayOnStart(bool v) {
    autoPlayOnStart = v;
    StorageService.saveBool('autoPlayOnStart', v);
    notifyListeners();
  }

  void setStartFromBeginning(bool v) {
    startFromBeginning = v;
    StorageService.saveBool('startFromBeginning', v);
    notifyListeners();
  }

  PlayProgress? progressOf(VideoItem v) => _progress[v.videoFile.path];

  Future<void> _loadProgressCache() async {
    try {
      final all = await StorageService.loadAllProgress();
      all.forEach((path, m) {
        _progress[path] = PlayProgress(
          (m['time'] as num).toDouble(),
          (m['duration'] as num).toDouble(),
          (m['updatedAt'] as num?)?.toInt() ?? 0,
        );
      });
      progressRevision.value++;
    } catch (e) {
      debugPrint('load progress cache failed: $e');
    }
  }

  // 存進度 (持久化 + 更新快取)
  void _recordProgress(String path, double time, double duration) {
    StorageService.saveProgress(path, time, duration);
    if (time <= 0 || duration <= 0) return;
    _progress[path] = PlayProgress(
      time,
      duration,
      DateTime.now().millisecondsSinceEpoch,
    );
    progressRevision.value++;
  }

  // 💥 核心：改以資料夾結構管理
  final List<VideoFolder> folders = [];
  final List<VideoItem> _shuffleQueue = [];
  // 💥 2. 隨機播放歷史紀錄 (支援按 '[' 回到剛才播過的那首歌)
  final List<VideoItem> _playbackHistory = [];

  VideoItem? currentVideo;
  VideoFolder? currentFolder;
  bool isFullScreen = false;
  bool isShuffle = false; // 💥 視覺不動，後台隨機
  int _lastSaveProgressTime = 0;
  LoopMode loopMode = LoopMode.folder;
  final Random _random = Random();

  PlayerController() {
    player = Player();
    videoController = VideoController(player);

    // 💥 時機 1：播放中每 3 秒自動在背景存檔一次！
    player.stream.position.listen((pos) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastSaveProgressTime > 3000) {
        _lastSaveProgressTime = now;
        _saveCurrentProgress();
      }
    });

    // 💥 時機 2：按下暫停鍵時，立刻精準存檔！
    player.stream.playing.listen((playing) {
      if (!playing) {
        _saveCurrentProgress();
      }
      notifyListeners();
    });

    player.stream.duration.listen((_) => notifyListeners());
    player.stream.completed.listen((completed) {
      if (completed) onVideoEnded();
    });

    _initWindowSync();
    _restoreSavedLibrary();
  }

  // 扁平化取得全部影片數量
  int get totalVideosCount =>
      folders.fold(0, (sum, f) => sum + f.videos.length);

  void cycleLoopMode() {
    switch (loopMode) {
      case LoopMode.folder:
        loopMode = LoopMode.one;
        break;
      case LoopMode.one:
        loopMode = LoopMode.off;
        break;
      case LoopMode.off:
        loopMode = LoopMode.folder;
        break;
    }
    _save();
    notifyListeners();
  }

  void _resetShuffleQueue() {
    _shuffleQueue.clear();
    if (currentFolder == null || currentFolder!.videos.isEmpty) return;

    // 將該資料夾內的所有影片複製一份並打亂順序
    _shuffleQueue.addAll(currentFolder!.videos.where((v) => !v.isMissing));
    _shuffleQueue.shuffle(_random);

    // 防呆：避免洗牌後第一首剛好又是目前正在播的同一首
    if (currentVideo != null &&
        _shuffleQueue.length > 1 &&
        _shuffleQueue.first == currentVideo) {
      final first = _shuffleQueue.removeAt(0);
      _shuffleQueue.add(first);
    }
  }

  // 💥 4. 取出下一首偽隨機影片
  VideoItem _getNextShuffleVideo() {
    // 如果這一輪所有影片都播過一遍了，重新裝滿抽籤池！
    if (_shuffleQueue.isEmpty) {
      _resetShuffleQueue();
    }

    if (_shuffleQueue.isEmpty) return currentVideo!;

    // 從抽籤池拿出一張籤 (保證接下來不會再被抽到)
    return _shuffleQueue.removeAt(0);
  }

  // 💥 5. 切換隨機模式開關
  void toggleShuffle() {
    isShuffle = !isShuffle;
    if (isShuffle) {
      _resetShuffleQueue();
    }
    _save();
    notifyListeners();
  }

  // 💥 播放指定資料夾內的影片
  Future<void> playVideo(
    VideoFolder folder,
    VideoItem item, {
    bool autoPlay = true,
    bool recordHistory = true,
  }) async {
    // 0. 檔案不見了：標記為遺失並提示，不嘗試播放
    if (!kIsWeb && !File(item.videoFile.path).existsSync()) {
      item.isMissing = true;
      importNotice.value = '找不到檔案：${item.name}\n(可能已被移動或刪除)';
      notifyListeners();
      return;
    }
    item.isMissing = false;

    // 1. 換片前，先存舊影片的進度
    _saveCurrentProgress();

    if (recordHistory && currentVideo != null && currentVideo != item) {
      _playbackHistory.add(currentVideo!);
      if (_playbackHistory.length > 50) _playbackHistory.removeAt(0);
    }

    if (currentFolder != folder) {
      currentFolder = folder;
      _resetShuffleQueue();
    }
    currentFolder = folder;
    currentVideo = item;
    thumbnails.setVideo(item.playablePath);
    _shuffleQueue.remove(item);

    // 💥 核心修正 1：在 open 之前先讀取歷史進度！
    Duration? resumePosition;
    final saved = startFromBeginning
        ? null
        : await StorageService.loadProgress(item.videoFile.path);
    if (saved != null) {
      final seekSec = (saved['time'] as num).toDouble();
      final durSec = (saved['duration'] as num).toDouble();

      // 如果未看完 95%，計算出起始時間；如果已經看完（>95%）則從第 0 秒開始
      if (durSec > 0 && (seekSec / durSec) < 0.95 && seekSec > 0) {
        resumePosition = Duration(milliseconds: (seekSec * 1000).toInt());
      }
    }

    // 💥 核心修正 2：直接使用 Media 原生自帶的 start 參數！
    // 底層解碼器直接以該秒數載入第一幀，就算 autoPlay: false 也 100% 精準續播！
    await player.open(
      Media(
        item.playablePath,
        start: resumePosition, // 👈 關鍵：原生起始時間！
      ),
      play: autoPlay,
    );

    _save();
    notifyListeners();
  }

  void playNext() {
    if (folders.isEmpty) return;
    if (currentFolder == null || currentVideo == null) {
      final firstFolder = folders.firstWhere(
        (f) => f.videos.isNotEmpty,
        orElse: () => folders.first,
      );
      if (firstFolder.videos.isNotEmpty) {
        playVideo(firstFolder, firstFolder.videos.first);
      }
      return;
    }

    final vids = currentFolder!.videos;
    if (vids.isEmpty) return;

    // 💥 偽隨機模式：從抽籤池中拿出一首沒播過的
    if (isShuffle) {
      final nextVid = _getNextShuffleVideo();
      playVideo(currentFolder!, nextVid);
      return;
    }

    // 順序播放模式 (跳過遺失的檔案)
    final curIdx = vids.indexOf(currentVideo!);
    final next = _scan(vids, curIdx + 1, 1);
    if (next != null) {
      playVideo(currentFolder!, next);
    } else if (loopMode == LoopMode.folder) {
      final first = _scan(vids, 0, 1);
      if (first != null) playVideo(currentFolder!, first);
    } else {
      final fIdx = folders.indexOf(currentFolder!);
      for (var i = 1; i <= folders.length; i++) {
        final f = folders[(fIdx + i) % folders.length];
        final first = _scan(f.videos, 0, 1);
        if (first != null) {
          playVideo(f, first);
          break;
        }
      }
    }
  }

  // 從 [start] 往 [step] 方向找第一個檔案沒遺失的影片
  VideoItem? _scan(List<VideoItem> vids, int start, int step) {
    for (var i = start; i >= 0 && i < vids.length; i += step) {
      if (!vids[i].isMissing) return vids[i];
    }
    return null;
  }

  // 💥 8. 播放上一首 (隨機模式下精確回退到上一首播過的歌！)
  void playPrevious() {
    if (folders.isEmpty) return;

    // 💥 隨機模式下按上一首：優先從歷史紀錄回溯！
    if (isShuffle && _playbackHistory.isNotEmpty) {
      final prevVid = _playbackHistory.removeLast();
      final parentFolder = folders.firstWhere(
        (f) => f.videos.contains(prevVid),
        orElse: () => currentFolder ?? folders.first,
      );
      playVideo(parentFolder, prevVid, recordHistory: false);
      return;
    }

    if (currentFolder == null || currentVideo == null) return;
    final vids = currentFolder!.videos;
    if (vids.isEmpty) return;

    final curIdx = vids.indexOf(currentVideo!);
    final prev = _scan(vids, curIdx - 1, -1);
    if (prev != null) {
      playVideo(currentFolder!, prev);
    } else if (loopMode == LoopMode.folder) {
      final last = _scan(vids, vids.length - 1, -1);
      if (last != null) playVideo(currentFolder!, last);
    } else {
      final fIdx = folders.indexOf(currentFolder!);
      for (var i = 1; i <= folders.length; i++) {
        final f = folders[(fIdx - i + folders.length * 2) % folders.length];
        final last = _scan(f.videos, f.videos.length - 1, -1);
        if (last != null) {
          playVideo(f, last);
          break;
        }
      }
    }
  }

  // 💥 自訂關閉按鈕：先存檔再關閉視窗
  Future<void> exitApp() async {
    _saveCurrentProgress();
    _save();
    await player.pause();
    await windowManager.close();
  }

  @override
  void onWindowClose() async {
    _saveCurrentProgress();
    _save();
  }

  // 💥 9. 影片自然播完時
  void onVideoEnded() {
    if (currentVideo != null) {
      currentVideo!.isFinished = true;
      _recordProgress(
        currentVideo!.videoFile.path,
        player.state.duration.inSeconds.toDouble(),
        player.state.duration.inSeconds.toDouble(),
      );
      notifyListeners();
    }

    if (currentFolder == null || currentFolder!.videos.isEmpty) return;

    switch (loopMode) {
      case LoopMode.off:
        break;

      case LoopMode.one:
        if (currentVideo != null) {
          playVideo(currentFolder!, currentVideo!, recordHistory: false);
        }
        break;

      case LoopMode.folder:
        // 在同一個資料夾循環：呼叫帶有偽隨機機制的 playNext()！
        playNext();
        break;
    }
  }

  // 💥 排序：資料夾外層排序，每個資料夾內部的集數也各自排序！
  void sortLibrary(bool ascending) {
    // 💥 核心修正：資料夾本身不動！只對每個資料夾「內部」的集數進行排序！
    for (var f in folders) {
      f.videos.sort(
        (a, b) =>
            ascending ? a.name.compareTo(b.name) : b.name.compareTo(a.name),
      );
    }

    _save();
    notifyListeners();
  }

  // 💥 刪除單一資料夾
  void removeFolder(VideoFolder folder) {
    folders.remove(folder);
    if (currentFolder == folder) {
      currentFolder = null;
      currentVideo = null;
      player.stop();
    }
    _save();
    notifyListeners();
  }

  int get missingVideosCount => folders.fold(
    0,
    (sum, f) => sum + f.videos.where((v) => v.isMissing).length,
  );

  // 重新檢查所有檔案是否還在 (遺失的會標記，回來的會恢復)
  void refreshMissing() {
    if (kIsWeb) return;
    for (final f in folders) {
      for (final v in f.videos) {
        v.isMissing = !File(v.videoFile.path).existsSync();
      }
    }
    // 正在播放的影片檔案不見了：停止播放 (畫面層會一併關閉彈幕)
    if (currentVideo != null && currentVideo!.isMissing) {
      player.stop();
    }
    notifyListeners();
  }

  // 從清單移除遺失的檔案 (空資料夾一併移除)。[folder] 有值時只處理該資料夾。
  void removeMissing({VideoFolder? folder}) {
    final targets = folder != null ? [folder] : List.of(folders);
    for (final f in targets) {
      f.videos.removeWhere((v) => v.isMissing);
    }
    folders.removeWhere((f) => f.videos.isEmpty);

    // 正在播放的影片被移除了
    final cur = currentVideo;
    if (cur != null && !folders.any((f) => f.videos.contains(cur))) {
      currentVideo = null;
      currentFolder = null;
      player.stop();
    }
    _resetShuffleQueue();
    _save();
    notifyListeners();
  }

  // 從清單移除單一影片 (不會刪除實際檔案)；資料夾變空時一併移除
  void removeVideo(VideoFolder folder, VideoItem video) {
    folder.videos.remove(video);
    if (folder.videos.isEmpty) folders.remove(folder);

    if (currentVideo == video) {
      currentVideo = null;
      if (!folders.contains(currentFolder)) currentFolder = null;
      player.stop();
    }
    _shuffleQueue.remove(video);
    _save();
    notifyListeners();
  }

  // 調整資料夾順序：移到第 [insertAt] 個位置 (以「移除自己後」的清單計算)
  void moveFolder(VideoFolder folder, int insertAt) {
    if (!folders.remove(folder)) return;
    folders.insert(insertAt.clamp(0, folders.length), folder);
    _save();
    notifyListeners();
  }

  // 移動影片到 [toFolder]，放在 [after] 之後 (null 代表放最前面)；可跨資料夾
  void moveVideo(VideoItem video, VideoFolder toFolder, {VideoItem? after}) {
    final from = folders.firstWhere(
      (f) => f.videos.contains(video),
      orElse: () => toFolder,
    );
    from.videos.remove(video);
    final idx = after == null ? 0 : toFolder.videos.indexOf(after) + 1;
    toFolder.videos.insert(idx.clamp(0, toFolder.videos.length), video);

    // 來源資料夾被搬空就移除
    if (from != toFolder && from.videos.isEmpty) folders.remove(from);
    // 正在播放的影片換了資料夾：同步目前資料夾，循環範圍才會正確
    if (currentVideo == video) currentFolder = toFolder;

    _resetShuffleQueue();
    _save();
    notifyListeners();
  }

  // 重新命名資料夾；回傳 false 代表名稱空白或與其他資料夾重複
  bool renameFolder(VideoFolder folder, String newName) {
    final name = newName.trim();
    if (name.isEmpty) return false;
    if (name == folder.name) return true;
    if (folders.any((f) => f != folder && f.name == name)) {
      importNotice.value = '已有同名資料夾：$name';
      return false;
    }
    folder.name = name;
    _save();
    notifyListeners();
    return true;
  }

  // 清空所有資料夾
  void clearAllFolders() {
    folders.clear();
    currentFolder = null;
    currentVideo = null;
    player.stop();
    _save();
    notifyListeners();
  }

  // 💥 加入檔案或資料夾，自動按資料夾分組歸類
  // 判斷是否為 file_picker 複製出來的「暫存路徑」(資料夾名稱會是亂數，不能用)
  bool _isTempPath(String path) {
    final p = path.replaceAll('\\', '/').toLowerCase();
    return p.contains('/cache/') ||
        p.contains('/caches/') || // iOS / iPadOS: Library/Caches
        p.contains('/tmp/') || // iOS / iPadOS: <App>/tmp
        p.contains('/temp/') ||
        p.contains('/file_picker/') ||
        p.contains('/appdata/local/temp/') ||
        p.contains('/inbox/'); // iOS 「用其他 App 開啟」的暫存
  }

  // 從路徑 / content URI 取出乾淨的資料夾名稱
  String _lastSegmentName(String raw) {
    var p = raw;
    try {
      p = Uri.decodeComponent(raw);
    } catch (_) {}
    final parts = p
        .replaceAll('\\', '/')
        .split(RegExp(r'[/:]'))
        .where((e) => e.isNotEmpty)
        .toList();
    return parts.isEmpty ? 'Imported' : parts.last;
  }

  // [folderName]：呼叫端已知的資料夾名稱 (優先使用，避免從暫存路徑猜錯)
  void addFiles(List<XFile> inputFiles, {String? folderName}) {
    final Map<String, List<XFile>> folderGroups = {};

    if (!kIsWeb) {
      for (var item in inputFiles) {
        if (Directory(item.path).existsSync()) {
          // 是整個資料夾
          final dir = Directory(item.path);
          final groupName = folderName ?? _lastSegmentName(dir.path);
          try {
            final subFiles = dir.listSync(recursive: true).whereType<File>();
            for (var f in subFiles) {
              folderGroups.putIfAbsent(groupName, () => []).add(XFile(f.path));
            }
          } catch (e) {
            // 權限不足時會走到這裡 (Android 需要影片/儲存空間權限；
            // iOS / iPadOS 的資料夾需要 security-scoped 存取權)
            debugPrint('listSync failed for ${dir.path}: $e');
            importNotice.value =
                '無法讀取資料夾「$groupName」(系統沒有開放存取權限)，請改用 Add files 選取影片，再用資料夾選單重新命名';
          }
        } else {
          // 是單檔，以父資料夾名稱分組
          final f = File(item.path);
          // 暫存路徑 (手機選檔) → 原資料夾名稱已遺失，統一歸到同一個資料夾
          final groupName =
              folderName ??
              (_isTempPath(item.path)
                  ? 'Imported'
                  : _lastSegmentName(f.parent.path));
          folderGroups.putIfAbsent(groupName, () => []).add(item);
        }
      }
    }

    final supportedExts = [
      '.mp4',
      '.mkv',
      '.avi',
      '.flv',
      '.mov',
      '.webm',
      '.mp3',
      '.flac',
      '.wav',
      '.m4a',
      '.aac',
      '.ogg',
      '.opus',
    ];

    folderGroups.forEach((groupName, files) {
      final mediaFiles = files
          .where(
            (f) =>
                supportedExts.any((ext) => f.name.toLowerCase().endsWith(ext)),
          )
          .toList();
      if (mediaFiles.isEmpty) return;

      // 尋找是否已有同名資料夾
      VideoFolder folder = folders.firstWhere(
        (f) => f.name == groupName,
        orElse: () {
          final newFolder = VideoFolder(name: groupName, videos: []);
          folders.add(newFolder);
          return newFolder;
        },
      );

      for (var media in mediaFiles) {
        final baseName = media.name.replaceAll(RegExp(r'\.[^.]+$'), '');
        XFile? xml;
        for (var f in files) {
          if (f.name.toLowerCase().endsWith('.xml') &&
              f.name.replaceAll(RegExp(r'\.[^.]+$'), '') == baseName) {
            xml = f;
            break;
          }
        }

        final existingIdx = folder.videos.indexWhere(
          (v) => v.name == media.name,
        );
        if (existingIdx == -1) {
          folder.videos.add(
            VideoItem(videoFile: media, xmlFile: xml, name: media.name),
          );
        } else if (folder.videos[existingIdx].isMissing) {
          // 原本遺失的項目：重新匯入同名檔案時直接接回新路徑
          folder.videos[existingIdx] = VideoItem(
            videoFile: media,
            xmlFile: xml,
            name: media.name,
          );
        }
      }
    });

    if (folderGroups.isEmpty && importNotice.value == null && inputFiles.isNotEmpty) {
      importNotice.value = '沒有讀到任何檔案';
    } else if (importNotice.value == null &&
        !folderGroups.values.any(
          (fs) => fs.any(
            (f) => supportedExts.any((e) => f.name.toLowerCase().endsWith(e)),
          ),
        )) {
      final total = folderGroups.values.fold<int>(0, (n, l) => n + l.length);
      importNotice.value = '資料夾內沒有支援的影片或音訊檔 (共讀到 $total 個檔案)';
    }

    _save();
    notifyListeners();
  }

  // Android：選到的是真實路徑 (/storage/emulated/0/...)，但 App 沒有權限就列不出檔案。
  // 優先要「所有檔案存取」(才讀得到 .xml 彈幕)，被拒絕再退回影片 / 音訊權限。
  Future<void> _ensureAndroidStorageAccess() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (await Permission.manageExternalStorage.isGranted) return;
    final r = await Permission.manageExternalStorage.request();
    if (r.isGranted) return;
    final results = await [
      Permission.videos,
      Permission.audio,
      Permission.storage,
    ].request();
    final ok = results.values.any((s) => s.isGranted || s.isLimited);
    if (!ok) {
      importNotice.value = '沒有儲存空間權限，無法讀取資料夾內容';
    } else {
      importNotice.value = '未開啟「所有檔案存取」，.xml 彈幕檔可能讀不到';
    }
  }

  Future<void> pickFolder() async {
    final String? selectedDirectory = await FilePicker.getDirectoryPath();
    if (selectedDirectory == null) return;
    debugPrint('pickFolder -> $selectedDirectory');

    await _ensureAndroidStorageAccess();

    addFiles(
      [XFile(selectedDirectory)],
      folderName: _lastSegmentName(selectedDirectory),
    );
  }

  Future<void> pickFiles() async {
    final pickedFiles = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        'mp4',
        'mkv',
        'avi',
        'mov',
        'flv',
        'webm',
        'mp3',
        'flac',
        'wav',
        'm4a',
        'aac',
        'ogg',
        'opus',
        'xml',
      ],
    );
    if (pickedFiles.isNotEmpty) {
      addFiles(pickedFiles.map((f) => f.xFile).toList());
    }
  }

  void _save() {
    StorageService.saveFolderLibrary(
      foldersData: folders.map((f) => f.toJson()).toList(),
      currentVideoPath: currentVideo?.videoFile.path,
      loopMode: loopMode.name,
      isShuffle: isShuffle,
    );
  }

  Future<void> _restoreSavedLibrary() async {
    await _loadSettings();
    await _loadProgressCache();
    final result = await StorageService.loadFolderLibrary();
    final rawFolders = result['folders'] as List;
    final savedVideoPath = result['currentVideoPath'] as String?;
    final savedLoopMode = result['loopMode'] as String?;
    isShuffle = result['isShuffle'] as bool;

    if (savedLoopMode != null) {
      try {
        loopMode = LoopMode.values.byName(savedLoopMode);
      } catch (_) {}
    }

    if (rawFolders.isEmpty) {
      notifyListeners();
      return;
    }

    VideoItem? targetVideo;
    VideoFolder? targetFolder;

    for (var rawF in rawFolders) {
      final name = rawF['name'] as String;
      final isExpanded = rawF['isExpanded'] as bool? ?? true;
      final rawVideos = rawF['videos'] as List;

      final List<VideoItem> vids = [];
      for (var rawV in rawVideos) {
        final videoPath = rawV['videoPath'] as String;
        final xmlPath = rawV['xmlPath'] as String?;
        final vName = rawV['name'] as String;

        final exists = kIsWeb || File(videoPath).existsSync();
        final vid = XFile(videoPath);
        XFile? xml;
        if (exists && !kIsWeb && xmlPath != null && File(xmlPath).existsSync()) {
          xml = XFile(xmlPath);
        }

        // 💥 遺失的檔案也保留在清單中 (標示遺失)，檔案回來後即自動恢復
        final item = VideoItem(
          videoFile: vid,
          xmlFile: xml,
          name: vName,
          isMissing: !exists,
        );
        vids.add(item);

        if (savedVideoPath != null && videoPath == savedVideoPath) {
          targetVideo = item;
        }
      }

      if (vids.isNotEmpty) {
        final folder = VideoFolder(
          name: name,
          videos: vids,
          isExpanded: isExpanded,
        );
        folders.add(folder);
        if (targetVideo != null &&
            targetFolder == null &&
            folder.videos.contains(targetVideo)) {
          targetFolder = folder;
        }
      }
    }

    if (folders.isNotEmpty) {
      // 上次播放的影片若已遺失，改選第一部還存在的影片
      if (targetVideo == null || targetVideo.isMissing) {
        targetFolder = null;
        targetVideo = null;
        for (final f in folders) {
          final v = _scan(f.videos, 0, 1);
          if (v != null) {
            targetFolder = f;
            targetVideo = v;
            break;
          }
        }
      }
      if (targetFolder != null && targetVideo != null) {
        await playVideo(
          targetFolder,
          targetVideo,
          autoPlay: autoPlayOnStart,
        );
      }
    }

    notifyListeners();
  }

  void _saveCurrentProgress() {
    if (currentVideo == null) return;
    final curSec = player.state.position.inMilliseconds / 1000.0;
    final durSec = player.state.duration.inMilliseconds / 1000.0;
    if (durSec <= 0 || curSec <= 0) return;

    // 如果已經看到 95% 以上，標記為已看完！
    if (curSec / durSec > 0.95) {
      currentVideo!.isFinished = true;
    }

    _recordProgress(
      currentVideo!.videoFile.path, // 用唯一路徑存檔
      curSec,
      durSec,
    );
  }

  // 視窗控制
  void _initWindowSync() async {
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      windowManager.addListener(this);
      isFullScreen = await windowManager.isMaximized();
      notifyListeners();
    }
  }

  @override
  void onWindowMaximize() {
    isFullScreen = true;
    notifyListeners();
  }

  @override
  void onWindowUnmaximize() {
    isFullScreen = false;
    notifyListeners();
  }

  bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// 📱 手機手動旋轉時同步全螢幕狀態（只改狀態與系統列，不鎖定方向，
  /// 所以使用者可以自由左右轉或轉回直式）
  Future<void> syncMobileFullScreen(bool isLandscape) async {
    if (!_isMobile) return;
    if (isLandscape && !isFullScreen) {
      isFullScreen = true;
      notifyListeners();
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else if (!isLandscape && isFullScreen) {
      isFullScreen = false;
      notifyListeners();
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
  }

  Future<void> toggleFullScreen() async {
    // 📱 手機：全螢幕 = 橫向 + 沉浸式（隱藏狀態列/導覽列）
    if (_isMobile) {
      if (!isFullScreen) {
        isFullScreen = true;
        notifyListeners();
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      } else {
        isFullScreen = false;
        notifyListeners();
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
        ]);
        // 回到直式後，解除鎖定，恢復自動旋轉
        await Future.delayed(const Duration(milliseconds: 500));
        await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      }
      return;
    }
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      final isMax = await windowManager.isMaximized();
      if (!isMax) {
        await windowManager.maximize();
      } else {
        await windowManager.unmaximize();
      }
    }
  }

  @override
  void dispose() {
    if (_isMobile && isFullScreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux)) {
      windowManager.removeListener(this);
    }
    thumbnails.dispose();
    importNotice.dispose();
    progressRevision.dispose();
    player.dispose();
    super.dispose();
  }
}