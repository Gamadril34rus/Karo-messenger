// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../../core/services/chat_wallpaper_store.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/haptic/haptic_service.dart';
import '../../../../shared/widgets/charo_widgets.dart';

/// Экран выбора фона чата — предустановленные градиенты и свои картинки.
/// Выбор сохраняется через ChatWallpaperStore и применяется в чате
/// мгновенно (ChangeNotifier).
class ChatWallpaperScreen extends StatefulWidget {
  final String chatId;

  const ChatWallpaperScreen({super.key, required this.chatId});

  @override
  State<ChatWallpaperScreen> createState() => _ChatWallpaperScreenState();
}

class _ChatWallpaperScreenState extends State<ChatWallpaperScreen> {
  String _selectedWallpaper = 'default';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadWallpaper();
  }

  Future<void> _loadWallpaper() async {
    final id = await ChatWallpaperStore.instance.wallpaperIdFor(widget.chatId);
    if (!mounted) return;
    setState(() {
      _selectedWallpaper = id;
      _loading = false;
    });
  }

  Future<void> _selectWallpaper(String id) async {
    HapticService.instance.selectionClick();
    setState(() => _selectedWallpaper = id);
    await ChatWallpaperStore.instance.setForChat(widget.chatId, id);
  }

  Future<void> _pickCustomImage() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      final path = result?.files.single.path;
      if (path == null) return;
      final id = await ChatWallpaperStore.instance.importCustomImage(path);
      await _selectWallpaper(id);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось загрузить изображение')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Фон чата')),
      body: Column(
        children: [
          // Preview
          Container(
            height: 200,
            margin: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: context.colors.outline.withOpacity(0.3),
              ),
              color: context.colors.surface,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Stack(
                children: [
                  // Background — те же декорации, что и в чате
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: ChatWallpaperStore.instance.decorationFor(
                        _selectedWallpaper,
                        Theme.of(context).brightness,
                      ),
                    ),
                  ),
                  // Mock messages
                  Positioned(
                    left: 16,
                    top: 20,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.85),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Привет! 👋',
                        style: TextStyle(fontSize: 14),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 16,
                    top: 60,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: context.colors.primary.withOpacity(0.85),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Привет! Как дела?',
                        style: TextStyle(fontSize: 14, color: Colors.white),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    top: 110,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.85),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Всё отлично! 🎉',
                        style: TextStyle(fontSize: 14),
                      ),
                    ),
                  ),
                  if (_loading)
                    const Positioned.fill(
                      child: Center(child: CircularProgressIndicator()),
                    ),
                ],
              ),
            ),
          ),

          // Grid of wallpapers
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.85,
              ),
              itemCount: ChatWallpaperStore.presets.length + 1,
              itemBuilder: (context, index) {
                // Последняя ячейка — своя картинка
                if (index == ChatWallpaperStore.presets.length) {
                  final isCustomSelected = _selectedWallpaper.startsWith(
                    'custom:',
                  );
                  return GestureDetector(
                    onTap: _pickCustomImage,
                    child: Container(
                      decoration: BoxDecoration(
                        color: context.colors.outlineVariant,
                        borderRadius: BorderRadius.circular(16),
                        border: isCustomSelected
                            ? Border.all(
                                color: context.colors.primary,
                                width: 3,
                              )
                            : Border.all(
                                color: context.colors.outline.withOpacity(0.2),
                              ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            isCustomSelected
                                ? Icons.check_circle
                                : Icons.add_photo_alternate_outlined,
                            color: context.colors.primary,
                            size: 28,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Своя картинка',
                            style: context.typography.bodySmall?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final wallpaper = ChatWallpaperStore.presets[index];
                final isSelected = _selectedWallpaper == wallpaper.id;
                return GestureDetector(
                  onTap: () => _selectWallpaper(wallpaper.id),
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: wallpaper.id == 'default'
                          ? null
                          : LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: wallpaper.colors,
                            ),
                      color: wallpaper.id == 'default'
                          ? context.colors.surface
                          : null,
                      borderRadius: BorderRadius.circular(16),
                      border: isSelected
                          ? Border.all(color: context.colors.primary, width: 3)
                          : Border.all(
                              color: context.colors.outline.withOpacity(0.2),
                            ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (isSelected)
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: context.colors.primary,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.check,
                              color: Colors.white,
                              size: 18,
                            ),
                          ),
                        const SizedBox(height: 6),
                        Text(
                          wallpaper.name,
                          style: context.typography.bodySmall?.copyWith(
                            color:
                                wallpaper.id == 'night' ||
                                    wallpaper.id == 'charcoal'
                                ? Colors.white
                                : null,
                            fontWeight: isSelected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
