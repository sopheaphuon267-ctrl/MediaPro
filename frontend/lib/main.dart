import 'dart:io';
import 'dart:convert';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';
import 'package:just_audio/just_audio.dart';

import 'clipboard_link_watcher.dart';

void main() => runApp(const MediaProApp());

class MediaDatabase {
  MediaDatabase._();

  static Database? _database;

  static Future<Database> get database async {
    if (_database != null) return _database!;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await getApplicationDocumentsDirectory();
    final dbDir = Directory(p.join(dir.path, 'MediaPro'));
    if (!await dbDir.exists()) await dbDir.create(recursive: true);
    _database = await databaseFactory.openDatabase(
      p.join(dbDir.path, 'mediapro.db'),
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE media (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              path TEXT NOT NULL UNIQUE,
              video INTEGER NOT NULL,
              duration TEXT,
              size TEXT,
              format TEXT,
              quality TEXT,
              frame_rate TEXT,
              source TEXT,
              playlist_name TEXT,
              thumbnail TEXT,
              status TEXT,
              progress REAL,
              favorite INTEGER NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL
            )
          ''');
          await db.execute(
            'CREATE UNIQUE INDEX IF NOT EXISTS idx_media_path ON media(path)',
          );
          await db.execute('''
            CREATE TABLE download_queue (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              url TEXT NOT NULL,
              status TEXT NOT NULL,
              progress REAL NOT NULL DEFAULT 0,
              created_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE settings (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            )
          ''');
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            for (final column in const [
              'thumbnail TEXT',
              'status TEXT',
              'progress REAL',
            ]) {
              await db.execute('ALTER TABLE media ADD COLUMN $column');
            }
          }
          if (oldVersion < 3) {
            try {
              await db.execute(
                'ALTER TABLE media ADD COLUMN playlist_name TEXT',
              );
            } catch (_) {}
            await db.execute('''
              DELETE FROM media
              WHERE id NOT IN (
                SELECT MAX(id) FROM media GROUP BY path
              )
            ''');
            await db.execute(
              'CREATE UNIQUE INDEX IF NOT EXISTS idx_media_path ON media(path)',
            );
          }
        },
      ),
    );
    return _database!;
  }

  static Future<void> saveMedia(MediaFile file, {bool favorite = false}) async {
    final db = await database;
    await db.insert(
      'media',
      {
        'name': file.name,
        'path': file.path,
        'video': file.video ? 1 : 0,
        'duration': file.duration,
        'size': file.size,
        'format': file.format,
        'quality': file.quality,
        'frame_rate': file.frameRate,
        'source': file.source,
        'playlist_name': file.playlistName,
        'thumbnail': file.thumbnail,
        'status': file.status,
        'progress': file.progress,
        'favorite': favorite ? 1 : 0,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<List<MediaFile>> loadMedia() async {
    final db = await database;
    final rows = await db.query('media', orderBy: 'created_at DESC');
    return rows
        .map((row) => MediaFile(
              row['name'] as String,
              row['path'] as String,
              row['video'] == 1,
              duration: row['duration'] as String?,
              size: row['size'] as String?,
              format: row['format'] as String?,
              quality: row['quality'] as String?,
              frameRate: row['frame_rate'] as String?,
              source: row['source'] as String?,
              playlistName: row['playlist_name'] as String?,
              thumbnail: row['thumbnail'] as String?,
              status: row['status'] as String?,
              progress: (row['progress'] as num?)?.toDouble(),
            ))
        .toList();
  }

  static Future<void> deleteMedia(String path) async {
    final db = await database;
    await db.delete('media', where: 'path = ?', whereArgs: [path]);
  }

  static Future<void> updateFavorite(String path, bool favorite) async {
    final db = await database;
    await db.update(
      'media',
      {'favorite': favorite ? 1 : 0},
      where: 'path = ?',
      whereArgs: [path],
    );
  }

  static Future<Set<String>> loadFavorites() async {
    final db = await database;
    final rows = await db.query(
      'media',
      columns: ['path'],
      where: 'favorite = ?',
      whereArgs: [1],
    );
    return rows.map((row) => row['path'] as String).toSet();
  }
}

class AppPalette {
  const AppPalette({
    required this.mainBackground,
    required this.secondaryBackground,
    required this.toolbarBackground,
    required this.primaryButton,
    required this.accent,
    required this.text,
    required this.secondaryText,
    required this.border,
    required this.hover,
    required this.progress,
  });

  final Color mainBackground;
  final Color secondaryBackground;
  final Color toolbarBackground;
  final Color primaryButton;
  final Color accent;
  final Color text;
  final Color secondaryText;
  final Color border;
  final Color hover;
  final Color progress;

  static const dark = AppPalette(
    mainBackground: Color(0xff242424),
    secondaryBackground: Color(0xff202020),
    toolbarBackground: Color(0xff202020),
    primaryButton: Color(0xff65b52e),
    accent: Color(0xff65b52e),
    text: Color(0xfff1f1f1),
    secondaryText: Color(0xff9a9a9a),
    border: Color(0xff3a3a3a),
    hover: Color(0xff303030),
    progress: Color(0xff65b52e),
  );

  static const light = AppPalette(
    mainBackground: Color(0xfff4f4f4),
    secondaryBackground: Color(0xffffffff),
    toolbarBackground: Color(0xffeeeeee),
    primaryButton: Color(0xff65b52e),
    accent: Color(0xff65b52e),
    text: Color(0xff202020),
    secondaryText: Color(0xff707070),
    border: Color(0xffd5d5d5),
    hover: Color(0xffe8e8e8),
    progress: Color(0xff65b52e),
  );
}

class MediaProApp extends StatefulWidget {
  const MediaProApp({super.key});

  @override
  State<MediaProApp> createState() => _MediaProAppState();
}

class _MediaProAppState extends State<MediaProApp> {
  ThemeMode mode = ThemeMode.dark;
  Color accent = AppPalette.dark.accent;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final dark = prefs.getBool('dark_mode');
    final accentValue = prefs.getInt('accent_color');
    if (!mounted) return;
    setState(() {
      if (dark != null) mode = dark ? ThemeMode.dark : ThemeMode.light;
      if (accentValue != null) accent = Color(accentValue);
    });
  }

  Future<void> _setThemeMode(ThemeMode value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dark_mode', value == ThemeMode.dark);
    if (mounted) setState(() => mode = value);
  }

  Future<void> _setAccent(Color value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('accent_color', value.toARGB32());
    if (mounted) setState(() => accent = value);
  }

  @override
  Widget build(BuildContext context) {
    final base = mode == ThemeMode.dark ? AppPalette.dark : AppPalette.light;
    final palette = AppPalette(
      mainBackground: base.mainBackground,
      secondaryBackground: base.secondaryBackground,
      toolbarBackground: base.toolbarBackground,
      primaryButton: accent,
      accent: accent,
      text: base.text,
      secondaryText: base.secondaryText,
      border: base.border,
      hover: base.hover,
      progress: accent,
    );
    ThemeData theme(Brightness brightness) => ThemeData(
          useMaterial3: true,
          brightness: brightness,
          colorScheme: ColorScheme.fromSeed(
            seedColor: accent,
            brightness: brightness,
          ),
          scaffoldBackgroundColor: brightness == Brightness.dark
              ? palette.mainBackground
              : AppPalette.light.mainBackground,
          dividerColor: palette.border,
          hintColor: palette.secondaryText,
          textTheme: ThemeData(brightness: brightness).textTheme.apply(
                bodyColor: palette.text,
                displayColor: palette.text,
              ),
        );

    return MaterialApp(
      title: 'MediaPro',
      debugShowCheckedModeBanner: false,
      themeMode: mode,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: MediaProHome(
        accent: accent,
        isDark: mode == ThemeMode.dark,
        palette: palette,
        onTheme: () => _setThemeMode(
            mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark),
        onAccent: _setAccent,
      ),
    );
  }
}

class MediaFile {
  MediaFile(
    this.name,
    this.path,
    this.video, {
    this.duration,
    this.size,
    this.format,
    this.quality,
    this.frameRate,
    this.source,
    this.playlistName,
    this.status,
    this.progress,
    this.thumbnail,
  });

  final String name;
  final String path;
  final bool video;
  final String? duration;
  final String? size;
  final String? format;
  final String? quality;
  final String? frameRate;
  final String? source;
  final String? playlistName;
  final String? status;
  final double? progress;
  final String? thumbnail;
}

class LinkAnalysis {
  LinkAnalysis({
    required this.title,
    this.thumbnail,
    this.duration,
    this.source,
    this.availableQualities = const [],
    this.availableFormats = const [],
    this.estimatedSize,
    this.error,
  });

  final String title;
  final String? thumbnail;
  final String? duration;
  final String? source;
  final List<String> availableQualities;
  final List<String> availableFormats;
  final String? estimatedSize;
  final String? error;
}

class MediaProHome extends StatefulWidget {
  const MediaProHome({
    super.key,
    required this.accent,
    required this.isDark,
    required this.palette,
    required this.onTheme,
    required this.onAccent,
  });

  final Color accent;
  final bool isDark;
  final AppPalette palette;
  final VoidCallback onTheme;
  final ValueChanged<Color> onAccent;

  @override
  State<MediaProHome> createState() => _MediaProHomeState();
}

class _MediaProHomeState extends State<MediaProHome>
    with WidgetsBindingObserver {
  final link = TextEditingController();
  final clipboardWatcher = ClipboardLinkWatcher();
  final downloadQueue = <String>[];
  final dio = Dio();
  final files = <MediaFile>[];
  final history = <String>[];
  final favorites = <String>{};
  final categories = const [
    'All',
    'Video',
    'Audio',
    'Playlists',
    'Channels',
    'Subscriptions',
    'Processed',
  ];

  int selected = 0;
  String downloadType = 'Video';
  String quality = 'Best Available';
  String format = 'MP4';
  String saveFolder = 'Videos';
  String status = 'Ready';
  bool busy = false;
  double progress = 0;
  String downloadSpeed = '';
  String downloadEta = '';
  DateTime? directDownloadStart;
  int directDownloadedBytes = 0;
  CancelToken? cancelToken;
  Process? activeProcess;
  Timer? downloadWatchdog;
  String searchQuery = '';
  bool sortNewestFirst = true;
  final selectedPaths = <String>{};
  String? activeMediaPath;
  String? pendingThumbnail;
  String? pendingDuration;
  bool forceSingleItem = false;
  int settingsSection = 0;
  String applicationLanguage = 'English';
  bool notificationsEnabled = true;
  bool resumePlayback = true;
  bool startWithSystem = false;
  bool minimizeToTray = true;
  int simultaneousDownloads = 1;
  bool speedLimitEnabled = false;
  int speedLimitMbps = 10;
  bool smartModeEnabled = false;
  bool completionNotifications = true;
  bool errorNotifications = true;
  String cookiesFile = '';
  bool refreshingCookies = false;
  bool subtitlesEnabled = false;
  String subtitleLanguage = 'English';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restoreLibrary();
    _restoreToolbarPreferences();
    _syncClipboardSilently();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncClipboardSilently();
    }
  }

  Future<void> _syncClipboardSilently() async {
    final newUrl = await clipboardWatcher.checkForNewUrl();
    if (newUrl != null && mounted && link.text.trim().isEmpty) {
      setState(() => link.text = newUrl);
    }
  }

  List<String> _extractUrls(String raw) {
    final parts = raw
        .split(RegExp(r'[\r\n\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final unique = <String>[];
    for (final item in parts) {
      final uri = Uri.tryParse(item);
      if (uri != null &&
          ['http', 'https'].contains(uri.scheme) &&
          uri.host.isNotEmpty &&
          !unique.contains(item)) {
        unique.add(item);
      }
    }
    return unique;
  }

  void _enqueueUrls(List<String> urls) {
    if (urls.isEmpty) return;
    setState(() {
      for (final url in urls) {
        if (!downloadQueue.contains(url)) {
          downloadQueue.add(url);
        }
      }
      link.clear();
    });
    _pumpDownloadQueue();
  }

  Future<void> _pumpDownloadQueue() async {
    if (busy || downloadQueue.isEmpty) return;
    final nextUrl = downloadQueue.removeAt(0);
    await _download(overrideUrl: nextUrl);
    if (mounted && downloadQueue.isNotEmpty) {
      _pumpDownloadQueue();
    }
  }

  String? _resolveCookiesPath() {
    final candidates = <String>[
      if (cookiesFile.trim().isNotEmpty) cookiesFile.trim(),
      '${Platform.environment['HOME'] ?? '/home/sopheaphuon'}/.config/mediapro/cookies.txt',
    ];
    for (final candidate in candidates) {
      final file = File(candidate);
      if (file.existsSync() && file.lengthSync() > 0) {
        return file.path;
      }
    }
    return null;
  }

  Future<void> _refreshCookiesFromBackend() async {
    if (refreshingCookies) return;
    setState(() => refreshingCookies = true);
    final client = HttpClient();
    try {
      final req = await client.postUrl(
        Uri.parse('http://localhost:3000/api/cookies/refresh'),
      );
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'browser': 'firefox'}));
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (!mounted) return;

      if (res.statusCode == 200) {
        Map<String, dynamic>? decoded;
        try {
          decoded = jsonDecode(body) as Map<String, dynamic>;
        } catch (_) {}
        final resolvedPath = (decoded?['cookiesPath'] as String?) ??
            '${Platform.environment['HOME'] ?? '/home/sopheaphuon'}/.config/mediapro/cookies.txt';
        setState(() => cookiesFile = resolvedPath);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('cookies_file', resolvedPath);
        _showToast('Cookies refreshed');
      } else {
        _showToast('Failed to refresh cookies (${res.statusCode})');
      }
    } catch (e) {
      _showToast('Refresh error: $e');
    } finally {
      client.close();
      if (mounted) setState(() => refreshingCookies = false);
    }
  }

  Future<void> _restoreToolbarPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      downloadType = prefs.getString('download_type') ?? 'Video';
      quality = prefs.getString('quality') ?? 'Best Available';
      format = prefs.getString('format') ?? 'MP4';
      saveFolder = prefs.getString('save_folder') ?? 'Videos';
      if (downloadType == 'Audio' && saveFolder == 'Videos') {
        saveFolder = 'Music';
      } else if (downloadType != 'Audio' && saveFolder == 'Music') {
        saveFolder = 'Videos';
      }
      applicationLanguage =
          prefs.getString('application_language') ?? 'English';
      notificationsEnabled = prefs.getBool('notifications_enabled') ?? true;
      resumePlayback = prefs.getBool('resume_playback') ?? true;
      startWithSystem = prefs.getBool('start_with_system') ?? false;
      minimizeToTray = prefs.getBool('minimize_to_tray') ?? true;
      simultaneousDownloads = prefs.getInt('simultaneous_downloads') ?? 1;
      speedLimitEnabled = prefs.getBool('speed_limit_enabled') ?? false;
      speedLimitMbps = prefs.getInt('speed_limit_mbps') ?? 10;
      smartModeEnabled = prefs.getBool('smart_mode_enabled') ?? false;
      completionNotifications =
          prefs.getBool('completion_notifications') ?? true;
      errorNotifications = prefs.getBool('error_notifications') ?? true;
      cookiesFile = prefs.getString('cookies_file') ??
          _resolveCookiesPath() ??
          '';
      subtitlesEnabled = prefs.getBool('subtitles_enabled') ?? false;
      subtitleLanguage = prefs.getString('subtitle_language') ?? 'English';
    });
  }

  Future<void> _saveToolbarPreference(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  Future<void> _restoreLibrary() async {
    final restored = await MediaDatabase.loadMedia();
    final restoredFavorites = await MediaDatabase.loadFavorites();
    if (!mounted) return;
    setState(() {
      files
        ..clear()
        ..addAll(restored);
      favorites
        ..clear()
        ..addAll(restoredFavorites);
    });
  }

  Future<Directory> _folder() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/MediaPro');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> _downloadFolder() async {
    if (p.isAbsolute(saveFolder)) {
      final dir = Directory(saveFolder);
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
    final base = await _folder();
    final name = saveFolder == 'Videos'
        ? 'Videos'
        : saveFolder == 'Music'
            ? 'Music'
            : saveFolder;
    final dir = Directory(p.join(base.path, name));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> _chooseSaveFolder() async {
    final result = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Choose download folder',
    );
    if (result == null || !mounted) return;
    setState(() => saveFolder = result);
    await _saveToolbarPreference('save_folder', result);
  }

  bool _isVideo(String name) {
    final n = name.toLowerCase();
    return ['.mp4', '.mov', '.mkv', '.webm', '.avi']
        .any((ext) => n.endsWith(ext));
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes >= 1073741824) {
      return '${(bytes / 1073741824).toStringAsFixed(1)} GB';
    }
    return '${(bytes / 1048576).toStringAsFixed(1)} MB';
  }

  String _formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '0 KB/s';
    if (bytesPerSecond >= 1048576) {
      return '${(bytesPerSecond / 1048576).toStringAsFixed(1)} MB/s';
    }
    return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
  }

  String _formatEta(double seconds) {
    if (!seconds.isFinite || seconds < 0) return '--';
    var value = seconds.round();
    final hours = value ~/ 3600;
    value %= 3600;
    final minutes = value ~/ 60;
    final secs = value % 60;
    if (hours > 0) {
      return '${hours}h ${minutes}m';
    }
    if (minutes > 0) {
      return '${minutes}m ${secs}s';
    }
    return '${secs}s';
  }

  Future<File?> _downloadBestCoverImage(String thumbnailUrl) async {
    final tempDir = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final candidates = <String>[
      thumbnailUrl,
      if (thumbnailUrl.contains('ytimg.com')) ...[
        thumbnailUrl.replaceAll(
          RegExp(r'/[^/]+\.(jpg|webp)(\?.*)?$'),
          '/maxresdefault.jpg',
        ),
        thumbnailUrl.replaceAll(
          RegExp(r'/[^/]+\.(jpg|webp)(\?.*)?$'),
          '/sddefault.jpg',
        ),
        thumbnailUrl.replaceAll(
          RegExp(r'/[^/]+\.(jpg|webp)(\?.*)?$'),
          '/hqdefault.jpg',
        ),
      ],
    ];

    for (var i = 0; i < candidates.length; i++) {
      final url = candidates[i];
      final out = File(p.join(tempDir.path, 'mediapro_cover_${stamp}_$i.img'));
      try {
        await dio.download(
          url,
          out.path,
          options: Options(
            receiveTimeout: const Duration(seconds: 25),
            followRedirects: true,
          ),
        );
        if (await out.exists() && await out.length() > 1024) {
          return out;
        }
      } catch (_) {
        try {
          if (await out.exists()) await out.delete();
        } catch (_) {}
      }
    }
    return null;
  }

  Future<File?> _normalizeSquareJpeg(File sourceImage) async {
    const ffmpeg = '/usr/bin/ffmpeg';
    if (!await File(ffmpeg).exists()) return null;

    final tempDir = await getTemporaryDirectory();
    final out = File(
      p.join(
        tempDir.path,
        'mediapro_cover_1200_${DateTime.now().microsecondsSinceEpoch}.jpg',
      ),
    );

    final res = await Process.run(ffmpeg, [
      '-y',
      '-i',
      sourceImage.path,
      '-vf',
      'scale=1200:1200:force_original_aspect_ratio=increase:flags=lanczos,'
          'crop=1200:1200,'
          'unsharp=3:3:0.4:3:3:0.0',
      '-frames:v',
      '1',
      '-q:v',
      '2',
      '-pix_fmt',
      'yuvj420p',
      out.path,
    ]);

    if (res.exitCode != 0 || !await out.exists() || await out.length() == 0) {
      return null;
    }
    return out;
  }

  Future<String?> _embedCoverArt(
    String mediaPath,
    String? thumbnailUrl, {
    File? localSidecarImage,
  }) async {
    final mediaFile = File(mediaPath);
    if (!await mediaFile.exists()) return null;

    final ext = p.extension(mediaPath).replaceFirst('.', '').toLowerCase();
    const supported = {'mp3', 'flac', 'm4a'};
    if (!supported.contains(ext)) return null;

    const ffmpeg = '/usr/bin/ffmpeg';
    if (!await File(ffmpeg).exists()) return null;

    File? rawCover = localSidecarImage;
    bool downloadedRaw = false;

    if (rawCover == null || !await rawCover.exists()) {
      if (thumbnailUrl == null || thumbnailUrl.isEmpty) return null;
      rawCover = await _downloadBestCoverImage(thumbnailUrl);
      downloadedRaw = rawCover != null;
    }
    if (rawCover == null) return null;

    File? squareJpg;
    File? tempOut;

    try {
      squareJpg = await _normalizeSquareJpeg(rawCover);
      if (squareJpg == null) return null;

      tempOut = File('$mediaPath.cover-tmp.$ext');

      final List<String> args;
      switch (ext) {
        case 'mp3':
          args = [
            '-y',
            '-i',
            mediaPath,
            '-i',
            squareJpg.path,
            '-map',
            '0:a',
            '-map',
            '1:v',
            '-c:a',
            'copy',
            '-c:v',
            'mjpeg',
            '-id3v2_version',
            '3',
            '-metadata:s:v',
            'title=Album cover',
            '-metadata:s:v',
            'comment=Cover (front)',
            '-disposition:v',
            'attached_pic',
            tempOut.path,
          ];
          break;
        case 'flac':
          args = [
            '-y',
            '-i',
            mediaPath,
            '-i',
            squareJpg.path,
            '-map',
            '0:a',
            '-map',
            '1:v',
            '-c:a',
            'copy',
            '-c:v',
            'mjpeg',
            '-disposition:v',
            'attached_pic',
            tempOut.path,
          ];
          break;
        case 'm4a':
        default:
          args = [
            '-y',
            '-i',
            mediaPath,
            '-i',
            squareJpg.path,
            '-map',
            '0:a',
            '-map',
            '1:v',
            '-c:a',
            'copy',
            '-c:v',
            'mjpeg',
            '-disposition:v',
            'attached_pic',
            '-movflags',
            '+faststart',
            tempOut.path,
          ];
          break;
      }

      final embed = await Process.run(ffmpeg, args);
      if (embed.exitCode != 0 ||
          !await tempOut.exists() ||
          await tempOut.length() == 0) {
        return null;
      }

      final appDir = await _folder();
      final cacheDir = Directory(p.join(appDir.path, 'Covers'));
      if (!await cacheDir.exists()) await cacheDir.create(recursive: true);
      final cachedCover = File(
        p.join(cacheDir.path, '${p.basenameWithoutExtension(mediaPath)}.jpg'),
      );
      await squareJpg.copy(cachedCover.path);

      await mediaFile.delete();
      await tempOut.rename(mediaPath);
      return cachedCover.path;
    } catch (_) {
      return null;
    } finally {
      if (downloadedRaw && await rawCover.exists()) {
        try {
          await rawCover.delete();
        } catch (_) {}
      }
      if (squareJpg != null && await squareJpg.exists()) {
        try {
          await squareJpg.delete();
        } catch (_) {}
      }
      if (tempOut != null && await tempOut.exists()) {
        try {
          await tempOut.delete();
        } catch (_) {}
      }
    }
  }

  Future<String?> _extractThumbnail(MediaFile media) async {
    if (!media.video) return null;
    final source = File(media.path);
    if (!await source.exists()) return null;
    if (!await File('/usr/bin/ffmpeg').exists()) return null;
    final dir = await _folder();
    final thumbDir = Directory(p.join(dir.path, 'Thumbnails'));
    if (!await thumbDir.exists()) await thumbDir.create(recursive: true);
    final thumbPath = p.join(
      thumbDir.path,
      '${DateTime.now().millisecondsSinceEpoch}_${p.basenameWithoutExtension(media.path)}.jpg',
    );
    final result = await Process.run(
      '/usr/bin/ffmpeg',
      [
        '-y',
        '-i',
        media.path,
        '-ss',
        '00:00:01',
        '-frames:v',
        '1',
        thumbPath,
      ],
    );
    if (result.exitCode != 0 || !await File(thumbPath).exists()) return null;
    return thumbPath;
  }

  void _updateActiveMedia({
    double? progress,
    String? status,
    String? size,
    String? thumbnail,
  }) {
    final path = activeMediaPath;
    if (path == null) return;
    final index = files.indexWhere((file) => file.path == path);
    if (index < 0) return;
    final old = files[index];
    setState(() {
      files[index] = MediaFile(
        old.name,
        old.path,
        old.video,
        duration: old.duration,
        size: size ?? old.size,
        format: old.format,
        quality: old.quality,
        frameRate: old.frameRate,
        source: old.source,
        playlistName: old.playlistName,
        thumbnail: thumbnail ?? old.thumbnail,
        status: status ?? old.status,
        progress: progress ?? old.progress,
      );
    });
  }

  Future<void> _download({String? overrideUrl}) async {
    final rawInput = overrideUrl ?? link.text.trim();
    if (overrideUrl == null) {
      final batchUrls = _extractUrls(rawInput);
      if (batchUrls.length > 1) {
        _enqueueUrls(batchUrls);
        return;
      }
    }
    final value = rawInput.trim();
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      setState(() => status = 'Enter a valid direct HTTP/HTTPS media URL.');
      return;
    }

    setState(() {
      busy = true;
      progress = 0;
      status = 'Connecting…';
      downloadSpeed = '';
      downloadEta = '';
    });
    cancelToken = CancelToken();

    if (!_canDownloadDirectly(value)) {
      await _downloadWithYtDlp(value);
      return;
    }

    try {
      final dir = await _downloadFolder();
      var name =
          uri.pathSegments.isEmpty ? 'media_file' : uri.pathSegments.last;
      if (name.isEmpty) name = 'media_file';
      name = name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final path = '${dir.path}/${DateTime.now().millisecondsSinceEpoch}_$name';
      directDownloadStart = DateTime.now();
      directDownloadedBytes = 0;
      activeMediaPath = path;
      setState(() {
        files.insert(
          0,
          MediaFile(
            name,
            path,
            _isVideo(name),
            format: name.split('.').last.toUpperCase(),
            quality: quality,
            source: 'Direct link',
            status: 'Downloading',
            progress: 0,
          ),
        );
      });

      await dio.download(
        value,
        path,
        cancelToken: cancelToken,
        options: Options(receiveTimeout: const Duration(minutes: 30)),
        onReceiveProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            if (total > 0) {
              progress = received / total;
              directDownloadedBytes = received;
              final elapsed = DateTime.now()
                  .difference(directDownloadStart ?? DateTime.now())
                  .inMilliseconds;
              final bytesPerSecond =
                  elapsed > 0 ? (received * 1000 / elapsed) : 0.0;
              final remaining = (total - received) /
                  (bytesPerSecond > 0 ? bytesPerSecond : 1);
              downloadSpeed = _formatSpeed(bytesPerSecond);
              downloadEta = _formatEta(remaining);
              status =
                  '${(progress * 100).toStringAsFixed(0)}% - $downloadSpeed - ETA $downloadEta';
              _updateActiveMedia(
                progress: progress,
                status: 'Downloading',
                size: _formatBytes(total),
              );
            } else {
              status =
                  'Downloaded ${(received / 1048576).toStringAsFixed(1)} MB';
            }
          });
        },
      );

      if (!mounted) return;
      final downloadedFile = File(path);
      final bytes =
          downloadedFile.existsSync() ? downloadedFile.lengthSync() : 0;
      final index = files.indexWhere((file) => file.path == path);
      if (index >= 0) {
        final old = files[index];
        setState(() {
          files[index] = MediaFile(
            old.name,
            old.path,
            old.video,
            size: _formatBytes(bytes),
            format: old.format,
            quality: old.quality,
            source: old.source,
            playlistName: old.playlistName,
            status: 'Completed',
            progress: 1,
          );
          history.insert(0, 'Downloaded $name');
          status = 'Download completed';
        });
      }
      final downloadedMedia = files.firstWhere((file) => file.path == path);
      final thumbnail = await _extractThumbnail(downloadedMedia);
      if (thumbnail != null) {
        final idx = files.indexWhere((file) => file.path == path);
        if (idx >= 0) {
          final old = files[idx];
          setState(() {
            files[idx] = MediaFile(
              old.name,
              old.path,
              old.video,
              duration: old.duration,
              size: old.size,
              format: old.format,
              quality: old.quality,
              frameRate: old.frameRate,
              source: old.source,
              playlistName: old.playlistName,
              thumbnail: thumbnail,
              status: old.status,
              progress: old.progress,
            );
          });
        }
      }
      await MediaDatabase.saveMedia(
        files.firstWhere((file) => file.path == path),
        favorite: favorites.contains(path),
      );
    } on DioException catch (e) {
      if (mounted) {
        setState(() => status = e.type == DioExceptionType.cancel
            ? 'Download cancelled'
            : 'Download failed: ${e.message}');
      }
    } catch (e) {
      if (mounted) setState(() => status = 'Download failed: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }


  Future<void> _downloadWithYtDlp(String value) async {
    const tool = '/home/sopheaphuon/.local/mediapro-tools/bin/yt-dlp';
    if (!await File(tool).exists()) {
      if (mounted) {
        setState(() {
          status = 'Media downloader tool is missing.';
          busy = false;
        });
      }
      return;
    }

    try {
      final isAudio = downloadType == 'Audio';
      final isPlaylistMode = !forceSingleItem &&
          (downloadType == 'Playlists' ||
              downloadType == 'Channels' ||
              downloadType == 'Subscriptions');

      if (isAudio &&
          (format == 'MP3' || format == 'Original') &&
          !await File('/usr/bin/ffmpeg').exists()) {
        if (mounted) {
          setState(() {
            busy = false;
            status = 'MP3 conversion failed: ffmpeg is missing.';
          });
        }
        return;
      }

      final dir = await _downloadFolder();
      final effectiveCookiesPath = _resolveCookiesPath();
      activeMediaPath =
          p.join(dir.path, 'pending-${DateTime.now().millisecondsSinceEpoch}');
      setState(() {
        files.insert(
          0,
          MediaFile(
            isPlaylistMode ? 'Preparing playlist...' : 'Preparing media...',
            activeMediaPath!,
            !isAudio,
            quality: quality,
            source: Uri.tryParse(value)?.host,
            status: 'Preparing',
            progress: 0,
            thumbnail: pendingThumbnail,
            duration: pendingDuration,
          ),
        );
      });

      final outputTemplate = isPlaylistMode
          ? p.join(
              dir.path,
              '%(playlist_title,channel,uploader)s',
              '%(playlist_index|)s%(playlist_index& - |)s%(title)s.%(ext)s',
            )
          : p.join(dir.path, '%(title)s.%(ext)s');

      final args = <String>[
        if (!isPlaylistMode) '--no-playlist',
        if (isPlaylistMode) '--yes-playlist',
        '--newline',
        '--ignore-errors',
        '--progress',
        '--progress-template',
        'download:%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s|%(info.playlist_index|)s/%(info.n_entries|)s',
        '--print',
        'after_move:filepath',
        '--js-runtimes',
        'node:/home/sopheaphuon/.nvm/versions/node/v26.15.0/bin/node',
        '--remote-components',
        'ejs:github',
        '--socket-timeout',
        '30',
        '--retries',
        '3',
        '--fragment-retries',
        '5',
        '--ffmpeg-location',
        '/usr/bin/ffmpeg',
        '--add-metadata',
        if (speedLimitEnabled) '--limit-rate',
        if (speedLimitEnabled)
          '${(speedLimitMbps * 125000).clamp(125000, 125000000)}B',
        if (effectiveCookiesPath != null) ...[
          '--cookies',
          effectiveCookiesPath,
        ],
        if (subtitlesEnabled) ...[
          '--write-subs',
          '--write-auto-subs',
          '--sub-langs',
          subtitleLanguage.toLowerCase(),
        ],
        if (!isAudio) ...[
          '--embed-thumbnail',
          '--convert-thumbnails',
          'jpg',
          '--concurrent-fragments',
          '4',
        ],
        '-o',
        outputTemplate,
      ];

      if (isAudio) {
        final bitrate = switch (quality) {
          '320 kbps' => '320K',
          '256 kbps' => '256K',
          '192 kbps' => '192K',
          '128 kbps' => '128K',
          '96 kbps' => '96K',
          '64 kbps' => '64K',
          _ => '0',
        };
        final audioFormat = format == 'Original' ? 'mp3' : format.toLowerCase();
        args.addAll([
          '--write-thumbnail',
          '--convert-thumbnails',
          'jpg',
          '-f',
          'bestaudio/best',
          '-x',
          '--audio-format',
          audioFormat,
          '--audio-quality',
          bitrate,
        ]);
      } else {
        if (format != 'Original') {
          args.addAll([
            '--merge-output-format',
            format.toLowerCase(),
          ]);
        }
        final heightMatch = RegExp(r'(\d+)p').firstMatch(quality)?.group(1);
        final height = switch (quality) {
          '2K' => '1440',
          '4K' => '2160',
          '8K' => '4320',
          'UHD 8K' => '4320',
          _ => heightMatch,
        };
        args.addAll([
          '--format-sort',
          'res,fps,hdr,br',
          '-f',
          height == null
              ? 'bv*+ba/best'
              : 'bv*[height<=$height]+ba/b[height<=$height]/b',
        ]);
      }
      args.add(value);

      setState(() => status = 'Preparing media information…');
      final downloadStartedAt =
          DateTime.now().subtract(const Duration(seconds: 1));
      final process = await Process.start(
        tool,
        args,
        workingDirectory: dir.path,
        mode: ProcessStartMode.normal,
      );
      activeProcess = process;
      downloadWatchdog?.cancel();
      void armDownloadWatchdog() {
        downloadWatchdog?.cancel();
        downloadWatchdog = Timer(const Duration(minutes: 30), () {
          if (!mounted) return;
          activeProcess?.kill(ProcessSignal.sigterm);
          activeProcess = null;
          setState(() {
            busy = false;
            status =
                'Download stopped after 30 minutes without progress. Check the source or connection.';
            if (activeMediaPath != null) {
              files.removeWhere((file) => file.path == activeMediaPath);
            }
          });
        });
      }

      armDownloadWatchdog();

      final downloadedPaths = <String>[];
      int? playlistIndex;
      int? playlistTotal;
      final errorLines = StringBuffer();

      void processOutput(String text) {
        if (!mounted) return;
        armDownloadWatchdog();

        for (final line in const LineSplitter().convert(text)) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) continue;

          final candidateFile = File(trimmed);
          if (p.isAbsolute(trimmed) && candidateFile.existsSync()) {
            final ext = p.extension(trimmed).toLowerCase();
            if (!const {'.jpg', '.jpeg', '.webp', '.part', '.ytdl'}
                    .contains(ext) &&
                !downloadedPaths.contains(trimmed)) {
              downloadedPaths.add(trimmed);
            }
            continue;
          }

          if (trimmed.contains('download:')) {
            final match = RegExp(
              r'download:\s*([0-9.]+)%\|([^|]*)\|([^|\r\n]*)(?:\|([^|\r\n]*))?',
            ).firstMatch(trimmed);
            if (match != null) {
              final next = double.tryParse(match.group(1) ?? '0') ?? 0;
              downloadSpeed =
                  (match.group(2) ?? '').trim().replaceAll('MiB/s', 'MB/s');
              downloadEta = (match.group(3) ?? '').trim();
              final slot = (match.group(4) ?? '').trim();
              if (slot.contains('/')) {
                final parts = slot.split('/');
                playlistIndex = int.tryParse(parts.first);
                playlistTotal = int.tryParse(parts.last);
              }
              final slotLabel = (playlistIndex != null &&
                      playlistTotal != null &&
                      playlistTotal! > 0)
                  ? ' [$playlistIndex/$playlistTotal]'
                  : '';
              setState(() {
                progress = (next / 100).clamp(0.0, 1.0);
                status = 'Downloading$slotLabel ${next.toStringAsFixed(0)}%'
                    '${downloadSpeed.isEmpty ? '' : ' - $downloadSpeed'}'
                    '${downloadEta.isEmpty ? '' : ' - ETA $downloadEta'}';
              });
              _updateActiveMedia(
                progress: progress,
                status: 'Downloading',
              );
              continue;
            }
          }

          final progressMatches =
              RegExp(r'(\d+(?:\.\d+)?)%').allMatches(trimmed).toList();
          if (progressMatches.isNotEmpty) {
            final progressMatch = progressMatches.last;
            final next = double.tryParse(progressMatch.group(1) ?? '0') ?? 0;
            final speedMatches =
                RegExp(r'at\s+([^\s]+(?:/[s])?)').allMatches(trimmed).toList();
            final etaMatches =
                RegExp(r'ETA\s+([^\s]+)').allMatches(trimmed).toList();
            final speedMatch = speedMatches.isEmpty ? null : speedMatches.last;
            final etaMatch = etaMatches.isEmpty ? null : etaMatches.last;
            downloadSpeed =
                speedMatch?.group(1)?.replaceAll('MiB/s', 'MB/s') ?? '';
            downloadEta = etaMatch?.group(1) ?? '';
            setState(() {
              progress = (next / 100).clamp(0.0, 1.0);
              status = 'Downloading ${next.toStringAsFixed(0)}%'
                  '${downloadSpeed.isEmpty ? '' : ' - $downloadSpeed'}'
                  '${downloadEta.isEmpty ? '' : ' - ETA $downloadEta'}';
            });
            _updateActiveMedia(
              progress: progress,
              status: 'Downloading',
            );
          } else if (trimmed.contains('[ExtractAudio]') ||
              trimmed.contains('Deleting original file')) {
            setState(() {
              progress = 1;
              status = 'Converting audio to $format…';
            });
            _updateActiveMedia(
              progress: progress,
              status: 'Converting',
            );
          } else if (trimmed.contains('Destination:') ||
              trimmed.contains('Merging formats')) {
            setState(() => status = trimmed);
          }
        }
      }

      process.stdout.transform(utf8.decoder).listen(processOutput);
      process.stderr.transform(utf8.decoder).listen((text) {
        errorLines.writeln(text);
        processOutput(text);
      });

      final exitCode = await process.exitCode;
      downloadWatchdog?.cancel();
      downloadWatchdog = null;
      activeProcess = null;
      if (!mounted) return;

      final candidates = await dir
          .list(recursive: isPlaylistMode)
          .where((entity) => entity is File)
          .cast<File>()
          .where((file) {
        final modified = file.statSync().modified;
        if (modified.isBefore(downloadStartedAt)) return false;
        final extension =
            p.extension(file.path).replaceFirst('.', '').toLowerCase();
        if (const {'jpg', 'jpeg', 'webp', 'part', 'ytdl', 'vtt', 'srt'}
            .contains(extension)) {
          return false;
        }
        if (!isAudio) return true;
        final selected = format == 'Original' ? 'mp3' : format.toLowerCase();
        return extension == selected ||
            const {'mp3', 'm4a', 'flac', 'aac', 'wav', 'opus'}
                .contains(extension);
      }).toList();

      candidates.sort((a, b) {
        if (isAudio) {
          final selected = format == 'Original' ? 'mp3' : format.toLowerCase();
          final aExt = p.extension(a.path).replaceFirst('.', '').toLowerCase();
          final bExt = p.extension(b.path).replaceFirst('.', '').toLowerCase();
          if (aExt == selected && bExt != selected) return -1;
          if (bExt == selected && aExt != selected) return 1;
        }
        return b.statSync().modified.compareTo(a.statSync().modified);
      });

      final foundFiles = <File>[
        for (final path in downloadedPaths)
          if (File(path).existsSync()) File(path),
      ];
      if (foundFiles.isEmpty) {
        foundFiles.addAll(candidates);
      }

      if (exitCode != 0 && foundFiles.isEmpty) {
        final error = errorLines.toString().trim();
        setState(() {
          busy = false;
          status = error.isEmpty
              ? 'Download failed.'
              : 'Download failed: ${error.split('\n').last}';
          if (activeMediaPath != null) {
            files.removeWhere((file) => file.path == activeMediaPath);
          }
        });
        return;
      }

      if (activeMediaPath != null) {
        setState(() {
          files.removeWhere((item) => item.path == activeMediaPath);
        });
      }

      if (foundFiles.isNotEmpty) {
        final savedItems = <MediaFile>[];
        for (final file in foundFiles) {
          final ext =
              p.extension(file.path).replaceFirst('.', '').toLowerCase();
          final fileIsAudio =
              const {'mp3', 'm4a', 'flac', 'aac', 'wav', 'opus'}
                      .contains(ext) &&
                  (isAudio ||
                      !const {'mp4', 'mkv', 'webm', 'mov', 'avi'}
                          .contains(ext));

          String? resolvedThumbnail = pendingThumbnail;
          if (fileIsAudio) {
            final parentDir = file.parent;
            final baseName = p.basenameWithoutExtension(file.path);
            File? sidecarImage;
            for (final entity in await parentDir.list().toList()) {
              if (entity is! File) continue;
              final sideExt =
                  p.extension(entity.path).replaceFirst('.', '').toLowerCase();
              if (const {'jpg', 'jpeg', 'webp'}.contains(sideExt) &&
                  p
                      .basenameWithoutExtension(entity.path)
                      .startsWith(baseName)) {
                sidecarImage = entity;
                break;
              }
            }
            resolvedThumbnail = await _embedCoverArt(
                  file.path,
                  pendingThumbnail,
                  localSidecarImage: sidecarImage,
                ) ??
                pendingThumbnail;
            for (final entity in await parentDir.list().toList()) {
              if (entity is! File) continue;
              final sideExt =
                  p.extension(entity.path).replaceFirst('.', '').toLowerCase();
              if (const {'jpg', 'jpeg', 'webp'}.contains(sideExt) &&
                  p
                      .basenameWithoutExtension(entity.path)
                      .startsWith(baseName)) {
                try {
                  await entity.delete();
                } catch (_) {}
              }
            }
          }

          final relativeParent = p.relative(file.parent.path, from: dir.path);
          final detectedPlaylist = isPlaylistMode &&
                  relativeParent != '.' &&
                  !relativeParent.startsWith('..')
              ? relativeParent.split(p.separator).first
              : null;

          final name = p.basename(file.path);
          var media = MediaFile(
            name,
            file.path,
            !fileIsAudio,
            size: _formatBytes(file.lengthSync()),
            format: ext.toUpperCase(),
            quality: quality,
            source: Uri.tryParse(value)?.host,
            playlistName: detectedPlaylist,
            status: 'Completed',
            progress: 1,
            thumbnail: resolvedThumbnail,
            duration: pendingDuration,
          );

          if (!fileIsAudio) {
            final thumb = await _extractThumbnail(media);
            if (thumb != null) {
              media = MediaFile(
                media.name,
                media.path,
                media.video,
                duration: media.duration,
                size: media.size,
                format: media.format,
                quality: media.quality,
                frameRate: media.frameRate,
                source: media.source,
                playlistName: media.playlistName,
                thumbnail: thumb,
                status: media.status,
                progress: media.progress,
              );
            }
          }

          savedItems.add(media);
          await MediaDatabase.saveMedia(
            media,
            favorite: favorites.contains(media.path),
          );
        }

        if (!mounted) return;
        setState(() {
          for (final item in savedItems) {
            files.removeWhere((existing) => existing.path == item.path);
          }
          files.insertAll(0, savedItems);
          history.insert(0, 'Downloaded ${savedItems.length} item(s) from $value');
          status = savedItems.length == 1
              ? 'Download completed'
              : 'Download completed (${savedItems.length} items)';
          busy = false;
        });
      } else {
        setState(() {
          status = 'Download completed but the output file was not found.';
          busy = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          status = 'Download failed: $e';
        });
      }
    }
  }

  bool _isDirectMediaUrl(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null) return false;
    final path = uri.path.toLowerCase();
    return RegExp(r'\.(mp4|m4v|mov|mkv|webm|avi|mp3|m4a|aac|wav|flac|opus)$')
        .hasMatch(path);
  }

  bool _canDownloadDirectly(String value) {
    if (!_isDirectMediaUrl(value)) return false;
    if (downloadType != 'Audio') return true;

    final uri = Uri.tryParse(value);
    if (uri == null) return false;
    final ext = p.extension(uri.path).replaceFirst('.', '').toLowerCase();
    final selected = format == 'Original' ? 'mp3' : format.toLowerCase();
    const audioExtensions = {
      'mp3',
      'm4a',
      'aac',
      'wav',
      'flac',
      'opus',
    };
    return audioExtensions.contains(ext) && ext == selected;
  }

  Future<void> _import() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.media,
      allowMultiple: true,
    );
    if (result == null) return;
    final dir = await _folder();

    for (final picked in result.files) {
      if (picked.path == null) continue;
      final source = File(picked.path!);
      final target =
          '${dir.path}/${DateTime.now().millisecondsSinceEpoch}_${picked.name}';
      final copied = await source.copy(target);
      if (!mounted) return;
      setState(() {
        final bytes = copied.lengthSync();
        files.insert(
          0,
          MediaFile(
            picked.name,
            copied.path,
            _isVideo(picked.name),
            size: _formatBytes(bytes),
            format: picked.extension?.toUpperCase() ??
                picked.name.split('.').last.toUpperCase(),
            quality: picked.name.toLowerCase().contains('1080')
                ? '1080p'
                : 'Offline',
            source: 'Imported',
          ),
        );
        history.insert(0, 'Imported ${picked.name}');
      });
      final imported = files.firstWhere((file) => file.path == copied.path);
      final thumbnail = await _extractThumbnail(imported);
      if (thumbnail != null) {
        final index = files.indexWhere((file) => file.path == copied.path);
        if (index >= 0) {
          final old = files[index];
          setState(() {
            files[index] = MediaFile(
              old.name,
              old.path,
              old.video,
              duration: old.duration,
              size: old.size,
              format: old.format,
              quality: old.quality,
              frameRate: old.frameRate,
              source: old.source,
              playlistName: old.playlistName,
              thumbnail: thumbnail,
              status: old.status,
              progress: old.progress,
            );
          });
        }
      }
      await MediaDatabase.saveMedia(
        files.firstWhere((file) => file.path == copied.path),
        favorite: favorites.contains(copied.path),
      );
    }
  }

  List<MediaFile> get visible {
    List<MediaFile> list;
    switch (categories[selected]) {
      case 'Video':
        list = files.where((f) => f.video).toList();
        break;
      case 'Audio':
        list = files.where((f) => !f.video).toList();
        break;
      case 'Playlists':
      case 'Channels':
      case 'Subscriptions':
        list = files
            .where((f) =>
                f.playlistName != null && f.playlistName!.trim().isNotEmpty)
            .toList();
        break;
      case 'Processed':
        list = files
            .where((f) => f.format != null || f.path.contains('.'))
            .toList();
        break;
      default:
        list = List<MediaFile>.from(files);
    }
    if (searchQuery.isNotEmpty) {
      list = list
          .where((file) =>
              file.name.toLowerCase().contains(searchQuery.toLowerCase()) ||
              (file.source ?? '')
                  .toLowerCase()
                  .contains(searchQuery.toLowerCase()) ||
              (file.playlistName ?? '')
                  .toLowerCase()
                  .contains(searchQuery.toLowerCase()))
          .toList();
    }
    if (!sortNewestFirst) {
      list = list.reversed.toList();
    }
    return list;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    downloadWatchdog?.cancel();
    activeProcess?.kill(ProcessSignal.sigterm);
    link.dispose();
    dio.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _menuBar(),
            _toolbar(),
            _categoryBar(),
            Expanded(child: _content()),
            _statusBar(),
          ],
        ),
      ),
    );
  }

  Widget _menuBar() => Container(
        height: 38,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Container(
              width: 22,
              height: 22,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: widget.accent,
                borderRadius: BorderRadius.circular(5),
              ),
              child: const Icon(Icons.play_arrow_rounded,
                  color: Colors.white, size: 16),
            ),
            for (final menu in const ['File', 'Edit', 'View', 'Tools', 'Help'])
              _desktopMenu(menu),
          ],
        ),
      );

  Widget _desktopMenu(String menu) {
    final entries = _menuEntries(menu);
    return PopupMenuButton<String>(
      tooltip: '',
      offset: const Offset(0, 34),
      position: PopupMenuPosition.under,
      onSelected: (value) => _handleMenuAction(value),
      itemBuilder: (context) => entries
          .map((entry) => PopupMenuItem<String>(
                value: entry.$1,
                enabled: entry.$1 != 'separator',
                height: entry.$1 == 'separator' ? 8 : 36,
                padding: EdgeInsets.zero,
                child: entry.$1 == 'separator'
                    ? const Divider(height: 1)
                    : Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            if (entry.$2 != null) ...[
                              Icon(entry.$2,
                                  size: 17, color: Theme.of(context).hintColor),
                              const SizedBox(width: 10),
                            ],
                            Expanded(child: Text(entry.$1)),
                          ],
                        ),
                      ),
              ))
          .toList(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Text(
          menu,
          style: TextStyle(
            fontSize: 13,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    );
  }

  List<(String, IconData?)> _menuEntries(String menu) {
    switch (menu) {
      case 'File':
        return const [
          ('Paste Link', Icons.link),
          ('Import Media', Icons.file_open_outlined),
          ('Open Download Folder', Icons.folder_open_outlined),
          ('Export Download List', Icons.upload_file_outlined),
          ('separator', null),
          ('Exit', Icons.logout),
        ];
      case 'Edit':
        return const [
          ('Select All', Icons.select_all),
          ('Copy', Icons.copy_all_outlined),
          ('Delete Selected', Icons.delete_outline),
          ('Preferences', Icons.tune),
        ];
      case 'View':
        return [
          for (final tab in categories) (tab, Icons.chevron_right),
          const ('separator', null),
          (
            widget.isDark ? 'Light Mode' : 'Dark Mode',
            Icons.brightness_6_outlined
          ),
        ];
      case 'Tools':
        return const [
          ('Download Manager', Icons.download_outlined),
          ('Video Player', Icons.play_circle_outline),
          ('Audio Player', Icons.music_note_outlined),
          ('Playlist Manager', Icons.playlist_play),
          ('Settings', Icons.settings_outlined),
        ];
      default:
        return const [
          ('Documentation', Icons.menu_book_outlined),
          ('Check for Updates', Icons.system_update_outlined),
          ('separator', null),
          ('About MediaPro', Icons.info_outline),
        ];
    }
  }

  Widget _toolbar() => Container(
        height: 68,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          color: widget.palette.toolbarBackground,
          border: Border.symmetric(
            horizontal: BorderSide(
                color: Theme.of(context).dividerColor.withValues(alpha: 0.35)),
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: widget.accent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(164, 42),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4)),
                ),
                onPressed: _pasteLink,
                icon: const Icon(Icons.link, size: 19),
                label: Text(
                  downloadQueue.isEmpty
                      ? 'Paste Link'
                      : 'Paste Link (+${downloadQueue.length})',
                ),
              ),
              const SizedBox(width: 16),
              Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: Color(0xfff1f1f1),
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  tooltip: 'Download / Queue',
                  onPressed: () {
                    final urls = _extractUrls(link.text);
                    if (urls.isNotEmpty) {
                      _enqueueUrls(urls);
                    } else if (!busy) {
                      _download();
                    }
                  },
                  icon: const Icon(Icons.download_rounded,
                      color: Color(0xff4e4e4e), size: 22),
                ),
              ),
              const SizedBox(width: 16),
              _drop(
                  'Mode',
                  downloadType,
                  ['Video', 'Audio', 'Playlists', 'Channels', 'Subscriptions'],
                  (v) => setState(() {
                        downloadType = v;
                        quality = 'Best Available';
                        format = v == 'Audio' ? 'MP3' : 'MP4';
                        if (v == 'Audio') {
                          saveFolder = 'Music';
                        } else if (v == 'Video' ||
                            v == 'Playlists' ||
                            v == 'Channels' ||
                            v == 'Subscriptions') {
                          saveFolder = 'Videos';
                        }
                        _saveToolbarPreference('download_type', v);
                        _saveToolbarPreference('quality', quality);
                        _saveToolbarPreference('format', format);
                        _saveToolbarPreference('save_folder', saveFolder);
                      })),
              _drop(
                  'Quality',
                  quality,
                  downloadType == 'Audio'
                      ? const [
                          'Best Available',
                          'Original',
                          '320 kbps',
                          '256 kbps',
                          '192 kbps',
                          '128 kbps',
                          '96 kbps',
                          '64 kbps'
                        ]
                      : const [
                          'Best Available',
                          'Original',
                          '360p',
                          '480p',
                          '720p',
                          '1080p',
                          '2K',
                          '4K',
                          '8K'
                        ],
                  (v) => setState(() {
                        quality = v;
                        _saveToolbarPreference('quality', v);
                      })),
              _drop(
                  'Format',
                  format,
                  downloadType == 'Audio'
                      ? const [
                          'Original',
                          'MP3',
                          'M4A',
                          'AAC',
                          'WAV',
                          'FLAC',
                          'OPUS'
                        ]
                      : const ['Original', 'MP4', 'MKV', 'WEBM'],
                  (v) => setState(() {
                        format = v;
                        _saveToolbarPreference('format', v);
                      })),
              _drop('Save to', saveFolder, [
                'Videos',
                'Downloads',
                'Desktop',
                'Music',
                'Choose folder...'
              ], (v) async {
                if (v == 'Choose folder...') {
                  await _chooseSaveFolder();
                } else {
                  setState(() => saveFolder = v);
                  await _saveToolbarPreference('save_folder', v);
                }
              }),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Settings',
                onPressed: _showSettings,
                icon: const Icon(Icons.settings_outlined),
              ),
              IconButton(
                tooltip: 'Import files',
                onPressed: _import,
                icon: const Icon(Icons.folder_open_outlined),
              ),
              IconButton(
                tooltip: 'Open download folder',
                onPressed: _openDownloadFolder,
                icon: const Icon(Icons.drive_folder_upload_outlined),
              ),
            ],
          ),
        ),
      );

  Widget _drop(String label, String value, List<String> values,
          ValueChanged<String> onChanged) =>
      Padding(
        padding: const EdgeInsets.only(right: 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style: TextStyle(
                    color: Theme.of(context).hintColor, fontSize: 12)),
            const SizedBox(width: 5),
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: values.contains(value)
                    ? value
                    : (values.isNotEmpty ? values.first : value),
                isDense: true,
                items: values
                    .map((v) => DropdownMenuItem(
                          value: v,
                          child: Text(v, style: const TextStyle(fontSize: 12)),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) onChanged(v);
                },
              ),
            ),
          ],
        ),
      );

  Widget _categoryBar() => SizedBox(
        height: 48,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              const SizedBox(width: 12),
              for (var i = 0; i < categories.length; i++)
                InkWell(
                  onTap: () => setState(() {
                    selected = i;
                    selectedPaths.clear();
                  }),
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Stack(
                      alignment: Alignment.bottomCenter,
                      children: [
                        Positioned.fill(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              curve: Curves.easeOut,
                              height: 2,
                              width: selected == i ? 42 : 0,
                              color: selected == i
                                  ? widget.accent
                                  : Colors.transparent,
                            ),
                          ),
                        ),
                        Center(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 180),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: selected == i
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                              color: selected == i
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).hintColor,
                            ),
                            child: Text(categories[i]),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(width: 12),
              Text('${visible.length} items',
                  style: TextStyle(
                      fontSize: 12, color: Theme.of(context).hintColor)),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Search',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.search, size: 18),
                onPressed: _showSearch,
              ),
              IconButton(
                tooltip: 'Sort',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                    sortNewestFirst ? Icons.south_rounded : Icons.north_rounded,
                    size: 18),
                onPressed: () =>
                    setState(() => sortNewestFirst = !sortNewestFirst),
              ),
              const SizedBox(width: 6),
            ],
          ),
        ),
      );

  Widget _content() {
    final section = categories[selected];
    if (section == 'Playlists' ||
        section == 'Channels' ||
        section == 'Subscriptions') {
      final groupFiles = visible;
      if (groupFiles.isEmpty) {
        final emptyTitle = section == 'Playlists'
            ? 'No playlists'
            : section == 'Channels'
                ? 'No saved channels'
                : 'No subscriptions';
        final emptyAction = section == 'Playlists'
            ? 'Paste playlist link'
            : section == 'Channels'
                ? 'Paste channel link'
                : 'Add subscription';
        return _empty(emptyTitle, actionLabel: emptyAction);
      }

      final grouped = <String, List<MediaFile>>{};
      for (final item in groupFiles) {
        grouped.putIfAbsent(item.playlistName!, () => []).add(item);
      }
      final names = grouped.keys.toList()..sort();

      return ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: names.length,
        itemBuilder: (context, i) {
          final groupName = names[i];
          final items = grouped[groupName]!;
          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            color: widget.palette.secondaryBackground,
            child: ExpansionTile(
              initiallyExpanded: i == 0,
              title: Text(
                groupName,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text('${items.length} items'),
              children: [
                for (final file in items)
                  ListTile(
                    leading: Icon(
                      file.video ? Icons.play_circle_outline : Icons.music_note,
                    ),
                    title: Text(
                      file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(_mediaMetadata(file, i)),
                    trailing: IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(Icons.delete_outline, size: 20),
                      onPressed: () => _deleteMedia(file),
                    ),
                    onTap: () => _playMedia(file),
                  ),
              ],
            ),
          );
        },
      );
    }

    final list = visible;
    if (list.isEmpty) return _empty('Your media library is empty');

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: list.length,
      separatorBuilder: (_, __) =>
          Divider(height: 1, color: Theme.of(context).dividerColor),
      itemBuilder: (context, index) {
        final file = list[index];
        final fav = favorites.contains(file.path);
        return InkWell(
          onTap: () => _playMedia(file),
          child: SizedBox(
            height: 68,
            child: Row(
              children: [
                Checkbox(
                  value: selectedPaths.contains(file.path),
                  visualDensity: VisualDensity.compact,
                  onChanged: (value) => setState(() {
                    value == true
                        ? selectedPaths.add(file.path)
                        : selectedPaths.remove(file.path);
                  }),
                ),
                Container(
                  width: 68,
                  height: 48,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        _thumbnailColors(index).first,
                        _thumbnailColors(index).last,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: file.video
                      ? Stack(
                          alignment: Alignment.center,
                          children: [
                            if (file.thumbnail != null)
                              Positioned.fill(
                                child: file.thumbnail!.startsWith('http')
                                    ? Image.network(
                                        file.thumbnail!,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            const SizedBox.shrink(),
                                      )
                                    : Image.file(
                                        File(file.thumbnail!),
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            const SizedBox.shrink(),
                                      ),
                              ),
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.22),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const Icon(Icons.play_arrow_rounded,
                                color: Colors.white, size: 20),
                          ],
                        )
                      : Stack(
                          alignment: Alignment.center,
                          children: [
                            if (file.thumbnail != null)
                              Positioned.fill(
                                child: file.thumbnail!.startsWith('http')
                                    ? Image.network(
                                        file.thumbnail!,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.music_note,
                                                color: Colors.white, size: 28),
                                      )
                                    : Image.file(
                                        File(file.thumbnail!),
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.music_note,
                                                color: Colors.white, size: 28),
                                      ),
                              )
                            else
                              const Icon(Icons.music_note,
                                  color: Colors.white, size: 28),
                          ],
                        ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 5),
                      Text(_mediaMetadata(file, index),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(context).hintColor)),
                      if (file.status == 'Downloading' ||
                          file.status == 'Preparing')
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: file.progress == null || file.progress == 0
                                  ? null
                                  : file.progress,
                              minHeight: 3,
                              backgroundColor: widget.palette.border,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                widget.palette.progress,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Favorite',
                  onPressed: () async {
                    final next = !fav;
                    setState(() {
                      next
                          ? favorites.add(file.path)
                          : favorites.remove(file.path);
                    });
                    await MediaDatabase.updateFavorite(file.path, next);
                  },
                  icon: Icon(fav ? Icons.favorite : Icons.favorite_border,
                      color: fav ? Colors.redAccent : null),
                ),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: () async {
                    await _deleteMedia(file);
                  },
                  icon: const Icon(Icons.delete_outline),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More actions',
                  position: PopupMenuPosition.under,
                  onSelected: (action) async {
                    if (action == 'Play') {
                      await _playMedia(file);
                    } else if (action == 'Open folder') {
                      await Process.run(
                        'xdg-open',
                        [p.dirname(file.path)],
                      );
                    } else if (action == 'Copy path') {
                      await Clipboard.setData(
                        ClipboardData(text: file.path),
                      );
                      _showToast('File path copied');
                    } else if (action == 'Copy link') {
                      await Clipboard.setData(
                        ClipboardData(text: file.source ?? ''),
                      );
                      _showToast('Source link copied');
                    } else if (action == 'Retry') {
                      if (file.source != null &&
                          file.source!.startsWith('http')) {
                        link.text = file.source!;
                        await _pasteLink();
                      } else {
                        _showToast('No source link available');
                      }
                    } else if (action == 'Delete') {
                      await _deleteMedia(file);
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'Play', child: Text('Play')),
                    PopupMenuItem(
                        value: 'Open folder', child: Text('Open folder')),
                    PopupMenuItem(
                        value: 'Copy path', child: Text('Copy file path')),
                    PopupMenuItem(
                        value: 'Copy link', child: Text('Copy source link')),
                    PopupMenuItem(value: 'Retry', child: Text('Retry')),
                    PopupMenuItem(value: 'Delete', child: Text('Delete')),
                  ],
                  icon: const Icon(Icons.more_vert),
                  iconSize: 20,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Color> _thumbnailColors(int index) {
    const palettes = [
      [Color(0xff0d6a86), Color(0xffd3c2a0)],
      [Color(0xff193a54), Color(0xff8194a1)],
      [Color(0xffee5a86), Color(0xff3d2b56)],
      [Color(0xff20242f), Color(0xff9a9b91)],
      [Color(0xffc9a76d), Color(0xff20291f)],
      [Color(0xff7aa0b8), Color(0xffe1d1b8)],
      [Color(0xff5c7d65), Color(0xff172d32)],
    ];
    return palettes[index % palettes.length];
  }

  String _mediaMetadata(MediaFile file, int index) {
    final parts = <String>[
      if (file.playlistName != null) file.playlistName!,
      if (file.duration != null) file.duration!,
      if (file.size != null) file.size!,
      if (file.format != null) file.format!,
      if (file.quality != null) file.quality!,
      if (file.frameRate != null) file.frameRate!,
      if (file.source != null) file.source!,
      if (file.status != null) file.status!,
    ];
    if (parts.isNotEmpty) return parts.join(' - ');
    final format = file.path.split('.').last.toUpperCase();
    return '${file.video ? 'Video' : 'Audio'} - $format - Offline library';
  }

  Widget _settings() {
    const palette = [
      Color(0xff65b52e),
      Color(0xff8b63e6),
      Color(0xff368bd6),
      Color(0xffe58b32),
      Color(0xffd65353),
    ];
    const sections = [
      ('General', Icons.tune),
      ('Advanced', Icons.download_outlined),
      ('Notification', Icons.notifications_outlined),
      ('Authorization / Account', Icons.account_circle_outlined),
    ];
    return Row(
      children: [
        Container(
          width: 160,
          decoration: BoxDecoration(
            color: widget.palette.secondaryBackground,
            border: Border(
              right: BorderSide(color: widget.palette.border),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 12),
              const Padding(
                padding: EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: Text(
                  'Settings',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (var i = 0; i < sections.length; i++)
                InkWell(
                  onTap: () => setState(() => settingsSection = i),
                  child: Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          width: 3,
                          color: settingsSection == i
                              ? widget.accent
                              : Colors.transparent,
                        ),
                      ),
                      color: settingsSection == i
                          ? widget.palette.hover
                          : Colors.transparent,
                    ),
                    child: Row(
                      children: [
                        Icon(sections[i].$2,
                            size: 18,
                            color: settingsSection == i
                                ? widget.accent
                                : widget.palette.secondaryText),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            sections[i].$1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: settingsSection == i
                                  ? widget.palette.text
                                  : widget.palette.secondaryText,
                              fontWeight: settingsSection == i
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(22),
            children: [
              Text(
                sections[settingsSection].$1,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 18),
              ..._settingsContent(sections[settingsSection].$1, palette),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _settingsContent(String section, List<Color> palette) {
    switch (section) {
      case 'General':
        return [
          const Text('Download', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: applicationLanguage,
            decoration: const InputDecoration(
              labelText: 'Application language',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(value: 'English', child: Text('English')),
              DropdownMenuItem(value: 'Khmer', child: Text('ភាសាខ្មែរ')),
            ],
            onChanged: (value) async {
              if (value == null) return;
              setState(() => applicationLanguage = value);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('application_language', value);
            },
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Notifications'),
            subtitle: const Text('Show download completion notices'),
            value: notificationsEnabled,
            onChanged: (value) async {
              setState(() => notificationsEnabled = value);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('notifications_enabled', value);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Start with system'),
            subtitle: const Text('Launch MediaPro after sign-in'),
            value: startWithSystem,
            onChanged: (value) async {
              setState(() => startWithSystem = value);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('start_with_system', value);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Minimize to tray'),
            subtitle: const Text('Keep MediaPro running in the background'),
            value: minimizeToTray,
            onChanged: (value) async {
              setState(() => minimizeToTray = value);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('minimize_to_tray', value);
            },
          ),
          const SizedBox(height: 12),
          const Text('Appearance',
              style: TextStyle(fontWeight: FontWeight.w600)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Dark mode'),
            value: widget.isDark,
            onChanged: (_) => widget.onTheme(),
          ),
          Wrap(
            spacing: 12,
            children: palette
                .map((color) => InkWell(
                      onTap: () => widget.onAccent(color),
                      child: CircleAvatar(
                        radius: 16,
                        backgroundColor: color,
                        child: widget.accent == color
                            ? const Icon(Icons.check,
                                size: 18, color: Colors.white)
                            : null,
                      ),
                    ))
                .toList(),
          ),
        ];
      case 'Advanced':
        return [
          DropdownButtonFormField<String>(
            initialValue: downloadType,
            decoration: const InputDecoration(
              labelText: 'Default download type',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(value: 'Video', child: Text('Video')),
              DropdownMenuItem(value: 'Audio', child: Text('Audio')),
              DropdownMenuItem(value: 'Playlists', child: Text('Playlists')),
              DropdownMenuItem(value: 'Channels', child: Text('Channels')),
              DropdownMenuItem(
                  value: 'Subscriptions', child: Text('Subscriptions')),
            ],
            onChanged: (value) {
              if (value != null) {
                setState(() => downloadType = value);
                _saveToolbarPreference('download_type', value);
              }
            },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: quality,
            decoration: const InputDecoration(
              labelText: 'Default quality',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: downloadType == 'Audio'
                ? const [
                    DropdownMenuItem(
                        value: 'Best Available', child: Text('Best Available')),
                    DropdownMenuItem(
                        value: '320 kbps', child: Text('320 kbps (Highest)')),
                    DropdownMenuItem(
                        value: '256 kbps', child: Text('256 kbps')),
                    DropdownMenuItem(
                        value: '192 kbps', child: Text('192 kbps')),
                    DropdownMenuItem(
                        value: '128 kbps', child: Text('128 kbps')),
                    DropdownMenuItem(value: '96 kbps', child: Text('96 kbps')),
                    DropdownMenuItem(value: '64 kbps', child: Text('64 kbps')),
                  ]
                : const [
                    DropdownMenuItem(
                        value: 'Best Available', child: Text('Best Available')),
                    DropdownMenuItem(value: '1080p', child: Text('1080p')),
                    DropdownMenuItem(value: '4K', child: Text('4K')),
                    DropdownMenuItem(value: '8K', child: Text('8K')),
                  ],
            onChanged: (value) {
              if (value != null) {
                setState(() => quality = value);
                _saveToolbarPreference('quality', value);
              }
            },
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Icon(Icons.folder_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Save location'),
                    const SizedBox(height: 2),
                    Text(
                      saveFolder,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: widget.palette.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () async {
                  final result = await FilePicker.platform.getDirectoryPath();
                  if (result != null) {
                    setState(() => saveFolder = result);
                    _saveToolbarPreference('save_folder', result);
                  }
                },
                child: const Text('Browse'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: simultaneousDownloads,
            decoration: const InputDecoration(
              labelText: 'Simultaneous downloads',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: const [1, 2, 3, 4, 6, 8]
                .map((value) => DropdownMenuItem(
                      value: value,
                      child: Text('$value'),
                    ))
                .toList(),
            onChanged: (value) async {
              if (value == null) return;
              setState(() => simultaneousDownloads = value);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setInt('simultaneous_downloads', value);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Speed limit'),
            subtitle: Text('$speedLimitMbps Mbps'),
            value: speedLimitEnabled,
            onChanged: (value) async {
              setState(() => speedLimitEnabled = value);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('speed_limit_enabled', value);
            },
          ),
          if (speedLimitEnabled)
            Slider(
              value: speedLimitMbps.toDouble().clamp(1, 100),
              min: 1,
              max: 100,
              divisions: 99,
              label: '$speedLimitMbps Mbps',
              onChanged: (value) {
                setState(() => speedLimitMbps = value.round());
              },
              onChangeEnd: (value) async {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setInt('speed_limit_mbps', value.round());
              },
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Smart mode'),
            subtitle: const Text(
                'Reuse the current video/audio defaults for new links'),
            value: smartModeEnabled,
            onChanged: (value) async {
              setState(() => smartModeEnabled = value);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('smart_mode_enabled', value);
            },
          ),
        ];
      case 'Notification':
        return [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Completion alerts'),
            subtitle: const Text('Notify when a download finishes'),
            value: completionNotifications,
            onChanged: (value) async {
              setState(() => completionNotifications = value);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('completion_notifications', value);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Error alerts'),
            subtitle: const Text('Notify when a download fails'),
            value: errorNotifications,
            onChanged: (value) async {
              setState(() => errorNotifications = value);
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('error_notifications', value);
            },
          ),
        ];
      case 'Authorization / Account':
        final activeCookies = _resolveCookiesPath();
        return [
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.security_outlined),
            title: Text('Authorized sources only'),
            subtitle:
                Text('MediaPro does not bypass DRM or restricted access.'),
          ),
          Text(
            activeCookies == null
                ? 'No active cookies file found'
                : 'Active cookies: $activeCookies',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: widget.palette.secondaryText,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final result = await FilePicker.platform
                      .pickFiles(dialogTitle: 'Choose cookies file');
                  if (result != null && result.files.single.path != null) {
                    setState(() => cookiesFile = result.files.single.path!);
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString(
                        'cookies_file', result.files.single.path!);
                  }
                },
                icon: const Icon(Icons.cookie_outlined),
                label: Text(
                    activeCookies == null ? 'Import cookies' : 'Cookies imported'),
              ),
              FilledButton.icon(
                onPressed: refreshingCookies ? null : _refreshCookiesFromBackend,
                icon: refreshingCookies
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label: Text(
                    refreshingCookies ? 'Refreshing...' : 'Refresh Cookies'),
              ),
            ],
          ),
        ];
      default:
        return [
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.folder_outlined),
            title: Text('MediaPro storage'),
            subtitle: Text(
              'Downloads and database are stored in the MediaPro documents folder.',
            ),
          ),
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.security_outlined),
            title: Text('Privacy'),
            subtitle: Text(
              'MediaPro does not bypass DRM or restricted access.',
            ),
          ),
        ];
    }
  }

  Widget _empty(String message, {String? actionLabel}) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.video_library_outlined,
                size: 58, color: Theme.of(context).hintColor),
            const SizedBox(height: 12),
            Text(message,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text('Import media or paste an authorized direct file link.',
                style: TextStyle(color: Theme.of(context).hintColor)),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _pasteLink,
                  icon: const Icon(Icons.link),
                  label: Text(actionLabel ?? 'Paste Link'),
                ),
                OutlinedButton.icon(
                  onPressed: _import,
                  icon: const Icon(Icons.file_open),
                  label: const Text('Import Media'),
                ),
              ],
            ),
          ],
        ),
      );

  Future<void> _playMedia(MediaFile file) async {
    if (!await File(file.path).exists()) {
      if (mounted) {
        setState(() => status = 'Media file no longer exists.');
      }
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => file.video
          ? _VideoPlayerDialog(file: file)
          : _AudioPlayerDialog(file: file),
    );
  }

  void _cancelActiveDownload() {
    downloadWatchdog?.cancel();
    downloadWatchdog = null;
    cancelToken?.cancel();
    activeProcess?.kill(ProcessSignal.sigterm);
    activeProcess = null;
    if (!mounted) return;
    setState(() {
      busy = false;
      downloadQueue.clear();
      status = 'Download cancelled';
      _updateActiveMedia(status: 'Cancelled', progress: progress);
    });
  }

  Widget _statusBar() => Container(
        height: 58,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: widget.palette.secondaryBackground,
          border: Border(
            top: BorderSide(color: widget.palette.border),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: widget.palette.progress,
                shape: BoxShape.circle,
              ),
              child: busy
                  ? const Padding(
                      padding: EdgeInsets.all(11),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.bolt, color: Colors.white, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    busy
                        ? (downloadQueue.isEmpty
                            ? 'Downloading...'
                            : 'Downloading (${downloadQueue.length} queued)...')
                        : 'Download manager ready',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    busy
                        ? '${(progress * 100).toStringAsFixed(0)}% - $status'
                        : status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: widget.palette.secondaryText,
                    ),
                  ),
                  if (busy) ...[
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: SizedBox(
                        height: 3,
                        child: LinearProgressIndicator(
                          value: progress,
                          backgroundColor: widget.palette.border,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            widget.palette.progress,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (busy)
              TextButton(
                onPressed: _cancelActiveDownload,
                child: const Text('Cancel'),
              )
            else
              OutlinedButton(
                onPressed: () async {
                  final dir = await _folder();
                  await Process.run('xdg-open', [dir.path]);
                },
                child: const Text('Open folder'),
              ),
          ],
        ),
      );

  Future<void> _handleMenuAction(String action) async {
    switch (action) {
      case 'Paste Link':
        await _pasteLink();
        break;
      case 'Import Media':
        await _import();
        break;
      case 'Open Download Folder':
      case 'Open folder':
        await _openDownloadFolder();
        break;
      case 'Export Download List':
        await _exportDownloadList();
        break;
      case 'Exit':
        exit(0);
      case 'Select All':
        setState(() {
          selectedPaths
            ..clear()
            ..addAll(visible.map((file) => file.path));
        });
        break;
      case 'Copy':
        await _copySelectedNames();
        break;
      case 'Delete Selected':
        await _deleteSelected();
        break;
      case 'Preferences':
      case 'Settings':
        await _showSettings();
        break;
      case 'Light Mode':
      case 'Dark Mode':
        widget.onTheme();
        break;
      case 'All':
      case 'Video':
      case 'Audio':
      case 'Playlists':
      case 'Channels':
      case 'Subscriptions':
      case 'Processed':
        final index = categories.indexOf(action);
        if (index >= 0) {
          setState(() {
            selected = index;
            selectedPaths.clear();
          });
        }
        break;
      case 'Download Manager':
        setState(() => status = busy
            ? 'Download manager is active.'
            : 'Download manager is ready.');
        break;
      case 'Video Player':
      case 'Audio Player':
        await _openFirstMatchingPlayer(action == 'Video Player');
        break;
      case 'Playlist Manager':
        setState(() => selected = categories.indexOf('Playlists'));
        break;
      case 'Documentation':
        await Process.run(
          'xdg-open',
          [p.join(Directory.current.path, 'README.md')],
        );
        break;
      case 'Check for Updates':
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Check for Updates'),
            content: const Text(
              'MediaPro 1.0.0 is the current local build. '
              'No release update URL is configured.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close'),
              ),
            ],
          ),
        );
        break;
      case 'About MediaPro':
        showAboutDialog(
          context: context,
          applicationName: 'MediaPro',
          applicationVersion: '1.0.0',
          applicationIcon: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: widget.accent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.play_arrow_rounded,
                color: Colors.white, size: 30),
          ),
          children: const [
            Text('Personal media downloader and offline library.'),
          ],
        );
        break;
    }
  }

  Future<void> _openDownloadFolder() async {
    final dir = await _downloadFolder();
    final result = await Process.run('xdg-open', [dir.path]);
    if (result.exitCode != 0 && mounted) {
      _showToast('Could not open the download folder.');
    }
  }

  Future<void> _exportDownloadList() async {
    if (files.isEmpty) {
      _showToast('There are no media items to export.');
      return;
    }
    final dir = await _folder();
    final file = File(p.join(dir.path, 'MediaPro-download-list.csv'));
    final rows = <String>[
      'Name,Path,Type,Size,Format,Quality,Source,Playlist',
      for (final media in files)
        [
          media.name,
          media.path,
          media.video ? 'Video' : 'Audio',
          media.size ?? '',
          media.format ?? '',
          media.quality ?? '',
          media.source ?? '',
          media.playlistName ?? '',
        ].map(_csvValue).join(','),
    ];
    await file.writeAsString(rows.join('\n'));
    _showToast('Download list exported');
  }

  String _csvValue(String value) =>
      '"${value.replaceAll('"', '""').replaceAll('\n', ' ')}"';

  Future<void> _copySelectedNames() async {
    final names = files
        .where((file) => selectedPaths.contains(file.path))
        .map((file) => file.name)
        .toList();
    if (names.isEmpty) {
      _showToast('Select media items first.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: names.join('\n')));
    _showToast('Selected media names copied');
  }

  Future<void> _deleteSelected() async {
    if (selectedPaths.isEmpty) {
      _showToast('Select media items first.');
      return;
    }
    final selected =
        files.where((file) => selectedPaths.contains(file.path)).toList();
    for (final file in selected) {
      await _deleteMedia(file);
    }
    setState(selectedPaths.clear);
  }

  Future<void> _deleteMedia(MediaFile file) async {
    try {
      final diskFile = File(file.path);
      if (await diskFile.exists()) await diskFile.delete();
    } catch (_) {}
    if (!mounted) return;
    setState(() => files.remove(file));
    await MediaDatabase.deleteMedia(file.path);
  }

  Future<void> _openFirstMatchingPlayer(bool video) async {
    MediaFile? file;
    for (final media in files) {
      if (media.video == video) {
        file = media;
        break;
      }
    }
    if (file == null) {
      _showToast(
          video ? 'No videos in the library.' : 'No audio in the library.');
      return;
    }
    await _playMedia(file);
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 2200),
          margin: const EdgeInsets.all(16),
        ),
      );
  }

  String _formatDuration(dynamic seconds) {
    if (seconds is! num) return 'Unknown';
    final total = seconds.round();
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final secs = total % 60;
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:'
          '${minutes.toString().padLeft(2, '0')}:'
          '${secs.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:'
        '${secs.toString().padLeft(2, '0')}';
  }

  Future<LinkAnalysis?> _analyzeLink(
    String value, {
    bool singleItemOnly = false,
    void Function(Process process)? onProcessStarted,
  }) async {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      return LinkAnalysis(
        title: '',
        error: 'Enter a valid HTTP/HTTPS URL.',
      );
    }

    if (_isDirectMediaUrl(value)) {
      try {
        final response = await dio.head(
          value,
          options: Options(
            receiveTimeout: const Duration(seconds: 20),
            sendTimeout: const Duration(seconds: 20),
          ),
        );
        final contentLength =
            int.tryParse(response.headers.value('content-length') ?? '');
        final name =
            uri.pathSegments.isEmpty ? 'Media file' : uri.pathSegments.last;
        final format =
            name.contains('.') ? name.split('.').last.toUpperCase() : 'MEDIA';
        return LinkAnalysis(
          title: Uri.decodeComponent(name),
          source: uri.host,
          duration: 'Unknown',
          estimatedSize:
              contentLength == null ? null : _formatBytes(contentLength),
          availableQualities: const ['Original', 'Best Available'],
          availableFormats: [format, 'MP4', 'MP3'],
        );
      } catch (_) {
        final name =
            uri.pathSegments.isEmpty ? 'Media file' : uri.pathSegments.last;
        return LinkAnalysis(
          title: Uri.decodeComponent(name),
          source: uri.host,
          duration: 'Unknown',
          availableQualities: const ['Original', 'Best Available'],
          availableFormats: const ['MP4', 'MP3'],
        );
      }
    }

    const tool = '/home/sopheaphuon/.local/mediapro-tools/bin/yt-dlp';
    if (!await File(tool).exists()) {
      return LinkAnalysis(
        title: '',
        error: 'yt-dlp binary is missing.',
      );
    }

    Process? process;
    try {
      final isPlaylistMode = !singleItemOnly &&
          (downloadType == 'Playlists' ||
              downloadType == 'Channels' ||
              downloadType == 'Subscriptions');
      final effectiveCookiesPath = _resolveCookiesPath();
      final args = <String>[
        if (isPlaylistMode) '--flat-playlist',
        '--dump-single-json',
        '--no-warnings',
        if (!isPlaylistMode) '--no-playlist',
        '--playlist-end',
        isPlaylistMode ? '50' : '1',
        '--js-runtimes',
        'node:/home/sopheaphuon/.nvm/versions/node/v26.15.0/bin/node',
        '--socket-timeout',
        '20',
        if (effectiveCookiesPath != null) ...[
          '--cookies',
          effectiveCookiesPath,
        ],
        value,
      ];

      process = await Process.start(tool, args);
      onProcessStarted?.call(process);

      final stdoutFuture = process.stdout.transform(utf8.decoder).join();
      final stderrFuture = process.stderr.transform(utf8.decoder).join();

      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          process?.kill(ProcessSignal.sigterm);
          return -1;
        },
      );

      final stdoutText = await stdoutFuture;
      final stderrText = await stderrFuture;

      if (exitCode == -1) {
        return LinkAnalysis(
          title: '',
          error:
              'Analysis timed out (30s). Try "Single item only" or check cookies/connection.',
        );
      }

      if (exitCode != 0 || stdoutText.trim().isEmpty) {
        final lastLine = stderrText
            .split('\n')
            .map((e) => e.trim())
            .lastWhere((e) => e.isNotEmpty, orElse: () => '');
        return LinkAnalysis(
          title: '',
          error: lastLine.isEmpty
              ? 'Unable to analyze this link (Mix/Radio URLs may require cookies or a single video link).'
              : lastLine,
        );
      }

      final data = jsonDecode(stdoutText) as Map<String, dynamic>;
      final entries = data['entries'] as List<dynamic>?;
      final isPlaylistData = entries != null && entries.isNotEmpty;

      if (isPlaylistData) {
        return LinkAnalysis(
          title: (data['title'] as String?)?.trim().isNotEmpty == true
              ? '${data['title']} (${entries.length} items)'
              : 'Playlist (${entries.length} items)',
          thumbnail: data['thumbnail'] as String?,
          duration: '${entries.length} items',
          source: (data['uploader'] as String?) ?? uri.host,
          availableQualities: downloadType == 'Audio'
              ? const [
                  'Best Available',
                  'Original',
                  '320 kbps',
                  '256 kbps',
                  '192 kbps',
                  '128 kbps',
                  '96 kbps',
                  '64 kbps',
                ]
              : const [
                  'Best Available',
                  'Original',
                  '360p',
                  '480p',
                  '720p',
                  '1080p',
                  '2K',
                  '4K',
                ],
          availableFormats: downloadType == 'Audio'
              ? const ['Original', 'MP3', 'M4A', 'AAC', 'WAV', 'FLAC', 'OPUS']
              : const ['Original', 'MP4', 'MKV', 'WEBM'],
        );
      }

      final qualities = <String>{'Best Available'};
      final formats = <String>{};
      num? largestSize;
      for (final raw in (data['formats'] as List<dynamic>? ?? const [])) {
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        final height = map['height'];
        if (height is num) {
          if (height >= 4320) {
            qualities.add('8K');
          } else if (height >= 2160) {
            qualities.add('4K');
          } else if (height >= 1440) {
            qualities.add('2K');
          } else if (height >= 1080) {
            qualities.add('1080p');
          } else if (height >= 720) {
            qualities.add('720p');
          } else if (height >= 480) {
            qualities.add('480p');
          } else if (height >= 360) {
            qualities.add('360p');
          } else if (height >= 240) {
            qualities.add('240p');
          } else if (height >= 144) {
            qualities.add('144p');
          }
        }
        final ext = map['ext'];
        if (ext is String) formats.add(ext.toUpperCase());
        final size = map['filesize'] ?? map['filesize_approx'];
        if (size is num && (largestSize == null || size > largestSize)) {
          largestSize = size;
        }
      }
      const qualityOrder = [
        '144p',
        '240p',
        '360p',
        '480p',
        '720p',
        '1080p',
        '2K',
        '4K',
        '8K',
      ];
      final orderedQualities = [
        'Best Available',
        ...qualityOrder.where(qualities.contains),
      ];
      final orderedFormats = formats.isEmpty
          ? const ['MP4', 'MKV', 'WEBM', 'MP3', 'M4A']
          : [
              ...formats.where((value) => value != 'MHTML'),
              if (!formats.contains('MP3')) 'MP3',
              if (!formats.contains('M4A')) 'M4A',
            ];
      return LinkAnalysis(
        title: (data['title'] as String?)?.trim().isNotEmpty == true
            ? data['title'] as String
            : 'Untitled media',
        thumbnail: data['thumbnail'] as String?,
        duration: _formatDuration(data['duration']),
        source: (data['uploader'] as String?) ?? uri.host,
        estimatedSize:
            largestSize == null ? null : _formatBytes(largestSize.round()),
        availableQualities: downloadType == 'Audio'
            ? const [
                'Best Available',
                'Original',
                '320 kbps',
                '256 kbps',
                '192 kbps',
                '128 kbps',
                '96 kbps',
                '64 kbps',
              ]
            : orderedQualities,
        availableFormats: orderedFormats,
      );
    } catch (e) {
      process?.kill(ProcessSignal.sigterm);
      return LinkAnalysis(
        title: '',
        error: 'Analysis error: $e',
      );
    }
  }

  Future<void> _showSearch() async {
    final controller = TextEditingController(text: searchQuery);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Search media'),
        content: SizedBox(
          width: 440,
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Title, channel, or playlist',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, ''),
            child: const Text('Clear'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('Search'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value != null) {
      setState(() => searchQuery = value.trim());
    }
  }

  Future<void> _showSettings() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        contentPadding: EdgeInsets.zero,
        content: SizedBox(
          width: 760,
          height: 460,
          child: _settings(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _pasteLink() async {
    if (!mounted) return;
    final accepted = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Paste Link',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, animation, secondaryAnimation) =>
          _LinkAnalysisDialog(
        controller: link,
        clipboardWatcher: clipboardWatcher,
        palette: widget.palette,
        accent: widget.accent,
        downloadType: downloadType,
        initialQuality: quality,
        initialFormat: format,
        initialSaveFolder: saveFolder,
        initialSingleItemOnly: forceSingleItem,
        onAnalyze: _analyzeLink,
        onConfirmed: (selectedQuality,
            selectedFormat,
            selectedAnalysis,
            selectedSaveFolder,
            selectedSubtitles,
            selectedSubtitleLanguage,
            singleItemOnly) async {
          setState(() {
            quality = selectedQuality;
            format = selectedFormat;
            saveFolder = selectedSaveFolder;
            pendingThumbnail = selectedAnalysis?.thumbnail;
            pendingDuration = selectedAnalysis?.duration;
            subtitlesEnabled = selectedSubtitles;
            subtitleLanguage = selectedSubtitleLanguage;
            forceSingleItem = singleItemOnly;
          });
          await _saveToolbarPreference('quality', selectedQuality);
          await _saveToolbarPreference('format', selectedFormat);
          await _saveToolbarPreference('save_folder', selectedSaveFolder);
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool('subtitles_enabled', selectedSubtitles);
          await prefs.setString('subtitle_language', selectedSubtitleLanguage);
        },
      ),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved =
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
    if (accepted == true) {
      final urls = _extractUrls(link.text);
      if (urls.length > 1) {
        _enqueueUrls(urls);
      } else if (urls.length == 1) {
        _enqueueUrls(urls);
      } else {
        await _download();
      }
    }
  }
}

class _LinkAnalysisDialog extends StatefulWidget {
  const _LinkAnalysisDialog({
    required this.controller,
    required this.clipboardWatcher,
    required this.palette,
    required this.accent,
    required this.downloadType,
    required this.initialQuality,
    required this.initialFormat,
    required this.initialSaveFolder,
    required this.initialSingleItemOnly,
    required this.onAnalyze,
    required this.onConfirmed,
  });

  final TextEditingController controller;
  final ClipboardLinkWatcher clipboardWatcher;
  final AppPalette palette;
  final Color accent;
  final String downloadType;
  final String initialQuality;
  final String initialFormat;
  final String initialSaveFolder;
  final bool initialSingleItemOnly;
  final Future<LinkAnalysis?> Function(
    String value, {
    bool singleItemOnly,
    void Function(Process process)? onProcessStarted,
  }) onAnalyze;
  final Future<void> Function(
    String quality,
    String format,
    LinkAnalysis? analysis,
    String saveFolder,
    bool subtitlesEnabled,
    String subtitleLanguage,
    bool singleItemOnly,
  ) onConfirmed;

  @override
  State<_LinkAnalysisDialog> createState() => _LinkAnalysisDialogState();
}

class _LinkAnalysisDialogState extends State<_LinkAnalysisDialog> {
  LinkAnalysis? analysis;
  bool analyzing = false;
  String? error;
  Process? _analyzeProcess;
  late String selectedQuality = widget.initialQuality;
  late String selectedFormat = widget.initialFormat;
  bool subtitlesEnabled = false;
  String subtitleLanguage = 'English';
  late bool singleItemOnly = widget.initialSingleItemOnly;
  late String selectedSaveFolder = widget.initialSaveFolder;

  @override
  void initState() {
    super.initState();
    widget.clipboardWatcher.checkForNewUrl().then((newUrl) {
      if (!mounted || newUrl == null) return;
      if (widget.controller.text.trim().isEmpty) {
        widget.controller.text = newUrl;
      } else if (!widget.controller.text.contains(newUrl)) {
        widget.controller.text = '${widget.controller.text.trim()}\n$newUrl';
      }
      setState(() {});
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _analyzeProcess?.kill(ProcessSignal.sigterm);
    super.dispose();
  }

  void _cancelAnalyze() {
    _analyzeProcess?.kill(ProcessSignal.sigterm);
    _analyzeProcess = null;
    if (!mounted) return;
    setState(() {
      analyzing = false;
      error = 'Analysis cancelled.';
    });
  }

  Future<void> _analyze() async {
    final value = widget.controller.text.trim();
    if (value.isEmpty) {
      setState(() => error = 'Paste a valid media URL.');
      return;
    }
    final firstUrl = value.split(RegExp(r'[\r\n\s]+')).first.trim();
    _analyzeProcess?.kill(ProcessSignal.sigterm);
    setState(() {
      analyzing = true;
      error = null;
    });
    final result = await widget.onAnalyze(
      firstUrl,
      singleItemOnly: singleItemOnly,
      onProcessStarted: (process) => _analyzeProcess = process,
    );
    _analyzeProcess = null;
    if (!mounted) return;
    setState(() {
      analyzing = false;
      if (result == null) {
        analysis = null;
        error = 'Unable to analyze this link.';
        return;
      }
      if (result.error != null) {
        analysis = null;
        error = result.error;
        return;
      }
      analysis = result;
      final qualities = widget.downloadType == 'Audio'
          ? const [
              'Best Available',
              'Original',
              '320 kbps',
              '256 kbps',
              '192 kbps',
              '128 kbps',
              '96 kbps',
              '64 kbps',
            ]
          : result.availableQualities;
      final formats = widget.downloadType == 'Audio'
          ? const ['Original', 'MP3', 'M4A', 'AAC', 'WAV', 'FLAC', 'OPUS']
          : result.availableFormats;
      if (!qualities.contains(selectedQuality)) {
        selectedQuality = qualities.contains('Best Available')
            ? 'Best Available'
            : qualities.first;
      }
      if (!formats.contains(selectedFormat)) {
        selectedFormat = formats.contains('MP4') ? 'MP4' : formats.first;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final qualities = widget.downloadType == 'Audio'
        ? const [
            'Best Available',
            'Original',
            '320 kbps',
            '256 kbps',
            '192 kbps',
            '128 kbps',
            '96 kbps',
            '64 kbps',
          ]
        : analysis?.availableQualities ??
            const ['Best Available', '1080p', '720p', '480p'];
    final formats = widget.downloadType == 'Audio'
        ? const ['Original', 'MP3', 'M4A', 'AAC', 'WAV', 'FLAC', 'OPUS']
        : analysis?.availableFormats ??
            const ['MP4', 'MKV', 'WEBM', 'MP3', 'WAV', 'FLAC'];
    return Center(
      child: Material(
        color: widget.palette.secondaryBackground,
        borderRadius: BorderRadius.circular(8),
        elevation: 12,
        child: Container(
          width: 760,
          constraints: const BoxConstraints(maxHeight: 580),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: widget.palette.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: widget.palette.border),
                  ),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Add download (supports multiple links)',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Clear & dismiss clipboard',
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        final current = widget.controller.text.trim();
                        if (current.isNotEmpty) {
                          widget.clipboardWatcher.dismissCurrent(current);
                        }
                        widget.controller.clear();
                        setState(() {
                          analysis = null;
                          error = null;
                        });
                      },
                      icon: const Icon(Icons.clear_all, size: 20),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _analyzeProcess?.kill(ProcessSignal.sigterm);
                        Navigator.pop(context, false);
                      },
                      icon: const Icon(Icons.close, size: 19),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: widget.controller,
                        autofocus: true,
                        maxLines: 3,
                        minLines: 1,
                        keyboardType: TextInputType.multiline,
                        decoration: const InputDecoration(
                          hintText:
                              'https://example.com/video (one or more links)',
                          prefixIcon: Icon(Icons.link),
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      height: 44,
                      child: FilledButton(
                        onPressed: analyzing ? null : _analyze,
                        style: FilledButton.styleFrom(
                          backgroundColor: widget.accent,
                        ),
                        child: analyzing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Analyze'),
                      ),
                    ),
                    if (analyzing) ...[
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 44,
                        child: OutlinedButton(
                          onPressed: _cancelAnalyze,
                          child: const Text('Stop'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Checkbox(
                      value: singleItemOnly,
                      visualDensity: VisualDensity.compact,
                      onChanged: analyzing
                          ? null
                          : (value) => setState(
                                () => singleItemOnly = value == true,
                              ),
                    ),
                    const Text(
                      'Single item only (ignore playlist/mix)',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      error!,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              if (analysis != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 150,
                        height: 96,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: widget.palette.hover,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: widget.palette.border),
                        ),
                        child: analysis!.thumbnail == null
                            ? const Icon(Icons.play_circle_outline, size: 38)
                            : Image.network(
                                analysis!.thumbnail!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    const Icon(Icons.broken_image_outlined),
                              ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              analysis!.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              [
                                analysis!.duration,
                                analysis!.estimatedSize,
                                analysis!.source,
                              ].whereType<String>().join(' - '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: widget.palette.secondaryText,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                DropdownButton<String>(
                                  value: selectedQuality,
                                  underline: const SizedBox(),
                                  items: qualities
                                      .map((value) => DropdownMenuItem(
                                            value: value,
                                            child: Text(value),
                                          ))
                                      .toList(),
                                  onChanged: (value) {
                                    if (value != null) {
                                      setState(() => selectedQuality = value);
                                    }
                                  },
                                ),
                                DropdownButton<String>(
                                  value: selectedFormat,
                                  underline: const SizedBox(),
                                  items: formats
                                      .map((value) => DropdownMenuItem(
                                            value: value,
                                            child: Text(value),
                                          ))
                                      .toList(),
                                  onChanged: (value) {
                                    if (value != null) {
                                      setState(() => selectedFormat = value);
                                    }
                                  },
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Checkbox(
                                      value: subtitlesEnabled,
                                      visualDensity: VisualDensity.compact,
                                      onChanged: (value) => setState(
                                        () => subtitlesEnabled = value == true,
                                      ),
                                    ),
                                    const Text('Subtitles'),
                                    if (subtitlesEnabled) ...[
                                      const SizedBox(width: 6),
                                      DropdownButton<String>(
                                        value: subtitleLanguage,
                                        underline: const SizedBox(),
                                        items: const [
                                          'English',
                                          'Khmer',
                                          'Spanish',
                                          'French'
                                        ]
                                            .map((value) => DropdownMenuItem(
                                                  value: value,
                                                  child: Text(value),
                                                ))
                                            .toList(),
                                        onChanged: (value) {
                                          if (value != null) {
                                            setState(
                                                () => subtitleLanguage = value);
                                          }
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                const Icon(Icons.folder_outlined, size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    selectedSaveFolder,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: widget.palette.secondaryText,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    final result = await FilePicker.platform
                                        .getDirectoryPath(
                                      dialogTitle: 'Choose download folder',
                                    );
                                    if (result != null && mounted) {
                                      setState(
                                          () => selectedSaveFolder = result);
                                    }
                                  },
                                  child: const Text('Browse'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () {
                        _analyzeProcess?.kill(ProcessSignal.sigterm);
                        Navigator.pop(context, false);
                      },
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: widget.controller.text.trim().isEmpty
                          ? null
                          : () async {
                              await widget.onConfirmed(
                                selectedQuality,
                                selectedFormat,
                                analysis,
                                selectedSaveFolder,
                                subtitlesEnabled,
                                subtitleLanguage,
                                singleItemOnly,
                              );
                              if (context.mounted) {
                                Navigator.pop(context, true);
                              }
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: widget.accent,
                        minimumSize: const Size(150, 42),
                      ),
                      icon: const Icon(Icons.download_rounded),
                      label: const Text('Download / Queue'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VideoPlayerDialog extends StatefulWidget {
  const _VideoPlayerDialog({required this.file});

  final MediaFile file;

  @override
  State<_VideoPlayerDialog> createState() => _VideoPlayerDialogState();
}

class _VideoPlayerDialogState extends State<_VideoPlayerDialog> {
  late final VideoPlayerController controller;
  String? errorMessage;

  @override
  void initState() {
    super.initState();
    controller = VideoPlayerController.file(File(widget.file.path))
      ..initialize().then((_) {
        if (!mounted) return;
        setState(() {});
        controller.play();
      }).catchError((Object error) {
        if (!mounted) return;
        setState(() => errorMessage = 'Cannot play video: $error');
      });
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      contentPadding: EdgeInsets.zero,
      content: SizedBox(
        width: 720,
        height: 520,
        child: errorMessage != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    errorMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              )
            : Column(
                children: [
                  Expanded(
                    child: controller.value.isInitialized
                        ? AspectRatio(
                            aspectRatio: controller.value.aspectRatio,
                            child: VideoPlayer(controller),
                          )
                        : const Center(child: CircularProgressIndicator()),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: controller.value.isPlaying ? 'Pause' : 'Play',
                          onPressed: controller.value.isInitialized
                              ? () {
                                  setState(() {
                                    controller.value.isPlaying
                                        ? controller.pause()
                                        : controller.play();
                                  });
                                }
                              : null,
                          icon: Icon(controller.value.isPlaying
                              ? Icons.pause
                              : Icons.play_arrow),
                        ),
                        Expanded(
                          child: VideoProgressIndicator(
                            controller,
                            allowScrubbing: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _AudioPlayerDialog extends StatefulWidget {
  const _AudioPlayerDialog({required this.file});

  final MediaFile file;

  @override
  State<_AudioPlayerDialog> createState() => _AudioPlayerDialogState();
}

class _AudioPlayerDialogState extends State<_AudioPlayerDialog> {
  final player = AudioPlayer();
  Duration position = Duration.zero;
  Duration? duration;
  String? errorMessage;

  @override
  void initState() {
    super.initState();
    player.setFilePath(widget.file.path).catchError((Object error) {
      if (!mounted) return null;
      setState(() => errorMessage = 'Cannot play audio: $error');
      return null;
    });
    player.positionStream.listen((value) {
      if (mounted) setState(() => position = value);
    });
    player.durationStream.listen((value) {
      if (mounted) setState(() => duration = value);
    });
  }

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final max =
        (duration?.inMilliseconds.toDouble() ?? 1).clamp(1.0, double.infinity);
    final value = position.inMilliseconds.clamp(0, max.toInt()).toDouble();
    return AlertDialog(
      title: Text(widget.file.name),
      content: SizedBox(
        width: 520,
        child: errorMessage != null
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.redAccent),
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Slider(
                    value: value,
                    max: max,
                    onChanged: (next) {
                      player.seek(Duration(milliseconds: next.toInt()));
                    },
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: player.playing ? 'Pause' : 'Play',
                        onPressed: () {
                          setState(() {
                            player.playing ? player.pause() : player.play();
                          });
                        },
                        icon: Icon(
                          player.playing ? Icons.pause_circle : Icons.play_circle,
                          size: 42,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}