import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/character.dart';
import '../../core/models/item_edits.dart';
import '../../core/services/image_storage_service.dart';
import '../../core/state/character_provider.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/lorebook_provider.dart';
import '../../core/utils/edit_session.dart';
import '../../core/utils/id_generator.dart';
import '../../core/utils/platform_paths.dart';
import '../../core/utils/time_helpers.dart';
import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/theme/banner_crop.dart';
import '../../shared/theme/theme_provider.dart';
import '../../shared/widgets/banner_crop_sheet.dart';
import '../../shared/widgets/deleted_item_sheet.dart';
import '../../shared/widgets/editor_actions.dart';
import '../../shared/widgets/generic_editor.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_list_screen.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/glaze_tab_bar.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/help_tip.dart';
import '../../shared/widgets/sheet_view.dart';

/// Opens the editor for character [charId]: on desktop in a floating window of
/// its own, which leaves the rest of the app usable and can sit beside other
/// editors (opening one already open brings it to the front); on phones as the
/// editor's route.
Future<void> openCharacterEditor(BuildContext context, String charId) async {
  final view = Uri(
    path: 'character-editor',
    queryParameters: {'id': charId},
  ).toString();
  if (floatOnDesktop(context, view)) return;
  await context.push<void>('/character/$charId/edit');
}

/// Opens a blank editor for a new character, the way [openCharacterEditor]
/// opens an existing one.
Future<void> openCharacterCreator(BuildContext context) async {
  final view = Uri(
    path: 'character-editor',
    queryParameters: {'new': generateId()},
  ).toString();
  if (floatOnDesktop(context, view)) return;
  await context.push<void>('/character/create');
}

class CharacterEditorScreen extends ConsumerStatefulWidget {
  final String charId;
  final bool isNew;
  const CharacterEditorScreen({
    super.key,
    required this.charId,
    this.isNew = false,
  });

  @override
  ConsumerState<CharacterEditorScreen> createState() =>
      _CharacterEditorScreenState();
}

class _CharacterEditorScreenState extends ConsumerState<CharacterEditorScreen> {
  static const _basicKeys = {
    'name',
    'display_name',
    'creator',
    'tags',
    'world',
  };
  static const _characterKeys = {
    'description',
    'personality',
    'scenario',
    'appearance',
  };
  static const _greetingKeys = {
    'first_mes',
    'alternate_greetings',
    'mes_example',
  };
  static const _promptKeys = {
    'system_prompt',
    'post_history_instructions',
    'creator_notes',
    'depth_prompt',
    'depth_prompt_role',
    'depth_prompt_depth',
  };

  ImageStorageService? _draftStorage;
  Future<void>? _picking;
  bool _loading = true;
  bool _notFound = false;
  bool _saving = false;
  int _tabIndex = 0;
  Map<String, dynamic> _item = {};
  BannerCrop _bannerCrop = BannerCrop.initial;
  List<String> _lorebookNames = [];

  /// The card being edited. Changes when a deleted one is kept as a new copy.
  late String _effectiveId = widget.isNew ? generateId() : widget.charId;
  late final int _openedAt = currentTimestampSeconds();
  EditSession<Character>? _session;

  /// Outlives the editor, for a question that comes up while it is closing.
  late BuildContext _rootContext;
  // GenericEditor can enqueue its final snapshot during disposal. Resolve
  // the keep-alive notifier before the widget loses access to ref.
  late final CharactersNotifier _characters;

