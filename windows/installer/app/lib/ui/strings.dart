import 'dart:ui' show PlatformDispatcher;

/// The setup's text, in English and Russian like the app. Picked from the
/// system language once; there is nothing to switch.
class S {
  final bool ru;

  const S._(this.ru);

  static final S of = S._(
    const [
      'ru',
      'be',
      'uk',
    ].contains(PlatformDispatcher.instance.locale.languageCode.toLowerCase()),
  );

  String _(String en, String ruText) => ru ? ruText : en;

  String get windowTitle => _('Gokko Setup', 'Установка Gokko');
  String get tagline => _(
    'A powerful roleplay app\nthat\'s easy to pick up.',
    'Мощное приложение для ролевых чатов,\nв котором легко разобраться.',
  );

  String installHeading(String app) => _('Install $app', 'Установить $app');
  String updateHeading(String app) => _('Update $app', 'Обновить $app');
  String reinstallHeading(String app) =>
      _('Reinstall $app', 'Переустановить $app');

  String get installTo => _('Install folder', 'Папка установки');
  String get changeFolder => _('Change…', 'Изменить…');
  String get folderFixed => _(
    'To install it somewhere else, remove it first.',
    'Чтобы установить в другое место, сначала удалите её.',
  );
  String folderNotEmpty(String path) => _(
    'Can\'t install into $path: it already holds other files. Pick another folder.',
    'Нельзя установить в $path: там уже есть другие файлы. Выберите другую папку.',
  );
  String folderNotWritable(String path) => _(
    'Can\'t write to $path. Folders like Program Files need administrator rights, which this setup does not ask for. Pick a folder of your own.',
    'Нет доступа на запись в $path. Для папок вроде Program Files нужны права администратора, а установщик их не запрашивает. Выберите другую папку.',
  );
  String get desktopShortcut => _('Desktop shortcut', 'Ярлык на рабочем столе');
  String get desktopShortcutHint => _(
    'Start menu shortcut is always added.',
    'В меню «Пуск» ярлык будет в любом случае.',
  );
  String installedVersion(String v) => _(
    'Version $v is installed. It will be replaced; your chats, characters and settings stay.',
    'Установлена версия $v. Она будет заменена; чаты, персонажи и настройки сохранятся.',
  );
  String get dataStays => _(
    'Chats, characters, and settings stay outside this folder.',
    'Чаты, персонажи и настройки хранятся отдельно от этой папки.',
  );
  String get install => _('Install', 'Установить');
  String get update => _('Update', 'Обновить');
  String get reinstall => _('Reinstall', 'Переустановить');
  String get cancel => _('Cancel', 'Отмена');
  String get close => _('Close', 'Закрыть');
  String get openGlaze => _('Open Gokko', 'Открыть Gokko');
  String get tryAgain => _('Try again', 'Попробовать снова');
  String get copyDetails => _('Copy details', 'Скопировать');
  String get copied => _('Copied', 'Скопировано');
  String get closeWindowTooltip => _('Close', 'Закрыть');

  String installing(String app) => _('Installing $app', 'Устанавливаю $app');
  String updating(String app) => _('Updating $app', 'Обновляю $app');
  String removing(String app) => _('Removing $app', 'Удаляю $app');
  String get noAdminNeeded => _(
    'Installs for your user only. No admin prompt.',
    'Установка только для вашего пользователя. Без прав администратора.',
  );

  String get stepClose => _('Preparing', 'Подготовка');
  String get stepFiles => _('Copying files', 'Копирование файлов');
  String get stepRemoveFiles => _('Removing files', 'Удаление файлов');
  String get stepShortcuts =>
      _('Shortcuts and Apps entry', 'Ярлыки и запись в «Приложениях»');
  String get stepData => _('Deleting your data', 'Удаление данных');
  String get stepFinish => _('Finishing', 'Завершение');

  String get appStillOpen => _('Gokko is still open', 'Gokko ещё открыт');
  String get appStillOpenHint => _(
    'Close it to continue, or let setup close it.',
    'Закройте его, чтобы продолжить, или дайте установщику закрыть его.',
  );
  String get closeGlaze => _('Close Gokko', 'Закрыть Gokko');

  String installed(String app) => _('$app is installed', '$app установлен');
  String updated(String app) => _('$app is updated', '$app обновлён');
  String removed(String app) => _('$app is removed', '$app удалён');
  String get startingGlaze => _('Starting Gokko…', 'Запускаю Gokko…');
  String get installedHint => _(
    'Find it in the Start menu. It updates itself from inside the app.',
    'Он есть в меню «Пуск» и обновляется прямо из приложения.',
  );
  String get removedKeptData => _(
    'Your data was kept: installing Gokko again picks it up where you left off.',
    'Данные сохранены: после повторной установки всё будет на месте.',
  );
  String get removedData => _(
    'Channel data was deleted. Shared preferences were kept.',
    'Данные канала удалены. Общие настройки сохранены.',
  );

  String uninstallTitle(String app) => _('Remove $app?', 'Удалить $app?');
  String get uninstallHint => _(
    'Removes the app, its shortcuts, and its entry in Apps.',
    'Будут удалены программа, её ярлыки и запись в «Приложениях».',
  );
  String get remove => _('Remove', 'Удалить');
  String get deleteData => _('Also delete my data', 'Удалить и мои данные');
  String deleteDataHint(String path) => _(
    'Deletes characters, chats, and presets in:\n$path\nShared preferences stay.',
    'Удалит персонажей, чаты и пресеты в:\n$path\nОбщие настройки сохранятся.',
  );
  String linkedData(String path) => _(
    'The data folder at $path is a link. Its contents will be kept.',
    'Папка данных $path является ссылкой. Её содержимое сохранится.',
  );

  String get failed => _('Something went wrong', 'Что-то пошло не так');
  String get failedHint => _(
    'Your data was not touched. Copy the details below to report the issue.',
    'Ваши данные не затронуты. Скопируйте подробности ниже, чтобы сообщить о проблеме.',
  );
  String get noPayload => _(
    'This setup carries no Gokko build. Download the setup file again.',
    'В этом установщике нет сборки Gokko. Скачайте файл установщика заново.',
  );

  String channelLabel(String id) => switch (id) {
    'stable' => _('Stable', 'Стабильная'),
    'nightly' => 'Dev',
    _ => id,
  };
}
