import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../logic/plural.dart';
import '../services/roboflow_debug_dump.dart';
import '../services/vision_image_header.dart';
import '../services/vision_parser.dart';
import 'rummikub_tiles.dart';
import 'tabletop.dart';

/// The recognition photos over the correction screen, each tile marked with
/// what it was read as. The sheet is only as large as the photos: they lie
/// side by side or one above the other, whichever shows them larger. A phone
/// held upright shows one at a time, as wide as the screen, with a switch
/// between them. Pinch or scroll zooms in on a photo.
class RecognitionPhotos extends StatefulWidget {
  const RecognitionPhotos({
    super.key,
    required this.dump,
    this.selectedTileId,
    this.isUncertain,
    this.onTapTile,
  });

  final RoboflowDebugDump dump;
  final String? selectedTileId;
  final bool Function(String tileId)? isUncertain;
  final ValueChanged<String>? onTapTile;

  @override
  State<RecognitionPhotos> createState() => _RecognitionPhotosState();
}

class _Photo {
  _Photo(this.name, this.jpeg, this.detections);

  final String name;
  final Uint8List jpeg;
  final List<TileDetection> detections;

  /// In pixels; null until it is known, or when the photo cannot be read.
  Size? size;

  double get ratio => size?.aspectRatio ?? 4 / 3;
}

class _RecognitionPhotosState extends State<RecognitionPhotos> {
  static const _pad = 16.0;
  static const _gap = 20.0;
  static const _captionHeight = 48.0;

  /// Narrower screens show one photo at a time.
  static const _bothFrom = 600.0;

  late final List<_Photo> _photos = [
    for (final photo in [
      _Photo('Table', widget.dump.tableJpeg, widget.dump.tableDetections),
      _Photo('Rack', widget.dump.rackJpeg, widget.dump.rackDetections),
    ])
      if (photo.detections.isNotEmpty) photo,
  ];

  /// The photo a phone shows: the one with the marked tile, else the first.
  late int _shown = math.max(
    0,
    _photos.indexWhere(
      (photo) => photo.detections.any(
        (d) => d.id != null && d.id == widget.selectedTileId,
      ),
    ),
  );

