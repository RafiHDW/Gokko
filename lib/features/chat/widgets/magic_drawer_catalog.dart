import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'magic_drawer_models.dart';

/// Every card the Tools tab knows how to show, in the order a fresh install
/// gets them: the order of the chat's menu (`ChatMenuButton`).
///
/// Built on demand rather than held in a `final` list: the labels are localized
/// at construction, and a cached list would keep the strings of whatever locale
/// happened to be active the first time the drawer opened.
///
/// Lives apart from the panel because the composer's pinned row resolves tool
/// pins against the same catalog — see [ComposerPin] — and neither side should
/// own the other's copy of it.
List<MagicDrawerItemDef> buildMagicDrawerItems() => [
  MagicDrawerItemDef(
    id: 'api',
    label: 'tab_api'.tr(),
    icon: Icons.cloud_outlined,
    category: MagicDrawerCategory.answers,
  ),
  MagicDrawerItemDef(
    id: 'presets',
    label: 'tab_presets'.tr(),
    icon: Icons.description_outlined,
    category: MagicDrawerCategory.answers,
  ),
  MagicDrawerItemDef(
    id: 'personas',
    label: 'menu_personas'.tr(),
    icon: Icons.manage_accounts_outlined,
    category: MagicDrawerCategory.answers,
  ),
  MagicDrawerItemDef(
    id: 'lorebooks',
    label: 'label_lorebooks'.tr(),
    icon: Icons.library_books_outlined,
    category: MagicDrawerCategory.knowledge,
  ),
  MagicDrawerItemDef(
    id: 'memory',
    label: 'memory_sheet_title'.tr(),
    icon: Icons.subject_rounded,
    category: MagicDrawerCategory.knowledge,
  ),
  MagicDrawerItemDef(
    id: 'authors-note',
    label: 'magic_authors_notes'.tr(),
    icon: Icons.edit_note,
    category: MagicDrawerCategory.knowledge,
  ),
  MagicDrawerItemDef(
    id: 'new-chat',
    label: 'action_new_session'.tr(),
    icon: Icons.add_comment_outlined,
    category: MagicDrawerCategory.chat,
  ),
  MagicDrawerItemDef(
    id: 'sessions',
    label: 'history_title'.tr(),
    icon: Icons.history,
    category: MagicDrawerCategory.chat,
  ),
  MagicDrawerItemDef(
    id: 'char-card',
    label: 'menu_characters'.tr(),
    icon: Icons.account_box_outlined,
    category: MagicDrawerCategory.chat,
  ),
  MagicDrawerItemDef(
    id: 'images',
    label: 'images_title'.tr(),
    icon: Icons.brush_outlined,
    category: MagicDrawerCategory.chat,
  ),
  MagicDrawerItemDef(
    id: 'customize',
    label: 'chat_customize_title'.tr(),
    icon: Icons.palette_outlined,
    category: MagicDrawerCategory.chat,
  ),
  MagicDrawerItemDef(
    id: 'inspector',
    label: 'prompt_inspector_title'.tr(),
    icon: Icons.travel_explore_rounded,
    category: MagicDrawerCategory.chat,
  ),
  MagicDrawerItemDef(
    id: 'regex',
    label: 'menu_regex'.tr(),
    icon: Icons.code,
    category: MagicDrawerCategory.more,
  ),
  MagicDrawerItemDef(
    id: 'plugins',
    label: 'plugins_title'.tr(),
    icon: Icons.widgets_outlined,
    category: MagicDrawerCategory.more,
  ),
  MagicDrawerItemDef(
    id: 'glossary',
    label: 'menu_glossary'.tr(),
    icon: Icons.menu_book_outlined,
    category: MagicDrawerCategory.more,
  ),
];

/// The catalog entry for [id], or null when a stored layout or a pinned button
/// still names a card this build has dropped.
MagicDrawerItemDef? magicDrawerItemById(String id) {
  for (final item in buildMagicDrawerItems()) {
    if (item.id == id) return item;
  }
  return null;
}
