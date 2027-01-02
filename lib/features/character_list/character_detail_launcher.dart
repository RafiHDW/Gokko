import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/glaze_spinner.dart';
import 'character_colors.dart';
import 'character_detail_screen.dart';
import 'widgets/character_variations_sheet.dart';

/// Opens a character's sheet. Completes with the location it closes to, if any.
Future<String?> showCharacterDetailSheet(BuildContext context, String charId) =>
    showGlazeSheet<String>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      windowFills: true,
      builder: (_) => CharacterColors(
        charId: charId,
        child: CharacterDetailScreen(charId: charId),
      ),
    );

/// Opens a character's sheet and follows the location it closes with.
Future<void> openCharacterDetail(BuildContext context, String charId) async {
  final location = await showCharacterDetailSheet(context, charId);
  if (context.mounted) followSheetLocation(context, location);
}

/// Opens a group's variations and follows the location they close with.
Future<void> openCharacterVariations(
  BuildContext context, {
  required String groupId,
  required String sourceId,
}) async {
  final location = await showCharacterVariationsSheet(
    context,
    groupId: groupId,
    sourceId: sourceId,
  );
  if (context.mounted) followSheetLocation(context, location);
}

/// Goes to the [location] a sheet closed with, if any.
///
/// From inside another sheet that one closes with it in turn: going from there
/// would change the page underneath and leave the sheet covering it.
void followSheetLocation(BuildContext context, String? location) {
  if (location == null || location.isEmpty) return;
  if (ModalRoute.of(context) is PopupRoute) {
    Navigator.of(context).pop<String>(location);
  } else {
    context.go(location);
  }
}

/// The `/character/:charId` page: it only opens the sheet, and leaves with it.
class CharacterDetailSheetLauncher extends StatefulWidget {
  final String charId;
  const CharacterDetailSheetLauncher({super.key, required this.charId});

  @override
  State<CharacterDetailSheetLauncher> createState() =>
      _CharacterDetailSheetLauncherState();
}

class _CharacterDetailSheetLauncherState
    extends State<CharacterDetailSheetLauncher> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  Future<void> _show() async {
    final location = GoRouterState.of(context).uri.path;
    final isSubRoute =
        location.endsWith('/edit') || location.endsWith('/gallery');
    if (isSubRoute) return;
    String? navTarget;
    try {
      navTarget = await showCharacterDetailSheet(context, widget.charId);
    } catch (_) {}
    if (!mounted) return;
    if (navTarget != null && navTarget.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.go(navTarget!);
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/characters');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(child: GlazeSpinner()),
    );
  }
}
