import 'dart:ui' show PlatformDispatcher;

enum SetupLanguage {
  en,
  ru,
  zh;

  static SetupLanguage of(String code) => switch (code.toLowerCase()) {
    'ru' || 'be' || 'uk' => ru,
    'zh' => zh,
    _ => en,
  };
}

/// The setup's text, in the app's languages. Picked from the system language
/// once; there is nothing to switch.
class S {
  final SetupLanguage language;

  const S(this.language);

  /// Set only by tests.
  static S of = S(
    SetupLanguage.of(PlatformDispatcher.instance.locale.languageCode),
  );

  /// Windows would otherwise draw Chinese with a Japanese font.
  List<String>? get fontFallback => language == SetupLanguage.zh
      ? const ['Microsoft YaHei UI', 'Microsoft YaHei']
      : null;

  String _(String en, String ru, String zh) => switch (language) {
    SetupLanguage.en => en,
    SetupLanguage.ru => ru,
    SetupLanguage.zh => zh,
  };

  String get windowTitle => _('Gokko Setup', 'Установка Gokko', 'Gokko 安装程序');
  String get tagline => _(
    'A powerful roleplay app\nthat\'s easy to pick up.',
    'Мощное приложение для ролевых чатов,\nв котором легко разобраться.',
    '功能强大的角色扮演应用，\n轻松上手。',
  );

  String installHeading(String app) =>
      _('Install $app', 'Установить $app', '安装 $app');
  String updateHeading(String app) =>
      _('Update $app', 'Обновить $app', '更新 $app');
  String reinstallHeading(String app) =>
      _('Reinstall $app', 'Переустановить $app', '重新安装 $app');

  String get installTo => _('Install folder', 'Папка установки', '安装文件夹');
  String get changeFolder => _('Change…', 'Изменить…', '更改…');
  String get folderFixed => _(
    'To install it somewhere else, remove it first.',
    'Чтобы установить в другое место, сначала удалите её.',
    '要安装到其他位置，请先卸载。',
  );
  String folderNotEmpty(String path) => _(
    'Can\'t install into $path: it already holds other files. Pick another folder.',
    'Нельзя установить в $path: там уже есть другие файлы. Выберите другую папку.',
    '无法安装到 $path：其中已有其他文件。请选择其他文件夹。',
  );
  String folderNotWritable(String path) => _(
    'Can\'t write to $path. Folders like Program Files need administrator rights, which this setup does not ask for. Pick a folder of your own.',
    'Нет доступа на запись в $path. Для папок вроде Program Files нужны права администратора, а установщик их не запрашивает. Выберите другую папку.',
    '无法写入 $path。Program Files 等文件夹需要管理员权限，而本安装程序不会请求该权限。请选择你自己的文件夹。',
  );
  String get desktopShortcut =>
      _('Desktop shortcut', 'Ярлык на рабочем столе', '桌面快捷方式');
  String get desktopShortcutHint => _(
    'Start menu shortcut is always added.',
    'В меню «Пуск» ярлык будет в любом случае.',
    '始终会添加“开始”菜单快捷方式。',
  );
  String installedVersion(String v) => _(
    'Version $v is installed. It will be replaced; your chats, characters and settings stay.',
    'Установлена версия $v. Она будет заменена; чаты, персонажи и настройки сохранятся.',
    '已安装版本 $v。它将被替换；你的聊天、角色和设置会保留。',
  );
  String get dataStays => _(
    'Chats, characters, and settings stay outside this folder.',
    'Чаты, персонажи и настройки хранятся отдельно от этой папки.',
    '聊天、角色和设置保存在此文件夹之外。',
  );
  String get install => _('Install', 'Установить', '安装');
  String get update => _('Update', 'Обновить', '更新');
  String get reinstall => _('Reinstall', 'Переустановить', '重新安装');
  String get cancel => _('Cancel', 'Отмена', '取消');
  String get close => _('Close', 'Закрыть', '关闭');
  String get openGlaze => _('Open Gokko', 'Открыть Gokko', '打开 Gokko');
  String get tryAgain => _('Try again', 'Попробовать снова', '重试');
  String get copyDetails => _('Copy details', 'Скопировать', '复制详情');
  String get copied => _('Copied', 'Скопировано', '已复制');
  String get closeWindowTooltip => _('Close', 'Закрыть', '关闭');

  String installing(String app) =>
      _('Installing $app', 'Устанавливаю $app', '正在安装 $app');
  String updating(String app) =>
      _('Updating $app', 'Обновляю $app', '正在更新 $app');
  String removing(String app) => _('Removing $app', 'Удаляю $app', '正在卸载 $app');
  String get noAdminNeeded => _(
    'Installs for your user only. No admin prompt.',
    'Установка только для вашего пользователя. Без прав администратора.',
    '仅为当前用户安装，无需管理员权限。',
  );

