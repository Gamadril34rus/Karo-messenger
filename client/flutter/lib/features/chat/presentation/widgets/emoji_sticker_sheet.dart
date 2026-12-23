// © 2024-2026 Бутаев Алексей Юрьевич. All rights reserved. PROPRIETARY AND CONFIDENTIAL.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show AssetManifest, rootBundle;

import '../../../../core/audio/animated_emoji_service.dart';
import '../../../../core/services/emoji_catalog_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/charo_widgets.dart';

/// Панель «Эмодзи / Стикеры / Анимированные» над строкой ввода — в
/// духе Telegram.
///
/// Вкладка «Эмодзи» вставляет символы в поле ввода (панель не
/// закрывается, чтобы можно было набрать несколько подряд) и умеет
/// искать по онлайн-базе (emojilib: «cat», «fire», …). Вкладка
/// «Стикеры» показывает встроенные наборы и отправляет стикер одним
/// нажатием. Вкладка «Анимированные» — фирменные анимированные
/// эмодзи ЧАРО (в духе ICQ): тап вставляет маркер [charo:id] в поле.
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

  // ── Онлайн-база эмодзи (emojilib + Twemoji-иконки) ─────────────
  final _searchCtrl = TextEditingController();
  List<OnlineEmojiHit>? _searchHits;
  bool _searchLoading = false;
  String? _searchError;

  // ── Анимированные эмодзи ЧАРО (в духе ICQ) ─────────────────────
  List<AnimatedEmojiData> _animated = [];
  bool _animatedPreloaded = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _loadStickerPacks();
    _preloadAnimated();
  }

  Future<void> _preloadAnimated() async {
    await AnimatedEmojiRegistry.preloadAll();
    if (mounted) {
      setState(() {
        _animated = AnimatedEmojiRegistry.allData;
        _animatedPreloaded = true;
      });
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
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
                    Tab(text: 'Анимированные'),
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
                _buildAnimatedTab(),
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
    return Column(
      children: [
        // Поиск по онлайн-базе (emojilib): «cat», «fire», «сердце»…
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Поиск по онлайн-базе эмодзи…',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searchCtrl.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchHits = null);
                        },
                      ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onSubmitted: _runOnlineSearch,
              onChanged: (v) => setState(() {}), // обновить suffixIcon
            ),
          ),
          if (_searchLoading)
            const LinearProgressIndicator(minHeight: 2),
          if (_searchError != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_searchError!,
                  style: const TextStyle(fontSize: 12),
                  textAlign: TextAlign.center),
            ),
          Expanded(
            child: _searchHits != null ? _buildSearchResults() : DefaultTabController(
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
            ),
          ),
        ],
      );
  }

  Future<void> _runOnlineSearch(String query) async {
    if (query.trim().isEmpty) return;
    setState(() {
      _searchLoading = true;
      _searchError = null;
    });
    try {
      final hits =
          await EmojiCatalogService.instance.search(query);
      setState(() {
        _searchLoading = false;
        _searchHits = hits;
        if (hits.isEmpty) {
          _searchError = 'Ничего не нашлось. База понимает английские '
              'слова: cat, fire, love, angry…';
        }
      });
    } catch (_) {
      setState(() {
        _searchLoading = false;
        _searchError = 'Онлайн-база недоступна — проверьте соединение';
      });
    }
  }

  Widget _buildSearchResults() {
    final hits = _searchHits ?? const <OnlineEmojiHit>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            'Онлайн-база: ${hits.length} найдено',
            style: context.typography.bodySmall
                ?.copyWith(color: context.colors.onSurface.withOpacity(0.6)),
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 8,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
            ),
            itemCount: hits.length,
            itemBuilder: (context, index) {
              final hit = hits[index];
              return GestureDetector(
                onTap: () => widget.onEmojiSelected(hit.emoji),
                child: Tooltip(
                  message: hit.name,
                  child: Center(
                    child: Text(hit.emoji,
                        style: const TextStyle(fontSize: 24)),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // ─── Анимированные эмодзи ЧАРО (в духе ICQ) ──────────────────────
  Widget _buildAnimatedTab() {
    if (!_animatedPreloaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_animated.isEmpty) {
      return const Center(child: Text('Анимированные эмодзи недоступны'));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            'Живые смайлики ЧАРО — как в старой доброй аське. Тап — '
            'вставить в сообщение (работает у собеседников в ЧАРО).',
            style: context.typography.bodySmall
                ?.copyWith(color: context.colors.onSurface.withOpacity(0.6)),
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.85,
            ),
            itemCount: _animated.length,
            itemBuilder: (context, index) {
              final data = _animated[index];
              return GestureDetector(
                onTap: () => widget.onEmojiSelected('[charo:${data.id}]'),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(
                      child: AnimatedEmoji(
                        data: data,
                        size: 56,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      data.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.typography.bodySmall?.copyWith(
                        fontSize: 10,
                        color: context.colors.onSurface.withOpacity(0.7),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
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
