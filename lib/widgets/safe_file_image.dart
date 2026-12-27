import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

const Object _outerResizeKeyZoneToken = Object();

/// An [ImageProvider] that reads file bytes asynchronously and closes the OS
/// file handle immediately instead of memory-mapping the path
/// (`ui.ImmutableBuffer.fromFilePath`), offloading large reads (>=256KB) to a
/// concurrency-bounded worker [Isolate] pool with [TransferableTypedData] so
/// high-resolution images do not block the UI isolate while preventing Windows
/// file locks and unbounded memory growth.
@immutable
class SafeFileImage extends ImageProvider<SafeFileImage> {
  const SafeFileImage(this.file, {this.scale = 1.0, this.cacheSalt})
    : assert(
        scale > 0 && scale < double.infinity,
        'scale must be finite and positive',
      );

  static const int offThreadReadThresholdBytes = 256 * 1024;
  static const int maxEncodedBytes = 100 * 1024 * 1024;
  static const int _maxConcurrentReads = 4;
  static int _activeReads = 0;
  static final Queue<Completer<void>> _readWaiters = Queue<Completer<void>>();

  static String _cachePathKey(String path) =>
      (!kIsWeb && Platform.isWindows) ? path.toLowerCase() : path;

  static Future<void> _acquireReadSlot() {
    if (_activeReads < _maxConcurrentReads) {
      _activeReads++;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _readWaiters.add(completer);
    return completer.future;
  }

  static void _releaseReadSlot() {
    if (_readWaiters.isNotEmpty) {
      _readWaiters.removeFirst().complete();
      return;
    }
    if (_activeReads > 0) {
      _activeReads--;
    }
  }

  static Uint8List _readFileBytesBoundedSync(String filePath, int maxBytes) {
    final raf = File(filePath).openSync(mode: FileMode.read);
    try {
      final reportedLen = raf.lengthSync();
      if (reportedLen == 0) {
        throw StateError('$filePath is empty and cannot be loaded as an image.');
      }
      if (reportedLen > maxBytes) {
        throw StateError(
          '$filePath exceeds the maximum supported image size ($maxBytes bytes).',
        );
      }
      final builder = BytesBuilder(copy: false);
      final chunk = Uint8List(64 * 1024);
      var total = 0;
      while (true) {
        final read = raf.readIntoSync(chunk);
        if (read <= 0) break;
        total += read;
        if (total > maxBytes) {
          throw StateError(
            '$filePath exceeds the maximum supported image size ($maxBytes bytes).',
          );
        }
        if (read == chunk.length) {
          builder.add(Uint8List.fromList(chunk));
        } else {
          builder.add(
            Uint8List.fromList(Uint8List.sublistView(chunk, 0, read)),
          );
        }
      }
      if (total == 0) {
        throw StateError('$filePath is empty and cannot be loaded as an image.');
      }
      return builder.takeBytes();
    } finally {
      raf.closeSync();
    }
  }

  final File file;
  final double scale;
  final int? cacheSalt;

  /// Returns a memory-bounded thumbnail provider preserving aspect ratio.
  static ImageProvider<Object> thumbnail(
    File file, {
    int cacheWidth = 512,
    int? cacheHeight,
    ResizeImagePolicy policy = ResizeImagePolicy.fit,
    int? cacheSalt,
  }) {
    if (cacheWidth <= 0) {
      throw ArgumentError.value(
        cacheWidth,
        'cacheWidth',
        'cacheWidth must be positive.',
      );
    }
    final resolvedHeight = cacheHeight ?? cacheWidth;
    if (resolvedHeight <= 0) {
      throw ArgumentError.value(
        resolvedHeight,
        'cacheHeight',
        'cacheHeight must be positive.',
      );
    }
    return _EvictingResizeImage(
      SafeFileImage(file, cacheSalt: cacheSalt),
      width: cacheWidth,
      height: resolvedHeight,
      policy: policy,
    );
  }

  @override
  Future<SafeFileImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<SafeFileImage>(this);
  }

