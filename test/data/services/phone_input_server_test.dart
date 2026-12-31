import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/phone_input_server.dart';

void main() {
  const initialText = 'He said "hi" </script><b>x</b> \u4e2d\u6587 \\ \'q\'';
  const title = 'Type <i>&"here"</i>';

  late String fieldText;
  late List<String> texts;
  late List<PhoneKey> keys;
  late int submits;
  late bool inFront;
  late HttpClient client;
  late PhoneInputServer server;
  late Object field;

  PhoneInputServer build({String? token, void Function()? onPhoneChanged}) =>
      PhoneInputServer(
        token: token ?? PhoneInputServer.newToken(),
        strings: () => const PhoneInputStrings(
          title: title,
          idleTitle: 'Idle <i>',
          idleHint: 'Hint </script>',
          awayTitle: 'Away <i>',
          awayHint: 'Away hint </script>',
          placeholder: 'Type "x"',
          submitLabel: 'Done',
          clearLabel: 'Clear "all"',
          connectedLabel: 'Connected',
          lostMessage: 'Lost </script>',
          upLabel: 'Up',
          downLabel: 'Down',
          leftLabel: 'Left',
          rightLabel: 'Right',
          selectLabel: 'Select',
          backLabel: 'Back <b>',
          homeLabel: 'Home',
        ),
        onKey: keys.add,
        inFront: () => inFront,
        onPhoneChanged: onPhoneChanged,
      );

  Object attach({void Function()? onSubmit}) => server.attach(
    readText: () => fieldText,
    onText: (text) {
      fieldText = text;
      texts.add(text);
    },
    onSubmit: onSubmit ?? () => submits++,
  );

  setUp(() async {
    fieldText = initialText;
    texts = [];
    keys = [];
    submits = 0;
    inFront = true;
    client = HttpClient();
    server = build();
    field = attach();
    await server.start(port: 0);
  });

  tearDown(() async {
    client.close(force: true);
    await server.close();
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

  Future<Map<String, dynamic>> state() async {
    final (status, body, headers) = await send(
      'GET',
      path: '${server.path}/state',
    );
    expect(status, HttpStatus.ok);
    expect(headers.contentType?.mimeType, 'application/json');
    expect(headers.value(HttpHeaders.cacheControlHeader), 'no-store');
    expect(headers.value('access-control-allow-origin'), isNull);
    return jsonDecode(body) as Map<String, dynamic>;
  }

  Future<(int, String)> postTo(
    String? session,
    int sequence,
    String text, {
    String base = '',
    String phone = 'phone',
    bool submit = false,
  }) async {
    final (status, body, _) = await send(
      'POST',
      body: jsonEncode({
        'session': session,
        'client': phone,
        'sequence': sequence,
        'base': base,
        'text': text,
        'submit': submit,
      }),
    );
    return (status, body);
  }

  /// Sends an edit of the text the field has now.
  Future<int> post(
    int sequence,
    String text, {
    String phone = 'phone',
    bool submit = false,
  }) async {
    final now = await state();
    return (await postTo(
      now['session'] as String?,
      sequence,
      text,
      base: now['text'] as String,
      phone: phone,
      submit: submit,
    )).$1;
  }

  /// What the page's script starts from.
  Future<Object?> pageState() async {
    final (_, page, _) = await send('GET');
    final literal = RegExp(
      r'^take\((.*), true\);$',
      multiLine: true,
    ).firstMatch(page)!.group(1)!;
    return jsonDecode(literal);
  }

  test('answers only at its secret path and to GET and POST', () async {
    expect(server.path, matches(RegExp(r'^/[0-9a-f]{32}$')));
    expect(PhoneInputServer.newToken(), isNot(PhoneInputServer.newToken()));
    expect(build(token: 'abc').path, '/abc');
    for (final path in ['/', '/favicon.ico', '${server.path}x', '/state']) {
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
    expect(
      (await send('POST', path: '${server.path}/state', body: '{}')).$1,
      HttpStatus.methodNotAllowed,
    );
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
    expect(page, isNot(contains('<i>&')));
    expect(page, contains('Hint &lt;'));
    expect(page, contains('aria-label="Clear &quot;all&quot;"'));
    // The phone may have no internet.
    expect(page, isNot(matches(RegExp(r'(src|href)="(?!data:)'))));
    expect(page, contains('>${const HtmlEscape().convert(title)}</h1>'));
    expect(await pageState(), await state());
    expect((await state())['text'], initialText);
  });

  test('passes on typed text, and an older request cannot undo it', () async {
    expect(await post(2, 'ab'), HttpStatus.ok);
    expect(await post(1, 'a', submit: true), HttpStatus.ok);
    expect(await post(3, 'ab'), HttpStatus.ok);
    expect(await post(4, 'a\r\nb'), HttpStatus.ok);

    expect(texts, ['ab', 'a b']);
    expect(submits, 0);
    expect((await state())['text'], 'a b');
  });

  test('submits after the phone has its answer', () async {
    final submitted = Completer<void>();
    attach(
      onSubmit: () {
        server.close();
        submitted.complete();
      },
    );

    expect(await post(1, 'done', submit: true), HttpStatus.ok);
    await submitted.future.timeout(const Duration(seconds: 5));
    expect(texts, ['done']);
  });

  test(
    'turns down a body that is too large or not the JSON it takes',
    () async {
      expect(
        await post(1, 'a' * (32 * 1024)),
        HttpStatus.requestEntityTooLarge,
      );
      for (final body in [
        'not json',
        '[]',
        '{"sequence":1,"text":"a"}',
        '{"session":"s","sequence":1,"text":"a"}',
        '{"session":"s","client":"c","sequence":1,"text":"a"}',
        '{"session":"s","client":"c","sequence":"1","base":"","text":"a"}',
        '{"session":"s","client":"c","sequence":1,"base":"","text":2}',
      ]) {
        expect(
          (await send('POST', body: body)).$1,
          HttpStatus.badRequest,
          reason: body,
        );
      }
      expect(texts, isEmpty);
    },
  );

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

  test('shows what is typed on the TV, on one line', () async {
    final before = await state();
    fieldText = 'typed on\nthe TV';

    expect(await state(), {
      'inFront': true,
      'session': before['session'],
      'text': 'typed on the TV',
    });
    expect(texts, isEmpty);
  });

  test('has nothing to type into while no field is attached', () async {
    final old = (await state())['session'] as String;
    server.detach(field);

    expect(await state(), {'inFront': true, 'session': null, 'text': ''});
    expect(await pageState(), await state());
    final (status, body) = await postTo(old, 1, 'late', submit: true);
    expect(status, HttpStatus.conflict);
    expect(jsonDecode(body), {...await state(), 'taken': null});
    expect(texts, isEmpty);
    expect(submits, 0);
  });

  test('takes nothing meant for an earlier field', () async {
    final old = (await state())['session'] as String;
    attach();
    fieldText = 'new field';

    final (status, body) = await postTo(old, 1, 'old field', submit: true);

    expect(status, HttpStatus.conflict);
    expect(jsonDecode(body), {...await state(), 'taken': null});
    expect((await state())['session'], isNot(old));
    // The earlier keyboard closing late leaves the new field alone.
    server.detach(field);
    expect((await state())['text'], 'new field');
    expect(texts, isEmpty);
    expect(submits, 0);
  });

  test('drops a request whose field went away while it arrived', () async {
    final body = jsonEncode({
      'session': (await state())['session'],
      'client': 'phone',
      'sequence': 1,
      'base': '',
      'text': 'late',
      'submit': true,
    });
    final phone = await Socket.connect('127.0.0.1', server.port!);
    addTearDown(phone.destroy);
    phone.write(
      'POST ${server.path} HTTP/1.1\r\nHost: tv\r\nConnection: close\r\n'
      'Content-Length: ${body.length}\r\n\r\n${body.substring(0, 20)}',
    );
    await phone.flush();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    server.detach(field);
    attach();
    phone.write(body.substring(20));

    final answer = await utf8
        .decodeStream(phone)
        .timeout(const Duration(seconds: 5));
    expect(answer, startsWith('HTTP/1.1 409'));
    expect(texts, isEmpty);
    expect(submits, 0);
  });

  Future<int> press(Object? key, int sequence, {String phone = 'phone'}) async {
    final (status, _, _) = await send(
      'POST',
      path: '${server.path}/key',
      body: jsonEncode({'client': phone, 'sequence': sequence, 'key': key}),
    );
    return status;
  }

  test('passes on every key, with or without a field open', () async {
    var sequence = 0;
    for (final key in PhoneKey.values) {
      expect(await press(key.name, ++sequence), HttpStatus.ok);
    }
    expect(keys, PhoneKey.values);

    server.detach(field);
    expect(await press('back', ++sequence), HttpStatus.ok);
    expect(keys.last, PhoneKey.back);
    expect(texts, isEmpty);
    expect(submits, 0);
  });

  test('orders keys on their own, for each phone', () async {
    expect(await post(50, 'typed', phone: 'a'), HttpStatus.ok);
    expect(await press('up', 2, phone: 'a'), HttpStatus.ok);
    expect(await press('down', 1, phone: 'a'), HttpStatus.ok);
    expect(await press('down', 2, phone: 'a'), HttpStatus.ok);
    expect(await press('left', 1, phone: 'b'), HttpStatus.ok);
    expect(await post(51, 'typed on', phone: 'a'), HttpStatus.ok);

    expect(keys, [PhoneKey.up, PhoneKey.left]);
    expect(texts, ['typed', 'typed on']);
  });

  test('turns down anything that is not a key', () async {
    for (final key in ['play', 'UP', '', 1, null]) {
      expect(await press(key, 1), HttpStatus.badRequest, reason: '$key');
    }
    expect(await press('a' * (32 * 1024), 1), HttpStatus.requestEntityTooLarge);
    expect(
      (await send('POST', path: '${server.path}/key', body: '[]')).$1,
      HttpStatus.badRequest,
    );
    expect(
      (await send('GET', path: '${server.path}/key')).$1,
      HttpStatus.methodNotAllowed,
    );
    expect(
      (await send('POST', path: '/key', body: '{}')).$1,
      HttpStatus.notFound,
    );
    expect(keys, isEmpty);
  });

  test('tells when a phone comes and goes', () async {
    await server.close();
    final changes = <bool>[];
    server = build(onPhoneChanged: () => changes.add(server.phoneConnected));
    await server.start(port: 0);
    expect((await send('GET', path: '/other')).$1, HttpStatus.notFound);
    expect(server.phoneConnected, isFalse);

    await state();
    await state();
    expect(changes, [true]);
    await Future<void>.delayed(const Duration(milliseconds: 4500));
    expect(changes, [true, false]);

    await state();
    await server.close();
    expect(changes, [true, false, true, false]);
  });

  test('orders the requests of each phone on its own', () async {
    expect(await post(1700000000000, 'one', phone: 'a'), HttpStatus.ok);
    expect(await post(1, 'two', phone: 'b'), HttpStatus.ok);
    expect(await post(1700000000001, 'three', phone: 'a'), HttpStatus.ok);
    expect(await post(1, 'late', phone: 'b'), HttpStatus.ok);

    expect(texts, ['one', 'two', 'three']);
  });

  test('turns down an edit of text that has changed since', () async {
    final session = (await state())['session'] as String;
    fieldText = 'abc';
    expect((await postTo(session, 1, 'abcd', base: 'abc')).$1, HttpStatus.ok);
    fieldText = 'abcdZ';

    final (status, body) = await postTo(
      session,
      2,
      'abcde',
      base: 'abcd',
      submit: true,
    );

    expect(status, HttpStatus.conflict);
    expect(jsonDecode(body), {...await state(), 'taken': 1});
    expect(fieldText, 'abcdZ');
    expect(submits, 0);
    // Another phone is held to the same.
    expect(
      (await postTo(session, 1, 'x', base: 'abc', phone: 'b')).$1,
      HttpStatus.conflict,
    );
    expect(
      (await postTo(session, 3, 'abcdZe', base: 'abcdZ', submit: true)).$1,
      HttpStatus.ok,
    );
    expect(texts, ['abcd', 'abcdZe']);
    expect(submits, 1);
  });

  test('takes a retry of an edit that did arrive, and one-line text', () async {
    final session = (await state())['session'] as String;
    fieldText = 'a\nb';
    expect((await postTo(session, 1, 'a bc', base: 'a b')).$1, HttpStatus.ok);
    expect(
      (await postTo(session, 2, 'a bc', base: 'a b', submit: true)).$1,
      HttpStatus.ok,
    );
    expect(texts, ['a bc']);
    expect(submits, 1);
  });

  /// A port that was free a moment ago.
  Future<int> freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  test('uses the port it is given, or one close by when it stays taken', () async {
    expect(PhoneInputServer.defaultPort, 28096);
    final port = await freePort();
    final first = build();
    final second = build();
    addTearDown(first.close);
    addTearDown(second.close);

    await first.start(port: port);
    await second.start(port: port);

    expect(first.port, port);
    expect(second.port, inInclusiveRange(port + 1, port + 20));
  });

  test('answers again after the system killed its socket', () async {
    final port = await freePort();
    await server.close();
    late ServerSocket socket;
    await IOOverrides.runZoned(
      () => server.start(port: port),
      serverSocketBind:
          (address, at, {backlog = 0, v6Only = false, shared = false}) async =>
              socket = await Zone.root.run(() => ServerSocket.bind(address, at)),
    );
    final before = await state();
    await socket.close();
    client.close(force: true);
    client = HttpClient();
    await expectLater(state(), throwsA(isA<SocketException>()));

    await server.start(port: port);

    expect(server.port, port);
    expect(await state(), before);
  });

  test('starting again leaves a page that answers alone', () async {
    final changes = <bool>[];
    await server.close();
    server = build(onPhoneChanged: () => changes.add(server.phoneConnected));
    await server.start(port: 0);
    final port = server.port;

    await server.start(port: 0);

    expect(server.port, port);
    expect(changes, isEmpty);
  });

  test('stops waiting for a port once closed', () async {
    final other = build();
    unawaited(other.start(port: server.port!));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await other.close().timeout(const Duration(seconds: 1));
    expect(other.port, isNull);
  });

  test('takes nothing while the app is not in front', () async {
    final session = (await state())['session'] as String;
    inFront = false;
    const away = {'inFront': false, 'session': null, 'text': ''};
    expect(await state(), away);
    expect(await pageState(), away);
    expect((await postTo(session, 1, 'x', submit: true)).$1, 409);
    expect(await press('up', 1), 409);
    expect(texts, isEmpty);
    expect(keys, isEmpty);
    expect(submits, 0);

    inFront = true;
    expect((await state())['session'], session);
    expect(await press('up', 2), 200);
    expect(keys, [PhoneKey.up]);
  });

  test('comes back at the same address under a connected phone', () async {
    final port = await freePort();
    final token = PhoneInputServer.newToken();
    await server.close();
    for (var i = 0; i < 5; i++) {
      server = build(token: token);
      await server.start(port: port);
      expect(server.port, port);
      // Keeps its connection open after the answer, as a phone's browser does.
      final phone = await Socket.connect('127.0.0.1', port);
      addTearDown(phone.destroy);
      final answered = Completer<void>();
      final dropped = Completer<void>();
      phone.listen(
        (_) => answered.isCompleted ? null : answered.complete(),
        onDone: dropped.complete,
      );
      phone.write('GET /$token/state HTTP/1.1\r\nHost: tv\r\n\r\n');
      await answered.future.timeout(const Duration(seconds: 5));
      expect(dropped.isCompleted, isFalse);
      // A new client, as this one would try its dropped connection again.
      client.close(force: true);
      client = HttpClient();
      expect((await state())['session'], isNull);

      await server.close();
      await dropped.future.timeout(const Duration(seconds: 5));
    }
  });

  test('restarts at once with the same port and field', () async {
    final port = await freePort();
    await server.close();
    await server.start(port: port);
    final before = await state();
    client.close(force: true);
    client = HttpClient();

    unawaited(server.close());
    await server.start(port: port);

    expect(server.port, port);
    expect(await state(), before);
  });

  test('leaves nothing listening when closed while starting', () async {
    final port = await freePort();
    final other = build();
    final starting = other.start(port: port);
    await other.close();
    await starting;

    expect(other.port, isNull);
    await expectLater(
      Socket.connect('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
  });

  test('cannot be reached once closed', () async {
    final port = server.port!;
    (await Socket.connect('127.0.0.1', port)).destroy();

    await server.close();

    expect(server.port, isNull);
    await expectLater(
      Socket.connect('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
  });
}
