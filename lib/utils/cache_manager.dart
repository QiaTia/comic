import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pool/pool.dart';
import 'package:sqflite/sqflite.dart';

import 'request.dart';

/// 缓存任务状态
enum CacheStatus { downloading, paused, completed }

/// 单个章节的离线缓存任务
class CacheTask {
  CacheTask({
    required this.id,
    required this.title,
    required this.cover,
    required this.urls,
    required this.createdAt,
    this.done = 0,
    this.bytes = 0,
    this.status = CacheStatus.downloading,
  });

  final String id;
  final String title;
  final String cover;
  final List<String> urls;
  final String createdAt;
  int done;
  int bytes;
  CacheStatus status;

  int get total => urls.length;
  double get progress => total == 0 ? 0 : done / total;

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'title': title,
        'cover': cover,
        'urls': json.encode(urls),
        'done': done,
        'bytes': bytes,
        'status': status.name,
        'created_at': createdAt,
      };

  factory CacheTask.fromDb(Map<String, dynamic> row) => CacheTask(
        id: row['id'] as String,
        title: row['title'] as String,
        cover: row['cover'] as String? ?? '',
        urls: (json.decode(row['urls'] as String) as List)
            .map((e) => e.toString())
            .toList(),
        done: row['done'] as int? ?? 0,
        bytes: row['bytes'] as int? ?? 0,
        status: CacheStatus.values.firstWhere(
          (e) => e.name == row['status'],
          orElse: () => CacheStatus.paused,
        ),
        createdAt: row['created_at'] as String? ?? '',
      );
}

/// 单个任务的下载工作器：持有可复用的 HttpClient，支持取消在途请求
class _TaskWorker {
  HttpClient? _client;
  bool _cancelled = false;

  bool get cancelled => _cancelled;

  HttpClient get client => _client ??= HttpClient()
    ..connectionTimeout = _connectTimeout
    ..idleTimeout = const Duration(seconds: 15);

  void cancel() {
    _cancelled = true;
    final client = _client;
    _client = null;
    client?.close(force: true);
  }

  void dispose() {
    final client = _client;
    _client = null;
    client?.close(force: true);
  }
}

const _connectTimeout = Duration(seconds: 20);
const _responseTimeout = Duration(seconds: 30);
const _readTimeout = Duration(seconds: 30);

/// 漫画离线缓存管理器（单例）：
/// 把章节图片下载到应用私有目录，并把任务元数据持久化到 SQLite。
/// 下载在后台进行，离开阅读页不会中断；应用重启后自动恢复未完成任务。
class MangaCache extends ChangeNotifier {
  MangaCache._();

  static final MangaCache instance = MangaCache._();

  static const _table = 'cache_tasks';
  static const _concurrency = 3;

  Database? _db;
  Directory? _rootDir;
  final Map<String, CacheTask> _tasks = {};
  final Map<String, _TaskWorker> _workers = {};
  Future<void>? _initFuture;

  List<CacheTask> get tasks => _tasks.values.toList();

  CacheTask? taskOf(String id) => _tasks[id];

  Future<void> init() => _initFuture ??= _doInit();

