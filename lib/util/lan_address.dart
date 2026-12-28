import 'dart:io';

/// The addresses a phone on the same network can open [path] at, for the pages
/// the app serves itself.
Future<List<String>> lanUrls(int port, String path) async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return [
    for (final interface in interfaces)
      for (final address in interface.addresses)
        if (_isPrivate(address.rawAddress))
          'http://${address.address}:$port$path',
  ];
}

bool _isPrivate(List<int> ip) =>
    ip[0] == 10 ||
    (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) ||
    (ip[0] == 192 && ip[1] == 168);
