import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// A page on the LAN that lets a phone type into a field on the TV, with the
/// phone's own keyboard and its dictation. It answers only at a random path
/// and shuts down when the TV closes it or ten minutes pass without typing.
class PhoneInputServer {
  PhoneInputServer({
    required this.initialText,
    required this.title,
    required this.placeholder,
    required this.submitLabel,
    required this.closedMessage,
    required this.onText,
    required this.onSubmit,
    required this.onTimeout,
    this.idleLimit = const Duration(minutes: 10),
  });

  final String initialText;
  final String title;
  final String placeholder;
  final String submitLabel;
  final String closedMessage;

  /// Gets all of the field's text each time it changes on the phone.
  final void Function(String text) onText;
  final void Function() onSubmit;
  final void Function() onTimeout;
  final Duration idleLimit;

  static const _maxBodyBytes = 16 * 1024;

  final String path = '/${_randomToken()}';
  HttpServer? _server;
  Timer? _idle;
  String? _text;
  int _lastSequence = 0;

  int? get port => _server?.port;

  Future<void> start() async {
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    _server = server;
    server.listen(_handle);
    _restartIdleTimer();
  }

  void close() {
    _idle?.cancel();
    _server?.close(force: true);
    _server = null;
  }

  void _restartIdleTimer() {
    _idle?.cancel();
    _idle = Timer(idleLimit, () {
      close();
      onTimeout();
    });
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer');
    var submitted = false;
    if (request.uri.path != path) {
      response.statusCode = HttpStatus.notFound;
    } else if (request.method == 'GET') {
      response
        ..headers.contentType = ContentType.html
        ..write(_page());
    } else if (request.method == 'POST') {
      final (status, submit) = await _accept(request);
      response.statusCode = status;
      submitted = submit;
    } else {
      response.statusCode = HttpStatus.methodNotAllowed;
    }
    try {
      await response.close();
    } catch (_) {}
    // Submitting closes the keyboard and this server with it, so the phone
    // gets its answer first.
    if (submitted && _server != null) onSubmit();
  }

  Future<(int, bool)> _accept(HttpRequest request) async {
    final int sequence;
    final String text;
    final bool submit;
    try {
      final body = BytesBuilder(copy: false);
      // Throws when the phone drops off the network halfway through.
      await for (final chunk in request) {
        body.add(chunk);
        if (body.length > _maxBodyBytes) {
          return (HttpStatus.requestEntityTooLarge, false);
        }
      }
      final json = jsonDecode(utf8.decode(body.takeBytes())) as Map;
      sequence = json['sequence'] as int;
      text = (json['text'] as String).replaceAll(RegExp(r'[\r\n]+'), ' ');
      submit = json['submit'] == true;
    } catch (_) {
      return (HttpStatus.badRequest, false);
    }
    if (_server == null) return (HttpStatus.gone, false);
    _restartIdleTimer();
    // Requests can overtake each other, and an older one mustn't undo what a
    // newer one typed.
    if (sequence <= _lastSequence) return (HttpStatus.ok, false);
    _lastSequence = sequence;
    if (text != _text) {
      _text = text;
      onText(text);
    }
    return (HttpStatus.ok, submit);
  }

  static String _randomToken() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  String _page() {
    const escape = HtmlEscape();
    // A closing tag inside the text would end the script early.
    String script(String value) =>
        jsonEncode(value).replaceAll('<', r'\u003c');
    return '''
<!doctype html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Moonfin</title>
<style>
body{font-family:system-ui,sans-serif;background:#111;color:#eee;max-width:28rem;margin:1.5rem auto;padding:0 1rem}
h2{font-size:1.1rem;font-weight:600}
input,button{width:100%;margin:.5rem 0;padding:.8rem;box-sizing:border-box;font-size:1.1rem;border-radius:.6rem}
input{background:#1d1f24;color:#fff;border:1px solid #3a3d45}
button{background:#7c3aed;color:#fff;border:0}
#msg{min-height:1.2rem;color:#fbbf24}
</style></head><body>
<h2>${escape.convert(title)}</h2>
<form id="form">
<input id="text" type="text" autofocus autocomplete="off" autocapitalize="off" enterkeyhint="done" placeholder="${escape.convert(placeholder)}">
<button>${escape.convert(submitLabel)}</button>
</form>
<div id="msg"></div>
<script>
const field = document.getElementById('text');
const msg = document.getElementById('msg');
field.value = ${script(_text ?? initialText)};
field.setSelectionRange(field.value.length, field.value.length);
let sequence = Date.now();
async function send(submit) {
  sequence = Math.max(sequence + 1, Date.now());
  try {
    const res = await fetch(location.pathname, {
      method: 'POST',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({sequence, text: field.value, submit})
    });
    msg.textContent = res.ok ? '' : ${script(closedMessage)};
  } catch (e) {
    msg.textContent = ${script(closedMessage)};
  }
}
// The TV follows along as the phone types, and waits while its keyboard is
// still turning pinyin into characters.
let composing = false;
field.addEventListener('compositionstart', () => { composing = true; });
field.addEventListener('compositionend', () => { composing = false; send(false); });
field.addEventListener('input', () => { if (!composing) send(false); });
document.getElementById('form').addEventListener('submit', (event) => {
  event.preventDefault();
  field.blur();
  send(true);
});
</script>
</body></html>
''';
  }
}