  String get stepClose => _('Preparing', 'Подготовка', '正在准备');
  String get stepFiles => _('Copying files', 'Копирование файлов', '正在复制文件');
  String get stepRemoveFiles =>
      _('Removing files', 'Удаление файлов', '正在删除文件');
  String get stepShortcuts => _(
    'Shortcuts and Apps entry',
    'Ярлыки и запись в «Приложениях»',
    '快捷方式和“应用”列表条目',
  );
  String get stepData => _('Deleting your data', 'Удаление данных', '正在删除你的数据');
  String get stepFinish => _('Finishing', 'Завершение', '正在完成');

  String get appStillOpen =>
      _('Gokko is still open', 'Gokko ещё открыт', 'Gokko 仍在运行');
  String get appStillOpenHint => _(
    'Close it to continue, or let setup close it.',
    'Закройте его, чтобы продолжить, или дайте установщику закрыть его.',
    '请关闭它以继续，或让安装程序将其关闭。',
  );
  String get closeGlaze => _('Close Gokko', 'Закрыть Gokko', '关闭 Gokko');

  String installed(String app) =>
      _('$app is installed', '$app установлен', '$app 已安装');
  String updated(String app) =>
      _('$app is updated', '$app обновлён', '$app 已更新');
  String removed(String app) => _('$app is removed', '$app удалён', '$app 已卸载');
  String get startingGlaze =>
      _('Starting Gokko…', 'Запускаю Gokko…', '正在启动 Gokko…');
  String get installedHint => _(
    'Find it in the Start menu. It updates itself from inside the app.',
    'Он есть в меню «Пуск» и обновляется прямо из приложения.',
    '可以在“开始”菜单中找到它。之后可在应用内更新。',
  );
  String get removedKeptData => _(
    'Your data was kept: installing Gokko again picks it up where you left off.',
    'Данные сохранены: после повторной установки всё будет на месте.',
    '你的数据已保留：重新安装 Gokko 后即可继续使用。',
  );
  String get removedData => _(
    'Your data was deleted. Settings and the cloud sign-in were kept, because all copies of Gokko share them.',
    'Данные удалены. Настройки и вход в облако сохранены: они общие для всех копий Gokko.',
    '你的数据已删除。设置和云端登录信息已保留，因为所有 Gokko 副本共用它们。',
  );

  String uninstallTitle(String app) =>
      _('Remove $app?', 'Удалить $app?', '卸载 $app？');
  String get uninstallHint => _(
    'Removes the app, its shortcuts, and its entry in Apps.',
    'Будут удалены программа, её ярлыки и запись в «Приложениях».',
    '将删除应用、它的快捷方式以及它在“应用”列表中的条目。',
  );
  String get remove => _('Remove', 'Удалить', '卸载');
  String get deleteData =>
      _('Also delete my data', 'Удалить и мои данные', '同时删除我的数据');
  String deleteDataHint(String path) => _(
    'Deletes characters, chats, and presets in:\n$path\nSettings and the cloud sign-in stay: all copies of Gokko share them.',
    'Удалит персонажей, чаты и пресеты в:\n$path\nНастройки и вход в облако останутся: они общие для всех копий Gokko.',
    '将删除以下位置的角色、聊天和预设：\n$path\n设置和云端登录信息会保留：所有 Gokko 副本共用它们。',
  );
  String linkedData(String path) => _(
    'The data folder at $path is a link. Its contents will be kept.',
    'Папка данных $path является ссылкой. Её содержимое сохранится.',
    '数据文件夹 $path 是一个链接。其中的内容会保留。',
  );

  String get failed =>
      _('Something went wrong', 'Что-то пошло не так', '出了点问题');
  String get failedHint => _(
    'Your data was not touched. Copy the details below to report the issue.',
    'Ваши данные не затронуты. Скопируйте подробности ниже, чтобы сообщить о проблеме.',
    '你的数据没有受到影响。请复制下面的详情来报告问题。',
  );
  String get noPayload => _(
    'This setup carries no Gokko build. Download the setup file again.',
    'В этом установщике нет сборки Gokko. Скачайте файл установщика заново.',
    '此安装程序中不包含 Gokko。请重新下载安装文件。',
  );

  String channelLabel(String id) => switch (id) {
    'stable' => _('Stable', 'Стабильная', '稳定版'),
    'nightly' => 'Dev',
    _ => id,
  };
}
