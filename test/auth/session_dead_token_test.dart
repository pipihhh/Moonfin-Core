import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/auth/models/server.dart';
import 'package:moonfin/auth/models/user.dart';
import 'package:moonfin/auth/repositories/server_repository.dart';
import 'package:moonfin/auth/repositories/session_repository.dart';
import 'package:moonfin/auth/repositories/user_repository.dart';
import 'package:moonfin/auth/store/authentication_preferences.dart';
import 'package:moonfin/auth/store/authentication_store.dart';
import 'package:moonfin/auth/store/credential_store.dart';
import 'package:moonfin/data/database/offline_database.dart';
import 'package:moonfin/data/offline/offline_catalog.dart';
import 'package:moonfin/data/repositories/offline_repository.dart';
import 'package:moonfin/data/services/download_notification_service.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/data/services/pending_rating_store.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/services/socket_handler.dart';
import 'package:moonfin/data/services/storage_path_service.dart';
import 'package:moonfin/playback/offline_stream_resolver.dart';
import 'package:moonfin/playback/server_transcode_capabilities.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:playback_core/playback_core.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

// A dead token at startup used to fan out into a parallel burst of 401s,
// which is enough to trip a fail2ban jail before the app noticed. This pins
// the recovery: one rejected probe, no logout with the dead token, and the
// stored credentials gone.

DioException _unauthorized() => DioException(
  requestOptions: RequestOptions(path: '/Users/Me'),
  response: Response(
    requestOptions: RequestOptions(path: '/Users/Me'),
    statusCode: 401,
  ),
);

class _RejectingUsersApi extends Fake implements UsersApi {
  int calls = 0;
  bool acceptFreshToken = false;
  String? expectedToken;
  String? Function()? readClientToken;

  @override
  Future<ServerUser> getCurrentUser() async {
    calls++;
    if (acceptFreshToken &&
        expectedToken != null &&
        readClientToken?.call() == expectedToken) {
      return const ServerUser(id: 'user-1', name: 'kis');
    }
    throw _unauthorized();
  }
}

class _RecordingAuthApi extends Fake implements AuthApi {
  int logoutCalls = 0;
  int authenticateCalls = 0;
  String? lastUsername;
  String? lastPassword;
  String? tokenObservedDuringAuth;
  String? Function()? readClientToken;
  Future<Map<String, dynamic>> Function(String username, String password)?
      onAuthenticate;

  @override
  Future<Map<String, dynamic>> authenticateByName(
    String username,
    String password,
  ) async {
    authenticateCalls++;
    lastUsername = username;
    lastPassword = password;
    tokenObservedDuringAuth = readClientToken?.call();
    if (onAuthenticate != null) {
      return onAuthenticate!(username, password);
    }
    throw UnimplementedError();
  }

  @override
  Future<void> logout() async {
    logoutCalls++;
  }
}

class _PingSystemApi extends Fake implements SystemApi {
  _PingSystemApi(this.answers);

  bool answers;
  bool hangs = false;
  int pings = 0;

  @override
  Future<bool> ping() async {
    pings++;
    if (hangs) return Completer<bool>().future;
    return answers;
  }
}

/// Held by the offline wrapper, never called here.
class _UnusedImageApi extends Fake implements ImageApi {}

class _TestClient extends Fake implements MediaServerClient {
  _TestClient({this.type = ServerType.jellyfin}) {
    usersApiFake.readClientToken = () => accessToken;
    authApiFake.readClientToken = () => accessToken;
  }

  final ServerType type;
  final usersApiFake = _RejectingUsersApi();
  final authApiFake = _RecordingAuthApi();
  final systemApiFake = _PingSystemApi(true);

  @override
  ServerType get serverType => type;

  @override
  String? accessToken;

  @override
  String? userId;

  @override
  UsersApi get usersApi => usersApiFake;

  @override
  AuthApi get authApi => authApiFake;

  @override
  SystemApi get systemApi => systemApiFake;

  @override
  ImageApi get imageApi => _UnusedImageApi();
}

class _TestClientFactory extends Fake implements MediaServerClientFactory {
  _TestClientFactory({ServerType type = ServerType.jellyfin})
    : client = _TestClient(type: type);

  final _TestClient client;
  int removedClients = 0;

  @override
  MediaServerClient getClient({
    required String serverId,
    required ServerType serverType,
    required String baseUrl,
  }) => client;

