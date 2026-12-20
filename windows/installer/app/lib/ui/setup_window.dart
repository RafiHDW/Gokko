import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../src/args.dart';
import '../src/config.dart';
import '../src/controller.dart';
import '../src/engine.dart';
import 'glaze_spinner.dart';
import 'setup_chrome.dart';
import 'strings.dart';
import 'theme.dart';

/// Hooks into the real window, so tests and previews can leave them out.
class WindowHooks {
  final VoidCallback onClose;
  final void Function(DragStartDetails)? onDrag;

  const WindowHooks({required this.onClose, this.onDrag});
}

class SetupApp extends StatelessWidget {
  final SetupController controller;
  final WindowHooks hooks;

  const SetupApp({super.key, required this.controller, required this.hooks});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: S.of.windowTitle,
    debugShowCheckedModeBanner: false,
    theme: setupTheme(),
    home: SetupWindow(controller: controller, hooks: hooks),
  );
}

class SetupWindow extends StatelessWidget {
  final SetupController controller;
  final WindowHooks hooks;

  const SetupWindow({super.key, required this.controller, required this.hooks});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      final reduced = MediaQuery.disableAnimationsOf(context);
      return Scaffold(
        body: ColoredBox(
          color: SetupColors.canvas,
          child: Column(
            children: [
              SetupTitleBar(controller: c, hooks: hooks),
              Expanded(
                child: AnimatedSwitcher(
                  duration: reduced ? Duration.zero : SetupMotion.page,
                  switchInCurve: SetupMotion.easeOut,
                  switchOutCurve: Curves.easeOut,
                  transitionBuilder: (child, animation) => reduced
                      ? child
                      : FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: Tween(
                              begin: 0.985,
                              end: 1.0,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                  child: KeyedSubtree(
                    key: ValueKey('${c.phase}-${c.mode}'),
                    child: switch (c.phase) {
                      SetupPhase.loading => const Center(
                        child: GlazeSpinner(
                          size: 32,
                          color: SetupColors.accent,
                          glow: false,
                        ),
                      ),
                      SetupPhase.welcome =>
                        c.mode == SetupMode.uninstall
                            ? _UninstallPage(controller: c, hooks: hooks)
                            : _WelcomePage(controller: c, hooks: hooks),
                      SetupPhase.working => _WorkingPage(controller: c),
                      SetupPhase.done => _DonePage(
                        controller: c,
                        hooks: hooks,
                      ),
                      SetupPhase.failed => _FailedPage(
                        controller: c,
                        hooks: hooks,
                      ),
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

// ── welcome ──────────────────────────────────────────────────────────────────

class _WelcomePage extends StatelessWidget {
  final SetupController controller;
  final WindowHooks hooks;

  const _WelcomePage({required this.controller, required this.hooks});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = S.of;
    final app = Channel.current.appName;
    final previous = c.installedVersion;
    final same = previous == setupVersion;
    final heading = previous == null
        ? s.installHeading(app)
        : same
        ? s.reinstallHeading(app)
        : s.updateHeading(app);
    final actionLabel = previous == null
        ? s.install
        : same
        ? s.reinstall
        : s.update;
    final subline = previous != null
        ? s.installedVersion(previous)
        : s.dataStays;

    return SetupSplitPane(
      left: const SetupBrandPane(),
      right: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 18),
          Text(
            heading,
            style: setupText(
              size: 24,
              weight: FontWeight.w600,
              letterSpacing: -0.5,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subline,
            style: setupText(
              size: 13,
              height: 1.45,
              color: SetupColors.muted,
            ),
          ),
          const SizedBox(height: 22),
          SetupCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.folder_rounded,
                            size: 15,
                            color: SetupColors.accent,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            s.installTo,
                            style: setupText(
                              size: 12.5,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              height: 34,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                              ),
                              alignment: Alignment.centerLeft,
                              decoration: BoxDecoration(
                                color: SetupColors.inset,
                                borderRadius: BorderRadius.circular(
                                  SetupRadii.control,
                                ),
                                border: Border.all(
                                  color: c.folderProblem == null
                                      ? SetupColors.hairlineQuiet
                                      : SetupColors.errorBorder,
                                ),
                              ),
                              child: SetupPathText(
                                path: c.paths?.installDir ?? '',
                              ),
                            ),
                          ),
                          if (c.canChooseFolder) ...[
                            const SizedBox(width: 8),
                            SetupButton(
                              label: s.changeFolder,
                              compact: true,
                              onTap: c.choosingFolder ? null : c.chooseFolder,
                            ),
                          ],
                        ],
                      ),
                      if (c.folderProblem != null || c.alreadyInstalled) ...[
                        const SizedBox(height: 8),
                        Text(
                          _folderNote(c, s),
                          style: setupText(
                            size: 11.5,
                            height: 1.4,
                            color: c.folderProblem == null
                                ? SetupColors.muted
                                : SetupColors.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const Divider(
                  height: 1,
                  thickness: 1,
                  color: SetupColors.hairlineQuiet,
                ),
                _ShortcutRow(
                  title: s.desktopShortcut,
                  subtitle: s.desktopShortcutHint,
                  value: c.desktopShortcut,
                  onChanged: c.setDesktopShortcut,
                ),
              ],
            ),
          ),
          if (previous == null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(
                  Icons.verified_user_outlined,
                  size: 14,
                  color: SetupColors.muted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    s.noAdminNeeded,
                    style: setupText(size: 11.5, color: SetupColors.muted),
                  ),
                ),
              ],
            ),
          ],
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SetupButton(label: s.cancel, onTap: hooks.onClose),
              const SizedBox(width: 10),
              SetupButton(
                label: actionLabel,
                icon: previous == null
                    ? Icons.download_rounded
                    : Icons.system_update_alt_rounded,
                tone: SetupButtonTone.primary,
                onTap: c.choosingFolder ? null : c.start,
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _folderNote(SetupController c, S s) {
    final refused = c.refusedDir ?? '';
    return switch (c.folderProblem) {
      FolderProblem.notEmpty => s.folderNotEmpty(refused),
      FolderProblem.notWritable => s.folderNotWritable(refused),
      null => s.folderFixed,
    };
  }
}

class _ShortcutRow extends StatefulWidget {
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _ShortcutRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  State<_ShortcutRow> createState() => _ShortcutRowState();
}

class _ShortcutRowState extends State<_ShortcutRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onChanged(!widget.value),
        child: AnimatedContainer(
          duration: reduced ? Duration.zero : SetupMotion.fast,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: _hover
                ? Colors.white.withValues(alpha: 0.03)
                : Colors.transparent,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(SetupRadii.card),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: setupText(size: 13.5, weight: FontWeight.w500),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: setupText(size: 12, color: SetupColors.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SetupSwitch(
                value: widget.value,
                semanticLabel: widget.title,
                onChanged: widget.onChanged,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── uninstall ────────────────────────────────────────────────────────────────

class _UninstallPage extends StatelessWidget {
  final SetupController controller;
  final WindowHooks hooks;

  const _UninstallPage({required this.controller, required this.hooks});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = S.of;
    final dataDir = c.paths?.dataDir ?? '';
    return SetupSplitPane(
      left: const SetupBrandPane(),
      washColor: c.deleteData ? SetupColors.destructiveFill : SetupColors.accent,
      right: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 18),
          Text(
            s.uninstallTitle(Channel.current.appName),
            style: setupText(
              size: 24,
              weight: FontWeight.w600,
              letterSpacing: -0.5,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            s.uninstallHint,
            style: setupText(
              size: 13,
              height: 1.45,
              color: SetupColors.muted,
            ),
          ),
          const SizedBox(height: 22),
          SetupCard(
            color: c.deleteData && c.canDeleteData
                ? SetupColors.errorBg
                : SetupColors.card,
            borderColor: c.deleteData && c.canDeleteData
                ? SetupColors.errorBorder
                : SetupColors.hairline,
            padding: const EdgeInsets.all(14),
            child: c.canDeleteData
                ? GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => c.setDeleteData(!c.deleteData),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: SetupCheckbox(
                            value: c.deleteData,
                            semanticLabel: s.deleteData,
                            onChanged: c.setDeleteData,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.deleteData,
                                style: setupText(
                                  size: 13.5,
                                  weight: FontWeight.w600,
                                  color: c.deleteData
                                      ? SetupColors.error
                                      : SetupColors.text,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                s.deleteDataHint(dataDir),
                                style: setupText(
                                  size: 12,
                                  height: 1.45,
                                  color: SetupColors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.shield_outlined,
                        size: 18,
                        color: SetupColors.success,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          s.linkedData(dataDir),
                          style: setupText(
                            size: 12.5,
                            height: 1.45,
                            color: SetupColors.text,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SetupButton(label: s.cancel, onTap: hooks.onClose),
              const SizedBox(width: 10),
              SetupButton(
                label: s.remove,
                icon: Icons.delete_outline_rounded,
                tone: SetupButtonTone.destructive,
                onTap: c.start,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── working ──────────────────────────────────────────────────────────────────

class _WorkingPage extends StatelessWidget {
  final SetupController controller;

  const _WorkingPage({required this.controller});

  String _title(S s) {
    final app = Channel.current.appName;
    return switch (controller.mode) {
      SetupMode.install =>
        controller.installedVersion == null
            ? s.installing(app)
            : s.updating(app),
      SetupMode.update => s.updating(app),
      SetupMode.uninstall => s.removing(app),
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = S.of;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return SetupSplitPane(
      left: Center(child: _ProgressRing(value: c.progress)),
      right: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Spacer(),
          Text(
            _title(s),
            style: setupText(
              size: 24,
              weight: FontWeight.w600,
              letterSpacing: -0.5,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 20),
          SetupCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Column(
              children: [
                for (final step in c.steps)
                  _StepRow(
                    label: _stepLabel(step, s, c.mode),
                    state: _stateOf(step, c),
                  ),
              ],
            ),
          ),
          AnimatedSize(
            duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
            curve: SetupMotion.easeOut,
            child: c.waitingForApp
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _AppOpenBanner(controller: c),
                  )
                : const SizedBox(width: double.infinity),
          ),
          const Spacer(),
          SizedBox(
            height: 20,
            child: Tooltip(
              message: c.detail,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  c.detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: setupText(size: 11.5, color: SetupColors.muted),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _stepLabel(SetupStep step, S s, SetupMode mode) =>
      switch (step) {
        SetupStep.close => s.stepClose,
        SetupStep.files =>
          mode == SetupMode.uninstall ? s.stepRemoveFiles : s.stepFiles,
        SetupStep.shortcuts => s.stepShortcuts,
        SetupStep.data => s.stepData,
        SetupStep.finish => s.stepFinish,
      };

  static _StepState _stateOf(SetupStep step, SetupController c) {
    final current = c.step;
    if (current == null) return _StepState.pending;
    final order = c.steps;
    final i = order.indexOf(step);
    final at = order.indexOf(current);
    if (i < at || (current == SetupStep.finish && c.progress >= 1)) {
      return _StepState.done;
    }
    return i == at ? _StepState.active : _StepState.pending;
  }
}

enum _StepState { pending, active, done }

class _StepRow extends StatelessWidget {
  final String label;
  final _StepState state;

  const _StepRow({required this.label, required this.state});

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final color = switch (state) {
      _StepState.pending => SetupColors.muted.withValues(alpha: 0.82),
      _StepState.active => SetupColors.text,
      _StepState.done => SetupColors.text.withValues(alpha: 0.86),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 20,
            child: AnimatedSwitcher(
              duration: reduced ? Duration.zero : SetupMotion.control,
              child: switch (state) {
                _StepState.pending => Center(
                  key: const ValueKey('p'),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: SetupColors.muted.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                _StepState.active => const GlazeSpinner(
                  key: ValueKey('a'),
                  size: 16,
                  strokeWidth: 2.4,
                  color: SetupColors.accent,
                  glow: false,
                ),
                _StepState.done => Container(
                  key: const ValueKey('d'),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: SetupColors.accent,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    size: 13,
                    color: SetupColors.onAccent,
                  ),
                ),
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: setupText(
                size: 13.5,
                weight: state == _StepState.active
                    ? FontWeight.w600
                    : FontWeight.w400,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgressRing extends StatelessWidget {
  final double value;

  const _ProgressRing({required this.value});

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(0.0, 1.0);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: '${(clamped * 100).round()}%',
      child: SizedBox.square(
        dimension: 156,
        child: Stack(
          alignment: Alignment.center,
          children: [
            GlazeSpinner(
              value: clamped,
              size: 156,
              strokeWidth: 5,
              color: SetupColors.accent,
              trackColor: Colors.white.withValues(alpha: 0.08),
              glow: false,
            ),
            TweenAnimationBuilder<double>(
              tween: Tween(end: clamped),
              duration: reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              builder: (context, v, _) => Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '${(v * 100).round()}',
                    style: setupText(
                      size: 38,
                      weight: FontWeight.w600,
                      letterSpacing: -1,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '%',
                    style: setupText(
                      size: 14,
                      weight: FontWeight.w500,
                      color: SetupColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppOpenBanner extends StatelessWidget {
  final SetupController controller;

  const _AppOpenBanner({required this.controller});

  @override
  Widget build(BuildContext context) {
    final s = S.of;
    return SetupCard(
      color: SetupColors.accent.withValues(alpha: 0.09),
      borderColor: SetupColors.accent.withValues(alpha: 0.28),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: SetupColors.accent,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.appStillOpen,
                  style: setupText(size: 12.5, weight: FontWeight.w600),
                ),
                Text(
                  s.appStillOpenHint,
                  style: setupText(size: 11.5, color: SetupColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SetupButton(
            label: s.closeGlaze,
            compact: true,
            tone: SetupButtonTone.primary,
            onTap: controller.closeGlazeNow,
          ),
        ],
      ),
    );
  }
}

// ── done ─────────────────────────────────────────────────────────────────────

class _DonePage extends StatefulWidget {
  final SetupController controller;
  final WindowHooks hooks;

  const _DonePage({required this.controller, required this.hooks});

  @override
  State<_DonePage> createState() => _DonePageState();
}

class _DonePageState extends State<_DonePage> {
  @override
  void initState() {
    super.initState();
    if (widget.controller.mode == SetupMode.update) {
      Future<void>.delayed(const Duration(milliseconds: 1400), () async {
        await widget.controller.launchGlaze();
        widget.hooks.onClose();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = S.of;
    final app = Channel.current.appName;
    final uninstall = c.mode == SetupMode.uninstall;
    final updated = c.mode == SetupMode.update || c.installedVersion != null;
    final title = uninstall
        ? s.removed(app)
        : updated
        ? s.updated(app)
        : s.installed(app);
    final hint = uninstall
        ? (c.deleteData && c.canDeleteData ? s.removedData : s.removedKeptData)
        : c.mode == SetupMode.update
        ? s.startingGlaze
        : s.installedHint;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: SetupWashCard(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        washCenter: const Alignment(0, -0.35),
        washRadius: 0.72,
        washAlpha: 0.09,
        child: Center(
          child: SetupEntrance(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _CheckEmblem(),
                const SizedBox(height: 22),
                Text(
                  title,
                  style: setupText(
                    size: 26,
                    weight: FontWeight.w600,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Text(
                    hint,
                    textAlign: TextAlign.center,
                    style: setupText(
                      size: 13.5,
                      height: 1.5,
                      color: SetupColors.muted,
                    ),
                  ),
                ),
                const SizedBox(height: 26),
                if (c.mode != SetupMode.update)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SetupButton(label: s.close, onTap: widget.hooks.onClose),
                      if (!uninstall) ...[
                        const SizedBox(width: 10),
                        SetupButton(
                          label: s.openGlaze,
                          icon: Icons.arrow_forward_rounded,
                          tone: SetupButtonTone.primary,
                          onTap: () async {
                            await c.launchGlaze();
                            widget.hooks.onClose();
                          },
                        ),
                      ],
                    ],
                  )
                else
                  const GlazeSpinner(
                    size: 22,
                    strokeWidth: 2.2,
                    color: SetupColors.accent,
                    glow: false,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Calm completion emblem: solid Yamabuki disc with a dark checkmark and one
/// crisp expanding hairline ring (no neon glow burst).
class _CheckEmblem extends StatefulWidget {
  const _CheckEmblem();

  @override
  State<_CheckEmblem> createState() => _CheckEmblemState();
}

class _CheckEmblemState extends State<_CheckEmblem>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 680),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) => CustomPaint(
      size: const Size.square(96),
      painter: _CheckEmblemPainter(_c.value),
    ),
  );
}

class _CheckEmblemPainter extends CustomPainter {
  final double t;

  _CheckEmblemPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const radius = 32.0;
    final discT = SetupMotion.easeOut.transform(
      const Interval(0, 0.55).transform(t),
    );
    final ringT = SetupMotion.easeOut.transform(
      const Interval(0.12, 1.0).transform(t),
    );
    final tickT = SetupMotion.easeOut.transform(
      const Interval(0.32, 0.85).transform(t),
    );

    if (ringT > 0 && ringT < 1) {
      canvas.drawCircle(
        center,
        radius + 18 * ringT,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = SetupColors.accent.withValues(alpha: 0.45 * (1 - ringT)),
      );
    }

    canvas.drawCircle(
      center,
      radius * (0.86 + 0.14 * discT),
      Paint()..color = SetupColors.accent.withValues(alpha: discT),
    );

    if (tickT > 0) {
      final path = Path()
        ..moveTo(center.dx - 12, center.dy + 1)
        ..lineTo(center.dx - 3, center.dy + 10)
        ..lineTo(center.dx + 13, center.dy - 9);
      final metric = path.computeMetrics().first;
      canvas.drawPath(
        metric.extractPath(0, math.max(0.01, metric.length * tickT)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = SetupColors.onAccent,
      );
    }
  }

  @override
  bool shouldRepaint(_CheckEmblemPainter old) => old.t != t;
}

// ── failed ───────────────────────────────────────────────────────────────────

class _FailedPage extends StatefulWidget {
  final SetupController controller;
  final WindowHooks hooks;

  const _FailedPage({required this.controller, required this.hooks});

  @override
  State<_FailedPage> createState() => _FailedPageState();
}

class _FailedPageState extends State<_FailedPage> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy(String details) async {
    await Clipboard.setData(ClipboardData(text: details));
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = S.of;
    final details = '${c.error}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: SetupColors.errorBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: SetupColors.errorBorder),
                ),
                child: const Icon(
                  Icons.error_outline_rounded,
                  color: SetupColors.error,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.failed,
                      style: setupText(
                        size: 22,
                        weight: FontWeight.w600,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      c.missingPayload ? s.noPayload : s.failedHint,
                      style: setupText(size: 13, color: SetupColors.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: SetupCard(
              color: SetupColors.inset,
              padding: const EdgeInsets.all(14),
              child: SizedBox(
                width: double.infinity,
                child: SingleChildScrollView(
                  child: SelectableText(
                    details,
                    style: setupText(
                      size: 12,
                      height: 1.5,
                      fontFamily: 'Cascadia Mono',
                      fontFamilyFallback: const [
                        'Consolas',
                        'Courier New',
                        'monospace',
                      ],
                      color: SetupColors.text,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              SetupButton(
                label: _copied ? s.copied : s.copyDetails,
                icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
                compact: true,
                onTap: () => _copy(details),
              ),
              const Spacer(),
              SetupButton(label: s.close, onTap: widget.hooks.onClose),
              if (!c.missingPayload) ...[
                const SizedBox(width: 10),
                SetupButton(
                  label: s.tryAgain,
                  icon: Icons.refresh_rounded,
                  tone: SetupButtonTone.primary,
                  onTap: c.start,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