  @override
  void initState() {
    super.initState();
    for (final photo in _photos) {
      photoSize(photo.jpeg).then((size) {
        if (mounted) setState(() => photo.size = size);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final margin = screen.width < _bothFrom ? 12.0 : 24.0;
    // What is left for the photos and their captions.
    final room = Size(
      screen.width - safe.horizontal - 2 * (margin + _pad),
      screen.height - safe.vertical - 2 * margin - _pad,
    );
    final single = screen.width < _bothFrom && _photos.length > 1;
    // Centered for the higher photo and held by its top, so the switch stays
    // under the finger while the sheet fits each photo.
    final top = !single
        ? margin
        : math.max(
            margin,
            (screen.height -
                    safe.vertical -
                    _captionHeight -
                    _pad -
                    _photos.map((p) => _fit(p, room).height).reduce(math.max)) /
                2,
          );
    return Dialog(
      key: const ValueKey('photos-dialog'),
      alignment: single ? Alignment.topCenter : null,
      backgroundColor: TableColors.cream,
      surfaceTintColor: Colors.transparent,
      insetPadding: EdgeInsets.fromLTRB(margin, top, margin, margin),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(_pad, 0, _pad, _pad),
          child: _photos.isEmpty
              ? _empty()
              : single
                  ? _oneAtATime(room)
                  : _together(room),
        ),
      ),
    );
  }

  Widget _empty() => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Flexible(
            child: Padding(
              padding: EdgeInsets.only(top: 16),
              child: Text(
                'No tiles were found in the photos.',
                style: TextStyle(color: TableColors.ink, fontSize: 15),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Padding(padding: const EdgeInsets.only(top: 16), child: _close()),
        ],
      );

  /// Every photo at once, laid out so they are as large as they can be.
  Widget _together(Size room) {
    final ratios = [for (final photo in _photos) photo.ratio];
    final gaps = (_photos.length - 1) * _gap;
    // Side by side they share a height, one above the other a width.
    final across = ratios.reduce((a, b) => a + b);
    final height = math.max(
      1.0,
      math.min(room.height - _captionHeight, (room.width - gaps) / across),
    );
    final down = ratios.fold(0.0, (sum, ratio) => sum + 1 / ratio);
    final width = math.max(
      1.0,
      math.min(
        room.width,
        (room.height - gaps - _photos.length * _captionHeight) / down,
      ),
    );
    final row = height * height * across >= width * width * down;
    final panes = [
      for (final (i, photo) in _photos.indexed) ...[
        if (i > 0) const SizedBox.square(dimension: _gap),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: row ? height * photo.ratio : width,
              height: _captionHeight,
              child: Row(
                children: [
                  Expanded(child: _caption(photo)),
                  // In the sheet's top right corner.
                  if (i == (row ? _photos.length - 1 : 0)) _close(),
                ],
              ),
            ),
            _photo(
              photo,
              row
                  ? Size(height * photo.ratio, height)
                  : Size(width, width / photo.ratio),
            ),
          ],
        ),
      ],
    ];
    return row
        ? Row(mainAxisSize: MainAxisSize.min, children: panes)
        : Column(mainAxisSize: MainAxisSize.min, children: panes);
  }

  /// The largest [photo] can be on its own.
  Size _fit(_Photo photo, Size room) {
    final width = math.min(
      room.width,
      (room.height - _captionHeight) * photo.ratio,
    );
    return Size(width, width / photo.ratio);
  }

  Widget _oneAtATime(Size room) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: _captionHeight,
          child: Row(
            children: [
              for (final (i, photo) in _photos.indexed)
                Expanded(
                  child: _Tab(
                    key: ValueKey('show-${photo.name}'),
                    selected: i == _shown,
                    onTap: () => setState(() => _shown = i),
                    child: _caption(photo, brief: true),
                  ),
                ),
              const SizedBox(width: 8),
              _close(),
            ],
          ),
        ),
        SizedBox(
          width: room.width,
          child: Center(
            heightFactor: 1,
            child: _photo(_photos[_shown], _fit(_photos[_shown], room)),
          ),
        ),
      ],
    );
  }

  Widget _close() => IconButton(
        key: const ValueKey('close-photos'),
        tooltip: 'Close',
        color: TableColors.ink,
        icon: const Icon(Icons.close),
        onPressed: () => Navigator.pop(context),
      );

  /// "Table  21 tiles"; with [brief] only the number.
  Widget _caption(_Photo photo, {bool brief = false}) => Text.rich(
        TextSpan(
          text: photo.name,
          style: const TextStyle(
            color: TableColors.ink,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
          children: [
            TextSpan(
              text: brief
                  ? '  ${photo.detections.length}'
                  : '  ${countOf(photo.detections.length, 'tile')}',
              style: const TextStyle(
                color: TableColors.muted,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );

  Widget _photo(_Photo photo, Size size) => ClipRRect(
        key: ValueKey('photo-${photo.name}'),
        borderRadius: BorderRadius.circular(12),
        child: SizedBox.fromSize(
          size: size,
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 6,
            child: DetectionPhoto(
              jpeg: photo.jpeg,
              photoSize: photo.size,
              detections: photo.detections,
              selectedTileId: widget.selectedTileId,
              isUncertain: widget.isUncertain,
              onTapTile: widget.onTapTile,
            ),
          ),
        ),
      );
}

/// One side of the switch between the photos on a phone.
class _Tab extends StatelessWidget {
  const _Tab({
    super.key,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? TableColors.tan : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Container(
              height: 40,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: child,
            ),
          ),
        ),
      );
}

/// The size of [jpeg] as it is drawn: from its header, else by decoding it.
/// Null when it is not a picture. Synchronous when the header says it.
Future<Size?> photoSize(Uint8List jpeg) {
  final header = readImageHeader(jpeg);
  if (header != null && !header.needsBake) {
    return SynchronousFuture(
      Size(header.width.toDouble(), header.height.toDouble()),
    );
  }
  return _decodedSize(jpeg);
}

Future<Size?> _decodedSize(Uint8List jpeg) async {
  try {
    final ui.Image image = await decodeImageFromList(jpeg);
    final size = Size(image.width.toDouble(), image.height.toDouble());
    image.dispose();
    return size;
  } catch (_) {
    return null;
  }
}

/// A recognized photo, filling its box, with an outline around every tile
/// that was found and, above it, a small tile saying what it was read
/// as. Uncertain ones stand out; a tap on a box selects its tile.
class DetectionPhoto extends StatelessWidget {
  const DetectionPhoto({
    super.key,
    required this.jpeg,
    required this.photoSize,
    required this.detections,
    this.selectedTileId,
    this.isUncertain,
    this.onTapTile,
  });

  final Uint8List jpeg;

  /// The photo's size in pixels, which the boxes are measured in. Without it
  /// no box is drawn.
  final Size? photoSize;
  final List<TileDetection> detections;
  final String? selectedTileId;
  final bool Function(String tileId)? isUncertain;
  final ValueChanged<String>? onTapTile;

  bool _selected(TileDetection d) => d.id != null && d.id == selectedTileId;

  bool _uncertain(TileDetection d) =>
      d.id != null && (isUncertain?.call(d.id!) ?? false);

  @override
  Widget build(BuildContext context) {
    final photo = photoSize;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final scale = photo == null ? 0.0 : size.width / photo.width;
        // Those that stand out are drawn last, on top of their neighbors.
        final ordered = [
          for (final d in detections)
            if (!_selected(d) && !_uncertain(d)) d,
          for (final d in detections)
            if (!_selected(d) && _uncertain(d)) d,
          for (final d in detections)
            if (_selected(d)) d,
        ];
        final sides = [
          for (final d in detections) math.min(d.width, d.height),
        ]..sort();
        final badge = sides.isEmpty
            ? 0.0
            : (sides[sides.length ~/ 2] * scale * 0.42).clamp(13.0, 26.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: TableColors.tan),
            Image.memory(
              jpeg,
              fit: BoxFit.fill,
              errorBuilder: (_, __, ___) => const Center(
                child: Icon(
                  Icons.image_not_supported_outlined,
                  color: TableColors.dash,
                  size: 40,
                ),
              ),
            ),
            if (photo != null) ...[
              for (final d in ordered) _box(d, scale),
              // Above every box, so a neighbor's outline never crosses one.
              for (final d in ordered) _badge(d, scale, badge, size),
            ],
          ],
        );
      },
    );
  }

  Widget _box(TileDetection d, double scale) {
    final id = d.id;
    final tap = onTapTile;
    // Small ones stay large enough to be tapped.
    final width = math.max(16.0, d.width * scale);
    final height = math.max(16.0, d.height * scale);
    return Positioned(
      left: d.x * scale - width / 2,
      top: d.y * scale - height / 2,
      width: width,
      height: height,
      child: _Box(
        key: id == null ? null : ValueKey('box-$id'),
        color: _selected(d)
            ? TableColors.hot
            : _uncertain(d)
                ? kUncertainTileColor
                : null,
        onTap: id == null || tap == null ? null : () => tap(id),
      ),
    );
  }

  /// Above the tile, just touching it, so its own number stays in view; always
  /// inside the photo.
  Widget _badge(TileDetection d, double scale, double height, Size photo) {
    final width = d.color == 'JOKER' || d.value < 10 ? height : height * 1.3;
    final left = d.x * scale - width / 2;
    final top = (d.y - d.height / 2) * scale - height * 0.75;
    return Positioned(
      left: left.clamp(0.0, math.max(0.0, photo.width - width)),
      top: top.clamp(0.0, math.max(0.0, photo.height - height)),
      width: width,
      height: height,
      child: IgnorePointer(
        child: _Badge(
          detection: d,
          outline: _selected(d)
              ? TableColors.hot
              : _uncertain(d)
                  ? kUncertainTileColor
                  : null,
        ),
      ),
    );
  }
}

