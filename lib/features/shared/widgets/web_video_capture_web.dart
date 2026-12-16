// lib/features/shared/widgets/web_video_capture_web.dart
// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui_web' as ui;

import 'package:flutter/material.dart';
import 'web_camera_capture_web.dart'; // normalizeContentType

class CapturedVideoBytes {
  final Uint8List bytes;
  final String fileName;
  final String contentType;

  CapturedVideoBytes({
    required this.bytes,
    required this.fileName,
    required this.contentType,
  });
}

Future<CapturedVideoBytes?> captureVideoBytesViaPopup(
  BuildContext context, {
  bool includeAudio = true,
  int maxSeconds = 60,
}) async {
  // Phones and tablets record with the device's own camera app (its zoom and
  // lenses work there). Must run straight from a tap, before any `await`.
  if (isTouchDevice) {
    final file = await pickFromDeviceCamera('video/*');
    if (file == null) return null;
    final ct = normalizeContentType(file.type);
    final safeCt = ct.isEmpty ? 'video/mp4' : ct;
    final ext = safeCt.contains('quicktime') ? 'mov' : (safeCt.contains('webm') ? 'webm' : 'mp4');
    return CapturedVideoBytes(
      bytes: await readBlobBytes(file),
      fileName: 'video_${DateTime.now().millisecondsSinceEpoch}.$ext',
      contentType: safeCt,
    );
  }
  return showDialog<CapturedVideoBytes?>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _WebVideoRecorderDialog(
      includeAudio: includeAudio,
      maxSeconds: maxSeconds,
    ),
  );
}

enum _VideoMode { live, review }

class _WebVideoRecorderDialog extends StatefulWidget {
  final bool includeAudio;
  final int maxSeconds;

  const _WebVideoRecorderDialog({
    required this.includeAudio,
    required this.maxSeconds,
  });

  @override
  State<_WebVideoRecorderDialog> createState() => _WebVideoRecorderDialogState();
}

class _WebVideoRecorderDialogState extends State<_WebVideoRecorderDialog> {
  html.MediaStream? _stream;

  html.VideoElement? _liveVideo;
  html.VideoElement? _playbackVideo;

  html.MediaRecorder? _recorder;
  final List<html.Blob> _chunks = [];

  html.Blob? _recordedBlob;
  String? _recordedType;
  String? _objectUrl;

  String? _error;
  bool _noAudio = false; // recording without mic (permission denied / unavailable)
  bool _ready = false;
  bool _recording = false;
  bool _busy = false;

  _VideoMode _mode = _VideoMode.live;

  // ✅ timer without rebuilding whole dialog
  final ValueNotifier<int> _secVN = ValueNotifier<int>(0);
  Timer? _timer;

  // review play/pause
  bool _playing = false;

  // Zoom: the camera's own zoom when it has one (most phones), otherwise the
  // picture is cropped — on screen with CSS, in the file via a canvas.
  double _zoom = 1.0;
  double _hwMaxZoom = 1.0;
  bool get _hwZoom => _hwMaxZoom > 1.0;
  static const double _kMaxZoom = 4.0;
  Timer? _zoomTimer;

  late final String _liveViewType;
  late final String _playViewType;
  static int _seq = 0;

  @override
  void initState() {
    super.initState();
    final n = _seq++;
    _liveViewType = 'webcam_video_live_$n';
    _playViewType = 'webcam_video_play_$n';
    _setup();
  }

