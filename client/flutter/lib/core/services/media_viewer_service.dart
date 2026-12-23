// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../utils/logger.dart';

/// ─── Media Viewer Service ────────────────────────────────────────
/// Полноэкранный встроенный просмотрщик медиа в чате.
/// Фото — с pinch-to-zoom, видео — настоящий плеер (play/pause,
/// перемотка, звук), свайп между медиа, «Сохранить»/«Поделиться».
/// Работает с сетевыми (http…) и локальными файлами (путь или file://).

class MediaViewerScreen extends StatefulWidget {
  final List<MediaItem> mediaItems;
  final int initialIndex;
  final String chatTitle;

  const MediaViewerScreen({
    super.key,
    required this.mediaItems,
    this.initialIndex = 0,
    this.chatTitle = '',
  });

  @override
  State<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends State<MediaViewerScreen> {
  late PageController _pageController;
  late int _currentIndex;
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: _showControls ? AppBar(
        backgroundColor: Colors.black54,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          widget.chatTitle.isNotEmpty
              ? '${widget.chatTitle} · ${_currentIndex + 1}/${widget.mediaItems.length}'
              : '${_currentIndex + 1} / ${widget.mediaItems.length}',
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.save_alt, color: Colors.white),
            onPressed: () => _saveMedia(context),
          ),
          IconButton(
            icon: const Icon(Icons.share, color: Colors.white),
            onPressed: () => _shareMedia(context),
          ),
        ],
      ) : null,
      body: GestureDetector(
        onTap: () => setState(() => _showControls = !_showControls),
        child: PageView.builder(
          controller: _pageController,
          itemCount: widget.mediaItems.length,
          onPageChanged: (index) => setState(() => _currentIndex = index),
          itemBuilder: (context, index) {
            final item = widget.mediaItems[index];
            return _buildMediaItem(context, item);
          },
        ),
      ),
    );
  }

  Widget _buildMediaItem(BuildContext context, MediaItem item) {
    return Center(
      child: InteractiveViewer(
        minScale: 0.5,
        maxScale: 4.0,
        child: item.type == MediaType.video
            ? _VideoPlayerWidget(item: item, showControls: _showControls)
            : _buildImage(item),
      ),
    );
  }

  Widget _buildImage(MediaItem item) {
    final src = item.effectiveSource;
    if (src == null || src.isEmpty) {
      return const Icon(Icons.image, color: Colors.white54, size: 64);
    }
    if (src.startsWith('http')) {
      return Image.network(
        src,
        fit: BoxFit.contain,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return Center(
            child: CircularProgressIndicator(
              value: progress.expectedTotalBytes != null
                  ? progress.cumulativeBytesLoaded / progress.expectedTotalBytes!
                  : null,
              color: Colors.white,
            ),
          );
        },
        errorBuilder: (_, __, ___) => const Icon(
          Icons.broken_image,
          color: Colors.white54,
          size: 64,
        ),
      );
    }
    // Локальный файл (P2P-передача, скачанное, кэш)
    final path = src.startsWith('file://') ? src.substring(7) : src;
    final file = File(path);
    if (!file.existsSync()) {
      return const Icon(Icons.broken_image, color: Colors.white54, size: 64);
    }
    return Image.file(file, fit: BoxFit.contain);
  }

  Future<void> _saveMedia(BuildContext context) async {
    final item = widget.mediaItems[_currentIndex];
    final sourcePath = item.localPath ?? item.url;

    if (sourcePath == null || sourcePath.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Невозможно сохранить — нет файла')),
      );
      return;
    }

    try {
      if (item.localPath != null && File(item.localPath!).existsSync()) {
        await Share.shareXFiles([XFile(item.localPath!)], text: 'ЧАРО — медиа');
      } else {
        await Share.share(sourcePath, subject: 'ЧАРО — медиа');
      }
      logger.i('💾 Media saved/shared: ${item.id}');
    } catch (e) {
      logger.e('💾 Save/share failed: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка: $e')),
      );
    }
  }

  Future<void> _shareMedia(BuildContext context) async {
    final item = widget.mediaItems[_currentIndex];
    final sourcePath = item.localPath ?? item.url;

    if (sourcePath == null || sourcePath.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Невозможно поделиться — нет файла')),
      );
      return;
    }

    try {
      if (item.localPath != null && File(item.localPath!).existsSync()) {
        await Share.shareXFiles([XFile(item.localPath!)], text: 'ЧАРО — медиа');
      } else {
        await Share.share(sourcePath, subject: 'ЧАРО — медиа');
      }
      logger.i('📤 Media shared: ${item.id}');
    } catch (e) {
      logger.e('📤 Share failed: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка: $e')),
      );
    }
  }
}