  Future<void> _doInit() async {
    final support = await getApplicationSupportDirectory();
    final root =
        Directory('${support.path}${Platform.pathSeparator}manga_cache');
    if (!await root.exists()) await root.create(recursive: true);
    _rootDir = root;

    final db = await openDatabase(
      '${await getDatabasesPath()}/comic_cache.db',
      version: 1,
      onCreate: (db, version) => db.execute('''
        CREATE TABLE $_table (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          cover TEXT NOT NULL DEFAULT '',
          urls TEXT NOT NULL,
          done INTEGER NOT NULL DEFAULT 0,
          bytes INTEGER NOT NULL DEFAULT 0,
          status TEXT NOT NULL DEFAULT 'downloading',
          created_at TEXT NOT NULL DEFAULT ''
        )
      '''),
    );
    _db = db;

    // 启动时只读取任务元数据，不做逐页磁盘扫描，避免阻塞首帧
    final rows = await db.query(_table, orderBy: 'created_at DESC');
    for (final row in rows) {
      final task = CacheTask.fromDb(row);
      _tasks[task.id] = task;
    }
    notifyListeners();

    // 首帧后再按磁盘实际文件校正进度并恢复未完成任务的后台下载
    final pending = _tasks.values.toList();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_restoreTasks(pending).catchError((Object e, StackTrace st) {
        debugPrint('[cache] 恢复缓存任务失败: $e');
      }));
    });
  }

  Future<void> _restoreTasks(List<CacheTask> tasks) async {
    for (final task in tasks) {
      if (_tasks[task.id] != task || _workers.containsKey(task.id)) continue;
      await _recalcFromDisk(task);
      await _save(task);
    }
    notifyListeners();

    for (final task in tasks) {
      if (_tasks[task.id] != task) continue;
      if (task.status == CacheStatus.downloading) {
        if (task.total > 0 && task.done >= task.total) {
          task.status = CacheStatus.completed;
          await _save(task);
          notifyListeners();
        } else {
          _start(task);
        }
      }
    }
  }

  Future<void> _recalcFromDisk(CacheTask task) async {
    int done = 0;
    int bytes = 0;
    for (int i = 0; i < task.urls.length; i++) {
      final file = File(_filePath(task.id, i));
      if (await file.exists()) {
        done++;
        bytes += await file.length();
      }
    }
    task.done = done;
    task.bytes = bytes;
    if (task.status != CacheStatus.paused &&
        task.total > 0 &&
        done >= task.total) {
      task.status = CacheStatus.completed;
    }
  }

  String _dirName(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  String _dirPath(String id) =>
      '${_rootDir!.path}${Platform.pathSeparator}${_dirName(id)}';

  String _filePath(String id, int index) =>
      '${_dirPath(id)}${Platform.pathSeparator}$index.img';

  /// 已缓存到本地的图片路径，未缓存返回 null（阅读页用于离线加载）
  String? localPath(String id, int index) {
    if (_rootDir == null) return null;
    final path = _filePath(id, index);
    if (File(path).existsSync()) return path;
    return null;
  }

  /// 加入缓存队列并在后台开始下载；已存在时直接返回原任务
  Future<CacheTask> addTask({
    required String id,
    required String title,
    required String cover,
    required List<String> urls,
  }) async {
    await init();
    final existing = _tasks[id];
    if (existing != null) return existing;
    final task = CacheTask(
      id: id,
      title: title,
      cover: cover,
      urls: List<String>.unmodifiable(urls),
      createdAt: _formatDate(),
    );
    _tasks[id] = task;
    await _save(task);
    notifyListeners();
    _start(task);
    return task;
  }

  Future<void> pause(String id) async {
    final task = _tasks[id];
    if (task == null || task.status != CacheStatus.downloading) return;
    task.status = CacheStatus.paused;
    _workers[id]?.cancel();
    await _save(task);
    notifyListeners();
  }

  Future<void> resume(String id) async {
    final task = _tasks[id];
    if (task == null || task.status != CacheStatus.paused) return;
    task.status = CacheStatus.downloading;
    await _save(task);
    notifyListeners();
    _start(task);
  }

  Future<void> remove(String id) async {
    await init();
    final task = _tasks.remove(id);
    if (task == null) return;
    // 先置为暂停并取消在途请求，再删文件与记录
    task.status = CacheStatus.paused;
    _workers[id]?.cancel();
    notifyListeners();
    try {
      final dir = Directory(_dirPath(id));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('[cache] 删除缓存目录失败 $id: $e');
    }
    await _db!.delete(_table, where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  Future<void> _save(CacheTask task) async {
    final db = _db;
    // 任务已被删除时不再回写，避免下载线程把记录重新插回数据库
    if (db == null || _tasks[task.id] != task) return;
    await db.insert(_table, task.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  void _start(CacheTask task) {
    if (_workers.containsKey(task.id)) return;
    final worker = _TaskWorker();
    _workers[task.id] = worker;
    _run(task, worker).catchError((Object e, StackTrace st) async {
      // 意外异常统一转为已暂停，避免未处理错误和无限重启
      debugPrint('[cache] 下载循环异常 ${task.id}: $e');
      if (_tasks[task.id] == task && task.status == CacheStatus.downloading) {
        task.status = CacheStatus.paused;
        await _save(task);
        notifyListeners();
      }
    }).whenComplete(() {
      if (_workers[task.id] == worker) _workers.remove(task.id);
      // 极端时序：下载线程刚退出时任务被恢复，此时确保重新拉起下载
      if (_tasks[task.id] == task && task.status == CacheStatus.downloading) {
        _start(task);
      }
    });
  }

  Future<void> _run(CacheTask task, _TaskWorker worker) async {
    try {
      if (task.status != CacheStatus.downloading) return;
      final dir = Directory(_dirPath(task.id));
      if (!await dir.exists()) await dir.create(recursive: true);

      while (!worker.cancelled &&
          task.status == CacheStatus.downloading &&
          _tasks[task.id] == task) {
        final missing = <int>[];
        for (int i = 0; i < task.urls.length; i++) {
          if (!await File(_filePath(task.id, i)).exists()) missing.add(i);
        }
        if (missing.isEmpty) {
          task.status = CacheStatus.completed;
          await _save(task);
          notifyListeners();
          return;
        }
        final pool = Pool(_concurrency);
        bool failed = false;
        await Future.wait(missing.map((index) => pool.withResource(() async {
              if (failed ||
                  worker.cancelled ||
                  task.status != CacheStatus.downloading ||
                  _tasks[task.id] != task) {
                return;
              }
              final target = _filePath(task.id, index);
              try {
                final size =
                    await _download(worker.client, task.urls[index], target);
                if (_tasks[task.id] != task) {
                  // 下载途中任务被删除：清理刚写入的文件
                  try {
                    await File(target).delete();
                  } catch (_) {}
                  return;
                }
                task.done += 1;
                task.bytes += size;
                await _save(task);
                notifyListeners();
              } catch (e) {
                if (worker.cancelled ||
                    _tasks[task.id] != task ||
                    task.status != CacheStatus.downloading) {
                  // 暂停或删除导致的取消，不计为下载失败
                  return;
                }
                debugPrint('[cache] 下载失败 ${task.urls[index]}: $e');
                failed = true;
              }
            })));
        if (failed) {
          if (_tasks[task.id] == task &&
              task.status == CacheStatus.downloading) {
            // 网络异常或超时：暂停任务，用户可手动继续重试
            task.status = CacheStatus.paused;
            await _save(task);
            notifyListeners();
          }
          return;
        }
        // 若本轮被暂停又恢复导致有页被跳过，循环会重新计算缺失页并继续
      }
    } finally {
      worker.dispose();
    }
  }

  Future<int> _download(
      HttpClient client, String url, String targetPath) async {
    final request = await client.getUrl(Uri.parse(url)).timeout(_connectTimeout);
    imageHeadersFor(url).forEach((key, value) {
      request.headers.set(key, value);
    });
    final response = await request.close().timeout(_responseTimeout);
    if (response.statusCode != HttpStatus.ok) {
      try {
        await response.drain<void>().timeout(_readTimeout);
      } catch (_) {}
      throw HttpException('HTTP ${response.statusCode}');
    }
    final tmp = File('$targetPath.tmp');
    final sink = tmp.openWrite();
    int size = 0;
    try {
      await for (final chunk in response.timeout(_readTimeout)) {
        size += chunk.length;
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      await tmp.rename(targetPath);
      return size;
    } catch (e) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }
}

String _formatDate() => DateTime.now().toString().substring(0, 19);
