import 'dart:convert';

class StoredCredentials {
  final String username;
  final String password;

  const StoredCredentials({
    required this.username,
    required this.password,
  });

  Map<String, dynamic> toJson() => {
    'username': username,
    'password': password,
  };

  String toEncodedJson() => jsonEncode(toJson());

  static StoredCredentials? fromEncodedJson(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final username = decoded['username'];
      final password = decoded['password'];
      if (username is! String || username.isEmpty || password is! String) {
        return null;
      }
      return StoredCredentials(username: username, password: password);
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is StoredCredentials &&
      other.username == username &&
      other.password == password;

  @override
  int get hashCode => Object.hash(username, password);
}

abstract class CredentialStore {
  static const tokenKeyPrefix = 'server_token_';
  static const credentialsKeyPrefix = 'server_credentials_';
  static const loginDraftKeyPrefix = 'server_login_draft_';

  static String credentialsKey(String serverId, String userId) =>
      '$credentialsKeyPrefix${serverId}_$userId';

  static String serverCredentialsPrefix(String serverId) =>
      '$credentialsKeyPrefix${serverId}_';

  static String loginDraftKey(String serverId) =>
      '$loginDraftKeyPrefix$serverId';

  bool get secureStorageUnavailable;
  bool consumeSecureStorageUnavailable();

  Future<void> saveToken(String serverId, String token);
  Future<String?> getToken(String serverId);
  Future<void> deleteToken(String serverId);

  Future<void> saveCredentials(
    String serverId,
    String userId,
    StoredCredentials credentials,
  );
  Future<StoredCredentials?> getCredentials(String serverId, String userId);
  Future<void> deleteCredentials(String serverId, String userId);
  Future<void> deleteServerCredentials(String serverId);

  Future<void> saveLoginDraft(String serverId, StoredCredentials credentials);
  Future<StoredCredentials?> getLoginDraft(String serverId);
  Future<void> deleteLoginDraft(String serverId);

  Future<void> clear();
}