  Future<void> _setup() async {
    try {
      if (html.MediaRecorder == null) {
        throw Exception('Video recording is not supported on this browser. Use Upload instead.');
      }

      final devices = html.window.navigator.mediaDevices;
      // Browsers hide mediaDevices entirely on non-secure origins (plain http://
      // on a LAN IP) — say so instead of a generic 'not supported'.
      if (devices == null) {
        throw Exception(html.window.isSecureContext == false
            ? 'Camera requires a secure connection (HTTPS). Open the site over https:// and try again.'
            : 'mediaDevices not supported');
      }

      // Live preview element (GPU hint)
      final live = html.VideoElement()
        ..autoplay = true
        ..muted = true
        ..controls = false;

      live.setAttribute('playsinline', 'true');
      live.setAttribute('webkit-playsinline', 'true');

      live.style.width = '100%';
      live.style.height = '100%';
      live.style.objectFit = 'cover';
      live.style.pointerEvents = 'none';
      live.style.transform = 'translateZ(0)';
      live.style.willChange = 'transform';

      _liveVideo = live;

      // Playback element (review)
      final play = html.VideoElement()
        ..autoplay = false
        ..muted = true
        ..controls = false
        ..loop = false;

      play.setAttribute('playsinline', 'true');
      play.setAttribute('webkit-playsinline', 'true');

      play.style.width = '100%';
      play.style.height = '100%';
      play.style.objectFit = 'cover';
      play.style.pointerEvents = 'none';
      play.style.transform = 'translateZ(0)';
      play.style.willChange = 'transform';

      _playbackVideo = play;

      // Clip box, so the zoomed (scaled) preview stays inside it.
      final liveBox = html.DivElement()
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.overflow = 'hidden'
        ..append(live);

      // Register factories once (kept mounted)
      ui.platformViewRegistry.registerViewFactory(_liveViewType, (int viewId) => liveBox);
      ui.platformViewRegistry.registerViewFactory(_playViewType, (int viewId) => play);

      // ✅ BALANCED constraints for smoother recording preview
      html.MediaStream stream;
      final constraints = {
        'video': {
          'facingMode': {'ideal': 'environment'},
          'width': {'ideal': 1280},
          'height': {'ideal': 720},
          'frameRate': {'ideal': 24, 'max': 30},
        },
        'audio': widget.includeAudio,
      };

      try {
        stream = await devices.getUserMedia(constraints);
      } catch (_) {
        // fallback without audio
        _noAudio = widget.includeAudio;
        stream = await devices.getUserMedia({
          'video': constraints['video'],
          'audio': false,
        });
      }

      _stream = stream;
      live.srcObject = stream;
      _readHardwareZoom();

      try {
        // ignore: discarded_futures
        live.play();
      } catch (_) {}

      if (!mounted) return;
      setState(() => _ready = true);
    } catch (e) {
      await _stopStream();
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  void _readHardwareZoom() {
    _hwMaxZoom = 1.0;
    try {
      final track = _stream!.getVideoTracks().first as JSObject;
      final caps = track.callMethod<JSObject?>('getCapabilities'.toJS);
      final zoom = caps?.getProperty<JSAny?>('zoom'.toJS);
      if (zoom != null && zoom.isA<JSObject>()) {
        final max = (zoom as JSObject).getProperty<JSNumber?>('max'.toJS)?.toDartDouble;
        if (max != null && max > 1) _hwMaxZoom = max;
      }
    } catch (_) {}
  }

  double get _maxZoom => _hwZoom ? math.min(_kMaxZoom, _hwMaxZoom) : _kMaxZoom;

  void _setZoom(double z) {
    final zoom = z.clamp(1.0, _maxZoom).toDouble();
    setState(() => _zoom = zoom);
    if (_hwZoom) {
      try {
        (_stream!.getVideoTracks().first as JSObject)
            .callMethod<JSPromise<JSAny?>>(
              'applyConstraints'.toJS,
              {
                'advanced': [
                  {'zoom': zoom},
                ],
              }.jsify(),
            )
            .toDart
            .ignore();
      } catch (_) {}
    } else {
      _liveVideo?.style.transform = 'scale($zoom)';
    }
  }

  /// Without camera zoom, records a canvas that copies the centre of the
  /// camera picture at the current zoom, so the file matches the preview.
  html.MediaStream _croppedStream() {
    final live = _liveVideo!;
    final w = live.videoWidth > 0 ? live.videoWidth : 1280;
    final h = live.videoHeight > 0 ? live.videoHeight : 720;
    final canvas = html.CanvasElement(width: w, height: h);
    final ctx = canvas.context2D;
    void draw() {
      final cw = w / _zoom, ch = h / _zoom;
      ctx.drawImageScaledFromSource(live, (w - cw) / 2, (h - ch) / 2, cw, ch, 0, 0, w, h);
    }

    draw();
    _zoomTimer?.cancel();
    _zoomTimer = Timer.periodic(const Duration(milliseconds: 40), (_) => draw());
    final out = canvas.captureStream(25);
    for (final a in _stream!.getAudioTracks()) {
      out.addTrack(a);
    }
    return out;
  }

  void _stopCropping() {
    _zoomTimer?.cancel();
    _zoomTimer = null;
  }

  String _pickMimeType() {
    final candidates = <String>[
      'video/webm;codecs=vp8,opus',
      'video/webm',
      'video/mp4', // Safari variants
    ];

    for (final t in candidates) {
      try {
        if (html.MediaRecorder.isTypeSupported(t)) return t;
      } catch (_) {}
    }
    return '';
  }

  void _startTimer() {
    _timer?.cancel();
    _secVN.value = 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final next = _secVN.value + 1;
      _secVN.value = next;
      if (next >= widget.maxSeconds && _recording) {
        _stopRecording();
      }
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _startRecording() async {
    if (!_ready || _stream == null || _recording || _busy) return;

    setState(() {
      _error = null;
      _recordedBlob = null;
      _recordedType = null;
      _chunks.clear();
      _recording = true;
      _mode = _VideoMode.live;
      _playing = false;
    });

    _clearPlayback();

    try {
      final mime = _pickMimeType();

      // ✅ bitrate options to reduce encoding load
      final options = <String, dynamic>{
        // 2.5 Mbps is usually smooth on mobiles
        'videoBitsPerSecond': 2500000,
        'audioBitsPerSecond': 128000,
      };
      if (mime.isNotEmpty) options['mimeType'] = mime;

      final rec = html.MediaRecorder(_hwZoom ? _stream! : _croppedStream(), options);
      _recorder = rec;

      rec.addEventListener('dataavailable', (html.Event e) {
        try {
          final data = (e as dynamic).data;
          if (data is html.Blob && data.size > 0) _chunks.add(data);
        } catch (_) {}
      });

      rec.addEventListener('stop', (html.Event e) {
        final usedType = (rec.mimeType != null && (rec.mimeType ?? '').trim().isNotEmpty)
            ? rec.mimeType!
            : (mime.isNotEmpty ? mime : 'video/webm');

        final blob = html.Blob(_chunks, usedType);
        _stopCropping();

        if (!mounted) return;
        setState(() {
          _recordedBlob = blob;
          _recordedType = blob.type;
          _recording = false;
          _mode = _VideoMode.review;
          _playing = false;
        });

        _stopTimer();
        _loadPlaybackPreview(blob);
      });

      // ✅ fewer callbacks = less jank
      rec.start(2000);
      _startTimer();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _recording = false;
        _error = 'Recorder error: $e';
      });
      _stopTimer();
    }
  }

  void _stopRecording() {
    try {
      final r = _recorder;
      if (r != null && r.state != 'inactive') r.stop();
    } catch (_) {}
  }

  void _loadPlaybackPreview(html.Blob blob) {
    try {
      _revokeObjectUrl();
      final url = html.Url.createObjectUrlFromBlob(blob);
      _objectUrl = url;

      final pv = _playbackVideo;
      if (pv != null) {
        pv.src = url;
        pv.loop = false;
        pv.muted = false; // review playback is started by a tap, so sound is allowed
        pv.autoplay = false;
        pv.controls = false;
        pv.load();

        // Show first frame (paused)
        pv.currentTime = 0;
        pv.pause();
      }

      try {
        _liveVideo?.pause();
      } catch (_) {}
    } catch (_) {}
  }

  Future<void> _togglePlayPause() async {
    final pv = _playbackVideo;
    if (pv == null) return;

    try {
      if (pv.paused == true) {
        await pv.play();
        setState(() => _playing = true);
      } else {
        pv.pause();
        setState(() => _playing = false);
      }
    } catch (_) {}
  }

  Future<Uint8List> _blobToBytes(html.Blob blob) async {
    final c = Completer<Uint8List>();
    final reader = html.FileReader();

    reader.onLoad.listen((_) {
      final r = reader.result;
      if (r is ByteBuffer) c.complete(Uint8List.view(r));
      else if (r is Uint8List) c.complete(r);
      else c.completeError(Exception('Unexpected FileReader result type: ${r.runtimeType}'));
    });

    reader.onError.listen((_) {
      c.completeError(reader.error ?? Exception('Failed to read blob'));
    });

    reader.readAsArrayBuffer(blob);
    return c.future;
  }

  Future<void> _useVideo() async {
    final blob = _recordedBlob;
    if (blob == null || _busy) return;

    setState(() => _busy = true);

    try {
      final bytes = await _blobToBytes(blob);

      final rawType = _recordedType ?? blob.type;
      final ct = normalizeContentType(rawType);
      final safeCt = ct.isEmpty ? 'video/webm' : ct;

      final ext = safeCt.contains('mp4') ? 'mp4' : 'webm';
      final fileName = 'video_${DateTime.now().millisecondsSinceEpoch}.$ext';

      await _stopStream();

      if (!mounted) return;
      Navigator.pop(
        context,
        CapturedVideoBytes(bytes: bytes, fileName: fileName, contentType: safeCt),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Use video failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retake() async {
    if (_busy) return;

    setState(() {
      _recordedBlob = null;
      _recordedType = null;
      _mode = _VideoMode.live;
      _error = null;
      _playing = false;
    });

    _clearPlayback();

    try {
      // ignore: discarded_futures
      _liveVideo?.play();
    } catch (_) {}
  }

  void _clearPlayback() {
    try {
      _playbackVideo?.pause();
      _playbackVideo?.src = '';
    } catch (_) {}
    _revokeObjectUrl();
  }

  void _revokeObjectUrl() {
    final u = _objectUrl;
    if (u != null) {
      try {
        html.Url.revokeObjectUrl(u);
      } catch (_) {}
    }
    _objectUrl = null;
  }

  Future<void> _stopStream() async {
    _stopTimer();
    _stopCropping();
    _clearPlayback();

    try {
      try {
        if (_recording) _stopRecording();
      } catch (_) {}

      final s = _stream;
      if (s != null) {
        for (final t in s.getTracks()) {
          try {
            t.stop();
          } catch (_) {}
        }
      }
      _stream = null;

      try {
        _liveVideo?.pause();
      } catch (_) {}

      _liveVideo?.srcObject = null;
    } catch (_) {}
  }

  Future<void> _close() async {
    if (_busy) return;
    try {
      if (_recording) _stopRecording();
    } catch (_) {}
    await _stopStream();
    if (!mounted) return;
    Navigator.pop(context, null);
  }

  Future<bool> _onWillPop() async {
    if (_recording || _busy) return false;
    await _stopStream();
    return true;
  }

  @override
  void dispose() {
    _stopTimer();
    _secVN.dispose();
    // ignore: discarded_futures
    _stopStream();
    super.dispose();
  }

  String _fmt(int s) {
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final ss = (s % 60).toString().padLeft(2, '0');
    return '$m:$ss';
  }

  Widget _zoomChips() {
    Widget chip(double z) {
      final active = (_zoom - z).abs() < 0.05;
      return GestureDetector(
        onTap: () => _setZoom(z),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withOpacity(0.15)),
          child: Text(
            '${z.toStringAsFixed(0)}×',
            style: TextStyle(
              color: active ? Colors.amber : Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 12,
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final z in const [1.0, 2.0, 4.0])
          if (z <= _maxZoom + 0.01) chip(z),
      ],
    );
  }

  Widget _pill(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Colors.black.withOpacity(0.35),
        border: Border.all(color: Colors.white24),
      ),
      child: Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isReview = _mode == _VideoMode.review && _recordedBlob != null && !_recording;

    return WillPopScope(
      onWillPop: _onWillPop,
      child: Dialog(
        insetPadding: EdgeInsets.zero,
        backgroundColor: Colors.black,
        child: SizedBox(
          width: double.infinity,
          height: MediaQuery.sizeOf(context).height,
          child: Stack(
            children: [
              // keep both mounted; fade only
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: isReview,
                  child: AnimatedOpacity(
                    opacity: isReview ? 0 : 1,
                    duration: const Duration(milliseconds: 120),
                    child: _ready
                        ? HtmlElementView(viewType: _liveViewType)
                        : const Center(child: CircularProgressIndicator()),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !isReview,
                  child: AnimatedOpacity(
                    opacity: isReview ? 1 : 0,
                    duration: const Duration(milliseconds: 120),
                    child: HtmlElementView(viewType: _playViewType),
                  ),
                ),
              ),

              // Composition guide (live preview only). Video isn't cropped
              // to a fixed aspect ratio the way photo capture is — the
              // MediaRecorder records the raw camera stream as-is — so this
              // is just a rule-of-thirds grid + corner brackets, with no
              // dimmed crop mask (there's no crop boundary to indicate).
              if (_ready && !isReview)
                const Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(painter: _VideoGuidePainter()),
                  ),
                ),

              // Top bar
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: (_recording || _busy) ? null : _close,
                          icon: const Icon(Icons.close, color: Colors.white),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isReview ? 'Review Video' : 'Camera',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        if (_busy)
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                      ],
                    ),
                  ),
                ),
              ),

              // Mic unavailable: say so rather than silently recording without sound.
              if (_noAudio && _error == null)
                Positioned(
                  left: 12,
                  right: 12,
                  top: 80,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.orange.withOpacity(0.35)),
                    ),
                    child: const Text(
                      'Microphone unavailable — recording video without sound. Allow microphone access for this site to include audio.',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ),

