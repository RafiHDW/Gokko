import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/models/model_daily_limit.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_model_sheet.dart';
import 'package:glaze_flutter/features/settings/api_list_provider.dart';
import 'package:glaze_flutter/shared/theme/app_colors.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';
import 'helpers/setup_fixture.dart';

/// Seven in the morning wherever the test runs.
final _reset = DateTime(2027, 1, 2, 7).toUtc().toIso8601String();

Map<String, Object> _left(int remaining, {Object? group, String? resetAt}) => {
  'remaining': remaining,
  'limit': 50,
  'reset_at': resetAt ?? _reset,
  'group': ?group,
};

const _evening = {'name': 'Evening', 'remaining': 120, 'limit': 150};

void main() {
  group('what a provider says', () {
    test('is read with its group and its reset', () {
      final daily =
          ModelDailyLimit.tryParse(_left(38, group: _evening)) as LimitedDaily;
      expect(daily.remaining, 38);
      expect(daily.resetAt!.toLocal().hour, 7);
      expect(daily.group!.name, 'Evening');
      expect(daily.group!.remaining, 120);
      expect(daily.group!.limit, 150);
    });

    test('can be that there is no limit', () {
      expect(
        ModelDailyLimit.tryParse(const {'unlimited': true}),
        isA<UnlimitedDaily>(),
      );
    });

    test('is left alone when it makes no sense', () {
      for (final raw in <Object?>[
        null,
        'plenty',
        50,
        const <Object>[],
        const <String, Object>{},
        const {'remaining': '50'},
        const {'remaining': -1},
        const {'remaining': double.nan},
        const {'unlimited': 'yes'},
      ]) {
        expect(ModelDailyLimit.tryParse(raw), isNull, reason: '$raw');
      }
    });

    test('keeps the number when the rest cannot be read', () {
      for (final extra in <Map<String, Object>>[
        {'reset_at': 'tomorrow', 'group': 'Evening'},
        {
          'reset_at': 7,
          'group': {'name': 'Evening', 'remaining': 3},
        },
      ]) {
        final daily =
            ModelDailyLimit.tryParse({'remaining': 3, ...extra})
                as LimitedDaily;
        expect(daily.remaining, 3);
        expect(daily.resetAt, isNull);
        expect(daily.group, isNull);
      }
    });
  });

  group('the model picker', () {
    setUpAll(initLocalizationOnce);

    Future<(LibraryFixture, FakeTransport)> open(
      WidgetTester tester,
      Map<String, Object> daily,
    ) async {
      final transport = FakeTransport()..daily = daily;
      final app = setupApp(tester, transport);
      await app.connections();
      await app.open(size: const Size(390, 844), location: '/setup');
      await _show(tester, app);
      return (app, transport);
    }

    testWidgets('shows what is left on each model and on the group', (
      tester,
    ) async {
      final (app, transport) = await open(tester, {
        'harbour-mini': _left(38, group: _evening),
        'harbour-large': _left(0),
      });
      // The model list brings the limits, so nothing else is asked.
      expect(transport.endpoints, hasLength(1));
      expect(
        find.text('Evening: 120 of 150 left · resets 07:00'),
        findsOneWidget,
      );
      // In the recent models and in the list of all.
      expect(find.text('38 left'), findsNWidgets(2));
      // quill-2 came without a number.
      expect(find.textContaining(RegExp(r'^\d+ left$')), findsNWidgets(3));

      final none = find.text('0 left');
      expect(
        tester.widget<Text>(none).style!.color,
        tester.element(none).semanticWarning,
      );
      // None left does not stop anyone from picking it ahead of the reset.
      await app.tap(find.text('harbour-large'));
      expect(find.byType(ChatModelSheet), findsNothing);
      expect(
        app.container.read(activeApiConfigProvider)?.model,
        'harbour-large',
      );

      // Asked again on the next look, as a reply may have gone out since.
      transport.daily = {'harbour-large': _left(49)};
      await _show(tester, app);
      expect(find.text('49 left'), findsNWidgets(2));
      expect(find.text('Daily limits reset at 07:00'), findsOneWidget);
      await app.back();
      await app.finish();
    });

    testWidgets('keeps the numbers while searching', (tester) async {
      final (app, _) = await open(tester, {'harbour-large': _left(12)});
      await tester.enterText(find.byType(TextField).last, 'large');
      await app.settle();
      expect(find.text('12 left'), findsOneWidget);
      await app.back();
      await app.finish();
    });

    testWidgets('says when there is no limit', (tester) async {
      final (app, _) = await open(tester, {
        for (final model in const ['harbour-mini', 'harbour-large'])
          model: const {'unlimited': true},
      });
      expect(find.text('No daily limit'), findsOneWidget);
      expect(find.textContaining('left'), findsNothing);
      await app.back();
      await app.finish();
    });

    testWidgets('looks as before when the provider says nothing', (
      tester,
    ) async {
      final (app, _) = await open(tester, const {});
      expect(find.text('Connection'), findsOneWidget);
      expect(find.textContaining('left'), findsNothing);
      await app.back();
      await app.finish();
    });
  });
}

Future<void> _show(WidgetTester tester, LibraryFixture app) async {
  showChatModelSheet(
    app.container
        .read(routerProvider)
        .routerDelegate
        .navigatorKey
        .currentContext!,
    onEditConnection: () {},
  ).ignore();
  await app.settle();
}
