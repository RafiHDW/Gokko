import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/utils/autosave.dart';
import 'package:glaze_flutter/features/chat/widgets/memory/settings/memory_automation.dart';
import 'package:glaze_flutter/features/chat/widgets/memory/settings/memory_settings_draft.dart';

MemorySettingsDraft _draft(bool create, bool generate, bool approve) =>
    MemorySettingsDraft.from(
      MemoryBookSettings(
        autoCreateEnabled: create,
        autoGenerateEnabled: generate,
        autoApproveEnabled: approve,
      ),
      vectorThreshold: 0.5,
    );

void main() {
  group('MemoryAutomation', () {
    test('names every mix of the three stored switches', () {
      MemoryAutomation of(bool c, bool g, bool a) =>
          MemoryAutomation.of(_draft(c, g, a));
      expect(of(true, false, false), MemoryAutomation.ask);
      expect(of(true, true, false), MemoryAutomation.suggest);
      expect(of(true, true, true), MemoryAutomation.automatic);
      expect(of(true, false, true), MemoryAutomation.custom);
      for (final g in [false, true]) {
        for (final a in [false, true]) {
          expect(of(false, g, a), MemoryAutomation.off);
        }
      }
    });

    test('a pick reads back as itself, from any start', () {
      for (final choice in MemoryAutomation.choices) {
        for (final start in [
          (true, false, true),
          (false, true, true),
          (true, true, false),
        ]) {
          final draft = _draft(start.$1, start.$2, start.$3);
          choice.applyTo(draft);
          expect(MemoryAutomation.of(draft), choice);
        }
      }
    });

    test('opening the settings changes nothing stored', () {
      const stored = MemoryBookSettings(
        autoGenerateEnabled: false,
        autoApproveEnabled: true,
      );
      final draft = MemorySettingsDraft.from(stored, vectorThreshold: 0.5);
      expect(draft.toSettings(stored), stored);
    });
  });

  group('Autosave', () {
    test('writes once after a burst, and on flush at once', () async {
      var value = 0;
      final written = <int>[];
      final save = Autosave(
        write: () async => written.add(value),
        onError: (_) => fail('no error expected'),
        delay: const Duration(milliseconds: 20),
      );
      for (value = 1; value < 5; value++) {
        save.changed();
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(written, [5]);
      value = 9;
      save.changed();
      await save.flush();
      expect(written, [5, 9]);
      await save.flush();
      expect(written, [5, 9]);
    });

    test('never runs two writes at the same time', () async {
      var running = 0;
      var most = 0;
      final save = Autosave(
        write: () async {
          most = ++running > most ? running : most;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          running--;
        },
        onError: (_) {},
      );
      save.changed();
      final first = save.flush();
      save.changed();
      await Future.wait([first, save.flush()]);
      expect(most, 1);
    });

    test('a failed write is tried again', () async {
      var fail = true;
      var written = 0;
      final errors = <Object>[];
      final save = Autosave(
        write: () async {
          if (fail) throw StateError('disk full');
          written++;
        },
        onError: errors.add,
      );
      save.changed();
      await save.flush();
      expect(errors, hasLength(1));
      fail = false;
      await save.flush();
      expect(written, 1);
    });
  });
}
