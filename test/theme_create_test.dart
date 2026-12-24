import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/shared/theme/app_colors.dart';
import 'package:glaze_flutter/shared/theme/app_theme.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_preset_storage.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<ThemeNotifier> open() async {
    final n = ThemeNotifier(
      storage: await ThemePresetStorage.create(),
      platformBrightness: Brightness.dark,
    );
    addTearDown(n.dispose);
    await n.flushPersistence();
    return n;
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  ThemePreset builtIn(ThemeNotifier n) =>
      n.state.presets.firstWhere((p) => p.id == 'default');

  test('a new theme copies the current look and then changes alone', () async {
    final n = await open();
    await n.setChatLayout('bubble');
    final made = await n.createPreset('Mine', accent: '#112233');

    expect(n.state.activePreset.id, made.id);
    expect(made.name, 'Mine');
    expect(made.isGokkoMade, isTrue);
    expect(made.chatLayout, 'bubble');
    expect(made.accentColor, builtIn(n).accentColor);

    final before = builtIn(n);
    await n.setThemeMode(kThemeModeLight);
    await n.selectStarterAccent('#FF8FAB');
    await n.setChatLayout('default');
    await n.updatePreset(
      n.state.activePreset.copyWith(
        chatTextColor: '#AABBCC',
        boldColor: '#DDEEFF',
        codeColor: '#FFEEDD',
      ),
    );
    await n.flushPersistence();

    final edited = n.state.activePreset;
    expect(edited.id, made.id);
    expect(edited.themeMode, kThemeModeLight);
    expect(edited.accentColor, '#FF8FAB');
    expect(edited.chatLayout, 'default');
    expect(builtIn(n), before);

    final reopened = (await open()).state;
    expect(reopened.activePreset, edited);
  });

  test('from Material You the color on screen becomes the accent', () async {
    final n = await open();
    await n.applyPreset(n.state.presets.firstWhere((p) => p.isMaterialYou));
    final made = await n.createPreset('Mine', accent: '#112233');
    expect(made.isMaterialYou, isFalse);
    expect(made.accentColor, '#112233');
  });

  test('from an imported theme a new one starts from Default', () async {
    final n = await open();
    const imported = ThemePreset(
      id: 'imported_1',
      name: 'Imported',
      layoutMessage: '<div>custom</div>',
    );
    await n.importPreset(imported);
    await n.applyPreset(imported);
    final made = await n.createPreset('Mine', accent: '#112233');
    expect(made.layoutMessage, builtIn(n).layoutMessage);
    expect(made.isGokkoMade, isTrue);
  });

  test('chat text colors survive export and serve both sides', () {
    final preset = kGlazeDefault.copyWith(
      chatLayout: 'default',
      chatTextColor: '#AABBCC',
      boldColor: '#DDEEFF',
      codeColor: '#FFEEDD',
      dialogueColorOff: true,
    );
    expect(themePresetFromStoredJson(preset.toJson()), preset);
    expect(kGlazeDefault.toJson(), isNot(contains('boldColor')));
    expect(kGlazeDefault.toJson(), isNot(contains('dialogueColorOff')));

    final colors = AppTheme.dark(preset).extension<GlazeColors>()!;
    expect(colors.userText, const Color(0xFFAABBCC));
    expect(colors.charText, const Color(0xFFAABBCC));
    expect(colors.userBold, const Color(0xFFDDEEFF));
    expect(colors.charCode, const Color(0xFFFFEEDD));
  });

  test('a color that cannot be read on a filled bubble gives way', () {
    final plain = kGlazeDefault.copyWith(chatLayout: 'bubble');
    final auto = AppTheme.dark(plain).extension<GlazeColors>()!;
    final hex =
        '#${(auto.userBubble.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    final colors = AppTheme.dark(
      plain.copyWith(chatTextColor: hex, boldColor: hex),
    ).extension<GlazeColors>()!;
    expect(colors.userText, auto.userText);
    expect(colors.userBold, isNull);
  });
}
