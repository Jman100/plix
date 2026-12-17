import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/watch_together_models.dart';
import 'plex_auth_service.dart';
import 'plix_device_helper.dart';
import 'update_service.dart';

class WatchTogetherService {
  WatchTogetherService._();
  static final WatchTogetherService instance = WatchTogetherService._();

  static const String _roomsEndpoint = 'https://together.plex.tv/rooms';
  static const String _hidePrefKey = 'hide_watch_together';
  static const String _syncCorrectionPrefKey = 'wt_sync_correction';
  static const String _speedToSyncPrefKey = 'wt_speed_to_sync';

  final ValueNotifier<int> unacknowledgedInviteCount = ValueNotifier<int>(0);
  final ValueNotifier<List<WatchTogetherRoom>> activeRoomsNotifier = ValueNotifier<List<WatchTogetherRoom>>([]);
  final ValueNotifier<bool> hideWatchTogetherNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> syncCorrectionNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<bool> speedToSyncNotifier = ValueNotifier<bool>(true);

  Timer? _pollTimer;
  String? _pollClientId;
  void Function(WatchTogetherRoom room)? _onNewInvite;
  final Set<String> _knownRoomIds = {};
  final Set<String> _unackedRoomIds = {};
  int? _cachedUserId;
  bool _hasCompletedInitialPoll = false;

