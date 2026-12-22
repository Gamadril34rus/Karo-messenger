// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show AssetManifest, rootBundle;

import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/charo_widgets.dart';

/// Панель «Эмодзи / Стикеры» над строкой ввода — в духе Telegram.
///
/// Вкладка «Эмодзи» вставляет символы в поле ввода (панель не закрывается,
/// чтобы можно было набрать несколько подряд). Вкладка «Стикеры» показывает
/// встроенные наборы и отправляет стикер одним нажатием.
class EmojiStickerSheet extends StatefulWidget {
  final ValueChanged<String> onEmojiSelected;
  final ValueChanged<String> onStickerSelected;

  const EmojiStickerSheet({
    super.key,
    required this.onEmojiSelected,
    required this.onStickerSelected,
  });

  /// Открыть панель над строкой ввода
  static Future<void> show(
    BuildContext context, {
    required ValueChanged<String> onEmojiSelected,
    required ValueChanged<String> onStickerSelected,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => EmojiStickerSheet(
        onEmojiSelected: onEmojiSelected,
        onStickerSelected: onStickerSelected,
      ),
    );
  }

  @override
  State<EmojiStickerSheet> createState() => _EmojiStickerSheetState();
}

class _EmojiStickerSheetState extends State<EmojiStickerSheet>
    with SingleTickerProviderStateMixin {
  /// Эмодзи по группам (в духе Telegram): 8 категорий, 300+ символов.
  /// Вкладка «Эмодзи» вставляет символы в поле ввода.
  static const Map<String, List<String>> _emojiGroups = {
    '😀': [
      '😀','😃','😄','😁','😆','😅','🤣','😂','🙂','🙃','😉','😊','😇','🥰','😍','🤩',
      '😘','😗','😚','😙','🥲','😋','😛','😜','🤪','😝','🤑','🤗','🤭','🤫','🤔','🤐',
      '🤨','😐','😑','😶','😏','😒','🙄','😬','😮','😴','🤥','😌','😔','😪','🤤','😷',
    ],
    '👋': [
      '👋','🤚','🖐️','✋','🖖','👌','🤌','🤏','✌️','🤞','🫰','🤟','🤘','🤙','👈','👉',
      '👆','👇','☝️','👍','👎','✊','👊','🤛','🤜','👏','🙌','🫶','👐','🤲','🤝','🙏',
      '💪','🦾','🦵','🦶','👂','👃','🧠','🫀','👀','👁️','👅','👄','🫡','🫠','🫢','🫣',
    ],
    '🐶': [
      '🐶','🐱','🐭','🐹','🐰','🦊','🐻','🐼','🐨','🐯','🦁','🐮','🐷','🐸','🐵','🙈',
      '🙉','🙊','🐒','🦆','🦅','🦉','🦇','🐺','🐗','🐴','🦄','🐝','🐛','🦋','🐌','🐞',
      '🐜','🪰','🕷️','🦂','🐢','🐍','🦎','🦖','🦕','🐙','🦑','🦐','🦞','🦀','🐡','🐠',
    ],
    '🍎': [
      '🍏','🍎','🍐','🍊','🍋','🍌','🍉','🍇','🍓','🫐','🍈','🍒','🍑','🥭','🍍','🥥',
      '🥝','🍅','🍆','🥑','🥦','🥬','🥒','🌶️','🌽','🥕','🧄','🧅','🥔','🍠','🥐','🥯',
      '🍞','🥖','🧀','🥚','🍳','🧇','🥞','🧈','🍗','🍖','🌭','🍔','🍟','🍕','🥪','🌮',
      '🌯','🥗','🍝','🍜','🍲','🍣','🍱','🍛','🍚','🍘','🍥','🥟','🍤','🍦','🍰','🎂',
    ],
    '⚽': [
      '⚽','🏀','🏈','⚾','🥎','🎾','🏐','🏉','🥏','🎱','🪀','🏓','🏸','🏒','🏑','🥍',
      '🏏','🥅','⛳','🪁','🏹','🎣','🤿','🥊','🥋','🎽','🛹','🛼','🛷','⛸️','🥌','🎿',
      '⛷️','🏂','🚴','🚵','🧗','🏇','🏊','🏄','🚣','🧘','🏃','🚶','💃','🕺','🤸','🤾',
    ],
    '🚗': [
      '🚗','🚕','🚙','🚌','🚎','🏎️','🚓','🚑','🚒','🚐','🛻','🚚','🚛','🚜','🛵','🏍️',
      '🚲','🛴','🚨','🚔','🚍','🚘','🚖','🚡','🚠','🚟','🚃','🚋','🚞','🚝','🚄','🚅',
      '✈️','🛫','🛬','🛩️','🚀','🛸','🚁','⛵','🚤','🛥️','🛳️','⚓','🗺️','🧭','🏔️','🌋',
    ],
    '💡': [
      '⌚','📱','💻','⌨️','🖥️','🖨️','🖱️','💽','💾','💿','📀','📷','📸','📹','🎥','📞',
      '☎️','📟','📠','📺','📻','🎙️','🎚️','🎛️','🧭','⏱️','⏰','⏳','📡','🔋','🔌','💡',
      '🔦','🕯️','🧯','🛢️','💸','💵','💰','💳','💎','⚖️','🔧','🔨','⚒️','🛠️','⛏️','🔩',
      '🧲','🔫','💣','🧨','🪓','🔪','🗡️','🛡️','🚬','⚰️','⚱️','🔮','📿','🧿','💈','🪄',
    ],
    '❤️': [
      '❤️','🩷','🧡','💛','💚','💙','🩵','💜','🖤','🩶','🤍','🤎','❤️‍🔥','❤️‍🩹','💔','❣️',
      '💕','💞','💓','💗','💖','💘','💝','💟','☮️','✝️','☪️','🕉️','☸️','✡️','🔯','🕎',
      '☯️','☦️','⛎','♈','♉','♊','♋','♌','♍','♎','♏','♐','♑','♒','♓','🆔',
      '⚛️','🉑','☢️','☣️','📴','📳','🈶','🈚','🈸','🈺','🈷️','✴️','🆚','💮','💯','🔊',
    ],
    '🎉': [
      '🎉','🎊','🎈','🎁','🎀','🪄','🪅','🎃','👻','💀','☠️','👽','🤖','😺','😸','😹',
      '😻','😼','😽','🙀','😿','😾','🫠','🤡','🥳','🥸','😈','🕺','🎪','🎭','🎨','🎬','🎤',
      '🎧','🎼','🎹','🥁','🎷','🎺','🎸','🪕','🎻','🎲','♟️','🎯','🎳','🎮','🎰','🧩',
    ],
    '😄': [
      '🥱','🥴','🤮','🤢','🤧','🤒','🤕','😷','🤯','🥳','🥸','🧐','😕','😟','🙁','☹️',
      '😣','😖','😫','😩','🥺','😢','😭','😤','😠','😡','🤬','🫡','🫢','🫣','🤫','🫥',
      '😵','😰','😨','😧','😦','🙄','😲','🫤','😳','🥵','🥶','😱','😎','🤠','🤪','🫨',
      '😵‍💫','🤍','🖤','🩶','💪','🫶','🤝','🙏','🙌','👏','🫡','🫰','🫵','🤌','🤏','🫱',
    ],
    '🇷🇺': [
      '🇷🇺','🇺🇦','🇰🇿','🇧🇾','🇺🇸','🇬🇧','🇩🇪','🇫🇷','🇮🇹','🇪🇸','🇵🇱','🇹🇷','🇨🇳','🇯🇵','🇰🇷','🇮🇳',
      '🇧🇷','🇦🇷','🇲🇽','🇨🇦','🇦🇺','🇳🇿','🇮🇱','🇦🇪','🇪🇬','🇿🇦','🇳🇬','🇰🇪','🇪🇹','🇮🇷','🇮🇶','🇸🇦',
      '🇵🇰','🇧🇩','🇹🇭','🇻🇳','🇮🇩','🇲🇾','🇵🇭','🇸🇬','🇰🇭','🇱🇦','🇲🇲','🇰🇬','🇺🇿','🇹🇯','🇦🇲','🇬🇪',
      '🇦🇿','🇹🇲','🇲🇳','🇫🇮','🇸🇪','🇳🇴','🇩🇰','🇳🇱','🇧🇪','🇨🇭','🇦🇹','🇵🇹','🇬🇷','🇨🇿','🇸🇰','🇭🇺',
    ],
    '⚙️': [
      '♻️','⚠️','🚫','🔞','📚','✏️','📎','📌','🔗','🖊️','💼','🗓️','📅','⏳','⌛','🕐',
      '📡','🔒','🔓','🔑','🛡️','⚔️','🧠','🫁','🦷','🦴','🧬','🔬','🩺','💉','💊','🩹',
      '🚑','🚒','🚓','🚔','🚦','🚧','⚓','🛟','🧯','🪝','🧰','🧲','🩻','🧪','🧫','🧴',
      '🧷','⚙️','🪛','🔨','🪚','🧱','🪨','🕯️','🪔','🧨','🎈','🧧','🎏','🎋','🎍','🪩',
    ],
  };

  static int get _emojiTotal =>
      _emojiGroups.values.map((g) => g.length).reduce((a, b) => a + b);

  /// Наборы стикеров: каталог → (имя, иконка)
  static const Map<String, Map<String, String>> _packMeta = {
    'charo_animals': {'name': 'Животные', 'icon': '🦊'},
    'charo_basics': {'name': 'Основные', 'icon': '✨'},
    'charo_cats': {'name': 'Котики', 'icon': '🐱'},
    'charo_cat_meme': {'name': 'Кот-Мемолог', 'icon': '😼'},
    'charo_emotions': {'name': 'Эмоции', 'icon': '😄'},
    'charo_food': {'name': 'Еда', 'icon': '🍕'},
    'charo_food_ru': {'name': 'Русская еда', 'icon': '🥟'},
    'charo_gaming': {'name': 'Игры', 'icon': '🎮'},
    'charo_holidays': {'name': 'Праздники', 'icon': '🎉'},
    'charo_love': {'name': 'Любовь', 'icon': '❤️'},
    'charo_meme': {'name': 'Мемы', 'icon': '💀'},
    'charo_memes': {'name': 'Мемы ЧАРО', 'icon': '🤣'},
    'charo_nature': {'name': 'Природа', 'icon': '🌿'},
    'charo_panda': {'name': 'Пандочка', 'icon': '🐼'},
    'charo_retro': {'name': 'Ретро', 'icon': '📻'},
    'charo_travel': {'name': 'Путешествия', 'icon': '✈️'},
    'charo_utya': {'name': 'Утя ЧАРО', 'icon': '🐤'},
    'charo_weather': {'name': 'Погода', 'icon': '⛅'},
    'charo_work': {'name': 'Работа', 'icon': '💼'},
  };

  late final TabController _tabs;
  List<_StickerPack> _packs = [];
  String? _packError;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _loadStickerPacks();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// Список стикеров берём из манифеста бандла — без хардкода имён файлов.
  /// Официальный API AssetManifest: читает AssetManifest.bin на нативных
  /// платформах и json+base64-обёртку на вебе (старый AssetManifest.json
  /// во Flutter 3.44 больше не генерируется).
  Future<void> _loadStickerPacks() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final byPack = <String, List<String>>{};
      for (final asset in manifest.listAssets()) {
        // 'assets/stickers/<набор>/<файл>.png' → набор = parts[2]
        if (!asset.startsWith('assets/stickers/')) continue;
        final parts = asset.split('/');
        if (parts.length < 4) continue; // сам каталог — не файл стикера
        // Только картинки: в каталоге лежат и служебные manifest.json / pack.json —
        // без фильтра они попадали в сетку пустыми ячейками.
        final ext = asset.lastIndexOf('.');
        if (ext == -1 || !const ['.png', '.webp', '.gif', '.jpg'].contains(asset.substring(ext).toLowerCase())) {
          continue;
        }
        final packDir = parts[2];
        byPack.putIfAbsent(packDir, () => []).add(asset);
      }
      final packs = byPack.entries
          .map((e) => _StickerPack(
                dir: e.key,
                files: e.value..sort(),
              ))
          .toList()
        ..sort((a, b) => _packName(a.dir).compareTo(_packName(b.dir)));
      if (mounted) {
        setState(() => _packError = packs.isEmpty ? 'Стикеры недоступны' : null);
        setState(() => _packs = packs);
      }
    } catch (e) {
      if (mounted) setState(() => _packError = 'Стикеры недоступны');
    }
  }

  String _packName(String dir) =>
      _packMeta[dir]?['name'] ?? dir.replaceAll('charo_', '');

  String _packIcon(String dir) => _packMeta[dir]?['icon'] ?? '🙂';

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 440,
      child: Column(
        children: [
          // ── Заголовок: вкладки + «Готово» ─────────────────────
          Row(
            children: [
              Expanded(
                child: TabBar(
                  controller: _tabs,
                  tabs: const [
                    Tab(text: 'Эмодзи'),
                    Tab(text: 'Стикеры'),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Готово'),
                ),
              ),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _buildEmojiGrid(),
                _buildStickerTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─── Эмодзи (по группам, как в Telegram) ─────────────────────────
  Widget _buildEmojiGrid() {
    final groups = _emojiGroups.keys.toList();
    return DefaultTabController(
      length: groups.length,
      child: Column(
        children: [
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: context.colors.primary,
            unselectedLabelColor: context.colors.onSurface.withOpacity(0.5),
            indicatorColor: context.colors.primary,
            tabs: [
              for (final g in groups)
                Tab(height: 44, child: Text(g, style: const TextStyle(fontSize: 18))),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                for (final g in groups) _buildOneEmojiGrid(_emojiGroups[g]!),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOneEmojiGrid(List<String> emojis) {
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 8,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemCount: emojis.length,
      itemBuilder: (context, index) {
        return GestureDetector(
          onTap: () => widget.onEmojiSelected(emojis[index]),
          child: Center(
            child: Text(
              emojis[index],
              style: const TextStyle(fontSize: 24),
            ),
          ),
        );
      },
    );
  }

  // ─── Стикеры ──────────────────────────────────────────────────
  Widget _buildStickerTab() {
    if (_packError != null) {
      return Center(child: Text(_packError!));
    }
    if (_packs.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return DefaultTabController(
      length: _packs.length,
      child: Column(
        children: [
          // Наборы стикеров
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: context.colors.primary,
            unselectedLabelColor: context.colors.onSurface.withOpacity(0.5),
            indicatorColor: context.colors.primary,
            tabs: _packs
                .map((p) => Tab(
                      height: 44,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_packIcon(p.dir),
                              style: const TextStyle(fontSize: 16)),
                          const SizedBox(width: 6),
                          Text(_packName(p.dir)),
                        ],
                      ),
                    ))
                .toList(),
          ),
          Expanded(
            child: TabBarView(
              children: _packs.map(_buildPackGrid).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPackGrid(_StickerPack pack) {
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemCount: pack.files.length,
      itemBuilder: (context, index) {
        final file = pack.files[index];
        return GestureDetector(
          onTap: () {
            Navigator.pop(context);
            widget.onStickerSelected(file);
          },
          child: Image.asset(
            file,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        );
      },
    );
  }
}

/// Набор стикеров: каталог + файлы бандла
class _StickerPack {
  final String dir;
  final List<String> files;

  const _StickerPack({required this.dir, required this.files});
}
