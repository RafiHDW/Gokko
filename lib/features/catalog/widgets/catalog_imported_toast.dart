import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/widgets/glaze_toast.dart';

/// Says that a character arrived, and that its picture did not when
/// [withoutPicture] is set.
void showCatalogImported(
  BuildContext context, {
  String? name,
  bool withoutPicture = false,
}) {
  final imported = name == null || name.isEmpty
      ? 'catalog_imported_unnamed'.tr()
      : 'catalog_imported'.tr(namedArgs: {'name': name});
  if (withoutPicture) {
    GlazeToast.warning(
      context,
      '$imported\n${'catalog_import_no_picture'.tr()}',
      duration: 5000,
    );
  } else {
    GlazeToast.show(context, imported);
  }
}
