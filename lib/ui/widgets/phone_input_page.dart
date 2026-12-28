import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../data/services/phone_input_server.dart';
import '../../l10n/app_localizations.dart';
import '../../util/lan_address.dart';

/// What the TV keyboard's phone key opens: a code that takes a phone on the
/// same network to a page it can type into this field from.
class PhoneInputPage extends StatefulWidget {
  const PhoneInputPage({
    super.key,
    required this.text,
    required this.onText,
    required this.onSubmit,
  });

  final String text;
  final ValueChanged<String> onText;
  final VoidCallback onSubmit;

  @override
  State<PhoneInputPage> createState() => _PhoneInputPageState();
}

class _PhoneInputPageState extends State<PhoneInputPage> {
  PhoneInputServer? _server;
  List<String> _urls = const [];
  String? _problem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_server == null) _start();
  }

  @override
  void dispose() {
    _server?.close();
    super.dispose();
  }

  Future<void> _start() async {
    final l10n = AppLocalizations.of(context);
    final server = _server = PhoneInputServer(
      initialText: widget.text,
      title: l10n.phoneInputTitle,
      placeholder: l10n.phoneInputPlaceholder,
      submitLabel: l10n.done,
      closedMessage: l10n.phoneInputClosed,
      onText: (text) {
        if (mounted) widget.onText(text);
      },
      onSubmit: () {
        if (mounted) widget.onSubmit();
      },
      onTimeout: () {
        if (mounted) setState(() => _problem = l10n.phoneInputClosed);
      },
    );
    try {
      await server.start();
      final urls = await lanUrls(server.port!, server.path);
      if (urls.isEmpty) throw StateError('no LAN address');
      if (mounted) setState(() => _urls = urls);
    } catch (_) {
      if (mounted) setState(() => _problem = l10n.phoneInputFailed);
    } finally {
      // Closed while it was still starting.
      if (!mounted) server.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final problem = _problem;
    if (problem != null) {
      return Center(
        child: Text(
          problem,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
      );
    }
    if (_urls.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ColoredBox(
          color: Colors.white,
          child: QrImageView(
            data: _urls.first,
            size: 190,
            padding: const EdgeInsets.all(10),
          ),
        ),
        const SizedBox(width: 32),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.phoneInputTitle,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                l10n.phoneInputHint,
                style: const TextStyle(
                  color: Color(0xB3FFFFFF),
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