  @override
  MediaServerClient? getClientIfExists(String serverId) => client;

  @override
  void removeClient(String serverId) {
    removedClients++;
  }
}

class _TestAuthStore extends Fake implements AuthenticationStore {
  PrivateUser user;
  int removedUsers = 0;
  int putUsers = 0;

  _TestAuthStore(this.user);

  @override
  List<PrivateUser> getUsers(String serverId) => [user];

  @override
  PrivateUser? getUser(String serverId, String userId) =>
      user.id == userId ? user : null;

  @override
  Future<void> putUser(PrivateUser updated) async {
    putUsers++;
    user = updated;
  }

  @override
  Future<void> removeUser(String serverId, String userId) async {
    removedUsers++;
  }
}

class _TestAuthPrefs extends Fake implements AuthenticationPreferences {
  @override
  UserSelectBehavior get loginBehavior => UserSelectBehavior.lastUser;

  @override
  Future<void> setLastServerId(String id) async {}

  @override
  Future<void> setLastUserId(String id) async {}

  @override
  Future<void> clearAutoLogin() async {}
}

class _TestCredentialStore extends Fake implements CredentialStore {
  int deletedTokens = 0;
  final Map<String, String> tokens = {};
  final Map<String, StoredCredentials> credentials = {};
  final Map<String, StoredCredentials> drafts = {};

  @override
  Future<void> saveToken(String serverId, String token) async {
    tokens[serverId] = token;
  }

  @override
  Future<String?> getToken(String serverId) async =>
      tokens[serverId] ?? 'stored-token';

  @override
  Future<void> deleteToken(String serverId) async {
    deletedTokens++;
    tokens.remove(serverId);
  }

  @override
  Future<void> saveCredentials(
    String serverId,
    String userId,
    StoredCredentials value,
  ) async {
    credentials['${serverId}_$userId'] = value;
  }

  @override
  Future<StoredCredentials?> getCredentials(
    String serverId,
    String userId,
  ) async => credentials['${serverId}_$userId'];

  @override
  Future<void> deleteCredentials(String serverId, String userId) async {
    credentials.remove('${serverId}_$userId');
  }

  @override
  Future<void> deleteServerCredentials(String serverId) async {
    credentials.removeWhere((k, _) => k.startsWith('${serverId}_'));
    drafts.remove(serverId);
  }

  @override
  Future<void> saveLoginDraft(String serverId, StoredCredentials value) async {
    drafts[serverId] = value;
  }

  @override
  Future<StoredCredentials?> getLoginDraft(String serverId) async =>
      drafts[serverId];

  @override
  Future<void> deleteLoginDraft(String serverId) async {
    drafts.remove(serverId);
  }
}

class _TestSocketHandler extends Fake implements SocketHandler {
  @override
  Stream<ServerWebSocketMessage> get events => const Stream.empty();

  @override
  Stream<void> get connections => const Stream.empty();

  @override
  void connectTo(MediaServerClient client) {}

  @override
  void disconnect() {}
}

class _TestServerRepository extends Fake implements ServerRepository {
  final Server server;

  _TestServerRepository(this.server);

  @override
  Server? getServer(String id) => server;

  @override
  Future<Server> withCheckedType(Server server) async => server;
}

class _BlockingServerRepository extends _TestServerRepository {
  _BlockingServerRepository(super.server);

  final probe = Completer<Server>();
  final started = Completer<void>();

  @override
  Server? getServer(String id) => id == server.id ? server : null;

  @override
  Future<Server> withCheckedType(Server server) {
    started.complete();
    return probe.future;
  }
}

class _TestUserRepository extends Fake implements UserRepository {
  @override
  void setCurrentUser(User? user) {}
}

class _TestPluginSyncService extends Fake implements PluginSyncService {
  @override
  void resetState({
    bool notify = true,
    bool stopStream = true,
    bool keepIncompleteRecordings = false,
  }) {}

  @override
  bool isSyncInitializedForServer(
    MediaServerClient client, {
    String? serverId,
  }) => true;

  @override
  bool isPluginKnownMissingForServer(
    MediaServerClient client, {
    String? serverId,
  }) => true;
}

class _RecordingManager extends PlaybackManager {
  int stops = 0;

  @override
  Future<void> stop({bool userInitiated = true}) async => stops++;
}

class _UnusedDownloadNotifications extends Fake
    implements DownloadNotificationService {}