  Future<void> loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      hideWatchTogetherNotifier.value = prefs.getBool(_hidePrefKey) ?? false;
      syncCorrectionNotifier.value = prefs.getBool(_syncCorrectionPrefKey) ?? true;
      speedToSyncNotifier.value = prefs.getBool(_speedToSyncPrefKey) ?? true;
    } catch (_) {}
  }

  Future<void> setHideWatchTogether(bool hide) async {
    hideWatchTogetherNotifier.value = hide;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_hidePrefKey, hide);
    } catch (_) {}
  }

  Future<void> setSyncCorrection(bool enabled) async {
    syncCorrectionNotifier.value = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_syncCorrectionPrefKey, enabled);
    } catch (_) {}
  }

  Future<void> setSpeedToSync(bool enabled) async {
    speedToSyncNotifier.value = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_speedToSyncPrefKey, enabled);
    } catch (_) {}
  }

  void startInvitePolling({
    required String clientId,
    void Function(WatchTogetherRoom room)? onNewInvite,
  }) {
    _pollClientId = clientId;
    if (onNewInvite != null) _onNewInvite = onNewInvite;
    if (_pollTimer != null) return;
    _pollInvites();
    _pollTimer = Timer.periodic(const Duration(seconds: 12), (_) => _pollInvites());
  }

  void stopInvitePolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void acknowledgeInvites() {
    _unackedRoomIds.clear();
    unacknowledgedInviteCount.value = 0;
  }

  void removeRoomLocally(String roomId) {
    _unackedRoomIds.remove(roomId);
    _knownRoomIds.remove(roomId);
    unacknowledgedInviteCount.value = _unackedRoomIds.length;
    activeRoomsNotifier.value = activeRoomsNotifier.value.where((r) => r.id != roomId).toList();
  }

  Future<void> refreshInvitesNow() => _pollInvites();

  Future<void> _pollInvites() async {
    final clientId = _pollClientId;
    if (clientId == null || clientId.isEmpty) return;
    final token = await PlexAuthService().getSavedToken();
    if (token == null || token.isEmpty) return;

    if (_cachedUserId == null) {
      try {
        final uResp = await http
            .get(
              Uri.parse('https://plex.tv/api/v2/user?X-Plex-Token=${Uri.encodeComponent(token)}'),
              headers: {'Accept': 'application/json'},
            )
            .timeout(const Duration(seconds: 6));
        if (uResp.statusCode == 200) {
          final data = jsonDecode(uResp.body) as Map<String, dynamic>;
          _cachedUserId = (data['id'] as num?)?.toInt();
        }
      } catch (_) {}
    }

    final rooms = await getRooms(plexToken: token, clientId: clientId);
    final activeIds = rooms.map((r) => r.id).toSet();

    // Remove stale/empty rooms that vanished
    _unackedRoomIds.removeWhere((id) => !activeIds.contains(id));
    _knownRoomIds.removeWhere((id) => !activeIds.contains(id));

    for (final r in rooms) {
      if (!_knownRoomIds.contains(r.id)) {
        _knownRoomIds.add(r.id);
        final isIncomingInvite = _cachedUserId == null || r.createdBy != _cachedUserId;
        if (isIncomingInvite) {
          _unackedRoomIds.add(r.id);
          if (_hasCompletedInitialPoll) {
            _onNewInvite?.call(r);
          }
        }
      }
    }
    _hasCompletedInitialPoll = true;
    unacknowledgedInviteCount.value = _unackedRoomIds.length;
    activeRoomsNotifier.value = rooms;
  }

  Map<String, String> _headers(String plexToken, String clientId) => {
        'X-Plex-Token': plexToken,
        'X-Plex-Client-Identifier': clientId,
        'X-Plex-Product': PlixDeviceHelper.clientName,
        'X-Plex-Device': PlixDeviceHelper.clientDevice,
        'X-Plex-Device-Name': PlixDeviceHelper.deviceName,
        'X-Plex-Platform': PlixDeviceHelper.clientPlatform,
        'X-Plex-Version': UpdateService.currentVersion,
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      };

  Future<List<WatchTogetherRoom>> getRooms({
    required String plexToken,
    required String clientId,
  }) async {
    try {
      final resp = await http
          .get(Uri.parse(_roomsEndpoint), headers: _headers(plexToken, clientId))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return [];
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final rawRooms = data['rooms'] as List<dynamic>? ?? [];
      return rawRooms
          .whereType<Map<String, dynamic>>()
          .map(WatchTogetherRoom.fromJson)
          .where((r) => r.id.isNotEmpty && r.users.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<WatchTogetherRoom?> createRoom({
    required String plexToken,
    required String clientId,
    required String sourceUri,
    required String title,
    List<int>? userIds,
  }) async {
    try {
      final resp = await http
          .post(
            Uri.parse(_roomsEndpoint),
            headers: _headers(plexToken, clientId),
            body: jsonEncode({
              'sourceUri': sourceUri,
              'title': title,
              'users': userIds,
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200 && resp.statusCode != 201) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return WatchTogetherRoom.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  Future<bool> inviteUsers({
    required String plexToken,
    required String clientId,
    required String roomId,
    required List<int> userIds,
  }) async {
    try {
      final resp = await http
          .post(
            Uri.parse('$_roomsEndpoint/$roomId/invite'),
            headers: _headers(plexToken, clientId),
            body: jsonEncode({'users': userIds}),
          )
          .timeout(const Duration(seconds: 10));
      return resp.statusCode == 200 || resp.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteRoom({
    required String plexToken,
    required String clientId,
    required String roomId,
  }) async {
    try {
      final resp = await http
          .delete(Uri.parse('$_roomsEndpoint/$roomId'), headers: _headers(plexToken, clientId))
          .timeout(const Duration(seconds: 8));
      return resp.statusCode == 200 || resp.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  Future<List<PlexFriend>> getFriends({
    required String plexToken,
    required String clientId,
  }) async {
    try {
      const query = '''
query GetAllFriends {
  allFriendsV2 {
    user {
      idRaw
      username
      displayName
      avatar
    }
  }
}''';
      final resp = await http
          .post(
            Uri.parse('https://community.plex.tv/api'),
            headers: {
              'X-Plex-Token': plexToken,
              'X-Plex-Client-Identifier': clientId,
              'X-Plex-Product': 'Plix',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Cache-Control': 'no-cache',
            },
            body: jsonEncode({'query': query}),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return [];
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final data = decoded['data'] as Map<String, dynamic>?;
      final rawFriends = data?['allFriendsV2'] as List<dynamic>? ?? const [];
      final friends = <PlexFriend>[];
      for (final entry in rawFriends.whereType<Map<String, dynamic>>()) {
        final u = entry['user'] as Map<String, dynamic>?;
        if (u == null) continue;
        final id = (u['idRaw'] as num?)?.toInt() ?? 0;
        if (id <= 0) continue;
        final username = u['username']?.toString() ?? '';
        final displayName = u['displayName']?.toString() ?? '';
        final title = displayName.isNotEmpty ? displayName : username;
        friends.add(PlexFriend(
          id: id,
          title: title,
          username: username,
          thumb: u['avatar']?.toString() ?? '',
        ));
      }
      friends.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      return friends;
    } catch (_) {
      return [];
    }
  }
}

/// Syncplay 1.6.4 WebSocket client compatible with official Plex Watch Together rooms.
class PlexSyncplayClient {
  final WatchTogetherRoom room;
  final int userId;
  final String deviceIdentifier;
  final String deviceName;

  WebSocket? _socket;
  StreamSubscription? _sub;
  final Stopwatch _clock = Stopwatch()..start();

  double _averageRtt = 0.0;
  double _clientRtt = 0.0;
  double _lastForwardDelay = 0.0;
  Map<String, dynamic>? _lastPing;

  int _ignoringClient = 0;
  int _ignoringServer = 0;
  bool _sentFile = false;
  bool _hasReceivedInitialState = false;
  bool? _lastIsReady;

  bool isPaused = true;
  double positionSeconds = 0.0;
  bool hasInitialBuffer = false;
  bool hasPendingPlayPause = false;
  bool hasPendingSeek = false;

  final _playbackController = StreamController<SyncplayPlaybackEvent>.broadcast();
  final _usersController = StreamController<Map<String, WatchTogetherUser>>.broadcast();
  final Map<String, WatchTogetherUser> _usersByDevice = {};

  Stream<SyncplayPlaybackEvent> get onPlaybackEvent => _playbackController.stream;
  Stream<Map<String, WatchTogetherUser>> get onUsersUpdated => _usersController.stream;

  PlexSyncplayClient({
    required this.room,
    required this.userId,
    required this.deviceIdentifier,
    required this.deviceName,
  });

  String get _usernameJson => jsonEncode({
        'deviceIdentifier': deviceIdentifier,
        'deviceName': deviceName,
        'userID': userId.toString(),
      });

  Future<void> connect() async {
    final wsUrl = 'wss://${room.syncplayHost}:${room.syncplayPort}/ws';
    _socket = await WebSocket.connect(wsUrl).timeout(const Duration(seconds: 10));
    _sub = _socket!.listen(
      _handleRawMessage,
      onDone: () => dispose(),
      onError: (_) => dispose(),
    );
    _send({
      'Hello': {
        'room': {'name': room.id},
        'username': _usernameJson,
        'version': '1.6.4',
      }
    });
  }

  void notifyUserPlayPause(bool paused, double posSeconds) {
    isPaused = paused;
    positionSeconds = posSeconds;
    hasPendingPlayPause = true;
    _ignoringClient++;
  }

  void notifyUserSeek(double posSeconds) {
    positionSeconds = posSeconds;
    hasPendingSeek = true;
    _ignoringClient++;
  }

  void _send(Map<String, dynamic> payload) {
    try {
      _socket?.add(jsonEncode(payload));
    } catch (_) {}
  }

  void _handleRawMessage(dynamic raw) {
    if (raw is! String) return;
    try {
      final msg = jsonDecode(raw) as Map<String, dynamic>;
      if (msg.containsKey('Hello')) {
        _send({'List': {}});
      } else if (msg.containsKey('List')) {
        final roomMap = (msg['List'] as Map<String, dynamic>?)?[room.id] as Map<String, dynamic>?;
        if (roomMap != null) {
          double maxOtherPos = 0.0;
          roomMap.forEach((userStr, info) {
            final u = _parseUserStr(userStr);
            if (u != null && info is Map<String, dynamic>) {
              final key = u.deviceIdentifier ?? u.id.toString();
              final pos = (info['position'] as num?)?.toDouble() ?? 0.0;
              if (u.deviceIdentifier != deviceIdentifier && pos > maxOtherPos) {
                maxOtherPos = pos;
              }
              _usersByDevice[key] = u.copyWith(
                isPresent: true,
                isReady: info['isReady'] == true,
                positionSeconds: pos,
              );
            }
          });
          if (!_hasReceivedInitialState && maxOtherPos > 2.0) {
            positionSeconds = maxOtherPos;
            _playbackController.add(SyncplayPlaybackEvent(
              isPaused: isPaused,
              positionSeconds: maxOtherPos,
              shouldSeek: true,
              isInitialSync: true,
            ));
          }
          _usersController.add(Map.of(_usersByDevice));
        }
      } else if (msg.containsKey('Set')) {
        final setMap = msg['Set'] as Map<String, dynamic>?;
        if (setMap != null && setMap['ready'] is Map<String, dynamic>) {
          final r = setMap['ready'] as Map<String, dynamic>;
          final u = _parseUserStr(r['username']?.toString() ?? '');
          if (u != null) {
            final key = u.deviceIdentifier ?? u.id.toString();
            _usersByDevice[key] = (_usersByDevice[key] ?? u).copyWith(
              isPresent: true,
              isReady: r['isReady'] == true,
            );
            _usersController.add(Map.of(_usersByDevice));
          }
        }
      } else if (msg.containsKey('State')) {
        _handleState(msg['State'] as Map<String, dynamic>);
      }
    } catch (_) {}
  }

  void _handleState(Map<String, dynamic> state) {
    final ping = state['ping'] as Map<String, dynamic>?;
    if (ping != null) _updatePing(ping);

    final iot = state['ignoringOnTheFly'] as Map<String, dynamic>?;
    final serverIot = (iot?['server'] as num?)?.toInt() ?? 0;
    final clientIot = (iot?['client'] as num?)?.toInt() ?? 0;
    _ignoringServer = serverIot > 0 ? serverIot : 0;
    if (clientIot > 0 && clientIot == _ignoringClient) {
      _ignoringClient = 0;
    }

    final playstate = state['playstate'] as Map<String, dynamic>?;
    if (playstate != null) {
      final setByRaw = playstate['setBy']?.toString();
      final setByUser = setByRaw != null ? _parseUserStr(setByRaw) : null;
      final paused = playstate['paused'] == true;
      final pos = (playstate['position'] as num?)?.toDouble() ?? 0.0;
      final doSeek = playstate['doSeek'] == true;
      final adjustedPos = pos + (paused ? 0.0 : _lastForwardDelay);

      if (!_hasReceivedInitialState) {
        _hasReceivedInitialState = true;
        isPaused = paused;
        if (adjustedPos > 2.0) {
          positionSeconds = adjustedPos;
        }
        _playbackController.add(SyncplayPlaybackEvent(
          isPaused: paused,
          positionSeconds: adjustedPos,
          shouldSeek: adjustedPos > 2.0 || doSeek,
          isInitialSync: true,
        ));
      } else if (setByUser?.deviceIdentifier != deviceIdentifier && _ignoringClient == 0) {
        isPaused = paused;
        positionSeconds = adjustedPos;
        String? who;
        if (setByUser != null) {
          for (final ru in room.users) {
            if (ru.id == setByUser.id && ru.title.isNotEmpty) {
              who = ru.title;
              break;
            }
          }
          who ??= (setByUser.deviceName?.isNotEmpty == true ? setByUser.deviceName : null);
        }
        _playbackController.add(SyncplayPlaybackEvent(
          isPaused: paused,
          positionSeconds: adjustedPos,
          shouldSeek: doSeek,
          setByDeviceIdentifier: setByUser?.deviceIdentifier,
          setByUsername: who,
        ));
      }
    }

    final echoServer = _ignoringServer > 0;
    final replyPlaystate = echoServer && playstate != null
        ? {
            'doSeek': false,
            'paused': playstate['paused'] == true,
            'position': playstate['position'] ?? positionSeconds,
            'setBy': null,
          }
        : {
            'doSeek': hasPendingSeek,
            'paused': isPaused,
            'position': positionSeconds,
            'setBy': null,
          };

    hasPendingPlayPause = false;
    hasPendingSeek = false;

    final replyIot = <String, dynamic>{};
    if (_ignoringClient > 0) replyIot['client'] = _ignoringClient;
    if (_ignoringServer > 0) replyIot['server'] = _ignoringServer;

    _send({
      'State': {
        'ping': {
          'clientLatencyCalculation': _clock.elapsedMicroseconds / 1000000.0,
          'clientRtt': _clientRtt,
          'serverRtt': (_lastPing?['serverRtt'] as num?)?.toDouble() ?? 0.0,
          'latencyCalculation': (_lastPing?['latencyCalculation'] as num?)?.toDouble() ?? 0.0,
        },
        'playstate': replyPlaystate,
        if (replyIot.isNotEmpty) 'ignoringOnTheFly': replyIot,
      }
    });

    if (!_sentFile) {
      _sentFile = true;
      _send({
        'Set': {
          'file': {
            'name': jsonEncode({
              'ads': {'isPlaying': false},
              'uri': room.sourceUri,
            }),
          }
        }
      });
    }

    if (_lastIsReady != hasInitialBuffer) {
      _lastIsReady = hasInitialBuffer;
      _send({
        'Set': {
          'ready': {'isReady': hasInitialBuffer}
        }
      });
    }
  }

  void _updatePing(Map<String, dynamic> ping) {
    _lastPing = ping;
    final clientCalc = (ping['clientLatencyCalculation'] as num?)?.toDouble();
    final serverRtt = (ping['serverRtt'] as num?)?.toDouble();
    if (clientCalc == null || serverRtt == null) return;
    _clientRtt = (_clock.elapsedMicroseconds / 1000000.0) - clientCalc;
    if (_clientRtt < 0 || serverRtt < 0) return;
    if (_averageRtt == 0.0) _averageRtt = serverRtt;
    _averageRtt = 0.85 * _averageRtt + 0.15 * _clientRtt;
    _lastForwardDelay = _averageRtt / 2.0;
    if (serverRtt < _clientRtt) {
      _lastForwardDelay += (_clientRtt - serverRtt);
    }
  }

  WatchTogetherUser? _parseUserStr(String raw) {
    if (raw.isEmpty) return null;
    try {
      final clean = raw.replaceAll(RegExp(r'_+$'), '');
      final m = jsonDecode(clean) as Map<String, dynamic>;
      return WatchTogetherUser(
        id: int.tryParse(m['userID']?.toString() ?? '') ?? 0,
        deviceIdentifier: m['deviceIdentifier']?.toString(),
        deviceName: m['deviceName']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }

  void dispose() {
    _sub?.cancel();
    _socket?.close();
    _playbackController.close();
    _usersController.close();
  }
}
