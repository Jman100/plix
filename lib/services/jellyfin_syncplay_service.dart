import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../models/plex_server.dart';
import '../models/watch_together_models.dart';
import 'jellyfin_auth_service.dart';
import 'plix_device_helper.dart';
import 'update_service.dart';

class JellyfinSyncPlayGroup {
  final String groupId;
  final String groupName;
  final String state;
  final List<String> participants;
  final PlexServer server;

  const JellyfinSyncPlayGroup({
    required this.groupId,
    required this.groupName,
    required this.state,
    required this.participants,
    required this.server,
  });

  factory JellyfinSyncPlayGroup.fromJson(Map<String, dynamic> json, PlexServer server) {
    final rawParticipants = json['Participants'] as List<dynamic>? ?? const [];
    return JellyfinSyncPlayGroup(
      groupId: json['GroupId']?.toString() ?? '',
      groupName: json['GroupName']?.toString() ?? 'SyncPlay Group',
      state: json['State']?.toString() ?? 'Idle',
      participants: rawParticipants.map((e) => e.toString()).where((s) => s.isNotEmpty).toList(),
      server: server,
    );
  }
}

class JellyfinSyncPlayQueueInfo {
  final String? itemId;
  final String? playlistItemId;
  final int startPositionMs;
  final bool isPaused;

  const JellyfinSyncPlayQueueInfo({
    this.itemId,
    this.playlistItemId,
    this.startPositionMs = 0,
    this.isPaused = true,
  });
}

class JellyfinSyncPlayService {
  JellyfinSyncPlayService._();
  static final JellyfinSyncPlayService instance = JellyfinSyncPlayService._();

  Map<String, String> _headers(PlexServer server, String clientId) {
    final base = server.activeConnectionUri ??
        (server.connections.isNotEmpty ? server.connections.first.uri : '');
    return {
      'Authorization': JellyfinAuthService.buildAuthHeader(
        clientId: clientId,
        clientName: PlixDeviceHelper.clientName,
        version: UpdateService.currentVersion,
        token: server.accessToken,
        deviceName: PlixDeviceHelper.deviceName,
      ),
      'X-Emby-Token': server.accessToken,
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (base.isNotEmpty) 'Origin': base,
    };
  }

  String _baseUrl(PlexServer server) {
    final raw = server.activeConnectionUri ??
        (server.connections.isNotEmpty ? server.connections.first.uri : '');
    return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  }