              if (_error != null)
                Positioned(
                  left: 12,
                  right: 12,
                  top: 80,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.red.withOpacity(0.25)),
                    ),
                    child: Text(_error!, style: const TextStyle(color: Colors.white)),
                  ),
                ),

              // timer + status
              Positioned(
                left: 16,
                bottom: isReview ? 120 : 180,
                child: SafeArea(
                  top: false,
                  child: ValueListenableBuilder<int>(
                    valueListenable: _secVN,
                    builder: (_, sec, __) {
                      final status = _recording ? 'REC' : (isReview ? 'PREVIEW' : 'READY');
                      return Row(
                        children: [
                          _pill(_fmt(sec)),
                          const SizedBox(width: 10),
                          _pill(status),
                        ],
                      );
                    },
                  ),
                ),
              ),

              // review play button (no autoplay loop)
              if (isReview)
                Positioned.fill(
                  child: Center(
                    child: IconButton(
                      onPressed: _togglePlayPause,
                      iconSize: 72,
                      icon: Icon(
                        _playing ? Icons.pause_circle_filled : Icons.play_circle_fill,
                        color: Colors.white.withOpacity(0.92),
                      ),
                    ),
                  ),
                ),

              // bottom controls
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
                    child: isReview
                        ? Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _busy ? null : _retake,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: const BorderSide(color: Colors.white54),
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                  ),
                                  child: const Text('Retake'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: _busy ? null : _useVideo,
                                  style: ElevatedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                  ),
                                  child: const Text('Use Video'),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_ready) _zoomChips(),
                              const SizedBox(height: 14),
                              Center(
                            child: GestureDetector(
                              onTap: (!_ready || _busy)
                                  ? null
                                  : (_recording ? _stopRecording : _startRecording),
                              child: Container(
                                width: 78,
                                height: 78,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withOpacity(0.12),
                                  border: Border.all(
                                    color: _recording ? Colors.redAccent : Colors.white,
                                    width: 4,
                                  ),
                                ),
                                child: Center(
                                  child: Icon(
                                    _recording ? Icons.stop : Icons.fiber_manual_record,
                                    color: _recording ? Colors.redAccent : Colors.white,
                                    size: 34,
                                  ),
                                ),
                              ),
                            ),
                          ),
                            ],
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Composition guide for the live/recording video preview: a subtle
/// rule-of-thirds grid plus corner brackets spanning the full preview box.
///
/// Unlike photo capture (`_captureVisibleFrame` in web_camera_capture_web.dart),
/// video recording has no separate crop step — `html.MediaRecorder` records
/// the raw camera `MediaStream` directly, at whatever aspect ratio the
/// camera provides — so there is no crop boundary to indicate and no dimmed
/// mask is drawn here.
class _VideoGuidePainter extends CustomPainter {
  const _VideoGuidePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    // Rule-of-thirds grid.
    final gridPaint = Paint()
      ..color = Colors.white.withOpacity(0.3)
      ..strokeWidth = 1.0;
    final thirdW = w / 3;
    final thirdH = h / 3;
    for (var i = 1; i <= 2; i++) {
      final x = thirdW * i;
      canvas.drawLine(Offset(x, 0), Offset(x, h), gridPaint);
      final y = thirdH * i;
      canvas.drawLine(Offset(0, y), Offset(w, y), gridPaint);
    }

