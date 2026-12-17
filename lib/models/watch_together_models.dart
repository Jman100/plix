class WatchTogetherUser {
  final int id;
  final String title;
  final String thumb;
  final String? deviceIdentifier;
  final String? deviceName;
  final bool isPresent;
  final bool isReady;
  final bool isWatching;
  final double positionSeconds;

  const WatchTogetherUser({
    required this.id,
    this.title = '',
    this.thumb = '',
    this.deviceIdentifier,
    this.deviceName,
    this.isPresent = false,
    this.isReady = false,
    this.isWatching = false,
    this.positionSeconds = 0.0,
  });

  WatchTogetherUser copyWith({
    String? title,
    String? thumb,
    String? deviceIdentifier,
    String? deviceName,
    bool? isPresent,
    bool? isReady,
    bool? isWatching,
    double? positionSeconds,
  }) {
    return WatchTogetherUser(
      id: id,
      title: title ?? this.title,
      thumb: thumb ?? this.thumb,
      deviceIdentifier: deviceIdentifier ?? this.deviceIdentifier,
      deviceName: deviceName ?? this.deviceName,
      isPresent: isPresent ?? this.isPresent,
      isReady: isReady ?? this.isReady,
      isWatching: isWatching ?? this.isWatching,
      positionSeconds: positionSeconds ?? this.positionSeconds,
    );
  }
}

class WatchTogetherRoom {
  final String id;
  final String title;
  final String sourceUri;
  final String syncplayHost;
  final int syncplayPort;
  final int? createdBy;
  final List<WatchTogetherUser> users;

  const WatchTogetherRoom({
    required this.id,
    required this.title,
    required this.sourceUri,
    required this.syncplayHost,
    required this.syncplayPort,
    this.createdBy,
    this.users = const [],
  });

  factory WatchTogetherRoom.fromJson(Map<String, dynamic> json) {
    final rawUsers = json['users'] as List<dynamic>? ?? [];
    final users = rawUsers.whereType<Map<String, dynamic>>().map((u) {
      return WatchTogetherUser(
        id: (u['id'] as num?)?.toInt() ?? 0,
        title: u['title']?.toString() ?? u['username']?.toString() ?? '',
        thumb: u['thumb']?.toString() ?? '',
      );
    }).toList();

    return WatchTogetherRoom(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Watch Together',
      sourceUri: json['sourceUri']?.toString() ?? '',
      syncplayHost: json['syncplayHost']?.toString() ?? '',
      syncplayPort: (json['syncplayPort'] as num?)?.toInt() ?? 443,
      createdBy: (json['createdBy'] as num?)?.toInt(),
      users: users,
    );
  }

  /// Extracts the Plex server machineIdentifier and ratingKey from `sourceUri`
  /// e.g. `server://<machineId>/com.plexapp.plugins.library/library/metadata/<ratingKey>`
  String? get serverMachineId {
    if (!sourceUri.startsWith('server://')) return null;
    final rest = sourceUri.substring('server://'.length);
    final slash = rest.indexOf('/');
    return slash > 0 ? rest.substring(0, slash) : null;
  }

  String? get ratingKey {
    final idx = sourceUri.indexOf('/library/metadata/');
    if (idx < 0) return null;
    final rest = sourceUri.substring(idx + '/library/metadata/'.length);
    final q = rest.indexOf('?');
    return q >= 0 ? rest.substring(0, q) : rest;
  }
}

class PlexFriend {
  final int id;
  final String title;
  final String username;
  final String thumb;

  const PlexFriend({
    required this.id,
    required this.title,
    required this.username,
    this.thumb = '',
  });
}

class SyncplayPlaybackEvent {
  final bool isPaused;
  final double positionSeconds;
  final bool shouldSeek;
  final String? setByDeviceIdentifier;
  final String? setByUsername;
  final bool isInitialSync;

  const SyncplayPlaybackEvent({
    required this.isPaused,
    required this.positionSeconds,
    required this.shouldSeek,
    this.setByDeviceIdentifier,
    this.setByUsername,
    this.isInitialSync = false,
  });
}
