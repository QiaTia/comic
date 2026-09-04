import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

class HistoryItem {
  final String id;
  final String title;
  final String image;
  final int? index;
  final List<String> list;
  final String createdAt;
  /// 第一次打开时间
  final String firstOpenedAt;
  /// 最后一次打开时间（列表按此倒序）
  final String lastOpenedAt;

  HistoryItem(Map<String, dynamic> json)
      : title = json['title'],
        id = json['id'],
        createdAt = json['created_at'] ?? json['creat_at'] ?? '',
        index = json['index'] ?? 0,
        list = (json['list'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .toList(),
        image = json['image'],
        firstOpenedAt = json['first_opened_at'] ?? '',
        lastOpenedAt = json['last_opened_at'] ?? '';

  HistoryItem.fromDb(Map<String, dynamic> row)
      : id = row['id'] as String,
        title = row['title'] as String,
        image = row['image'] as String,
        index = row['chapter_index'] as int?,
        list = (json.decode(row['image_list'] as String) as List)
            .map((e) => e.toString())
            .toList(),
        createdAt = row['created_at'] as String? ?? '',
        firstOpenedAt = row['first_opened_at'] as String? ?? '',
        lastOpenedAt = row['last_opened_at'] as String? ?? '';

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'title': title,
        'image': image,
        'chapter_index': index ?? 0,
        'image_list': json.encode(list),
        'created_at': createdAt,
        'first_opened_at': firstOpenedAt,
        'last_opened_at': lastOpenedAt,
      };
}

class Storage {
  Database? _db;
  /// 旧版 SharedPreferences 历史记录的键名
  static const String _legacyKey = 'history';
  static const String _table = 'history';

  /// 打开数据库，首次访问时自动执行旧数据迁移
  Future<Database> _initDb() async {
    if (_db != null) return _db!;
    _db = await openDatabase(
      '${await getDatabasesPath()}/comic_history.db',
      version: 1,
      onCreate: (db, version) => db.execute('''
        CREATE TABLE history (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          image TEXT NOT NULL,
          chapter_index INTEGER NOT NULL DEFAULT 0,
          image_list TEXT NOT NULL,
          created_at TEXT NOT NULL DEFAULT '',
          first_opened_at TEXT NOT NULL DEFAULT '',
          last_opened_at TEXT NOT NULL DEFAULT ''
        )
      '''),
    );
    await _migrateFromPrefs();
    return _db!;
  }

  /// 数据迁移程序：SharedPreferences -> SQLite
  /// 流程：全量读取 -> 逐条解析 -> 批量写入 -> 校验条数与 id -> 校验通过才删除旧 KV 数据。
  /// 任一环节失败都保留旧数据，下次启动重试。
  Future<void> _migrateFromPrefs() async {
    final db = _db!;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_legacyKey);
    if (raw == null || raw.isEmpty) return;

    // 旧列表顺序即打开顺序（最新在末尾），倒序生成单调递减的时间戳，
    // 保证迁移后按 last_opened_at 排序与原列表顺序完全一致
    final now = DateTime.now();
    final items = <HistoryItem>[];
    for (var i = 0; i < raw.length; i++) {
      final Map<String, dynamic> map;
      try {
        map = json.decode(raw[i]) as Map<String, dynamic>;
      } catch (e) {
        debugPrint('[history] 迁移中止: 第 $i 条旧记录解析失败($e)，保留旧数据待重试');
        return;
      }
      final fallback = _formatDate(now.subtract(Duration(seconds: raw.length - i)));
      map['last_opened_at'] ??= fallback;
      map['first_opened_at'] ??= map['last_opened_at'];
      items.add(HistoryItem(map));
    }

    final batch = db.batch();
    for (var item in items) {
      batch.insert(_table, item.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);

    // 校验：写入行数一致且所有旧 id 均已入库，才删除旧 KV 数据
    final count =
        Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $_table'));
    final idsInDb = (await db.query(_table, columns: ['id']))
        .map((row) => row['id'] as String)
        .toSet();
    final ok = count != null &&
        count >= items.length &&
        items.every((item) => idsInDb.contains(item.id));
    if (ok) {
      await prefs.remove(_legacyKey);
      debugPrint('[history] 迁移完成: ${items.length} 条记录已迁入 SQLite，旧 KV 数据已清除');
    } else {
      debugPrint('[history] 迁移校验失败，保留旧 KV 数据待下次重试');
    }
  }

  /// 获取全部历史记录（按最后打开时间倒序）
  Future<List<HistoryItem>> getList() async {
    final db = await _initDb();
    final rows = await db.query(_table, orderBy: 'last_opened_at DESC');
    return rows.map(HistoryItem.fromDb).toList();
  }

  /// 分页获取历史记录（按最后打开时间倒序）
  Future<List<HistoryItem>> getRange(int offset, int limit) async {
    final db = await _initDb();
    final rows = await db.query(_table,
        orderBy: 'last_opened_at DESC', limit: limit, offset: offset);
    return rows.map(HistoryItem.fromDb).toList();
  }

  /// 保存项目到历史记录（打开漫画时调用）
  /// 已有记录保留首次打开时间和创建时间，刷新最后打开时间
  Future<void> save({
    required String id,
    required String title,
    required String image,
    int? index = 0,
    required List<String> images,
  }) async {
    final db = await _initDb();
    final now = _formatDate();
    final existing = await db
        .query(_table, where: 'id = ?', whereArgs: [id], limit: 1);
    final old = existing.isNotEmpty ? HistoryItem.fromDb(existing.first) : null;
    final item = HistoryItem({
      'id': id,
      'title': title,
      'image': image,
      'list': images,
      'index': index,
      'created_at': old?.createdAt ?? now,
      'first_opened_at': old?.firstOpenedAt ?? now,
      'last_opened_at': now,
    });
    await db.insert(_table, item.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// 更新阅读进度（翻页时调用），同时刷新最后打开时间
  Future<void> saveIndex({required String id, required int index}) async {
    final db = await _initDb();
    await db.update(
      _table,
      {'chapter_index': index, 'last_opened_at': _formatDate()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 仅刷新最后打开时间（从历史记录进入时调用）
  Future<void> touch(String id) async {
    final db = await _initDb();
    await db.update(
      _table,
      {'last_opened_at': _formatDate()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 删除历史记录
  Future<void> removeItem(String id) async {
    final db = await _initDb();
    await db.delete(_table, where: 'id = ?', whereArgs: [id]);
  }

  /// 清除本地存储
  Future<void> clear() async {
    final db = await _initDb();
    await db.delete(_table);
  }
}

/// 格式化为可按字典序比较的时间串：yyyy-MM-dd HH:mm:ss
String _formatDate([DateTime? dateTime]) {
  return (dateTime ?? DateTime.now()).toString().substring(0, 19);
}

Storage historyStorage = Storage();