/// What a switch that succeeds reaches for through GetIt.
Future<void> _registerSwitchServices() async {
  final getIt = GetIt.instance;
  SharedPreferences.setMockInitialValues({});
  final store = PreferenceStore();
  await store.init();
  final db = OfflineDatabase(NativeDatabase.memory());
  final offline = OfflineRepository(db);
  final manager = PlaybackManager();
  addTearDown(() async {
    manager.dispose();
    await getIt.reset();
    await db.close();
  });
  // A TV has no auto-download service to stand up.
  PlatformDetection.setTvMode(true);
  addTearDown(() => PlatformDetection.setTvMode(false));
  getIt
    ..registerSingleton<OfflineRepository>(offline)
    ..registerSingleton<OfflineCatalog>(OfflineCatalog(offline))
    ..registerSingleton(StoragePathService())
    ..registerSingleton(PendingRatingStore(store))
    ..registerSingleton(UserPreferences(store))
    ..registerSingleton(ServerTranscodeCapabilities())
    ..registerSingleton(OfflineStreamResolver(offline))
    ..registerSingleton<PlaybackManager>(manager)
    ..registerSingleton<DownloadNotificationService>(
      _UnusedDownloadNotifications(),
    );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a rejected stored token costs one probe and no logout request',
    () async {
      final server = Server(
        id: 'server-1',
        name: 'Test',
        address: 'https://server.test',
        version: '10.11.0',
        serverType: ServerType.jellyfin,
        dateAdded: DateTime.utc(2026, 8, 21),
      );
      final user = PrivateUser(
        id: 'user-1',
        name: 'kis',
        serverId: 'server-1',
        accessToken: 'dead-token',
        lastUsed: DateTime.utc(2026, 8, 21),
      );
      final clientFactory = _TestClientFactory();
      final credentialStore = _TestCredentialStore();
      final authStore = _TestAuthStore(user);
      final repo = SessionRepository(
        authStore,
        _TestAuthPrefs(),
        credentialStore,
        clientFactory,
        _TestSocketHandler(),
        _TestServerRepository(server),
        _TestUserRepository(),
        _TestPluginSyncService(),
      );

      final ok = await repo.switchCurrentSession(
        serverId: 'server-1',
        userId: 'user-1',
        validateToken: true,
      );

      expect(ok, isFalse);
      expect(clientFactory.client.systemApiFake.pings, 1);
      expect(clientFactory.client.usersApiFake.calls, 1);
      expect(
        clientFactory.client.authApiFake.logoutCalls,
        0,
        reason: 'logout authenticates with the same dead token',
      );
      expect(credentialStore.deletedTokens, 1);
      expect(authStore.removedUsers, 1);
      expect(clientFactory.removedClients, 1);
    },
  );

  // A link that reports up but routes nowhere would hold startup for the
  // client's whole connect timeout on the token check.
  for (final hangs in [false, true]) {
    test('a server that does not answer the ping skips the token check'
        '${hangs ? ' (ping never returns)' : ''}', () async {
      final clientFactory = _TestClientFactory();
      clientFactory.client.systemApiFake
        ..answers = false
        ..hangs = hangs;
      final repo = SessionRepository(
        _TestAuthStore(
          PrivateUser(
            id: 'user-1',
            name: 'kis',
            serverId: 'server-1',
            accessToken: 'token',
            lastUsed: DateTime.utc(2026, 8, 21),
          ),
        ),
        _TestAuthPrefs(),
        _TestCredentialStore(),
        clientFactory,
        _TestSocketHandler(),
        _TestServerRepository(
          Server(
            id: 'server-1',
            name: 'Test',
            address: 'https://server.test',
            version: '10.11.0',
            serverType: ServerType.jellyfin,
            dateAdded: DateTime.utc(2026, 8, 21),
          ),
        ),
        _TestUserRepository(),
        _TestPluginSyncService(),
      );

      try {
        await repo.switchCurrentSession(
          serverId: 'server-1',
          userId: 'user-1',
          validateToken: true,
        );
      } catch (_) {
        // The rest of the switch needs services this test doesn't stand up.
      }

      expect(clientFactory.client.systemApiFake.pings, 1);
      expect(clientFactory.client.usersApiFake.calls, 0);
    });
  }

  test('account selection stays paused through overlapping switches', () async {
    final server = Server(
      id: 'server-1',
      name: 'Test',
      address: 'https://server.test',
      version: '10.11.0',
      serverType: ServerType.jellyfin,
      dateAdded: DateTime.utc(2026, 8, 21),
    );
    final serverRepo = _BlockingServerRepository(server);
    final repo = SessionRepository(
      _TestAuthStore(
        PrivateUser(
          id: 'user-1',
          name: 'viewer',
          serverId: server.id,
          accessToken: 'token',
          lastUsed: DateTime.utc(2026, 8, 21),
        ),
      ),
      _TestAuthPrefs(),
      _TestCredentialStore(),
      _TestClientFactory(),
      _TestSocketHandler(),
      serverRepo,
      _TestUserRepository(),
      _TestPluginSyncService(),
    );
    final originalGeneration = repo.accountSelectionGeneration;
    final firstSwitch = repo.switchCurrentSession(
      serverId: server.id,
      userId: 'user-1',
    );
    final failedProbe = expectLater(firstSwitch, throwsStateError);
    await serverRepo.started.future;

    expect(repo.accountSelectionGeneration, isNull);
    expect(
      await repo.switchCurrentSession(serverId: 'missing', userId: 'user-2'),
      isFalse,
    );
    final generationWhileProbeWasPending = repo.accountSelectionGeneration;
    serverRepo.probe.completeError(StateError('probe failed'));
    await failedProbe;

    expect(generationWhileProbeWasPending, isNull);
    expect(repo.accountSelectionGeneration, isNotNull);
    expect(repo.accountSelectionGeneration, isNot(originalGeneration));
  });

  // Music left playing in the background belongs to the user signing out, and
  // the sign-in screen has nothing to stop it.
  test('signing out stops music left playing', () async {
    final manager = _RecordingManager();
    GetIt.instance.registerSingleton<PlaybackManager>(manager);
    addTearDown(() async {
      manager.dispose();
      await GetIt.instance.reset();
    });
    final server = Server(
      id: 'server-1',
      name: 'Test',
      address: 'https://server.test',
      version: '10.11.0',
      serverType: ServerType.jellyfin,
      dateAdded: DateTime.utc(2026, 8, 21),
    );
    final user = PrivateUser(
      id: 'user-1',
      name: 'kis',
      serverId: 'server-1',
      accessToken: 'token',
      lastUsed: DateTime.utc(2026, 8, 21),
    );
    final repo = SessionRepository(
      _TestAuthStore(user),
      _TestAuthPrefs(),
      _TestCredentialStore(),
      _TestClientFactory(),
      _TestSocketHandler(),
      _TestServerRepository(server),
      _TestUserRepository(),
      _TestPluginSyncService(),
    );

    await repo.destroyCurrentSession();

    expect(manager.stops, 1);
  });

  test(
    'an expired Emby token re-authenticates silently with cached credentials',
    () async {
      final server = Server(
        id: 'emby-1',
        name: 'My Emby',
        address: 'https://emby.local',
        version: '4.8.10',
        serverType: ServerType.emby,
        dateAdded: DateTime.utc(2026, 8, 21),
      );
      final user = PrivateUser(
        id: 'user-1',
        name: 'alice',
        serverId: 'emby-1',
        accessToken: 'expired-token',
        lastUsed: DateTime.utc(2026, 8, 21),
      );
      final clientFactory = _TestClientFactory(type: ServerType.emby);
      clientFactory.client.usersApiFake
        ..acceptFreshToken = true
        ..expectedToken = 'fresh-token';
      clientFactory.client.authApiFake.onAuthenticate = (username, password) async {
        expect(username, 'alice');
        expect(password, 's3cr3t');
        return {
          'AccessToken': 'fresh-token',
          'User': {'Id': 'user-1', 'Name': 'alice'},
        };
      };
      final credentialStore = _TestCredentialStore();
      await credentialStore.saveCredentials(
        'emby-1',
        'user-1',
        const StoredCredentials(username: 'alice', password: 's3cr3t'),
      );
      // Unlike the other tests, this switch runs to the end.
      await _registerSwitchServices();
      final authStore = _TestAuthStore(user);
      final repo = SessionRepository(
        authStore,
        _TestAuthPrefs(),
        credentialStore,
        clientFactory,
        _TestSocketHandler(),
        _TestServerRepository(server),
        _TestUserRepository(),
        _TestPluginSyncService(),
      );

      final ok = await repo.switchCurrentSession(
        serverId: 'emby-1',
        userId: 'user-1',
        validateToken: true,
      );

      expect(ok, isTrue);
      expect(clientFactory.client.authApiFake.authenticateCalls, 1);
      expect(
        clientFactory.client.authApiFake.tokenObservedDuringAuth,
        isNull,
        reason: 'expired token must be cleared before AuthenticateByName',
      );
      expect(clientFactory.client.accessToken, 'fresh-token');
      expect(authStore.user.accessToken, 'fresh-token');
      expect(credentialStore.tokens['emby-1'], 'fresh-token');
      expect(credentialStore.deletedTokens, 0);
      expect(authStore.removedUsers, 0);
    },
  );

  test(
    'cached Emby credentials rejected with 401 are cleared and log out once',
    () async {
      final server = Server(
        id: 'emby-1',
        name: 'My Emby',
        address: 'https://emby.local',
        version: '4.8.10',
        serverType: ServerType.emby,
        dateAdded: DateTime.utc(2026, 8, 21),
      );
      final user = PrivateUser(
        id: 'user-1',
        name: 'alice',
        serverId: 'emby-1',
        accessToken: 'expired-token',
        lastUsed: DateTime.utc(2026, 8, 21),
      );
      final clientFactory = _TestClientFactory(type: ServerType.emby);
      clientFactory.client.authApiFake.onAuthenticate = (_, _) async {
        throw _unauthorized();
      };
      final credentialStore = _TestCredentialStore();
      await credentialStore.saveCredentials(
        'emby-1',
        'user-1',
        const StoredCredentials(username: 'alice', password: 'old-password'),
      );
      await credentialStore.saveLoginDraft(
        'emby-1',
        const StoredCredentials(username: 'alice', password: 'old-password'),
      );
      final authStore = _TestAuthStore(user);
      final repo = SessionRepository(
        authStore,
        _TestAuthPrefs(),
        credentialStore,
        clientFactory,
        _TestSocketHandler(),
        _TestServerRepository(server),
        _TestUserRepository(),
        _TestPluginSyncService(),
      );

      final ok = await repo.switchCurrentSession(
        serverId: 'emby-1',
        userId: 'user-1',
        validateToken: true,
      );

      expect(ok, isFalse);
      expect(clientFactory.client.authApiFake.authenticateCalls, 1);
      expect(
        await credentialStore.getCredentials('emby-1', 'user-1'),
        isNull,
        reason: 'rejected credentials must be cleared to avoid retry loops',
      );
      expect(await credentialStore.getLoginDraft('emby-1'), isNull);
      expect(authStore.removedUsers, 1);
    },
  );

  test(
    'transient error during silent Emby re-auth preserves cached credentials',
    () async {
      final server = Server(
        id: 'emby-1',
        name: 'My Emby',
        address: 'https://emby.local',
        version: '4.8.10',
        serverType: ServerType.emby,
        dateAdded: DateTime.utc(2026, 8, 21),
      );
      final user = PrivateUser(
        id: 'user-1',
        name: 'alice',
        serverId: 'emby-1',
        accessToken: 'expired-token',
        lastUsed: DateTime.utc(2026, 8, 21),
      );
      final clientFactory = _TestClientFactory(type: ServerType.emby);
      clientFactory.client.authApiFake.onAuthenticate = (_, _) async {
        throw DioException(
          requestOptions: RequestOptions(path: '/Users/AuthenticateByName'),
          type: DioExceptionType.connectionTimeout,
        );
      };
      final credentialStore = _TestCredentialStore();
      const creds = StoredCredentials(username: 'alice', password: 's3cr3t');
      await credentialStore.saveCredentials('emby-1', 'user-1', creds);
      final repo = SessionRepository(
        _TestAuthStore(user),
        _TestAuthPrefs(),
        credentialStore,
        clientFactory,
        _TestSocketHandler(),
        _TestServerRepository(server),
        _TestUserRepository(),
        _TestPluginSyncService(),
      );

      final ok = await repo.switchCurrentSession(
        serverId: 'emby-1',
        userId: 'user-1',
        validateToken: true,
      );

      expect(ok, isFalse);
      expect(await credentialStore.getCredentials('emby-1', 'user-1'), creds);
      expect(await credentialStore.getLoginDraft('emby-1'), creds);
    },
  );
}
