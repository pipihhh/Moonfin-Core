import 'package:shared_preferences/shared_preferences.dart';

import 'credential_store_base.dart';

class CredentialStoreImpl implements CredentialStore {
  @override
  bool get secureStorageUnavailable => false;

  @override
  bool consumeSecureStorageUnavailable() => false;

  String _key(String serverId) =>
      '${CredentialStore.tokenKeyPrefix}$serverId';

  @override
  Future<void> saveToken(String serverId, String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(serverId), token);
  }

  @override
  Future<String?> getToken(String serverId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_key(serverId));
  }

  @override
  Future<void> deleteToken(String serverId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(serverId));
  }

  @override
  Future<void> saveCredentials(
    String serverId,
    String userId,
    StoredCredentials credentials,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      CredentialStore.credentialsKey(serverId, userId),
      credentials.toEncodedJson(),
    );
  }

  @override
  Future<StoredCredentials?> getCredentials(
    String serverId,
    String userId,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    return StoredCredentials.fromEncodedJson(
      prefs.getString(CredentialStore.credentialsKey(serverId, userId)),
    );
  }

  @override
  Future<void> deleteCredentials(String serverId, String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(CredentialStore.credentialsKey(serverId, userId));
  }

  @override
  Future<void> deleteServerCredentials(String serverId) async {
    final prefs = await SharedPreferences.getInstance();
    final prefix = CredentialStore.serverCredentialsPrefix(serverId);
    final draftKey = CredentialStore.loginDraftKey(serverId);
    final keys = prefs
        .getKeys()
        .where((k) => k.startsWith(prefix) || k == draftKey)
        .toList();
    for (final k in keys) {
      await prefs.remove(k);
    }
  }

  @override
  Future<void> saveLoginDraft(
    String serverId,
    StoredCredentials credentials,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      CredentialStore.loginDraftKey(serverId),
      credentials.toEncodedJson(),
    );
  }

  @override
  Future<StoredCredentials?> getLoginDraft(String serverId) async {
    final prefs = await SharedPreferences.getInstance();
    return StoredCredentials.fromEncodedJson(
      prefs.getString(CredentialStore.loginDraftKey(serverId)),
    );
  }

  @override
  Future<void> deleteLoginDraft(String serverId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(CredentialStore.loginDraftKey(serverId));
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs.getKeys()
        .where(
          (k) =>
              k.startsWith(CredentialStore.tokenKeyPrefix) ||
              k.startsWith(CredentialStore.credentialsKeyPrefix) ||
              k.startsWith(CredentialStore.loginDraftKeyPrefix),
        )
        .toList();
    for (final k in keys) {
      await prefs.remove(k);
    }
  }
}

CredentialStore createCredentialStore() => CredentialStoreImpl();
