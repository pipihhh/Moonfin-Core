import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/remote_search_session.dart';

void main() {
  test('keeps the newest phrase while opening, then replaces and clears', () {
    final session = RemoteSearchSession('phone');
    final values = <String>[];
    session.receive({'String': 'al'});
    session.receive({'String': 'alien'});
    session.attach(values.add);
    session.receive({'String': 'ali'});
    session.receive({'String': ''});
    session.receive({});
    expect(values, ['alien', 'ali', '']);
    expect(session.opening, isFalse);
  });

  test('ignores another editor, malformed and out-of-order revisions', () {
    final session = RemoteSearchSession('phone');
    final values = <String>[];
    session.attach(values.add);
    void edit(String id, String revision, String text) => session.receive({
      'String': text,
      'MoonfinInputId': id,
      'MoonfinRevision': revision,
    });
    edit('phone', '2', 'élève 日本語');
    edit('phone', '1', 'old');
    edit('other', '3', 'wrong phone');
    edit('phone', 'oops', 'invalid');
    edit('phone', '2', 'duplicate');
    expect(values, ['', 'élève 日本語']);
    session.close();
    edit('phone', '4', 'closed');
    session.attach(values.add);
    expect(values, ['', 'élève 日本語']);
  });
}
