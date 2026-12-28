import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/phone_input_server.dart';

void main() {
  const initialText = 'He said "hi" </script><b>x</b> \u4e2d\u6587 \\ \'q\'';
  const title = 'Type <i>&"here"</i>';

  late List<String> texts;
  late int submits;
  late int timeouts;
  late HttpClient client;
  late PhoneInputServer server;

  PhoneInputServer build({
    Duration idleLimit = const Duration(minutes: 10),
    void Function()? onSubmit,
    void Function()? onTimeout,
  }) => PhoneInputServer(
    initialText: initialText,
    title: title,
    placeholder: 'Type "x"',
    submitLabel: 'Done',
    closedMessage: 'Closed </script>',
    idleLimit: idleLimit,
    onText: texts.add,
    onSubmit: onSubmit ?? () => submits++,
    onTimeout: onTimeout ?? () => timeouts++,
  );

  setUp(() async {
    texts = [];
    submits = 0;
    timeouts = 0;
    client = HttpClient();
    server = build();
    await server.start();
  });

  tearDown(() {
    client.close(force: true);
    server.close();
  });

  Future<(int, String, HttpHeaders)> send(
    String method, {
    String? path,
    String? body,
  }) async {
    final request = await client.open(
      method,
      '127.0.0.1',
      server.port!,
      path ?? server.path,
    );
    if (body != null) {
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, text, response.headers);
  }

  Future<int> post(int sequence, String text, {bool submit = false}) async {
    final (status, _, _) = await send(
      'POST',
      body: jsonEncode({'sequence': sequence, 'text': text, 'submit': submit}),
    );
    return status;
  }

  /// The value the page's script puts in the field.
  Future<String> fieldValue() async {
    final (_, page, _) = await send('GET');
    final literal = RegExp(
      r'^field\.value = (.*);$',
      multiLine: true,
    ).firstMatch(page)!.group(1)!;
    return jsonDecode(literal) as String;
  }

  test('answers only at its own random path and to GET and POST', () async {
    expect(server.path, matches(RegExp(r'^/[0-9a-f]{32}$')));
    expect(build().path, isNot(server.path));
    for (final path in ['/', '/favicon.ico', '${server.path}x']) {
      expect((await send('GET', path: path)).$1, HttpStatus.notFound);
      expect(
        (await send(
          'POST',
          path: path,
          body: jsonEncode({'sequence': 1, 'text': 'a', 'submit': true}),
        )).$1,
        HttpStatus.notFound,
      );
    }
    expect((await send('PUT')).$1, HttpStatus.methodNotAllowed);
    expect(texts, isEmpty);
    expect(submits, 0);
  });

  test('serves a page that shows quotes and closing tags as text', () async {
    final (status, page, headers) = await send('GET');

    expect(status, HttpStatus.ok);
    expect(headers.contentType?.mimeType, 'text/html');
    expect(headers.value(HttpHeaders.cacheControlHeader), 'no-store');
    expect(headers.value('Referrer-Policy'), 'no-referrer');
    expect('</script>'.allMatches(page), hasLength(1));
    expect(page, isNot(contains('<b>x</b>')));
    expect(page, isNot(contains('<i>')));
    expect(page, contains('<h2>${const HtmlEscape().convert(title)}</h2>'));
    expect(await fieldValue(), initialText);
  });

  test('passes on typed text, and an older request cannot undo it', () async {
    expect(await post(2, 'ab'), HttpStatus.ok);
    expect(await post(1, 'a', submit: true), HttpStatus.ok);
    expect(await post(3, 'ab'), HttpStatus.ok);
    expect(await post(4, 'a\r\nb'), HttpStatus.ok);

    expect(texts, ['ab', 'a b']);
    expect(submits, 0);
    expect(await fieldValue(), 'a b');
  });

  test('submits after the phone has its answer', () async {
    server.close();
    final submitted = Completer<void>();
    // What the keyboard does: submitting closes the server with it.
    server = build(
      onSubmit: () {
        server.close();
        submitted.complete();
      },
    );
    await server.start();

    expect(await post(1, 'done', submit: true), HttpStatus.ok);
    await submitted.future.timeout(const Duration(seconds: 5));
    expect(texts, ['done']);
  });

  test('turns down a body that is too large or not the JSON it takes', () async {
    expect(await post(1, 'a' * (16 * 1024)), HttpStatus.requestEntityTooLarge);
    for (final body in [
      'not json',
      '[]',
      '{"text":"a"}',
      '{"sequence":"1","text":"a"}',
      '{"sequence":1,"text":2}',
    ]) {
      expect(
        (await send('POST', body: body)).$1,
        HttpStatus.badRequest,
        reason: body,
      );
    }
    expect(texts, isEmpty);
  });

  test('shrugs off a phone that drops out while sending', () async {
    final phone = await Socket.connect('127.0.0.1', server.port!);
    phone.write(
      'POST ${server.path} HTTP/1.1\r\nHost: tv\r\nContent-Length: 100\r\n\r\n{',
    );
    await phone.flush();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    phone.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(await post(1, 'a'), HttpStatus.ok);
    expect(texts, ['a']);
  });

  test('closes itself once nothing has been typed for a while', () async {
    server.close();
    final timedOut = Completer<void>();
    server = build(
      idleLimit: const Duration(milliseconds: 300),
      onTimeout: timedOut.complete,
    );
    await server.start();
    final port = server.port!;

    await timedOut.future.timeout(const Duration(seconds: 5));

    expect(server.port, isNull);
    await expectLater(
      Socket.connect('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
  });

  test('cannot be reached once closed', () async {
    final port = server.port!;
    (await Socket.connect('127.0.0.1', port)).destroy();

    server.close();

    await expectLater(
      Socket.connect('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
    expect(timeouts, 0);
  });
}