  @override
  @protected
  ImageStreamCompleter loadImage(
    SafeFileImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: key.scale,
      debugLabel: key.file.path,
      informationCollector: () => <DiagnosticsNode>[
        ErrorDescription('Path: ${file.path}'),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    SafeFileImage key,
    ImageDecoderCallback decode,
  ) async {
    assert(key == this);
    try {
      if (!key.scale.isFinite || key.scale <= 0) {
        throw ArgumentError.value(
          key.scale,
          'scale',
          'scale must be finite and positive.',
        );
      }
      final Uint8List bytes;
      final filePath = file.path;
      final int reportedLength;
      Uint8List? smallBytes;
      final raf = File(filePath).openSync(mode: FileMode.read);
      try {
        reportedLength = raf.lengthSync();
        if (reportedLength == 0) {
          throw StateError('$file is empty and cannot be loaded as an image.');
        }
        if (reportedLength > maxEncodedBytes) {
          throw StateError(
            '$file exceeds the maximum supported image size ($maxEncodedBytes bytes).',
          );
        }
        if (reportedLength < offThreadReadThresholdBytes) {
          final builder = BytesBuilder(copy: false);
          final chunk = Uint8List(64 * 1024);
          var total = 0;
          while (true) {
            final read = raf.readIntoSync(chunk);
            if (read <= 0) break;
            total += read;
            if (total > maxEncodedBytes) {
              throw StateError(
                '$file exceeds the maximum supported image size ($maxEncodedBytes bytes).',
              );
            }
            if (read == chunk.length) {
              builder.add(Uint8List.fromList(chunk));
            } else {
              builder.add(
                Uint8List.fromList(Uint8List.sublistView(chunk, 0, read)),
              );
            }
          }
          smallBytes = builder.takeBytes();
        }
      } finally {
        raf.closeSync();
      }
      if (smallBytes != null) {
        bytes = smallBytes;
      } else {
        await _acquireReadSlot();
        try {
          final transferable = await Isolate.run(() {
            final data = _readFileBytesBoundedSync(filePath, maxEncodedBytes);
            return TransferableTypedData.fromList(<Uint8List>[data]);
          });
          bytes = transferable.materialize().asUint8List();
        } finally {
          _releaseReadSlot();
        }
      }
      if (bytes.isEmpty) {
        throw StateError('$file is empty and cannot be loaded as an image.');
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (_) {
      final cache = PaintingBinding.instance.imageCache;
      final Object? outerKey = Zone.current[_outerResizeKeyZoneToken];
      scheduleMicrotask(() {
        cache.evict(outerKey ?? key, includeLive: false);
        if (outerKey != null) {
          cache.evict(key, includeLive: false);
        }
      });
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) {
    if (other.runtimeType != runtimeType) {
      return false;
    }
    return other is SafeFileImage &&
        _cachePathKey(other.file.path) == _cachePathKey(file.path) &&
        other.scale == scale &&
        other.cacheSalt == cacheSalt;
  }

  @override
  int get hashCode =>
      Object.hash(_cachePathKey(file.path), scale, cacheSalt);

  @override
  String toString() =>
      '${objectRuntimeType(this, 'SafeFileImage')}("${file.path}", scale: ${scale.toStringAsFixed(1)})';
}

/// A [ResizeImage] that shares its cache key via the current [Zone] so
/// [SafeFileImage] load failures evict both the inner and resized cache keys
/// without attaching extra stream listeners that could alter error reporting.
@immutable
class _EvictingResizeImage extends ResizeImage {
  const _EvictingResizeImage(
    super.imageProvider, {
    required int super.width,
    super.height,
    super.policy = ResizeImagePolicy.fit,
  });

  @override
  ImageStreamCompleter loadImage(
    ResizeImageKey key,
    ImageDecoderCallback decode,
  ) {
    return runZoned(
      () => super.loadImage(key, decode),
      zoneValues: <Object, Object>{_outerResizeKeyZoneToken: key},
    );
  }
}
