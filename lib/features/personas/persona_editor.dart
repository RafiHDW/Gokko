import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/item_edits.dart';
import '../../core/models/persona.dart';
import '../../core/state/active_selection_provider.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/shared_prefs_provider.dart';
import '../../core/utils/edit_session.dart';
import '../../core/utils/id_generator.dart';
import '../../core/utils/time_helpers.dart';
import '../../shared/widgets/deleted_item_sheet.dart';
import '../../shared/widgets/generic_editor.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../lorebooks/widgets/persona_lorebooks_field.dart';
import 'persona_list_provider.dart';

/// The persona editor's form: the persona [existing] names, or a new one.
/// Hosted in the Personas list's place, the way the Presets list hosts its
/// editor.
class PersonaEditorBody extends ConsumerStatefulWidget {
  final Persona? existing;
  const PersonaEditorBody({super.key, this.existing});

  @override
  ConsumerState<PersonaEditorBody> createState() => _PersonaEditorBodyState();
}

class _PersonaEditorBodyState extends ConsumerState<PersonaEditorBody> {
  late Map<String, dynamic> _item;

  /// Changes when a deleted persona is kept as a new copy.
  late String _personaId;
  late final EditSession<Persona> _session;

  // GenericEditor flushes pending changes from dispose(), after this element
  // has been deactivated. Both are captured while it is still active.
  late ProviderContainer _container;
  late BuildContext _rootContext;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container = ProviderScope.containerOf(context);
    _rootContext = Navigator.of(context, rootNavigator: true).context;
  }

  List<GenericEditorSection> _config({required bool stored}) => [
    GenericEditorSection(
      fields: [
        GenericEditorField(
          key: 'name',
          label: 'label_name'.tr(),
          placeholder: 'placeholder_enter_name'.tr(),
        ),
        GenericEditorField(
          key: 'prompt',
          label: 'persona_about_label'.tr(),
          description: 'persona_about_hint'.tr(),
          type: 'textarea',
          rows: 10,
          expandable: true,
        ),
      ],
    ),
    GenericEditorSection(
      title: 'menu_lorebooks'.tr(),
      description: 'persona_lorebooks_hint'.tr(),
      fields: [
        // Links point at the stored persona, so a new one is saved first.
        if (stored)
          GenericEditorField(
            key: 'lorebooks',
            label: 'menu_lorebooks'.tr(),
            type: 'custom',
            builder: (_) => PersonaLorebooksField(personaId: _personaId),
          )
        else
          GenericEditorField(
            key: 'lorebooks_need_name',
            label: '',
            type: 'info',
            text: 'persona_lorebooks_need_name'.tr(),
          ),
      ],
    ),
    GenericEditorSection(
      advanced: true,
      fields: [
        GenericEditorField(
          key: 'display_name',
          label: 'label_display_name'.tr(),
          description: 'char_display_name_hint'.tr(),
        ),
      ],
    ),
  ];

  @override
  void initState() {
    super.initState();
    _personaId = widget.existing?.id ?? generateId();
    _item = _itemOf(widget.existing);
    _session = EditSession<Persona>(
      stored: widget.existing,
      current: () => _snapshot(_item),
      viewOf: (persona) => _snapshot(_itemOf(persona)),
      show: (persona) => setState(() => _item = _itemOf(persona)),
      isOpen: () => mounted,
      apply: applyPersonaEdits,
      create: _create,
      change: (change) => _personas.changePersona(_personaId, change),
      onDeleted: _keepDeleted,
    );
  }

  PersonaListNotifier get _personas =>
      _container.read(personaListProvider.notifier);

  static Map<String, dynamic> _itemOf(Persona? persona) => {
    'name': persona?.name ?? '',
    'display_name': persona?.displayName ?? '',
    'prompt': persona?.prompt ?? '',
    'avatarPath': persona?.avatarPath,
  };

  /// Stores a new persona and makes it the active one: only this once, so a
  /// later save does not undo another choice.
  Future<Persona> _create(Persona draft) async {
    final persona = draft.copyWith(
      id: _personaId,
      createdAt: currentTimestampSeconds(),
    );
    await _personas.add(persona);
    _container.read(activePersonaIdProvider.notifier).state = persona.id;
    final prefs = await _container.read(sharedPreferencesProvider.future);
    await prefs.setString('activePersonaId', persona.id);
    return persona;
  }

  /// The persona was deleted while it was being edited: its text can still be
  /// kept, as a new one.
  Future<Persona?> _keepDeleted(Persona edited) async {
    final keep = await askKeepDeletedItem(_rootContext, name: edited.name);
    if (!keep) return null;
    final copy = edited.copyWith(
      id: generateId(),
      avatarPath: pictureStillThere(edited.avatarPath),
      createdAt: currentTimestampSeconds(),
    );
    await _personas.add(copy);
    _personaId = copy.id;
    return copy;
  }

  Future<void> _pickAvatar() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.image,
        allowMultiple: false,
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

      final imageStorage = await ref.read(imageStorageProvider.future);
      // Reusing persona_<id>.png leaves the WebView on its cached image and the
      // persona roster cannot observe a change because avatarPath stays equal.
      final savedPath = await imageStorage.saveAvatar(
        'persona_${_personaId}_${DateTime.now().microsecondsSinceEpoch}',
        bytes,
      );

      if (!mounted) return;
      setState(() {
        _item = {..._item, 'avatarPath': savedPath};
      });
      unawaited(_save());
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

  Future<void> _save() async {
    try {
      await _session.save();
    } catch (e) {
      if (mounted) {
        GlazeErrorDialog.show(
          context,
          e,
          prefix: 'error_save_failed_prefix'.tr(),
        );
      }
    }
  }

  /// [values] as a persona. The id is not compared: a persona kept as a new
  /// copy gets another one.
  Persona _snapshot(Map<String, dynamic> values) {
    final name = (values['name'] as String?)?.trim() ?? '';
    final displayName = (values['display_name'] as String?)?.trim() ?? '';
    final prompt = (values['prompt'] as String?)?.trim() ?? '';
    return Persona(
      id: '',
      name: name.isEmpty ? 'unnamed_entry'.tr().split(' ')[0] : name,
      displayName: displayName.isEmpty ? null : displayName,
      prompt: prompt.isEmpty ? null : prompt,
      avatarPath: values['avatarPath'] as String?,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(personaListProvider, (_, _) {
      unawaited(
        _session.refresh(
          () => ref.read(personaRepoProvider).getById(_personaId),
        ),
      );
    });
    final name = (_item['display_name']?.toString().trim().isNotEmpty ?? false)
        ? _item['display_name'].toString().trim()
        : (_item['name']?.toString().trim() ?? '');
    final stored = ref.watch(
      personaListProvider.select(
        (s) => s.value?.any((p) => p.id == _personaId) ?? false,
      ),
    );
    return GenericEditor(
      item: _item,
      config: _config(stored: stored),
      showAvatar: true,
      avatarPlaceholder: name.isNotEmpty ? name[0].toUpperCase() : '?',
      onAvatarTap: _pickAvatar,
      onChanged: (values) {
        _item = values;
      },
      onSave: (values) {
        _item = values;
        unawaited(_save());
      },
    );
  }
}

/// The title of the persona editor for [existing], or for a new persona.
String personaEditorTitle(Persona? existing) =>
    (existing != null ? 'persona_edit_title' : 'persona_new_title').tr();
