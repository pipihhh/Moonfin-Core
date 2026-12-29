import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../../util/focus/dpad_keys.dart';
import '../util/tv_phone_input.dart';
import 'overlay_sheet.dart';

/// Opens the code away from the keyboard. OK closes it, like Back.
Future<void> showPhoneInputPage(BuildContext context, TvPhoneInput phone) =>
    showFocusRestoringDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (context) => Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (!event.logicalKey.isSelectKey) return KeyEventResult.ignored;
          if (event is KeyDownEvent) Navigator.of(context).pop();
          return KeyEventResult.handled;
        },
        child: PhoneInputPage(phone: phone),
      ),
    );

/// Fills the screen with a code that takes a phone on the same network to the
/// page it types and steers from, and says whether one is there.
class PhoneInputPage extends StatefulWidget {
  const PhoneInputPage({super.key, required this.phone});

  final TvPhoneInput phone;

  @override
  State<PhoneInputPage> createState() => _PhoneInputPageState();
}

class _PhoneInputPageState extends State<PhoneInputPage> {
  /// Big enough to scan from the couch, with the white edge a camera needs.
  static const _codeSize = 440.0;
  static const _codeEdge = 40.0;

  @override
  void initState() {
    super.initState();
    unawaited(widget.phone.prepareCode());
  }

  @override
  Widget build(BuildContext context) => Material(
    color: AppColorScheme.background,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ListenableBuilder(
          listenable: widget.phone,
          builder: (context, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildCode(),
              const SizedBox(width: 48),
              // Large text and long languages shrink rather than run off
              // screen, and the code keeps its size.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: 400,
                    child: _buildText(AppLocalizations.of(context)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildCode() {
    final url = widget.phone.url;
    return ClipRRect(
      borderRadius: AppRadius.circular(16),
      child: ColoredBox(
        color: Colors.white,
        child: SizedBox.square(
          dimension: _codeSize,
          child: url != null
              ? QrImageView(
                  data: url,
                  size: _codeSize,
                  padding: const EdgeInsets.all(_codeEdge),
                )
              : Center(
                  child: widget.phone.failed
                      ? const Icon(
                          Icons.wifi_off_rounded,
                          size: 72,
                          color: Colors.black54,
                        )
                      : const CircularProgressIndicator(),
                ),
        ),
      ),
    );
  }

  Widget _buildText(AppLocalizations l10n) {
    final color = AppColorScheme.onSurface;
    final steps = [
      l10n.phoneInputStepScan,
      l10n.phoneInputStepType,
      l10n.phoneInputStepKeep,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.phoneRemoteTitle,
          style: TextStyle(
            color: color,
            fontSize: 30,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 24),
        for (final (index, step) in steps.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 32,
                  child: Text(
                    '${index + 1}',
                    style: TextStyle(
                      color: AppColorScheme.accent,
                      fontSize: 18,
                      height: 1.4,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    step,
                    style: TextStyle(
                      color: color.withValues(alpha: 0.8),
                      fontSize: 18,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        _buildStatus(l10n),
      ],
    );
  }

  Widget _buildStatus(AppLocalizations l10n) {
    final connected = widget.phone.phoneConnected;
    final (icon, text) = widget.phone.failed
        ? (Icons.error_outline_rounded, l10n.phoneInputFailed)
        : connected
        ? (Icons.check_circle_rounded, l10n.phoneInputConnected)
        : (Icons.smartphone_rounded, l10n.phoneInputWaiting);
    final color = connected
        ? AppColorScheme.accent
        : AppColorScheme.onSurface.withValues(alpha: 0.7);
    return Row(
      children: [
        Icon(icon, size: 22, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: TextStyle(color: color, fontSize: 16)),
        ),
      ],
    );
  }
}
