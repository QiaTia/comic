import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:layout/layout.dart';
import '../utils/api.dart';
import '../utils/request.dart';

class GridPhotoList extends StatefulWidget {
  const GridPhotoList({Key? key, required this.list}) : super(key: key);
  final List<ChapterItemProp> list;
  @override
  State<GridPhotoList> createState() => __GridPhotoList();
}

class __GridPhotoList extends State<GridPhotoList> {
  @override
  Widget build(BuildContext context) {
    /// 计算间距
    final double padding = context.layout.value(
      xs: 8,  // sm value will be like xs 0.0
      md: 12, // lg value will be like md 24.0
      xl: 14
    );
    /// 计算列数
    final int crossAxisCount = context.layout.value(
      xs: 2,
      sm: 3,
      md: 4,
      lg: 6,
    );
    return GridView.count(
      restorationId: 'grid_view_demo_grid_offset',
      crossAxisCount: crossAxisCount,
      mainAxisSpacing: padding,
      crossAxisSpacing: padding,
      padding: EdgeInsets.all(padding),
      childAspectRatio: 1,
      children: widget.list
        .map((item) => _GridPhotoItem(item: item)).toList(),
    );
  }
}

class _GridPhotoItem extends StatelessWidget {
  const _GridPhotoItem({
    Key? key,
    required this.item,
  }) : super(key: key);

  final ChapterItemProp item;

  @override
  Widget build(BuildContext context) {
    final Widget image = Material(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      clipBehavior: Clip.antiAlias,
      child: Hero(
        tag: item.image, 
        child: CachedNetworkImage(
          imageUrl: item.image,
          httpHeaders: imageHeadersFor(item.image),
          fit: BoxFit.cover,
          progressIndicatorBuilder: (context, url, downloadProgress) =>
              CircularProgressIndicator(value: downloadProgress.progress),
          errorWidget: (context, url, error) => const Icon(Icons.error),
        )),
    );

    return InkWell(
        onTap: () {
          Navigator.pushNamed(context, '/detail', arguments: item);
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Stack(
            children: [
              Positioned.fill(child: image),
              // 底部渐变标题栏
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.black87, Colors.black38, Colors.transparent],
                      stops: [0.0, 0.7, 1.0],
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 20, 8, 7),
                    child: _GridTitleText(item.title),
                  ),
                ),
              ),
            if (item.total != null && item.total!.isNotEmpty)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    item.total!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ));
  }
}

class _GridTitleText extends StatelessWidget {
  const _GridTitleText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: text,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
          shadows: [
            Shadow(color: Colors.black38, blurRadius: 2, offset: Offset(0, 1)),
          ],
        ),
      ),
    );
  }
}
