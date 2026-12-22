import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/item_edits.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/utils/edit_session.dart';

/// An editor and a store, without any widgets.
class _Desk {
  Persona? stored = const Persona(id: 'p', name: 'Ada', prompt: 'old');
  late Persona screen = stored!;
  bool open = true;
  bool failing = false;
  int writes = 0;
  final asked = <Persona>[];
  bool keep = false;
  Completer<void>? gate;

  late final session = EditSession<Persona>(
    stored: stored,
    current: () => screen,
    viewOf: (p) => p,
    show: (p) => screen = p,
    isOpen: () => open,
    apply: applyPersonaEdits,
    create: (p) async => stored = p,
    change: (change) async {
      await gate?.future;
      if (failing) throw 'disk full';
      final latest = stored;
      if (latest == null) return null;
      writes++;
      return stored = change(latest);
    },
    onDeleted: (p) async {
      asked.add(p);
      return keep ? stored = p.copyWith(name: '${p.name} 2') : null;
    },
  );
}

void main() {
  late _Desk desk;
  setUp(() => desk = _Desk()..session);

  test('a save writes the edit and shows what changed elsewhere', () async {
    desk.stored = desk.stored!.copyWith(name: 'Countess');
    desk.screen = desk.screen.copyWith(prompt: 'new');
    expect(await desk.session.save(), isTrue);
    expect(desk.stored?.name, 'Countess');
    expect(desk.stored?.prompt, 'new');
    expect(desk.screen, desk.stored);
    await desk.session.save();
    expect(desk.writes, 1, reason: 'nothing was edited since');
  });

  test('text typed during a save is neither lost nor replaced', () async {
    desk.gate = Completer();
    desk.stored = desk.stored!.copyWith(name: 'Countess');
    desk.screen = desk.screen.copyWith(prompt: 'n');
    final first = desk.session.save();
    desk.screen = desk.screen.copyWith(prompt: 'new');
    desk.gate!.complete();
    await first;
    expect(desk.screen.prompt, 'new');
    await desk.session.save();
    expect(desk.stored?.name, 'Countess');
    expect(desk.stored?.prompt, 'new');
    expect(desk.screen, desk.stored);
  });

  test('saves in a row, the last after closing, all arrive', () async {
    desk.gate = Completer();
    desk.stored = desk.stored!.copyWith(avatarPath: 'new.png');
    desk.screen = desk.screen.copyWith(prompt: 'one');
    final first = desk.session.save();
    desk.screen = desk.screen.copyWith(name: 'Two');
    final second = desk.session.save();
    desk.open = false;
    desk.gate!.complete();
    await Future.wait([first, second]);
    expect(desk.stored?.prompt, 'one');
    expect(desk.stored?.name, 'Two');
    expect(desk.stored?.avatarPath, 'new.png');
  });

  test('a failed save is carried by the next one', () async {
    desk.failing = true;
    desk.screen = desk.screen.copyWith(prompt: 'new');
    await expectLater(desk.session.save(), throwsA('disk full'));
    desk.failing = false;
    desk.screen = desk.screen.copyWith(name: 'Two');
    await desk.session.save();
    expect(desk.stored?.prompt, 'new');
    expect(desk.stored?.name, 'Two');
  });

  test('edits to a deleted item are offered once, then dropped', () async {
    desk.stored = null;
    desk.screen = desk.screen.copyWith(prompt: 'new');
    expect(await desk.session.save(), isFalse);
    expect(desk.asked.single.prompt, 'new');
    expect(desk.stored, isNull);
    await desk.session.save();
    expect(desk.asked, hasLength(1));
    desk.screen = desk.screen.copyWith(prompt: 'newer');
    await desk.session.save();
    expect(desk.asked, hasLength(2));
  });

  test('a kept copy becomes the item being edited', () async {
    desk
      ..stored = null
      ..keep = true
      ..screen = desk.screen.copyWith(prompt: 'new');
    expect(await desk.session.save(), isTrue);
    expect(desk.screen.name, 'Ada 2');
    desk.screen = desk.screen.copyWith(prompt: 'newer');
    await desk.session.save();
    expect(desk.asked, hasLength(1));
    expect(desk.stored?.prompt, 'newer');
  });

  test('a refresh waits for unsaved edits', () async {
    Future<void> refresh() => desk.session.refresh(() async => desk.stored);
    desk.stored = desk.stored!.copyWith(name: 'Countess');
    await refresh();
    expect(desk.screen.name, 'Countess');
    desk.screen = desk.screen.copyWith(prompt: 'typing');
    desk.stored = desk.stored!.copyWith(name: 'Lady');
    await refresh();
    expect(desk.screen.name, 'Countess');
    expect(desk.screen.prompt, 'typing');
  });

  test('nothing is written once the editor deleted the item', () async {
    desk.screen = desk.screen.copyWith(prompt: 'new');
    desk.session.close();
    expect(await desk.session.save(), isFalse);
    expect(desk.stored?.prompt, 'old');
    expect(desk.asked, isEmpty);
  });
}