  @override
  void initState() {
    super.initState();
    _characters = ref.read(charactersProvider.notifier);
    unawaited(_loadLorebookNames());
    if (widget.isNew) {
      _item = _blankItem();
      _session = _openSession(null);
      _loading = false;
    } else {
      _loadCharacter();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rootContext = Navigator.of(context, rootNavigator: true).context;
  }

  EditSession<Character> _openSession(Character? stored) =>
      EditSession<Character>(
        stored: stored,
        current: () => _snapshot(_item, _bannerCrop),
        viewOf: (card) => _snapshot(
          _itemOf(card),
          BannerCrop.fromExtensions(card.extensions),
        ),
        show: _show,
        isOpen: () => mounted,
        apply: applyCharacterEdits,
        create: (card) async {
          final created = card.copyWith(id: _effectiveId);
          await _characters.add(created);
          return created;
        },
        change: (change) => _characters.mutate(
          _effectiveId,
          (latest) =>
              change(latest).copyWith(updatedAt: currentTimestampSeconds()),
        ),
        onDeleted: _keepDeleted,
      );

  /// The card was deleted while it was being edited: its text can still be
  /// kept, as a new character.
  Future<Character?> _keepDeleted(Character edited) async {
    final keep = await askKeepDeletedItem(
      _rootContext,
      name: characterDisplayName(edited),
    );
    if (!keep) return null;
    final id = generateId();
    final now = currentTimestampSeconds();
    final copy = edited.copyWith(
      id: id,
      avatarPath: pictureStillThere(edited.avatarPath),
      gallery: const [],
      currentSessionIndex: 0,
      variantGroupId: id,
      variantName: null,
      variantOrder: 0,
      createdAt: now,
      updatedAt: now,
    );
    await _characters.add(copy);
    _effectiveId = id;
    return copy;
  }

  void _show(Character card) => setState(() {
    _item = _itemOf(card);
    _bannerCrop = BannerCrop.fromExtensions(card.extensions);
  });

  Map<String, dynamic> _blankItem() => {
    'name': '',
    'display_name': '',
    'description': '',
    'personality': '',
    'scenario': '',
    'appearance': '',
    'first_mes': '',
    'alternate_greetings': <String>[],
    'mes_example': '',
    'system_prompt': '',
    'post_history_instructions': '',
    'creator': '',
    'creator_notes': '',
    'tags': <String>[],
    'avatarPath': null,
    'depth_prompt': '',
    'depth_prompt_depth': 4,
    'depth_prompt_role': 'system',
    'world': null,
  };

  bool get _hasUnsavedNewDraft {
    if (!widget.isNew) return false;
    if (_bannerCrop != BannerCrop.initial) return true;
    for (final key in const [
      'name',
      'display_name',
      'description',
      'personality',
      'scenario',
      'appearance',
      'first_mes',
      'mes_example',
      'system_prompt',
      'post_history_instructions',
      'creator',
      'creator_notes',
      'depth_prompt',
      'avatarPath',
      'world',
    ]) {
      final value = _item[key];
      if (value is String && value.isNotEmpty) return true;
    }
    final tags = _item['tags'];
    if (tags is List && tags.isNotEmpty) return true;
    final alts = _item['alternate_greetings'];
    if (alts is List && alts.isNotEmpty) {
      return true;
    }
    if ((_item['depth_prompt_depth'] as int? ?? 4) != 4) return true;
    if ((_item['depth_prompt_role'] as String? ?? 'system') != 'system') {
      return true;
    }
    return false;
  }

  Future<void> _loadLorebookNames() async {
    final lorebooks = await ref.read(lorebooksProvider.future);
    if (mounted) {
      setState(() {
        _lorebookNames = lorebooks.map((lb) => lb.name).toList()..sort();
      });
    }
  }

  Future<void> _loadCharacter() async {
    final chars = await ref.read(charactersProvider.future);
    final char = chars.where((c) => c.id == widget.charId).firstOrNull;
    if (char != null && mounted) {
      _item = _itemOf(char);
      _bannerCrop = BannerCrop.fromExtensions(char.extensions);
      _session = _openSession(char);
      setState(() => _loading = false);
    } else if (mounted) {
      setState(() {
        _loading = false;
        _notFound = true;
      });
    }
  }

  static Map<String, dynamic> _itemOf(Character char) => {
    'name': char.name,
    'display_name': char.displayName ?? '',
    'description': char.description ?? '',
    'personality': char.personality ?? '',
    'scenario': char.scenario ?? '',
    'appearance': char.appearance ?? '',
    'first_mes': char.firstMes ?? '',
    'alternate_greetings': List<String>.from(char.alternateGreetings),
    'mes_example': char.mesExample ?? '',
    'system_prompt': char.systemPrompt ?? '',
    'post_history_instructions': char.postHistoryInstructions ?? '',
    'creator': char.creator ?? '',
    'creator_notes': char.creatorNotes ?? '',
    'tags': List<String>.from(char.tags),
    'avatarPath': char.avatarPath,
    'depth_prompt': char.depthPrompt,
    'depth_prompt_depth': char.depthPromptDepth,
    'depth_prompt_role': char.depthPromptRole,
    'world': char.world,
  };

  void _goBack() {
    // A desktop window: close it.
    if (popDesktopWindow(context)) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/characters');
    }
  }