  Future<List<JellyfinSyncPlayGroup>> listGroups({
    required PlexServer server,
    required String clientId,
  }) async {
    try {
      final resp = await http
          .get(
            Uri.parse('${_baseUrl(server)}/SyncPlay/List'),
            headers: _headers(server, clientId),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return [];
      final raw = jsonDecode(resp.body) as List<dynamic>;
      return raw
          .whereType<Map<String, dynamic>>()
          .map((g) => JellyfinSyncPlayGroup.fromJson(g, server))
          .where((g) => g.groupId.isNotEmpty && g.participants.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<JellyfinSyncPlayGroup?> createGroup({
    required PlexServer server,
    required String clientId,
    required String groupName,
  }) async {
    try {
      final resp = await http
          .post(
            Uri.parse('${_baseUrl(server)}/SyncPlay/New'),
            headers: _headers(server, clientId),
            body: jsonEncode({'GroupName': groupName}),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200 && resp.statusCode != 204) return null;
      if (resp.body.isEmpty) {
        final groups = await listGroups(server: server, clientId: clientId);
        return groups.isNotEmpty ? groups.last : null;
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      return JellyfinSyncPlayGroup.fromJson(data, server);
    } catch (_) {
      return null;
    }
  }

  Future<bool> setNewQueue({
    required PlexServer server,
    required String clientId,
    required String itemId,
    int startPositionMs = 0,
  }) async {
    try {
      final resp = await http
          .post(
            Uri.parse('${_baseUrl(server)}/SyncPlay/SetNewQueue'),
            headers: _headers(server, clientId),
            body: jsonEncode({
              'PlayingQueue': [itemId],
              'PlayingItemPosition': 0,
              'StartPositionTicks': startPositionMs * 10000,
            }),
          )
          .timeout(const Duration(seconds: 8));
      return resp.statusCode == 200 || resp.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  Future<bool> joinGroup({
    required PlexServer server,
    required String clientId,
    required String groupId,
  }) async {
    try {
      final resp = await http
          .post(
            Uri.parse('${_baseUrl(server)}/SyncPlay/Join'),
            headers: _headers(server, clientId),
            body: jsonEncode({'GroupId': groupId}),
          )
          .timeout(const Duration(seconds: 8));
      return resp.statusCode == 200 || resp.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  Future<void> leaveGroup({
    required PlexServer server,
    required String clientId,
  }) async {
    try {
      await http
          .post(
            Uri.parse('${_baseUrl(server)}/SyncPlay/Leave'),
            headers: _headers(server, clientId),
            body: jsonEncode({}),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  Future<void> pause({
    required PlexServer server,
    required String clientId,
  }) async {
    try {
      await http
          .post(
            Uri.parse('${_baseUrl(server)}/SyncPlay/Pause'),
            headers: _headers(server, clientId),
            body: jsonEncode({}),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  Future<void> unpause({
    required PlexServer server,
    required String clientId,
  }) async {
    try {
      await http
          .post(
            Uri.parse('${_baseUrl(server)}/SyncPlay/Unpause'),
            headers: _headers(server, clientId),
            body: jsonEncode({}),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  Future<void> seek({
    required PlexServer server,
    required String clientId,
    required int positionMs,
  }) async {
    try {
      await http
          .post(
            Uri.parse('${_baseUrl(server)}/SyncPlay/Seek'),
            headers: _headers(server, clientId),
            body: jsonEncode({'PositionTicks': positionMs * 10000}),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  Future<void> ready({
    required PlexServer server,
    required String clientId,
    required int positionMs,
    required bool isPlaying,
    required String playlistItemId,
  }) async {
    try {
      await http
          .post(
            Uri.parse('${_baseUrl(server)}/SyncPlay/Ready'),
            headers: _headers(server, clientId),
            body: jsonEncode({
              'When': DateTime.now().toUtc().toIso8601String(),
              'PositionTicks': positionMs * 10000,
              'IsPlaying': isPlaying,
              'PlaylistItemId': playlistItemId,
            }),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  Future<void> ping({
    required PlexServer server,
    required String clientId,
    int pingMs = 20,
  }) async {
    try {
      await http
          .post(
            Uri.parse('${_baseUrl(server)}/SyncPlay/Ping'),
            headers: _headers(server, clientId),
            body: jsonEncode({'Ping': pingMs}),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }
}

class JellyfinSyncPlaySession {
  final PlexServer server;
  final String clientId;
  final String groupId;

  WebSocket? _socket;
  StreamSubscription? _sub;
  Timer? _pingTimer;
  Timer? _keepAliveTimer;
  bool _disposed = false;

  String? currentPlaylistItemId;
  final List<String> _participants = [];
  int get participantCount => _participants.length;
  bool _hasJoinedGroup = false;
  bool _lastKnownPaused = true;

  final _playbackController = StreamController<SyncplayPlaybackEvent>.broadcast();
  final _usersController = StreamController<List<String>>.broadcast();
  final _toastController = StreamController<String>.broadcast();
  final _queueController = StreamController<JellyfinSyncPlayQueueInfo>.broadcast();

  Stream<SyncplayPlaybackEvent> get onPlaybackEvent => _playbackController.stream;
  Stream<List<String>> get onUsersUpdated => _usersController.stream;
  Stream<String> get onToast => _toastController.stream;
  Stream<JellyfinSyncPlayQueueInfo> get onQueueUpdated => _queueController.stream;

  JellyfinSyncPlaySession({
    required this.server,
    required this.clientId,
    required this.groupId,
  });

  Future<void> connect() async {
    final base = server.activeConnectionUri ??
        (server.connections.isNotEmpty ? server.connections.first.uri : '');
    final uri = Uri.parse(base);
    final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = uri.replace(
      scheme: wsScheme,
      path: '${uri.path.endsWith('/') ? uri.path.substring(0, uri.path.length - 1) : uri.path}/socket',
      queryParameters: {
        'api_key': server.accessToken,
        'deviceId': clientId,
      },
    );
    _socket = await WebSocket.connect(
      wsUri.toString(),
      headers: {
        'Authorization': JellyfinAuthService.buildAuthHeader(
          clientId: clientId,
          clientName: PlixDeviceHelper.clientName,
          version: UpdateService.currentVersion,
          token: server.accessToken,
          deviceName: PlixDeviceHelper.deviceName,
        ),
        'X-Emby-Token': server.accessToken,
      },
    ).timeout(const Duration(seconds: 10));
    _sub = _socket!.listen(
      _handleMessage,
      onDone: () => dispose(),
      onError: (_) => dispose(),
    );
    _pingTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!_disposed) {
        JellyfinSyncPlayService.instance.ping(server: server, clientId: clientId);
      }
    });
    _keepAliveTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      try {
        _socket?.add(jsonEncode({'MessageType': 'KeepAlive'}));
      } catch (_) {}
    });
  }

  void _handleMessage(dynamic raw) {
    if (raw is! String || _disposed) return;
    try {
      final msg = jsonDecode(raw) as Map<String, dynamic>;
      final type = msg['MessageType']?.toString() ?? '';
      final data = msg['Data'];
      if (type == 'ForceKeepAlive') {
        _socket?.add(jsonEncode({'MessageType': 'KeepAlive'}));
      } else if (type == 'SyncPlayCommand' && data is Map<String, dynamic>) {
        final cmd = data['Command']?.toString() ?? '';
        final ticks = (data['PositionTicks'] as num?)?.toInt() ?? 0;
        final posSec = ticks / 10000000.0;
        final pid = data['PlaylistItemId']?.toString();
        if (pid != null && pid.isNotEmpty) currentPlaylistItemId = pid;
        if (cmd == 'Pause') {
          _lastKnownPaused = true;
          _playbackController.add(SyncplayPlaybackEvent(
            isPaused: true,
            positionSeconds: posSec,
            shouldSeek: true,
          ));
        } else if (cmd == 'Stop' && _hasJoinedGroup) {
          _lastKnownPaused = true;
          _playbackController.add(SyncplayPlaybackEvent(
            isPaused: true,
            positionSeconds: posSec,
            shouldSeek: true,
          ));
        } else if (cmd == 'Unpause' || cmd == 'Play') {
          _lastKnownPaused = false;
          _playbackController.add(SyncplayPlaybackEvent(
            isPaused: false,
            positionSeconds: posSec,
            shouldSeek: true,
          ));
        } else if (cmd == 'Seek') {
          _playbackController.add(SyncplayPlaybackEvent(
            isPaused: _lastKnownPaused,
            positionSeconds: posSec,
            shouldSeek: true,
          ));
        }
      } else if (type == 'SyncPlayGroupUpdate' && data is Map<String, dynamic>) {
        final updateType = data['Type']?.toString() ?? '';
        final inner = data['Data'];
        if (updateType == 'GroupJoined' && inner is Map<String, dynamic>) {
          _hasJoinedGroup = true;
          if (inner['Participants'] is List) {
            _participants
              ..clear()
              ..addAll((inner['Participants'] as List).map((e) => e.toString()));
            _usersController.add(List.of(_participants));
          }
        } else if (updateType == 'UserJoined' && inner != null) {
          final who = inner.toString();
          if (who.isNotEmpty && !_participants.contains(who)) {
            _participants.add(who);
            _usersController.add(List.of(_participants));
          }
          if (who.isNotEmpty && _hasJoinedGroup) {
            _toastController.add('$who joined the Watch Together room');
          }
        } else if (updateType == 'UserLeft' && inner != null) {
          final who = inner.toString();
          _participants.remove(who);
          _usersController.add(List.of(_participants));
          if (who.isNotEmpty) {
            _toastController.add('$who left the Watch Together room');
          }
        } else if (updateType == 'PlayQueue' && inner is Map<String, dynamic>) {
          final playlist = inner['Playlist'] as List<dynamic>? ?? const [];
          final playingIdx = (inner['PlayingItemIndex'] as num?)?.toInt() ?? 0;
          final startTicks = (inner['StartPositionTicks'] as num?)?.toInt() ?? 0;
          final isPlaying = inner['IsPlaying'] == true;
          _lastKnownPaused = !isPlaying;
          String? itemId;
          String? playlistItemId;
          if (playlist.isNotEmpty && playingIdx >= 0 && playingIdx < playlist.length) {
            final entry = playlist[playingIdx];
            if (entry is Map<String, dynamic>) {
              itemId = entry['ItemId']?.toString();
              playlistItemId = entry['PlaylistItemId']?.toString();
              if (playlistItemId != null && playlistItemId.isNotEmpty) {
                currentPlaylistItemId = playlistItemId;
              }
            }
          }
          _queueController.add(JellyfinSyncPlayQueueInfo(
            itemId: itemId,
            playlistItemId: playlistItemId,
            startPositionMs: (startTicks / 10000).round(),
            isPaused: !isPlaying,
          ));
        } else if (updateType == 'StateUpdate' && inner is Map<String, dynamic>) {
          final state = inner['State']?.toString() ?? '';
          if (state == 'Paused') {
            _lastKnownPaused = true;
            _playbackController.add(const SyncplayPlaybackEvent(
              isPaused: true,
              positionSeconds: 0.0,
              shouldSeek: false,
            ));
          } else if (state == 'Playing') {
            _lastKnownPaused = false;
            _playbackController.add(const SyncplayPlaybackEvent(
              isPaused: false,
              positionSeconds: 0.0,
              shouldSeek: false,
            ));
          } else if (state == 'Waiting') {
            JellyfinSyncPlayService.instance.ready(
              server: server,
              clientId: clientId,
              positionMs: 0,
              isPlaying: !_lastKnownPaused,
              playlistItemId: currentPlaylistItemId ?? '',
            );
          }
        }
      }
    } catch (_) {}
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pingTimer?.cancel();
    _keepAliveTimer?.cancel();
    _sub?.cancel();
    _socket?.close();
    _playbackController.close();
    _usersController.close();
    _toastController.close();
    _queueController.close();
  }
}