    // Corner brackets, inset slightly so they don't sit flush on the
    // screen edge / under the system status bar.
    final inset = math.min(16.0, math.min(w, h) / 8);
    final bracketRect = Rect.fromLTWH(
      inset,
      inset,
      w - inset * 2,
      h - inset * 2,
    );
    final len = math.min(24.0, math.min(bracketRect.width, bracketRect.height) / 4);
    if (len > 0) {
      final bracketPaint = Paint()
        ..color = Colors.white.withOpacity(0.85)
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round;

      canvas.drawLine(bracketRect.topLeft, bracketRect.topLeft + Offset(len, 0), bracketPaint);
      canvas.drawLine(bracketRect.topLeft, bracketRect.topLeft + Offset(0, len), bracketPaint);
      canvas.drawLine(bracketRect.topRight, bracketRect.topRight + Offset(-len, 0), bracketPaint);
      canvas.drawLine(bracketRect.topRight, bracketRect.topRight + Offset(0, len), bracketPaint);
      canvas.drawLine(bracketRect.bottomLeft, bracketRect.bottomLeft + Offset(len, 0), bracketPaint);
      canvas.drawLine(bracketRect.bottomLeft, bracketRect.bottomLeft + Offset(0, -len), bracketPaint);
      canvas.drawLine(bracketRect.bottomRight, bracketRect.bottomRight + Offset(-len, 0), bracketPaint);
      canvas.drawLine(bracketRect.bottomRight, bracketRect.bottomRight + Offset(0, -len), bracketPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _VideoGuidePainter oldDelegate) => false;
}