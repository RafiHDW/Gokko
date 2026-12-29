import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/state/shared_prefs_provider.dart';

/// Width of the sidebar when it only shows icons.
const double kSideNavRailWidth = 80;

const double _expandedWidth = 228;
const double _wideExpandedWidth = 280;

/// Narrower windows start with the icon rail, so the page keeps its room.
const double kSideNavAutoCollapseWidth = 1100;

/// From here on the sidebar is wide enough for full names and dates.
const double kSideNavWideWindow = 1900;

const _prefsKey = 'gz_side_nav_collapsed';

/// Whether the user folded the sidebar. A wide and a narrow window each keep
/// their own answer, and only the wide one is remembered: opening the sidebar
/// in a small window should not fold it in a large one.
class SideNavState extends Notifier<({bool wide, bool narrow})> {
  @override
  ({bool wide, bool narrow}) build() {
    final prefs = ref.watch(sharedPreferencesProvider).value;
    return (wide: prefs?.getBool(_prefsKey) ?? false, narrow: true);
  }

  void toggle(double windowWidth) {
    if (windowWidth < kSideNavAutoCollapseWidth) {
      state = (wide: state.wide, narrow: !state.narrow);
      return;
    }
    state = (wide: !state.wide, narrow: state.narrow);
    final prefs = ref.read(sharedPreferencesProvider).value;
    if (prefs != null) unawaited(prefs.setBool(_prefsKey, state.wide));
  }
}

final sideNavStateProvider =
    NotifierProvider<SideNavState, ({bool wide, bool narrow})>(
      SideNavState.new,
    );

bool sideNavCollapsed(({bool wide, bool narrow}) state, double windowWidth) =>
    windowWidth < kSideNavAutoCollapseWidth ? state.narrow : state.wide;

double sideNavWidth(double windowWidth, {required bool collapsed}) => collapsed
    ? kSideNavRailWidth
    : windowWidth >= kSideNavWideWindow
    ? _wideExpandedWidth
    : _expandedWidth;
