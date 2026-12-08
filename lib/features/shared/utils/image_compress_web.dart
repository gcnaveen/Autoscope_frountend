// lib/features/shared/utils/image_compress_web.dart
//
// Client-side image resize/compression for "Upload from Files" pickers.
// Mirrors the canvas-to-bytes technique already used by the live camera
// capture path (see widgets/web_camera_capture_web.dart) so both paths
// behave/consistently look the same.

import 'dart:async';
import 'dart:typed_data';

// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

/// Resizes+re-encodes [originalBytes] as a JPEG for upload, entirely
/// client-side via a canvas draw. Runs on web only.
///
/// - Preserves aspect ratio exactly — the longer side is scaled down to fit
///   [maxDimension], the shorter side is scaled by the exact same factor.
/// - Never upscales: if the image's longer side is already <= [maxDimension]
///   the original bytes are returned unchanged.
/// - On any failure (corrupt file, decode error, canvas export failure) this
///   falls back to returning the original bytes unchanged — compression is a
///   best-effort optimization and must never block an upload.
Future<Uint8List> compressImageBytesForUpload(
  Uint8List originalBytes, {
  int maxDimension = 1920,
  double quality = 0.9,
}) async {
  String? objectUrl;
  try {
    final blob = html.Blob([originalBytes]);
    objectUrl = html.Url.createObjectUrlFromBlob(blob);

    final img = html.ImageElement();

    final loadCompleter = Completer<void>();
    final onLoadSub = img.onLoad.listen((_) {
      if (!loadCompleter.isCompleted) loadCompleter.complete();
    });
    final onErrorSub = img.onError.listen((_) {
      if (!loadCompleter.isCompleted) {
        loadCompleter.completeError(Exception('Failed to decode image'));
      }
    });

    img.src = objectUrl;

    try {
      await loadCompleter.future;
    } finally {
      await onLoadSub.cancel();
      await onErrorSub.cancel();
    }

    final naturalWidth = img.naturalWidth;
    final naturalHeight = img.naturalHeight;
    if (naturalWidth <= 0 || naturalHeight <= 0) {
      return originalBytes;
    }

    // Never upscale — only shrink when the longer side exceeds maxDimension.
    final longerSide = naturalWidth > naturalHeight ? naturalWidth : naturalHeight;
    if (longerSide <= maxDimension) {
      return originalBytes;
    }

    final scale = maxDimension / longerSide;
    final targetWidth = (naturalWidth * scale).round().clamp(1, naturalWidth);
    final targetHeight = (naturalHeight * scale).round().clamp(1, naturalHeight);

    final canvas = html.CanvasElement(width: targetWidth, height: targetHeight);
    canvas.context2D.drawImageScaled(
      img,
      0,
      0,
      targetWidth.toDouble(),
      targetHeight.toDouble(),
    );

    final html.Blob? outBlob = await canvas.toBlob('image/jpeg', quality);
    if (outBlob == null) {
      return originalBytes;
    }

    return await _blobToBytes(outBlob);
  } catch (_) {
    return originalBytes;
  } finally {
    if (objectUrl != null) {
      html.Url.revokeObjectUrl(objectUrl);
    }
  }
}

Future<Uint8List> _blobToBytes(html.Blob blob) async {
  final completer = Completer<Uint8List>();
  final reader = html.FileReader();

  reader.onLoad.listen((_) {
    final r = reader.result;
    if (r is ByteBuffer) {
      completer.complete(Uint8List.view(r));
    } else if (r is Uint8List) {
      completer.complete(r);
    } else {
      completer.completeError(Exception('Unexpected FileReader result type: ${r.runtimeType}'));
    }
  });

  reader.onError.listen((_) {
    completer.completeError(reader.error ?? Exception('Failed to read blob'));
  });

  reader.readAsArrayBuffer(blob);
  return completer.future;
}

/// Turns the paper behind a signature transparent and returns a PNG, or null
/// when the result wouldn't be trustworthy (decode failure, or an image that
/// doesn't look like dark ink on light paper) so callers show the original.
///
/// Each pixel is compared with the average brightness around it rather than a
/// fixed white, so a phone photo of grey or unevenly lit paper also works.
Future<Uint8List?> removeSignatureBackground(Uint8List originalBytes) async {
  String? objectUrl;
  try {
    objectUrl = html.Url.createObjectUrlFromBlob(html.Blob([originalBytes]));
    final img = html.ImageElement(src: objectUrl);
    await img.decode();

    final nw = img.naturalWidth, nh = img.naturalHeight;
    if (nw <= 0 || nh <= 0) return null;
    final longer = nw > nh ? nw : nh;
    final scale = longer > 800 ? 800 / longer : 1.0;
    final w = (nw * scale).round().clamp(1, 800);
    final h = (nh * scale).round().clamp(1, 800);

    final canvas = html.CanvasElement(width: w, height: h);
    final ctx = canvas.context2D
      ..fillStyle = '#ffffff' // flatten already-transparent images
      ..fillRect(0, 0, w, h);
    ctx.drawImageScaled(img, 0, 0, w.toDouble(), h.toDouble());
    final data = ctx.getImageData(0, 0, w, h);
    final px = data.data;

    // Summed-area table of luminance → fast local averages.
    final stride = w + 1;
    final sum = Float64List(stride * (h + 1));
    final lum = Float64List(w * h);
    for (var y = 0; y < h; y++) {
      var row = 0.0;
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final l = 0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2];
        lum[y * w + x] = l;
        row += l;
        sum[(y + 1) * stride + x + 1] = sum[y * stride + x + 1] + row;
      }
    }

    final r = ((w > h ? w : h) / 6).round().clamp(8, 200);
    var ink = 0;
    for (var y = 0; y < h; y++) {
      final y0 = (y - r).clamp(0, h), y1 = (y + r + 1).clamp(0, h);
      for (var x = 0; x < w; x++) {
        final x0 = (x - r).clamp(0, w), x1 = (x + r + 1).clamp(0, w);
        final area = (x1 - x0) * (y1 - y0);
        final mean = (sum[y1 * stride + x1] - sum[y0 * stride + x1] - sum[y1 * stride + x0] + sum[y0 * stride + x0]) / area;
        final ratio = mean <= 1 ? 1.0 : lum[y * w + x] / mean;
        // Clearly darker than its surroundings = ink; soft edge in between.
        final alpha = ((0.90 - ratio) / 0.25).clamp(0.0, 1.0);
        if (alpha > 0.5) ink++;
        px[(y * w + x) * 4 + 3] = (alpha * 255).round();
      }
    }

    final share = ink / (w * h);
    if (share < 0.0005 || share > 0.4) return null;

    ctx.putImageData(data, 0, 0);
    return await _blobToBytes(await canvas.toBlob('image/png'));
  } catch (_) {
    return null;
  } finally {
    if (objectUrl != null) html.Url.revokeObjectUrl(objectUrl);
  }
}
