import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'docked_place.dart';

/// Where the desktop layout puts a page opened over another, measured in the
/// root navigator, which the pages on top of the shell are laid out in.
@immutable
class PageArea {
  const PageArea({required this.main, required this.dock, required this.mode});

  /// Everything beside the sidebar.
  final Rect main;

  /// The spot of the docked page: beside its list, beside the chat, or [main].
  final Rect dock;
  final DockMode mode;

  @override
  bool operator ==(Object other) =>
      other is PageArea &&
      other.main == main &&
      other.dock == dock &&
      other.mode == mode;

  @override
  int get hashCode => Object.hash(main, dock, mode);
}

/// Null while the desktop layout is not on screen.
class PageAreaNotifier extends Notifier<PageArea?> {
  @override
  PageArea? build() => null;

  void publish(PageArea? area) {
    if (ref.mounted) state = area;
  }
}

final pageAreaProvider = NotifierProvider<PageAreaNotifier, PageArea?>(
  PageAreaNotifier.new,
);

/// A page that is open in place (see `showPageInPlace`).
abstract interface class PlacedPage {
  /// Whether it covers everything beside the sidebar.
  bool get wholeArea;

  /// Leaves the page, once its own unsaved-changes question allows it. False
  /// when it stays.
  Future<bool> leave();
}

/// The pages open in place, bottom first.
class PlacedPagesNotifier extends Notifier<List<PlacedPage>> {
  @override
  List<PlacedPage> build() => const [];

  void add(PlacedPage page) {
    if (ref.mounted) state = [...state, page];
  }

  void remove(PlacedPage page) {
    if (ref.mounted) state = [...state.where((p) => p != page)];
  }

  /// Leaves them all, top first, stopping at one that wants to stay.
  Future<void> leaveAll() async {
    for (final page in state.reversed.toList()) {
      if (!await page.leave() || !ref.mounted) return;
    }
  }
}

final placedPagesProvider =
    NotifierProvider<PlacedPagesNotifier, List<PlacedPage>>(
      PlacedPagesNotifier.new,
    );