  Future<bool> _confirmDiscardIfNeeded() async {
    if (_saving) return false;
    if (!_hasUnsavedNewDraft) return true;
    final draftId = _effectiveId;
    final discard = await confirmEditorDiscard(context);
    if (!mounted || draftId != _effectiveId) return false;
    return discard;
  }

  Future<void> _handleBack() async {
    if (!await _confirmDiscardIfNeeded()) return;
    if (mounted) _goBack();
  }

  Future<void> _saveAndClose() async {
    if (_picking != null) await _picking;
    if (!mounted || _saving) return;
    if ((_item['name'] as String?)?.trim().isEmpty ?? true) {
      GlazeToast.show(context, 'error_name_required'.tr());
      if (_tabIndex != 0) setState(() => _tabIndex = 0);
      return;
    }
    setState(() => _saving = true);
    final snapshot = _item;
    final ok = await _save();
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok && identical(snapshot, _item)) _goBack();
  }

  @override
  void dispose() {
    final storage = _draftStorage;
    if (storage != null) unawaited(_releaseDraftAvatar(storage));
    super.dispose();
  }

  Future<void> _releaseDraftAvatar(ImageStorageService storage) async {
    // A route can disappear while either the image or the card is writing.
    await _picking;
    await _session?.settled;
    if (_session?.stored?.avatarPath != null) return;
    try {
      await storage.deleteAvatar(_effectiveId);
    } on FileSystemException catch (error) {
      debugPrint('Could not remove discarded character avatar: $error');
    }
  }

  Future<void> _pickAvatar() async {
    if (_saving || _picking != null) return;
    try {
      await (_picking = _importAvatar());
    } finally {
      _picking = null;
    }
  }

  Future<void> _importAvatar() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.image,
        withData: Platform.isAndroid || Platform.isIOS,
      );
      if (result == null || result.files.isEmpty) return;

      final selected = result.files.first;
      final bytes =
          selected.bytes ??
          (selected.path == null
              ? null
              : await File(selected.path!).readAsBytes());
      if (bytes == null) {
        throw const FormatException('The selected image could not be read');
      }

      if (!mounted) return;
      final storage = await ref.read(imageStorageProvider.future);
      if (!mounted) return;
      if (widget.isNew) _draftStorage = storage;
      final savedPath = await storage.saveAvatar(_effectiveId, bytes);
      await FileImage(File(savedPath)).evict();
      final thumbPath = storage.thumbnailPath(savedPath);
      if (thumbPath != null) await FileImage(File(thumbPath)).evict();
      if (mounted) {
        bumpAvatarVersion(ref);
        setState(() {
          _item = {..._item, 'avatarPath': savedPath};
        });
        if (!widget.isNew) {
          // The new picture usually has the old one's file name.
          unawaited(_save(force: true));
        }
      }
    } catch (e) {
      if (mounted) {
        GlazeErrorDialog.show(
          context,
          e,
          prefix: 'error_avatar_import_failed_prefix'.tr(),
        );
      }
    }
  }

  String? _trimOrNull(Object? value) {
    final text = (value as String?)?.trim();
    return (text == null || text.isEmpty) ? null : text;
  }

  String? _body(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  /// Writes what changed in the editor; false when it was not kept.
  Future<bool> _save({bool force = false}) async {
    final session = _session;
    if (session == null) return false;
    // A new card without a name is not saved; an existing one keeps its name.
    if (widget.isNew && _trimOrNull(_item['name']) == null) return false;
    try {
      return await session.save(force: force);
    } catch (e) {
      if (mounted) {
        GlazeErrorDialog.show(
          context,
          e,
          prefix: 'error_save_failed_prefix'.tr(),
        );
      }
      return false;
    }
  }

  /// The fields this editor shows, as a card. Whatever it does not edit, such
  /// as the gallery or the favourite mark, is left out.
  Character _snapshot(Map<String, dynamic> item, BannerCrop crop) {
    List<String> texts(String key) => [
      for (final text in item[key] as List<dynamic>? ?? const []) '$text',
    ];
    return Character(
      // Not compared: a card kept as a new copy gets another id.
      id: '',
      name: _trimOrNull(item['name']) ?? _session?.synced?.name ?? '',
      displayName: _trimOrNull(item['display_name']),
      avatarPath: item['avatarPath'] as String?,
      description: _body(item['description']),
      personality: _body(item['personality']),
      scenario: _body(item['scenario']),
      appearance: _body(item['appearance']),
      firstMes: _body(item['first_mes']),
      mesExample: _body(item['mes_example']),
      systemPrompt: _body(item['system_prompt']),
      postHistoryInstructions: _body(item['post_history_instructions']),
      creator: _trimOrNull(item['creator']),
      creatorNotes: _body(item['creator_notes']),
      tags: texts('tags'),
      alternateGreetings: texts('alternate_greetings'),
      createdAt: _openedAt,
      updatedAt: _openedAt,
      extensions: BannerCrop.writeToExtensions(const {}, crop),
      depthPrompt: _body(item['depth_prompt']) ?? '',
      depthPromptDepth: item['depth_prompt_depth'] as int? ?? 4,
      depthPromptRole: item['depth_prompt_role'] as String? ?? 'system',
      world: item['world'] as String?,
    );
  }

  bool get _showNameError =>
      !widget.isNew && _trimOrNull(_item['name']) == null;

  void _mergeTabValues(Set<String> keys, Map<String, dynamic> values) {
    final wasDirty = _hasUnsavedNewDraft;
    final hadNameError = _showNameError;
    _item = {..._item};
    for (final key in keys) {
      if (values.containsKey(key)) {
        _item[key] = values[key];
      }
    }
    if (mounted &&
        (wasDirty != _hasUnsavedNewDraft || hadNameError != _showNameError)) {
      setState(() {});
    }
  }

  /// Depths 0–20, plus the card's own value when an imported card uses a
  /// deeper one, so the selector can still show it.
  List<int> _depthOptions() {
    final current = _item['depth_prompt_depth'];
    return [
      for (var i = 0; i <= 20; i++) i,
      if (current is int && current > 20) current,
    ];
  }

  String _getFieldLabel(String field) => switch (field) {
    'system_prompt' => 'label_char_prompt'.tr().replaceAll(
      RegExp(r'Character|персонажа', caseSensitive: false),
      'role_system'.tr(),
    ),
    'post_history_instructions' =>
      "${'block_chat_history'.tr()} ${'guidance_placeholder'.tr().replaceAll('...', '')}",
    'creator_notes' => 'label_creator_notes'.tr(),
    'depth_prompt' =>
      '${'label_depth'.tr()} ${'placeholder_prompt_text'.tr().replaceAll('...', '')}',
    _ => field,
  };

  Future<void> _openBannerCrop() async {
    final rawPath = _item['avatarPath'] as String?;
    final resolved = resolveGlazeFilePath(rawPath);
    if (resolved == null || resolved.isEmpty) return;
    final preset = ref.read(themeProvider).activePreset;
    final displayName = (_item['display_name'] as String?)?.trim() ?? '';
    final rawName = (_item['name'] as String?)?.trim() ?? '';
    final name = displayName.isNotEmpty
        ? displayName
        : (rawName.isNotEmpty ? rawName : '?');
    final saved = await BannerCropSheet.show(
      context,
      imagePath: resolved,
      characterName: name,
      initialCrop: _bannerCrop,
      avatarScale: preset.avatarScale,
      borderRadius: preset.charBubbleRadius,
    );
    if (saved == null || !mounted) return;
    setState(() => _bannerCrop = saved);
    if (!widget.isNew) await _save();
  }

  List<GenericEditorSection> _basicSections() => [
    GenericEditorSection(
      title: null,
      fields: [
        GenericEditorField(key: 'name', label: 'label_name'.tr(), type: 'text'),
        if (_showNameError)
          GenericEditorField(
            key: 'name_required',
            label: '',
            type: 'info',
            text: 'error_name_required'.tr(),
          ),
        GenericEditorField(
          key: 'display_name',
          label: 'label_display_name'.tr(),
          type: 'text',
        ),
        GenericEditorField(
          key: 'creator',
          label: 'placeholder_author_name'.tr(),
          type: 'text',
        ),
        GenericEditorField(
          key: 'tags',
          label: 'label_tags'.tr(),
          type: 'tags',
          placeholder: 'tag1, tag2, tag3',
        ),
      ],
    ),
    GenericEditorSection(
      title: 'menu_lorebooks'.tr(),
      fields: [
        GenericEditorField(
          key: 'world',
          label: 'menu_lorebooks'.tr(),
          type: 'select',
          options: [
            {'label': 'label_none'.tr(), 'value': null},
            ..._lorebookNames.map((name) => {'label': name, 'value': name}),
          ],
        ),
      ],
    ),
  ];

  List<GenericEditorSection> _characterSections() => [
    GenericEditorSection(
      title: 'sheet_title_char_options'.tr(),
      fields: [
        GenericEditorField(
          key: 'description',
          label: 'label_description'.tr(),
          type: 'textarea',
          rows: 5,
          expandable: true,
        ),
        GenericEditorField(
          key: 'personality',
          label: 'label_personality'.tr(),
          type: 'textarea',
          rows: 4,
          expandable: true,
        ),
        GenericEditorField(
          key: 'scenario',
          label: 'label_scenario'.tr(),
          type: 'textarea',
          rows: 4,
          expandable: true,
        ),
        GenericEditorField(
          key: 'appearance',
          label: 'label_appearance'.tr(),
          type: 'textarea',
          rows: 3,
          expandable: true,
        ),
      ],
    ),
  ];

  List<GenericEditorSection> _greetingSections() => [
    GenericEditorSection(
      title: "${'label_first_mes'.tr()} & ${'block_example_dialogue'.tr()}",
      fields: [
        GenericEditorField(
          key: 'first_mes',
          label: 'label_first_mes'.tr(),
          type: 'greeting_list',
        ),
        GenericEditorField(
          key: 'mes_example',
          label: 'label_mes_example'.tr(),
          type: 'textarea',
          rows: 6,
          expandable: true,
        ),
      ],
    ),
  ];

  List<GenericEditorSection> _promptSections() => [
    GenericEditorSection(
      title: 'section_prompt_blocks'.tr(),
      fields: [
        GenericEditorField(
          key: 'system_prompt',
          label: _getFieldLabel('system_prompt'),
          type: 'textarea',
          rows: 6,
          expandable: true,
        ),
        GenericEditorField(
          key: 'post_history_instructions',
          label: _getFieldLabel('post_history_instructions'),
          type: 'textarea',
          rows: 4,
          expandable: true,
        ),
        GenericEditorField(
          key: 'creator_notes',
          label: _getFieldLabel('creator_notes'),
          type: 'textarea',
          rows: 3,
        ),
      ],
    ),
    GenericEditorSection(
      title: 'section_advanced_settings'.tr(),
      fields: [
        GenericEditorField(
          key: 'depth_prompt',
          label: _getFieldLabel('depth_prompt'),
          type: 'textarea',
          rows: 4,
          expandable: true,
        ),
        GenericEditorField(
          key: 'depth_prompt_role',
          label: "${'label_depth'.tr()} ${'label_role'.tr()}",
          type: 'select',
          options: [
            {'label': 'role_system'.tr(), 'value': 'system'},
            {'label': 'role_user'.tr(), 'value': 'user'},
            {'label': 'role_assistant'.tr(), 'value': 'assistant'},
          ],
        ),
        GenericEditorField(
          key: 'depth_prompt_depth',
          label: 'label_depth'.tr(),
          type: 'select',
          options: [
            for (final depth in _depthOptions())
              {'label': '$depth', 'value': depth},
          ],
        ),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    ref.listen(charactersProvider, (_, _) {
      unawaited(
        _session?.refresh(
          () => ref.read(characterRepoProvider).getById(_effectiveId),
        ),
      );
    });
    if (_loading) {
      return SheetView(
        title: "${'action_edit'.tr()} ${'sheet_title_char_options'.tr()}",
        body: const Center(child: GlazeSpinner()),
      );
    }

    if (_notFound) {
      return SheetView(
        title: "${'action_edit'.tr()} ${'sheet_title_char_options'.tr()}",
        showBack: true,
        onBack: _goBack,
        body: GlazeListEmptyNote(
          label: 'no_results'.tr(),
          icon: Icons.person_off_outlined,
        ),
      );
    }

    final tabs = [
      GlazeTabItem(label: 'section_basic_info'.tr()),
      GlazeTabItem(label: 'sheet_title_char_options'.tr()),
      GlazeTabItem(label: 'label_first_messages'.tr()),
      GlazeTabItem(label: 'section_prompt_blocks'.tr()),
    ];

    final hasAvatar = (_item['avatarPath'] as String?)?.isNotEmpty ?? false;
    final rawName = _item['name']?.toString() ?? '';
    final avatarPlaceholder = rawName.isNotEmpty
        ? rawName.characters.first.toUpperCase()
        : '?';

    return CallbackShortcuts(
      bindings: widget.isNew
          ? {const SingleActivator(LogicalKeyboardKey.escape): _handleBack}
          : const {},
      child: SheetView(
        titleWidget: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                widget.isNew
                    ? "${'create_new'.tr()} ${'sheet_title_char_options'.tr()}"
                    : "${'action_edit'.tr()} ${'sheet_title_char_options'.tr()}",
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: context.cs.onSurface,
                ),
              ),
            ),
            const HelpTip(term: 'character'),
          ],
        ),
        showBack: true,
        canPop: !_hasUnsavedNewDraft,
        innerBack: widget.isNew ? _handleBack : null,
        onBack: widget.isNew ? _handleBack : _goBack,
        confirmDismiss: widget.isNew ? _confirmDiscardIfNeeded : null,
        actions: [
          if (hasAvatar)
            SheetViewAction(
              icon: const Icon(Icons.crop_rounded, size: 20),
              tooltip: 'banner_crop_title'.tr(),
              onPressed: _openBannerCrop,
            ),
          if (widget.isNew) editorSaveAction(_saveAndClose),
        ],
        headerBottom: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: GlazeTabBar(
            tabs: tabs,
            activeIndex: _tabIndex,
            style: GlazeTabBarStyle.underline,
            scrollable: true,
            onChanged: (index) => setState(() => _tabIndex = index),
          ),
        ),
        body: IndexedStack(
          index: _tabIndex,
          children: [
            GenericEditor(
              item: _item,
              config: _basicSections(),
              showAvatar: true,
              avatarField: 'avatarPath',
              avatarHint: 'hint_change_avatar'.tr(),
              avatarPlaceholder: avatarPlaceholder,
              onAvatarTap: _pickAvatar,
              onChanged: (values) => _mergeTabValues(_basicKeys, values),
              onSave: widget.isNew ? null : (_) => unawaited(_save()),
            ),
            GenericEditor(
              item: _item,
              config: _characterSections(),
              onChanged: (values) => _mergeTabValues(_characterKeys, values),
              onSave: widget.isNew ? null : (_) => unawaited(_save()),
            ),
            GenericEditor(
              item: _item,
              config: _greetingSections(),
              onChanged: (values) => _mergeTabValues(_greetingKeys, values),
              onSave: widget.isNew ? null : (_) => unawaited(_save()),
            ),
            GenericEditor(
              item: _item,
              config: _promptSections(),
              onChanged: (values) => _mergeTabValues(_promptKeys, values),
              onSave: widget.isNew ? null : (_) => unawaited(_save()),
            ),
          ],
        ),
      ),
    );
  }
}
