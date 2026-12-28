import 'package:flutter/widgets.dart';

import '../../data/services/voice_search_controller.dart';
import '../../l10n/app_localizations.dart';

/// The language to listen in: the app's.
String voiceLocaleCode(BuildContext context) {
  final appLocale = Localizations.localeOf(context);
  final deviceLocale = WidgetsBinding.instance.platformDispatcher.locale;
  // Recognizers pick their language pack by region, so a bare app language
  // like en borrows the device's region when the languages match.
  final locale =
      (appLocale.countryCode ?? '').isEmpty &&
          deviceLocale.languageCode == appLocale.languageCode
      ? deviceLocale
      : appLocale;
  final languageCode = locale.languageCode.trim();
  final countryCode = locale.countryCode?.trim();

  if (languageCode.isEmpty) {
    return 'en_US';
  }
  if (countryCode == null || countryCode.isEmpty) {
    return languageCode;
  }
  return '${languageCode}_$countryCode';
}

/// What to tell the user after [controller] failed.
String voiceErrorMessage(
  VoiceSearchController controller,
  AppLocalizations l10n,
) {
  final code = (controller.lastErrorCode ?? '').toLowerCase();
  if (controller.permissionPermanentlyDenied ||
      code.contains('permission_permanently_denied')) {
    return l10n.voiceSearchPermissionPermanentlyDenied;
  }
  if (controller.permissionDenied ||
      code.contains('permission_denied')) {
    return l10n.voiceSearchPermissionRequired;
  }
  if (code.contains('error_no_match')) {
    return l10n.voiceSearchNoMatch;
  }
  if (code.contains('error_speech_timeout')) {
    return l10n.voiceSearchNoSpeechDetected;
  }
  if (code.contains('error_audio')) {
    return l10n.voiceSearchMicrophoneError;
  }
  if (code.contains('error_network')) {
    return l10n.voiceSearchNeedsInternet;
  }
  if (code.contains('error_busy') || code.contains('error_client')) {
    return l10n.voiceSearchServiceBusy;
  }
  if (code == 'speech_unavailable') {
    return l10n.speechRecognitionUnavailable;
  }
  return l10n.voiceSearchUnavailable;
}
