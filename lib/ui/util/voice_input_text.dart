import 'package:flutter/widgets.dart';

import '../../data/services/voice_search_controller.dart';
import '../../l10n/app_localizations.dart';
import 'tv_phone_input.dart';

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

/// What to tell the user after [controller] failed. A TV with the phone page
/// also points there when the recognizer is no help. [besidePhoneKey] says the
/// message shows where the keyboard's phone key can be seen.
String voiceErrorMessage(
  VoiceSearchController controller,
  AppLocalizations l10n, {
  bool besidePhoneKey = false,
}) {
  final code = (controller.lastErrorCode ?? '').toLowerCase();
  if (controller.permissionPermanentlyDenied ||
      code.contains('permission_permanently_denied')) {
    return l10n.voiceSearchPermissionPermanentlyDenied;
  }
  if (controller.permissionDenied ||
      code.contains('permission_denied')) {
    return l10n.voiceSearchPermissionRequired;
  }
  final phone = TvPhoneInput.current != null;
  if (code == VoiceSearchController.nothingHeard) {
    return phone && besidePhoneKey
        ? l10n.voiceNothingHeardUsePhone
        : l10n.voiceSearchNoSpeechDetected;
  }
  if (phone && VoiceSearchController.isBrokenCode(code)) {
    return l10n.voiceNotWorkingUsePhone;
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
