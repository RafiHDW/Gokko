import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../features/character_list/character_colors.dart';
import '../../../../features/chat/bridge/chat_bridge_registry.dart';
import '../../../../features/chat/widgets/chat_drawer_panel.dart';
import '../../../theme/app_colors.dart';
import '../../../theme/surface_colors.dart';

/// The chat's tools as a list. A tool that is opened takes this list's place
/// (see `DockedPages`), and its back arrow leads here again.
class ChatToolsPane extends ConsumerWidget {
  const ChatToolsPane({super.key, required this.charId});

  final String charId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => CharacterColors(
    charId: charId,
    child: SidePaneSurface(
      child: ChatDrawerPanel(
        key: ValueKey('tools-$charId'),
        charId: charId,
        showTopBorder: false,
        listLayout: true,
        // The Ledger's "jump to source message" needs the chat's WebView.
        onScrollToMessage: (id) async {
          final bridge = ref.read(chatBridgeRegistryProvider(charId));
          await bridge?.scrollToMessage(id, highlight: true);
        },
      ),
    ),
  );
}

/// What stands beside the chat, one shade up from it unless [color] says
/// otherwise, with a hairline on both sides, since it does not always reach the window's edge.
class SidePaneSurface extends StatelessWidget {
  const SidePaneSurface({super.key, this.color, required this.child});

  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final line = BorderSide(color: context.surfaces.hairlineBorder);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(left: line, top: line, right: line),
      ),
      child: Material(
        color: color ?? context.surfaces.elevatedSurface,
        child: child,
      ),
    );
  }
}

/// Shows and hides everything beside the chat.
class ChatToolsButton extends StatelessWidget {
  const ChatToolsButton({super.key, required this.shown, required this.onTap});

  final bool shown;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    isSelected: shown,
    color: context.cs.onSurface,
    tooltip: (shown ? 'desktop_chat_tools_hide' : 'desktop_chat_tools_show')
        .tr(),
    onPressed: onTap,
    icon: const Icon(Icons.view_sidebar_outlined, size: 20),
  );
}
