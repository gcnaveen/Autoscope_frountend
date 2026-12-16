// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'dart:ui_web' as ui;

import 'package:flutter/material.dart';

final Set<String> _registered = <String>{};

/// Video tile that shows the video's first frame, with a play icon on top.
///
/// Uses a muted, paused `<video>` that loads only enough to draw one frame.
/// If the browser can't load or decode the video, the plain grey tile with the
/// icon shows instead. Taps pass through to the Flutter widgets around it.
class VideoThumb extends StatelessWidget {
  final String url;
  final double width;
  final double height;
  final double iconSize;
  final IconData icon;

  const VideoThumb({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    this.iconSize = 36,
    this.icon = Icons.play_circle_fill,
  });

  String get _viewType => 'video-thumb-${url.hashCode}';

  void _register() {
    final viewType = _viewType;
    if (_registered.contains(viewType)) return;
    _registered.add(viewType);

    ui.platformViewRegistry.registerViewFactory(viewType, (int viewId) {
      // `#t=0.1` makes Safari (incl. iPhone) seek to and draw a frame.
      final src = url.contains('#') ? url : '$url#t=0.1';
      final v = html.VideoElement()
        ..src = src
        ..muted = true
        ..preload = 'metadata'
        ..style.width = '100%'
        ..style.height = '100%'
        ..style.objectFit = 'cover'
        ..style.pointerEvents = 'none'
        ..style.display = 'block'
        ..style.background = 'transparent';
      v.setAttribute('playsinline', 'true');
      v.setAttribute('webkit-playsinline', 'true');
      v.setAttribute('aria-hidden', 'true');
      // Not playable here: hide it so the grey tile underneath shows.
      v.onError.first.then((_) => v.style.visibility = 'hidden');
      return v;
    });
  }

  @override
  Widget build(BuildContext context) {
    _register();
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: Colors.black.withValues(alpha: 0.08)),
          IgnorePointer(child: HtmlElementView(viewType: _viewType)),
          IgnorePointer(
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(icon, size: iconSize, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
