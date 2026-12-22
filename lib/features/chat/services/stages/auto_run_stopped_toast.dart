import 'package:easy_localization/easy_localization.dart';

import '../../../../shared/widgets/glaze_toast.dart';
import '../../../memory/state/auto_run_backoff_provider.dart';

/// Says that something that ran by itself has stopped, why, and where to start
/// it again. [key] names the sentence.
void toastAutoRunStopped(String key, AutoRunBackoff record) =>
    GlazeToast.warningWithoutContext(
      key.tr(
        namedArgs: {
          'n': '${record.failures}',
          'reason': record.reason.split('\n').first,
        },
      ),
      duration: 9000,
    );
