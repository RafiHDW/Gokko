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
import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/widgets/deleted_item_sheet.dart';
import '../../shared/widgets/generic_editor.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_scaffold.dart';
import '../../shared/widgets/content_width.dart';
import '../../shared/widgets/glaze_spinner.dart';
import 'persona_list_provider.dart';

/// Opens the editor for [existing], or for a new persona, from outside the
/// Personas list: on desktop in a floating window of its own (opening one
/// already open brings it to the front), elsewhere as a page pushed on
/// [rootNavigator] or the nearest one.
void openPersonaEditor(
  BuildContext context, {
  Persona? existing,
  bool rootNavigator = true,
}) {
  final view = Uri(
    path: 'persona-editor',
    queryParameters: existing == null
        ? {'new': generateId()}
        : {'id': existing.id},
  ).toString();
  if (floatOnDesktop(context, view)) return;
  Navigator.of(context, rootNavigator: rootNavigator).push(
    MaterialPageRoute<void>(
      builder: (_) => _PersonaEditorPage(existing: existing),
    ),
  );
}

/// The persona editor in a desktop floating window (`persona-editor`): the
/// persona [personaId] names, or a new one when it is null.
class PersonaEditorWindow extends ConsumerWidget {
  final String? personaId;

  const PersonaEditorWindow({super.key, this.personaId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = personaId;
    if (id == null) return const _PersonaEditorPage();
    final personas = ref.watch(personaListProvider).value;
    if (personas == null) return const Center(child: GlazeSpinner());
    final persona = personas.where((p) => p.id == id).firstOrNull;
    if (persona == null) return const SizedBox.shrink();
    return _PersonaEditorPage(existing: persona);
  }
}

/// The persona editor's form: the persona [existing] names, or a new one.
/// Hosted in the Personas list's place (the way the Presets list hosts its
/// editor), in a desktop window, or on a page of its own.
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

  List<GenericEditorSection> get _config => [
    GenericEditorSection(
      title: 'section_basic_info'.tr(),
      fields: [
        GenericEditorField(
          key: 'name',
          label: 'label_name'.tr(),
          placeholder: 'placeholder_enter_name'.tr(),
        ),
        GenericEditorField(
          key: 'display_name',
          label: 'label_display_name'.tr(),
          placeholder: 'placeholder_display_name'.tr(),
        ),
        GenericEditorField(
          key: 'prompt',
          label:
              "${'tab_personas'.tr()} ${'label_char_prompt'.tr().replaceAll(RegExp(r'Character |Персонажа ', caseSensitive: false), '')}",
          type: 'textarea',
          rows: 12,
          expandable: true,
          placeholder: 'placeholder_prompt_text'.tr(),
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
      await FileImage(File(savedPath)).evict();
      final thumbPath = imageStorage.thumbnailPath(savedPath);
      if (thumbPath != null) await FileImage(File(thumbPath)).evict();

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
    return GenericEditor(
      item: _item,
      config: _config,
      showAvatar: true,
      avatarHint: 'hint_change_avatar'.tr(),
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
String personaEditorTitle(Persona? existing) => existing != null
    ? "${'action_edit'.tr()} ${'tab_personas'.tr()}"
    : "${'create_new'.tr()} ${'tab_personas'.tr()}";

class _PersonaEditorPage extends StatelessWidget {
  final Persona? existing;
  const _PersonaEditorPage({this.existing});

  @override
  Widget build(BuildContext context) {
    return GlazeScaffold(
      title: personaEditorTitle(existing),
      maxBodyWidth: kContentMaxWidth,
      onBack: () => Navigator.of(context).pop(),
      body: PersonaEditorBody(existing: existing),
    );
  }
}
