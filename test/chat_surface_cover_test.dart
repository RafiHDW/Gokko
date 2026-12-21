import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_webview_surface.dart';

/// The cover over the chat surface goes up at once and comes down with a
/// fade, so a chat that has just painted settles in instead of popping up
/// under a spinner that vanished too early.
void main() {
  Widget host(bool visible) => Directionality(
    textDirection: TextDirection.ltr,
    child: ChatSurfaceCover(
      visible: visible,
      child: const SizedBox.expand(key: Key('cover')),
    ),
  );

  testWidgets('up at once, down with a fade, then gone', (tester) async {
    await tester.pumpWidget(host(true));
    expect(find.byKey(const Key('cover')), findsOneWidget);
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      1,
    );

    await tester.pumpWidget(host(false));
    await tester.pump();
    // Still there, fading: the page underneath is what the reader sees next.
    expect(find.byKey(const Key('cover')), findsOneWidget);
    await tester.pump(ChatSurfaceCover.fade ~/ 2);
    final midway = tester
        .widget<FadeTransition>(find.byType(FadeTransition))
        .opacity
        .value;
    expect(midway, greaterThan(0));
    expect(midway, lessThan(1));

    await tester.pump(ChatSurfaceCover.fade);
    await tester.pump();
    expect(find.byKey(const Key('cover')), findsNothing);
  });

  testWidgets('raised again mid-fade, it stays', (tester) async {
    await tester.pumpWidget(host(true));
    await tester.pumpWidget(host(false));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.pumpWidget(host(true));
    await tester.pump(ChatSurfaceCover.fade);
    await tester.pump();

    expect(find.byKey(const Key('cover')), findsOneWidget);
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      1,
    );
  });

  testWidgets('never takes a touch', (tester) async {
    await tester.pumpWidget(host(true));
    expect(find.byType(IgnorePointer), findsOneWidget);
  });

  group('ChatWebViewRouteGate', () {
    Widget gatePage() => ChatWebViewRouteGate(
      builder: (context, {required routeAnimating, required routeClosing}) {
        return Column(
          children: [
            if (!routeAnimating) const SizedBox(key: Key('native-view')),
            if (routeClosing) const SizedBox(key: Key('route-closing')),
          ],
        );
      },
    );

    testWidgets(
      'hides native view during Android push and pop',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        );

        unawaited(
          navKey.currentState!.push(
            PageRouteBuilder<void>(
              transitionDuration: const Duration(milliseconds: 200),
              reverseTransitionDuration: const Duration(milliseconds: 200),
              pageBuilder: (context, animation, secondaryAnimation) =>
                  Scaffold(body: gatePage()),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('native-view')), findsNothing);
        expect(find.byKey(const Key('route-closing')), findsNothing);

        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const Key('native-view')), findsOneWidget);
        expect(find.byKey(const Key('route-closing')), findsNothing);

        navKey.currentState!.pop();
        await tester.pump();
        expect(find.byKey(const Key('native-view')), findsNothing);
        expect(find.byKey(const Key('route-closing')), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const Key('native-view')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'restores native view after a cancelled Android reverse animation',
      (tester) async {
        final controller = AnimationController(
          vsync: tester,
          duration: const Duration(milliseconds: 200),
          value: 1,
        );
        addTearDown(controller.dispose);
        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        );

        unawaited(
          navKey.currentState!.push(
            _ControlledRoute(animation: controller, child: gatePage()),
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('native-view')), findsOneWidget);

        unawaited(controller.reverse());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('native-view')), findsNothing);
        expect(find.byKey(const Key('route-closing')), findsOneWidget);

        unawaited(controller.forward());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byKey(const Key('native-view')), findsOneWidget);
        expect(find.byKey(const Key('route-closing')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'keeps native view mounted during route transitions on non-Android',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        );

        unawaited(
          navKey.currentState!.push(
            PageRouteBuilder<void>(
              transitionDuration: const Duration(milliseconds: 200),
              reverseTransitionDuration: const Duration(milliseconds: 200),
              pageBuilder: (context, animation, secondaryAnimation) =>
                  Scaffold(body: gatePage()),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('native-view')), findsOneWidget);
        expect(find.byKey(const Key('route-closing')), findsNothing);

        navKey.currentState!.pop();
        await tester.pump();
        expect(find.byKey(const Key('native-view')), findsOneWidget);
        expect(find.byKey(const Key('route-closing')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'keeps native view mounted when animations are disabled',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        );

        unawaited(
          navKey.currentState!.push(
            PageRouteBuilder<void>(
              transitionDuration: const Duration(milliseconds: 200),
              reverseTransitionDuration: const Duration(milliseconds: 200),
              pageBuilder: (context, animation, secondaryAnimation) =>
                  Scaffold(body: gatePage()),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('native-view')), findsOneWidget);
        expect(find.byKey(const Key('route-closing')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  });
}

class _ControlledRoute extends ModalRoute<void> {
  _ControlledRoute({required this.animation, required this.child});

  @override
  final AnimationController animation;
  final Widget child;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  bool get opaque => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Scaffold(body: child);
}