/// The outline of a found tile; without a [color] of its own it is white and
/// thin. It lights up under the pointer.
class _Box extends StatefulWidget {
  const _Box({super.key, this.color, this.onTap});

  final Color? color;
  final VoidCallback? onTap;

  @override
  State<_Box> createState() => _BoxState();
}

class _BoxState extends State<_Box> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    final lit = _hovered && widget.onTap != null;
    return MouseRegion(
      cursor:
          widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: lit ? TableColors.hot.withValues(alpha: 0.3) : null,
            border: Border.all(
              color: color ?? (lit ? TableColors.hot : Colors.white),
              width: color == null ? 1.5 : 3,
            ),
            borderRadius: BorderRadius.circular(5),
          ),
        ),
      ),
    );
  }
}

/// What a tile was read as, drawn like a small tile.
class _Badge extends StatelessWidget {
  const _Badge({required this.detection, this.outline});

  final TileDetection detection;
  final Color? outline;

  @override
  Widget build(BuildContext context) {
    final outline = this.outline;
    final color = inkForTile(detection.color);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: TableColors.cream,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: outline ?? TableColors.fieldBorder,
          width: outline == null ? 0.5 : 1.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x662B1D0B),
            blurRadius: 3,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(1.5),
        child: FittedBox(
          child: detection.color == 'JOKER'
              ? Icon(Icons.sentiment_satisfied_alt, color: color)
              : Text(
                  '${detection.value}',
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                  ),
                ),
        ),
      ),
    );
  }
}

/// A recognition photo in a list: as wide as there is room, up to [maxHeight]
/// high.
class InlineDetectionPhoto extends StatefulWidget {
  const InlineDetectionPhoto({
    super.key,
    required this.jpeg,
    required this.detections,
    this.selectedTileId,
    this.isUncertain,
    this.onTapTile,
    this.maxHeight = 360,
  });

  final Uint8List jpeg;
  final List<TileDetection> detections;
  final String? selectedTileId;
  final bool Function(String tileId)? isUncertain;
  final ValueChanged<String>? onTapTile;
  final double maxHeight;

  @override
  State<InlineDetectionPhoto> createState() => _InlineDetectionPhotoState();
}

class _InlineDetectionPhotoState extends State<InlineDetectionPhoto> {
  Size? _size;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void didUpdateWidget(InlineDetectionPhoto old) {
    super.didUpdateWidget(old);
    if (!identical(old.jpeg, widget.jpeg)) _measure();
  }

  void _measure() {
    final jpeg = widget.jpeg;
    photoSize(jpeg).then((size) {
      if (mounted && identical(jpeg, widget.jpeg)) {
        setState(() => _size = size);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.maxHeight),
          child: AspectRatio(
            aspectRatio: _size?.aspectRatio ?? 4 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: DetectionPhoto(
                jpeg: widget.jpeg,
                photoSize: _size,
                detections: widget.detections,
                selectedTileId: widget.selectedTileId,
                isUncertain: widget.isUncertain,
                onTapTile: widget.onTapTile,
              ),
            ),
          ),
        ),
      );
}
