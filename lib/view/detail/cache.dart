import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../utils/api.dart';
import '../../utils/cache_manager.dart';
import '../../utils/request.dart';
import 'detail.dart';

/// 缓存列表筛选分类
enum _CacheFilter { all, downloading, paused, completed }

class CacheManagementPage extends StatefulWidget {
  const CacheManagementPage({super.key});

  @override
  State<CacheManagementPage> createState() => _CacheManagementPageState();
}

class _CacheManagementPageState extends State<CacheManagementPage> {
  _CacheFilter _filter = _CacheFilter.all;

  /// 0 最近缓存 1 名称 2 大小
  int _sortIndex = 0;

  int _countOf(CacheStatus status) =>
      MangaCache.instance.tasks.where((t) => t.status == status).length;

  List<CacheTask> _visibleTasks() {
    final all = MangaCache.instance.tasks;
    final list = all.where((t) {
      switch (_filter) {
        case _CacheFilter.all:
          return true;
        case _CacheFilter.downloading:
          return t.status == CacheStatus.downloading;
        case _CacheFilter.paused:
          return t.status == CacheStatus.paused;
        case _CacheFilter.completed:
          return t.status == CacheStatus.completed;
      }
    }).toList();
    switch (_sortIndex) {
      case 1:
        list.sort((a, b) => a.title.compareTo(b.title));
        break;
      case 2:
        list.sort((a, b) => b.bytes.compareTo(a.bytes));
        break;
      default:
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    }
    return list;
  }

  String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  String _statusText(CacheTask task) {
    switch (task.status) {
      case CacheStatus.downloading:
        return 'cacheStatusCaching'
            .trParams({'n': '${task.done}', 't': '${task.total}'});
      case CacheStatus.paused:
        return 'cacheStatusPaused'
            .trParams({'n': '${task.done}', 't': '${task.total}'});
      case CacheStatus.completed:
        return 'cacheStatusCompleted'.trParams({'n': '${task.done}'});
    }
  }

  String _footerText(CacheTask task) => 'cacheFooter'.trParams({
        'c': '1',
        'n': '${task.done}',
        't': '${task.total}',
        's': _formatSize(task.bytes),
      });

  Future<void> _onMenu(String action, CacheTask task) async {
    final cache = MangaCache.instance;
    switch (action) {
      case 'pause':
        await cache.pause(task.id);
        break;
      case 'resume':
        await cache.resume(task.id);
        break;
      case 'delete':
        await _confirmDelete(task);
        break;
    }
  }

  Future<void> _confirmDelete(CacheTask task) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('cacheDeleteTip'.tr),
        content: Text(task.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('deleteTipCancel'.tr),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('deleteTipConfirm'.tr,
                style: const TextStyle(color: Colors.grey)),
          ),
        ],
      ),
    );
    if (ok == true) await MangaCache.instance.remove(task.id);
  }

  /// 点击卡片进入阅读（已缓存页优先从本地读取）
  void _openTask(CacheTask task) {
    Get.to(
      () => ComicDetail(
        list: task.urls,
        initIndex: 0,
        options: ChapterItemProp(
          id: task.id,
          title: task.title,
          image: task.cover,
        ),
      ),
      transition: Transition.zoom,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Text('cacheManga'.tr),
        actions: [
          PopupMenuButton<int>(
            icon: const Icon(Icons.filter_list),
            tooltip: 'cacheSort'.tr,
            initialValue: _sortIndex,
            onSelected: (v) => setState(() => _sortIndex = v),
            itemBuilder: (context) => [
              PopupMenuItem(value: 0, child: Text('cacheSortRecent'.tr)),
              PopupMenuItem(value: 1, child: Text('cacheSortTitle'.tr)),
              PopupMenuItem(value: 2, child: Text('cacheSortSize'.tr)),
            ],
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: MangaCache.instance,
        builder: (context, _) {
          final all = MangaCache.instance.tasks;
          final visible = _visibleTasks();
          return Column(
            children: [
              _buildFilterBar(all.length),
              Expanded(
                child: all.isEmpty
                    ? _buildEmpty('cacheEmpty'.tr)
                    : visible.isEmpty
                        ? _buildEmpty('cacheEmptyFilter'.tr)
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                            itemCount: visible.length,
                            itemBuilder: (context, index) =>
                                _buildCard(visible[index]),
                          ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFilterBar(int total) {
    final filters = <(_CacheFilter, String, int)>[
      (_CacheFilter.all, 'cacheAll'.tr, total),
      (_CacheFilter.downloading, 'cacheDownloading'.tr,
          _countOf(CacheStatus.downloading)),
      (_CacheFilter.paused, 'cachePaused'.tr, _countOf(CacheStatus.paused)),
      (_CacheFilter.completed, 'cacheCompleted'.tr,
          _countOf(CacheStatus.completed)),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Row(
        children: filters
            .map((item) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _buildChip(
                    label: item.$2,
                    count: item.$3,
                    selected: _filter == item.$1,
                    onTap: () => setState(() => _filter = item.$1),
                  ),
                ))
            .toList(),
      ),
    );
  }

  Widget _buildChip({
    required String label,
    required int count,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? scheme.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? Colors.transparent : scheme.outlineVariant,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Icon(Icons.check, size: 16, color: fg),
              ),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: fg,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            if (count > 0)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 14,
                    color: fg,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty(String text) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.download_for_offline_outlined,
              size: 64, color: scheme.outline),
          const SizedBox(height: 12),
          Text(text, style: TextStyle(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _buildCard(CacheTask task) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final completed = task.status == CacheStatus.completed;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: scheme.primaryContainer.withValues(alpha: isDark ? 0.18 : 0.35),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openTask(task),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 72,
                    height: 100,
                    child: CachedNetworkImage(
                      imageUrl: task.cover,
                      httpHeaders: imageHeadersFor(task.cover),
                      fit: BoxFit.cover,
                      errorWidget: (context, url, error) =>
                          const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              task.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                height: 1.3,
                              ),
                            ),
                          ),
                          PopupMenuButton<String>(
                            icon: const Icon(Icons.more_vert, size: 20),
                            iconSize: 20,
                            padding: EdgeInsets.zero,
                            tooltip: '',
                            onSelected: (action) => _onMenu(action, task),
                            itemBuilder: (context) => [
                              if (task.status == CacheStatus.downloading)
                                PopupMenuItem(
                                    value: 'pause',
                                    child: Text('cachePause'.tr)),
                              if (task.status == CacheStatus.paused)
                                PopupMenuItem(
                                    value: 'resume',
                                    child: Text('cacheResume'.tr)),
                              PopupMenuItem(
                                  value: 'delete',
                                  child: Text('cacheDelete'.tr)),
                            ],
                          ),
                        ],
                      ),
                      Text(
                        _statusText(task),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (!completed)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 6),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: task.progress,
                              minHeight: 5,
                              backgroundColor:
                                  scheme.primary.withValues(alpha: 0.15),
                              valueColor:
                                  AlwaysStoppedAnimation<Color>(scheme.primary),
                            ),
                          ),
                        )
                      else
                        const SizedBox(height: 8),
                      Text(
                        _footerText(task),
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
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
