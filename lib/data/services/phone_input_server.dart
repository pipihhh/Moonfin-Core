import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'phone_input_page_html.dart';

export 'phone_input_page_html.dart' show PhoneInputStrings;

/// The remote-control keys on the phone's page.
enum PhoneKey { up, down, left, right, select, back, home }

/// A page on the LAN that makes a phone a remote control, and lets it type into
/// the field open on the TV with its own keyboard and dictation. It answers
/// only at a secret path.
///
/// It runs whether or not a field is open. The page stays open on the phone and
/// follows along as fields come and go, telling them apart by session id.
class PhoneInputServer {
  PhoneInputServer({
    required String token,
    required this.strings,
    required this.onKey,
    required this.inFront,
    this.onPhoneChanged,
  }) : path = '/$token';

  /// Below the range systems hand out to outgoing connections.
  static const defaultPort = 28096;

  /// Room for the field's text twice, before and after an edit.
  static const _maxBodyBytes = 32 * 1024;

  /// How long to wait for a port in use. An app that was just closed can hold
  /// on to it for a moment.
  static const _portPatience = Duration(seconds: 5);

  /// How many ports to try after the wanted one.
  static const _otherPorts = 20;

  /// An open page asks about once a second.
  static const _phoneTimeout = Duration(seconds: 4);

  final String path;
  final PhoneInputStrings Function() strings;

  /// Called for each key pressed on a phone, and again while it is held.
  final void Function(PhoneKey key) onKey;

  /// Whether the TV shows the app. While it doesn't, nothing from a phone is let
  /// through, as nobody would see what it does.
  final bool Function() inFront;

  /// Called each time [phoneConnected] changes, also from within [close].
  final void Function()? onPhoneChanged;

  Future<void> _work = Future.value();
  bool _open = false;
  HttpServer? _server;
  int? _port;
  _Field? _field;

  /// The last key taken from each phone.
  final Map<String, int> _lastKeys = {};
  Timer? _phone;

  /// Null until started and once closed.
  int? get port => _open ? _port : null;

  /// Whether a phone has the page open and in front.
  bool get phoneConnected => _phone != null;

  static String newToken() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// Makes sure the page answers, and starts again if it no longer does. Takes
  /// another port when [port] stays in use. May be called again after [close],
  /// and keeps the attached field.
  Future<void> start({int port = defaultPort}) {
    _open = true;
    return _queue(() => _start(port));
  }

  /// Completes once the port can be bound again.
  Future<void> close() {
    _open = false;
    _setPhone(null);
    return _queue(_shut);
  }

  Future<void> _shut() async {
    final server = _server;
    _server = null;
    _port = null;
    await server?.close(force: true);
  }

  /// Starting and closing wait for each other, or a restart would find its own
  /// port taken.
  Future<void> _queue(Future<void> Function() step) {
    final done = _work.then((_) => step());
    _work = done.catchError((_) {});
    return done;
  }

  Future<void> _start(int port) async {
    if (!_open) return;
    if (_port case final open?) {
      if (await _answers(open)) return;
      await _shut();
    }
    final server = await _bind(port);
    // When closed meanwhile, the close waiting in line shuts it down.
    _server = server;
    _port = server?.port;
    // A socket the system kills is replaced by the next [start].
    server?.listen(_handle, onError: (_) {});
  }

