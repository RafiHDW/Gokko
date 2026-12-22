import '../../../shared/widgets/glaze_toast.dart';

/// Says why something the reader asked for in the chat did not happen, when
/// there is no message for the reason to stand on.
void toastChatFailure(String text) =>
    GlazeToast.showWithoutContext(text, duration: 6000, isError: true);