/// ─── Видео-плеер ─────────────────────────────────────────────────
/// Настоящее воспроизведение: play/pause, перемотка, звук/без звука.
/// На платформах без нативного видео (Windows/Linux) — понятное
/// сообщение вместо падения.
class _VideoPlayerWidget extends StatefulWidget {
  final MediaItem item;
  final bool showControls;

  const _VideoPlayerWidget({required this.item, required this.showControls});

  @override
  State<_VideoPlayerWidget> createState() => _VideoPlayerWidgetState();
}

class _VideoPlayerWidgetState extends State<_VideoPlayerWidget> {
  VideoPlayerController? _controller;
  bool _initialized = false;
  bool _failed = false;
  bool _muted = false;
  bool _wasPlaying = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final src = widget.item.effectiveSource;
    if (src == null || src.isEmpty) {
      setState(() => _failed = true);
      return;
    }
    try {
      final VideoPlayerController c;
      if (src.startsWith('http')) {
        c = VideoPlayerController.networkUrl(Uri.parse(src));
      } else {
        final path = src.startsWith('file://') ? src.substring(7) : src;
        c = VideoPlayerController.file(File(path));
      }
      _controller = c;
      await c.initialize();
      if (mounted) {
        setState(() => _initialized = true);
        c.setLooping(true);
        c.play();
      }
    } catch (e) {
      logger.w('Видео недоступно: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.videocam_off, color: Colors.white54, size: 64),
          const SizedBox(height: 12),
          Text(
            'Видео недоступно на этой платформе\n(смотрите на телефоне или в вебе)',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 13),
          ),
        ],
      );
    }
    if (!_initialized || _controller == null) {
      return const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: Colors.white),
          SizedBox(height: 12),
          Text('Загрузка видео…', style: TextStyle(color: Colors.white54)),
        ],
      );
    }
    final c = _controller!;
    return AspectRatio(
      aspectRatio: c.value.aspectRatio,
      child: Stack(
        alignment: Alignment.center,
        children: [
          GestureDetector(
            onTap: () {
              setState(() {
                c.value.isPlaying ? c.pause() : c.play();
              });
            },
            child: VideoPlayer(c),
          ),

          // Центральная кнопка play/pause
          if (widget.showControls)
            GestureDetector(
              onTap: () => setState(() => c.value.isPlaying ? c.pause() : c.play()),
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.black45,
                  shape: BoxShape.circle,
                ),
                padding: const EdgeInsets.all(16),
                child: Icon(
                  c.value.isPlaying ? Icons.pause : Icons.play_arrow,
                  color: Colors.white,
                  size: 44,
                ),
              ),
            ),

          // Нижняя панель: перемотка, время, звук
          if (widget.showControls)
            Positioned(
              left: 0, right: 0, bottom: 8,
              child: ValueListenableBuilder(
                valueListenable: c,
                builder: (context, VideoPlayerValue v, _) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      VideoProgressIndicator(
                        c,
                        allowScrubbing: true,
                        colors: const VideoProgressColors(
                          playedColor: Colors.white,
                          backgroundColor: Colors.white24,
                          bufferedColor: Colors.white38,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          children: [
                            Text(
                              '${_fmt(v.position)} / ${_fmt(v.duration)}',
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                            ),
                            const Spacer(),
                            GestureDetector(
                              onTap: () => setState(() {
                                _muted = !_muted;
                                c.setVolume(_muted ? 0 : 1);
                              }),
                              child: Icon(
                                _muted ? Icons.volume_off : Icons.volume_up,
                                color: Colors.white, size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class MediaItem {
  final String id;
  final MediaType type;
  final String? url;
  final String? thumbnailUrl;
  final String? localPath;

  const MediaItem({
    required this.id,
    required this.type,
    this.url,
    this.thumbnailUrl,
    this.localPath,
  });

  /// Источник для показа: локальный файл приоритетнее (не тратит трафик),
  /// затем сетевой URL.
  String? get effectiveSource {
    final lp = localPath;
    if (lp != null && lp.isNotEmpty) return lp;
    return url;
  }
}

enum MediaType { image, video }