  /// Null when closed while waiting for [port].
  Future<HttpServer?> _bind(int port) async {
    final waited = Stopwatch()..start();
    while (_open) {
      try {
        return await HttpServer.bind(InternetAddress.anyIPv4, port);
      } on SocketException {
        if (waited.elapsed >= _portPatience) break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!_open) return null;
    // Close by rather than any free one. Those are handed out to outgoing
    // connections too, so it could be taken at the next launch.
    for (var other = port + 1; other < port + _otherPorts; other++) {
      try {
        return await HttpServer.bind(InternetAddress.anyIPv4, other);
      } on SocketException {
        continue;
      }
    }
    return HttpServer.bind(InternetAddress.anyIPv4, port + _otherPorts);
  }

  /// Whether a request still gets through. The system can kill the socket of an
  /// app it froze without the app hearing of it. Asks outside the secret path,
  /// so it doesn't count as a phone.
  static Future<bool> _answers(int port) async {
    const patience = Duration(seconds: 2);
    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: patience,
      );
      socket.write('GET / HTTP/1.1\r\nHost: tv\r\nConnection: close\r\n\r\n');
      await socket.first.timeout(patience);
      return true;
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  /// The field phones type into from now on, replacing any earlier one.
  /// Returns its handle for [detach].
  ///
  /// [onText] gets all of the field's text each time it changes on the phone.
  /// [readText] has to return it from then on, or the phone's text jumps back.
  Object attach({
    required String Function() readText,
    required void Function(String text) onText,
    required void Function() onSubmit,
  }) => _field = _Field(newToken(), readText, onText, onSubmit);

  /// Does nothing when [field] is no longer the attached one.
  void detach(Object field) {
    if (identical(field, _field)) _field = null;
  }

  void _setPhone(Timer? timer) {
    final changed = (_phone == null) != (timer == null);
    _phone?.cancel();
    _phone = timer;
    if (changed) onPhoneChanged?.call();
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer');
    final isPage = request.uri.path == path;
    final isState = request.uri.path == '$path/state';
    final isKey = request.uri.path == '$path/key';
    _Field? submitted;
    final known = _open && (isPage || isState || isKey);
    if (known) _setPhone(Timer(_phoneTimeout, () => _setPhone(null)));
    if (!known) {
      response.statusCode = HttpStatus.notFound;
    } else if (request.method == 'GET' && !isKey) {
      response
        ..headers.contentType = isPage ? ContentType.html : ContentType.json
        ..write(
          isPage
              ? phoneInputPageHtml(strings(), _state())
              : jsonEncode(_state()),
        );
    } else if (request.method == 'POST' && isPage) {
      final (status, submit, taken) = await _accept(request);
      response.statusCode = status;
      submitted = submit;
      if (status == HttpStatus.conflict) {
        response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({..._state(), 'taken': taken}));
      }
    } else if (request.method == 'POST' && isKey) {
      final status = response.statusCode = await _acceptKey(request);
      if (status == HttpStatus.conflict) {
        response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(_state()));
      }
    } else {
      response.statusCode = HttpStatus.methodNotAllowed;
    }
    try {
      await response.close();
    } catch (_) {}
    // Submitting may lead the app to close this server, so the phone gets its
    // answer first. The field can be gone by then.
    if (submitted != null && submitted == _openField) submitted.onSubmit();
  }

  /// Returns the status, the field when it is to be submitted, and on a conflict
  /// the last request taken from this phone, whose answer it may have missed.
  Future<(int, _Field?, int?)> _accept(HttpRequest request) async {
    final String session;
    final String client;
    final int sequence;
    final String base;
    final String text;
    final bool submit;
    try {
      final json = await _readJson(request);
      if (json == null) return (HttpStatus.requestEntityTooLarge, null, null);
      session = json['session'] as String;
      client = json['client'] as String;
      sequence = json['sequence'] as int;
      base = json['base'] as String;
      text = _oneLine(json['text'] as String);
      submit = json['submit'] == true;
    } catch (_) {
      return (HttpStatus.badRequest, null, null);
    }
    if (!_open) return (HttpStatus.gone, null, null);
    // Typed for an earlier field, which this one must not receive. The body can
    // take a while to arrive, so this looks only now.
    final field = _openField;
    if (field == null || session != field.session) {
      return (HttpStatus.conflict, null, null);
    }
    // Requests can overtake each other, and an older one mustn't undo what a
    // newer one typed.
    final last = field.lastSequences[client];
    if (last != null && sequence <= last) return (HttpStatus.ok, null, null);
    // An edit of anything but the text here now would undo what the TV or
    // another phone typed. The phone makes it again on the current text.
    final current = _oneLine(field.readText());
    if (current != base && current != text) {
      return (HttpStatus.conflict, null, last);
    }
    field.lastSequences[client] = sequence;
    if (text != current) field.onText(text);
    return (HttpStatus.ok, submit ? field : null, null);
  }

  Future<int> _acceptKey(HttpRequest request) async {
    final String client;
    final int sequence;
    final PhoneKey key;
    try {
      final json = await _readJson(request);
      if (json == null) return HttpStatus.requestEntityTooLarge;
      client = json['client'] as String;
      sequence = json['sequence'] as int;
      key = PhoneKey.values.byName(json['key'] as String);
    } catch (_) {
      return HttpStatus.badRequest;
    }
    if (!_open) return HttpStatus.gone;
    if (!inFront()) return HttpStatus.conflict;
    // One that was overtaken is too late to act on.
    final last = _lastKeys[client];
    if (last != null && sequence <= last) return HttpStatus.ok;
    _lastKeys[client] = sequence;
    onKey(key);
    return HttpStatus.ok;
  }

  /// Null when the body is too large. Throws when it isn't a JSON object, or
  /// the phone drops off the network halfway through.
  Future<Map<String, dynamic>?> _readJson(HttpRequest request) async {
    final body = BytesBuilder(copy: false);
    await for (final chunk in request) {
      body.add(chunk);
      if (body.length > _maxBodyBytes) return null;
    }
    return jsonDecode(utf8.decode(body.takeBytes())) as Map<String, dynamic>;
  }

  /// The field phones can type into now.
  _Field? get _openField => inFront() ? _field : null;

  Map<String, Object?> _state() {
    final field = _openField;
    return {
      'inFront': inFront(),
      'session': field?.session,
      'text': field == null ? '' : _oneLine(field.readText()),
    };
  }

  static String _oneLine(String text) =>
      text.replaceAll(RegExp(r'[\r\n]+'), ' ');
}

class _Field {
  _Field(this.session, this.readText, this.onText, this.onSubmit);

  final String session;
  final String Function() readText;
  final void Function(String text) onText;
  final void Function() onSubmit;

  /// The last request taken from each phone. They count separately.
  final Map<String, int> lastSequences = {};
}
