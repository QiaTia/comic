import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../utils/historyStorage.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'detail.dart';
import '../../utils/api.dart';

class ComicHistory extends StatefulWidget {
  const ComicHistory({super.key});
  @override
  State<ComicHistory> createState() => _ComicHistory();
}

class _ComicHistory extends State<ComicHistory> {
  List<HistoryItem> list = [];
  final ScrollController _controller = ScrollController();
  /// 分页大小
  static const int _pageSize = 20;
  /// 是否加载中（首页/下一页/刷新）
  bool _loading = false;
  /// 是否还有更多数据
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
    _loadFirst();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 滚动接近底部时加载下一页
  void _onScroll() {
    if (!_loading && _hasMore && _controller.position.extentAfter < 300) {
      _loadMore();
    }
  }

  /// 加载第一页
  Future<void> _loadFirst() async {
    _loading = true;
    final items = await historyStorage.getRange(0, _pageSize);
    if (!mounted) {
      _loading = false;
      return;
    }
    setState(() {
      list = items;
      _loading = false;
      _hasMore = items.length == _pageSize;
    });
  }

  /// 加载下一页
  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    _loading = true;
    setState(() {}); // 显示底部加载动画
    // 以当前已加载条数为偏移，删除记录后也不会漏读/重读
    final items = await historyStorage.getRange(list.length, _pageSize);
    if (!mounted) {
      _loading = false;
      return;
    }
    setState(() {
      list.addAll(items);
      _loading = false;
      _hasMore = items.length == _pageSize;
    });
  }

  /// 刷新当前已加载的数据（返回自阅读页后同步最新进度与排序）
  Future<void> _refresh() async {
    if (_loading) return;
    _loading = true;
    final count = list.length;
    final items = await historyStorage.getRange(0, count);
    if (!mounted) {
      _loading = false;
      return;
    }
    setState(() {
      list = items;
      _loading = false;
      // 数据总量少于已加载数（如别处被删）时不再尝试翻页
      if (items.length < count) _hasMore = false;
    });
  }

  /// 删所有历史记录
  void onRemoveAll() async {
   await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('deleteTip'.tr),
        actions: [
          TextButton(
            onPressed: () async {
              await historyStorage.clear();
              setState(() {
                list = [];
                _hasMore = false;
              });
              Get.back();
              },
            child: Text('deleteTipConfirm'.tr,
                style: const TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () {
              Get.back();
              // 关闭对话框
            },
            child: Text('deleteTipCancel'.tr),
          )
        ],
      ),
    );
  }
  /// 删除历史记录
  void onDelete(HistoryItem item) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('deleteTheTip'.tr),
        content: Text(item.title),
        actions: [
          TextButton(
            onPressed: () async {
              await historyStorage.removeItem(item.id);
              setState(() {
                list.removeWhere((e) => e.id == item.id);
              });
              Get.back();
            },
            child: Text('deleteTipConfirm'.tr,
                style: const TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () {
              Get.back();
              // 关闭对话框
            },
            child: Text('deleteTipCancel'.tr),
          )
        ],
      ),
    );
  }
  /// 去历史记录详情
  void onDetail(HistoryItem item) async {
    // 记录最后打开时间，返回后该记录按最新打开时间置顶
    await historyStorage.touch(item.id);
    var nextPage = ComicDetail(
      list: item.list,
      initIndex: item.index ?? 0,
      options: ChapterItemProp(
          id: item.id,
          title: item.title,
          image: item.image),
    );
    await Get.to(() => nextPage, transition: Transition.zoom);
    /// 回来之后刷新已加载的数据，同步最新阅读进度
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('history'.tr),
        actions: [
          IconButton(
              onPressed: onRemoveAll,
              tooltip: 'clear'.tr,
              icon: const Icon(Icons.clear_all_outlined))
        ],
      ),
      body: list.isEmpty && _loading
          ? const Center(child: CircularProgressIndicator())
          : list.isNotEmpty
              ? ListView.builder(
                  controller: _controller,
                  padding: const EdgeInsets.all(8),
                  itemBuilder: (context, index) => index == list.length
                      ? Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: _loading
                              ? const SizedBox(
                                  height: 22,
                                  width: 22,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Text('tipRecordEmpty'.tr,
                                  style: const TextStyle(color: Colors.grey)),
                        )
                      : ListTile(
                          onTap: () => onDetail(list[index]),
                          onLongPress: () => onDelete(list[index]),
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 8),
                          title: Text(list[index].title),
                          subtitle: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                  list[index].lastOpenedAt.isNotEmpty
                                      ? list[index].lastOpenedAt
                                      : list[index].createdAt,
                                  style: const TextStyle(color: Colors.grey)),
                              Text(
                                  "${list[index].index ?? 0}/${list[index].list.length}",
                                  style: const TextStyle(color: Colors.grey))
                            ],
                          ),
                          leading: Hero(
                            tag: list[index].image,
                            child:  CachedNetworkImage(
                            imageUrl: list[index].image,
                            fit: BoxFit.cover,
                            progressIndicatorBuilder:
                                (context, url, downloadProgress) =>
                                    CircularProgressIndicator(
                                        value: downloadProgress.progress),
                            errorWidget: (context, url, error) =>
                                const Icon(Icons.error),
                          ))
                        ),
                  itemCount: list.length + 1)
              : Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('tipEmptyRecord'.tr),
                ),
    );
  }
}
