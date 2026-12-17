import 'dart:io';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/plex_library.dart';
import '../models/plex_media_item.dart';
import '../models/plex_server.dart';
import '../models/subtitle_search_result.dart';
import 'jellyfin_media_service.dart';
import 'plix_device_helper.dart';
import 'plex_auth_service.dart';
import 'plex_server_service.dart';
import 'profile_service.dart';
import 'update_service.dart';



class PlexMediaService {
  static final http.Client _defaultClient = http.Client();
  static final Map<String, PlexMediaService> _instanceCache = {};
  static final Map<String, PlexMediaItem> _resolvedWatchlistCache = {};
  static bool _watchlistCacheLoaded = false;
  static const String _prefWatchlistResolvedCacheKey = 'plix_watchlist_resolved_cache';

  static Future<void> loadPersistedWatchlistCache() async {
    if (_watchlistCacheLoaded) return;
    _watchlistCacheLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final pKey = ProfileService.key(_prefWatchlistResolvedCacheKey);
      final raw = prefs.getString(pKey);
      if (raw != null && raw.isNotEmpty) {
        final Map<String, dynamic> map = jsonDecode(raw) as Map<String, dynamic>;
        for (final entry in map.entries) {
          try {
            final itemMap = entry.value as Map<String, dynamic>;
            final item = PlexMediaItem.fromJson(itemMap);
            _resolvedWatchlistCache[entry.key] = item;
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static Future<void> _persistResolvedItem(String cacheKey, PlexMediaItem item) async {
    _resolvedWatchlistCache[cacheKey] = item;
    try {
      final prefs = await SharedPreferences.getInstance();
      final pKey = ProfileService.key(_prefWatchlistResolvedCacheKey);
      final raw = prefs.getString(pKey);
      Map<String, dynamic> map = {};
      if (raw != null && raw.isNotEmpty) {
        try {
          map = jsonDecode(raw) as Map<String, dynamic>;
        } catch (_) {}
      }
      map[cacheKey] = item.toJson();
      if (map.length > 300) {
        final keysToRemove = map.keys.take(map.length - 300).toList();
        for (final k in keysToRemove) {
          map.remove(k);
        }
      }
      await prefs.setString(pKey, jsonEncode(map));
    } catch (_) {}
  }

  static PlexMediaItem? getCachedResolvedItem(String key) {
    return _resolvedWatchlistCache[key];
  }

  final PlexServer server;
  final http.Client _client;
  late final JellyfinMediaService _jfService = JellyfinMediaService(server: server, client: _client);

  PlexMediaService({required this.server, http.Client? client})
      : _client = client ?? _defaultClient;

  Future<void> sendSessionPing() async {
    if (server.isJellyfin) {
      await _jfService.sendSessionPing();
    }
  }

  static PlexMediaService forServer(PlexServer server, [http.Client? client]) {
    final key = server.clientIdentifier;
    if (key.isEmpty) return PlexMediaService(server: server, client: client);
    final cached = _instanceCache[key];
    if (cached != null && cached.server == server) {
      return cached;
    }
    return _instanceCache[key] = PlexMediaService(server: server, client: client);
  }

  Future<bool> checkIsServerOwner() async {
    if (server.isJellyfin) {
      return _jfService.checkIsAdmin();
    }
    return server.owned;
  }



  String get baseUrl => server.activeConnectionUri ?? (server.connections.isNotEmpty ? server.connections.first.uri : '');

  String get token => server.accessToken;



  Map<String, String> get _headers => {

        'Accept': 'application/json',

        'X-Plex-Token': token,

        'X-Plex-Product': PlixDeviceHelper.clientName,

        'X-Plex-Platform': PlixDeviceHelper.clientPlatform,

        'X-Plex-Device': PlixDeviceHelper.clientDevice,

        'X-Plex-Device-Name': PlixDeviceHelper.deviceName,

        'X-Plex-Version': UpdateService.currentVersion,

      };



  static const int _maxImageRequestWidth = 1920;

  static const int _maxImageRequestHeight = 1080;

  static const String _plexImageTranscoder = 'https://images.plex.tv/photo';



  /// Plex account token used for Discover artwork. The catalog returns

  /// full-size images from metadata-static.plex.tv, which ignore width and

  /// height, so they have to be routed through Plex's image transcoder.

  String? _imageToken;

  static List<PlexMediaItem>? _cachedWatchlist;

  static DateTime? _cachedWatchlistTime;

  static String? _resolvedWatchlistEndpoint;



  String buildImageUrl(String? path, {int? width, int? height}) {

    width = width?.clamp(1, _maxImageRequestWidth).toInt();

    height = height?.clamp(1, _maxImageRequestHeight).toInt();

    if (path == null || path.isEmpty) return '';

    // Check if path is an existing local file or file: URI
    if (path.startsWith('file:') ||
        (!path.startsWith('http') &&
         !path.startsWith('/library/') &&
         !path.startsWith('/Items/') &&
         !path.startsWith('/photo/') &&
         !path.startsWith('/System/') &&
         File(path).existsSync())) {
      return path;
    }

    if (server.isJellyfin) {

      return _jfService.buildImageUrl(path, width: width, height: height);

    }

    if (path.startsWith('http')) {

      return _buildExternalImageUrl(path, width: width, height: height);

    }



    if (width != null && height != null) {

      final encodedPath = Uri.encodeComponent(path);

      return '$baseUrl/photo/:/transcode?width=$width&height=$height&minSize=1&upscale=1&url=$encodedPath&X-Plex-Token=$token';

    }



    return '$baseUrl$path?X-Plex-Token=$token';

  }



  String buildLogoUrl(String? path, {int width = 440, int height = 160}) {

    if (path == null || path.isEmpty) return '';

    if (server.isJellyfin) {

      return _jfService.buildLogoUrl(path, width: width, height: height);

    }

    if (path.startsWith('http')) {

      return _buildExternalImageUrl(path, width: width, height: height);

    }

    // Resize local Plex clear logos using Plex's photo transcoder with format=png so it serves

    // lightweight, compressed thumbnails (~15-30KB) instead of multi-megabyte raw PNG assets.

    final encoded = Uri.encodeComponent(path);

    return '$baseUrl/photo/:/transcode?width=$width&height=$height&minSize=1&upscale=1&format=png&url=$encoded&X-Plex-Token=$token';

  }



  /// Resize Plex catalog artwork before downloading it. The public image

  /// transcoder is advertised by the Discover provider as

  /// `https://images.plex.tv/photo`; passing the original URL in `url` makes

  /// it return a poster-sized JPEG instead of the full-resolution source.

  String _buildExternalImageUrl(String path, {int? width, int? height}) {

    final uri = Uri.tryParse(path);

    if (uri == null) return path;



    // Already resized by the Plex image service.

    if (uri.host == 'images.plex.tv') return path;



    if (uri.host == 'metadata-static.plex.tv' && width != null && height != null) {

      final imageToken = _imageToken ?? token;

      if (imageToken.isNotEmpty) {

        final encoded = Uri.encodeComponent(path);

        return '$_plexImageTranscoder?url=$encoded&width=$width&height=$height&X-Plex-Token=$imageToken';

      }

    }



    return path;

  }



  String buildDirectPlayUrl(String partKey, {int offsetSeconds = 0, String? clientId}) {

    if (server.isJellyfin) {

      return _jfService.buildDirectPlayUrl(partKey, offsetSeconds: offsetSeconds, clientId: clientId);

    }

    if (partKey.startsWith('http')) return partKey;

    return '$baseUrl$partKey?X-Plex-Token=$token';

  }



  String buildTranscodeUrl({

    required String ratingKey,

    String? mediaSourceId,

    required int maxBitrateKbps,

    required String resolution,

    required int offsetSeconds,

    required String clientId,

    bool directStreamVideo = false,

    bool burnSubtitles = false,

    String? subtitleStreamId,

    bool forceAudioTranscode = false,

    String? playSessionId,

  }) {

    if (server.isJellyfin) {

      return _jfService.buildTranscodeUrl(

        itemId: ratingKey,

        mediaSourceId: mediaSourceId,

        maxBitrateKbps: maxBitrateKbps,

        resolution: resolution,

        offsetSeconds: offsetSeconds,

        clientId: clientId,

        directStreamVideo: directStreamVideo,

        forceAudioTranscode: forceAudioTranscode,

        subtitleStreamId: subtitleStreamId,

        burnSubtitles: burnSubtitles,

        playSessionId: playSessionId,

      );

    }

    final resParts = resolution.split('x');

    final width = resParts.isNotEmpty && resParts[0].isNotEmpty ? resParts[0] : '1920';

    final height = resParts.length > 1 ? resParts[1] : '1080';

    final sessionId = '${clientId}_${DateTime.now().millisecondsSinceEpoch}';



    final params = {

      'hasMDE': '1',

      'path': '/library/metadata/$ratingKey',

      'mediaIndex': '0',

      'partIndex': '0',

      'protocol': 'hls',

      'fastSeek': '1',

      'directPlay': '0',

      'directStream': (directStreamVideo && !burnSubtitles) ? '1' : '0',

      'directStreamAudio': forceAudioTranscode ? '0' : '1',

      if (forceAudioTranscode) 'audioCodec': 'aac',

      if (forceAudioTranscode) 'audioChannels': '2',

      if (!directStreamVideo || burnSubtitles) 'videoCodec': 'h264',

      'subtitleSize': '100',

      'audioBoost': '100',

      'location': 'lan',

      'addDebugOverlay': '0',

      'autoEmptyContainer': '1',

      'session': sessionId,

      'subtitles': burnSubtitles ? 'burn' : 'none',

      if (burnSubtitles && subtitleStreamId != null && subtitleStreamId.isNotEmpty)
        'subtitleStreamID': subtitleStreamId
      else if (!burnSubtitles)
        'subtitleStreamID': '0',

      'copyts': '0',

      if (maxBitrateKbps > 0) 'maxVideoBitrate': '$maxBitrateKbps',

      if (resolution.isNotEmpty) 'videoResolution': '${width}x$height',

      'videoQuality': '100',

      'offset': '$offsetSeconds',

      if (directStreamVideo && !burnSubtitles)
        'X-Plex-Client-Profile-Extra':
            'add-limitation(scope=videoCodec&scopeName=*&type=upperBound&name=video.width&value=4096&replace=true)'
            '+add-limitation(scope=videoCodec&scopeName=*&type=upperBound&name=video.height&value=2160&replace=true)'
            '+add-transcode-target-codec(type=videoProfile&context=streaming&protocol=hls&videoCodec=hevc)'
            '+add-transcode-target(type=videoProfile&context=streaming&protocol=hls&container=mp4&videoCodec=hevc&audioCodec=aac,ac3,eac3&replace=true)',

      'X-Plex-Client-Identifier': clientId,

      'X-Plex-Product': PlixDeviceHelper.clientName,

      'X-Plex-Device': PlixDeviceHelper.clientDevice,

      'X-Plex-Device-Name': PlixDeviceHelper.deviceName,

      'X-Plex-Platform': PlixDeviceHelper.clientPlatform,

      'X-Plex-Version': UpdateService.currentVersion,

      'X-Plex-Token': token,

    };



    final queryString = params.entries

        .map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}')

        .join('&');



    return '$baseUrl/video/:/transcode/universal/start.m3u8?$queryString';

  }

  Future<void> prepareTranscodeDecision(String transcodeUrl) async {
    if (server.isJellyfin) return;
    if (!transcodeUrl.contains('/video/:/transcode/universal/start.m3u8')) return;
    try {
      final decisionUrl = transcodeUrl.replaceFirst(
        '/video/:/transcode/universal/start.m3u8',
        '/video/:/transcode/universal/decision',
      );
      await _client.get(Uri.parse(decisionUrl), headers: _headers).timeout(const Duration(seconds: 4));
    } catch (_) {}
  }



  Future<List<PlexLibrary>> getLibraries() async {

    if (server.isJellyfin) {

      return _jfService.getLibraries();

    }

    final url = Uri.parse('$baseUrl/library/sections');

    final response = await _client.get(url, headers: _headers).timeout(const Duration(seconds: 8));



    if (response.statusCode != 200) {

      throw Exception('Failed to fetch libraries: ${response.statusCode}');

    }



    final data = jsonDecode(response.body) as Map<String, dynamic>;

    final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

    final dirList = container['Directory'] as List<dynamic>? ?? [];



    return dirList

        .map((d) => PlexLibrary.fromJson(d as Map<String, dynamic>).copyWith(

              serverId: server.clientIdentifier,

              serverName: server.name,

              isJellyfin: false,

              server: server,

              isServerOnline: true,

            ))

        .where((lib) => lib.isMovie || lib.isShow)

        .toList();

  }



  List<PlexMediaItem> deduplicateContinueWatching(List<PlexMediaItem> items) {

    if (items.isEmpty) return items;



    // Stable sort by lastViewedAt descending if present, preserving original index on ties

    final indexed = List.generate(items.length, (i) => i);

    indexed.sort((a, b) {

      final itemA = items[a];

      final itemB = items[b];

      final timeA = itemA.lastViewedAt ?? 0;

      final timeB = itemB.lastViewedAt ?? 0;

      if (timeA != timeB) {

        return timeB.compareTo(timeA); // higher timestamp (watched last) first

      }

      return a.compareTo(b); // preserve original list order on ties

    });



    final sorted = indexed.map((i) => items[i]).toList();



    final List<PlexMediaItem> result = [];

    final Set<String> seenMovieKeys = {};



    for (final item in sorted) {

      if (!item.isMovie) {

        result.add(item);

        continue;

      }



      final keys = _getMovieIdentityKeys(item);

      final isDuplicate = keys.any((k) => seenMovieKeys.contains(k));

      if (!isDuplicate) {

        seenMovieKeys.addAll(keys);

        result.add(item);

      }

    }



    return result;

  }



  List<String> _getMovieIdentityKeys(PlexMediaItem item) {

    final keys = <String>[];



    // 1. Provider GUID (e.g. plex://movie/..., imdb://..., tmdb://...)

    final guid = item.guid?.trim().toLowerCase();

    if (guid != null && guid.isNotEmpty) {

      if (guid.contains('plex://') ||

          guid.contains('imdb://') ||

          guid.contains('tmdb://') ||

          guid.contains('tvdb://')) {

        final cleanGuid = guid.split('?').first;

        keys.add('guid:$cleanGuid');

      }

    }



    // 2. Title + Year (normalized)

    final title = item.title.trim().toLowerCase();

    if (title.isNotEmpty) {

      if (item.year != null && item.year! > 0) {

        keys.add('title_year:${title}_${item.year}');

      } else {

        keys.add('title:$title');

      }

    }



    return keys;

  }



  static const int _maxMetadataCacheSize = 500;
  static const int _maxDetailedCacheSize = 150;

  static final Map<String, PlexMediaItem> _metadataCache = {};
  static final Map<String, PlexMediaItem> _detailedMetadataCache = {};



  String _cacheKey(String ratingKey) => '${server.clientIdentifier}_$ratingKey';



  PlexMediaItem? getCachedMetadata(String ratingKey) =>

      _metadataCache[_cacheKey(ratingKey)];

  PlexMediaItem? getDetailedCachedMetadata(String ratingKey) =>
      _detailedMetadataCache[_cacheKey(ratingKey)];

  static PlexMediaItem? findDetailedCached(String ratingKey) {
    if (ratingKey.isEmpty) return null;
    for (final entry in _detailedMetadataCache.entries) {
      if (entry.key.endsWith('_$ratingKey') || entry.value.ratingKey == ratingKey) {
        return entry.value;
      }
    }
    return null;
  }



  void cacheMetadata(PlexMediaItem item) {
    if (item.ratingKey.isNotEmpty) {
      final key = _cacheKey(item.ratingKey);
      if (_metadataCache.length >= _maxMetadataCacheSize && !_metadataCache.containsKey(key)) {
        _metadataCache.remove(_metadataCache.keys.first);
      }
      _metadataCache[key] = item;
    }
  }

  void cacheDetailedMetadata(PlexMediaItem item) {
    if (item.ratingKey.isNotEmpty) {
      final key = _cacheKey(item.ratingKey);
      if (_detailedMetadataCache.length >= _maxDetailedCacheSize && !_detailedMetadataCache.containsKey(key)) {
        _detailedMetadataCache.remove(_detailedMetadataCache.keys.first);
      }
      _detailedMetadataCache[key] = item;
    }
  }



  void invalidateCache([String? ratingKey]) {

    if (ratingKey != null) {

      _metadataCache.remove(_cacheKey(ratingKey));

      _detailedMetadataCache.remove(_cacheKey(ratingKey));

    } else {

      _metadataCache.clear();

      _detailedMetadataCache.clear();

    }

  }



  Future<PlexMediaItem?> getNextUpForShow(String showRatingKey) async {

    if (server.isJellyfin) {

      return _jfService.getNextUpForShow(showRatingKey);

    }



    try {

      final cw = await getContinueWatching();

      for (final item in cw) {

        if (item.grandparentRatingKey == showRatingKey) {

          return item;

        }

      }

    } catch (_) {}



    try {

      final url = Uri.parse('$baseUrl/library/metadata/$showRatingKey/allLeaves?includeStreams=1');

      final response = await _client.get(url, headers: _headers);

      if (response.statusCode == 200) {

        final data = jsonDecode(response.body) as Map<String, dynamic>;

        final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

        final metadata = (container['Metadata'] as List<dynamic>?) ?? [];

        final episodes = metadata.map((m) => PlexMediaItem.fromJson(m as Map<String, dynamic>)).toList();

        if (episodes.isNotEmpty) {

          for (final ep in episodes) {

            // Skip Season 0 (Specials) so Next Up recommends S01E01 instead of Specials

            if (ep.parentIndex == 0) continue;

            if (ep.isInProgress || !ep.isWatched) {

              return ep;

            }

          }

          // If no main season episode was found, fallback to first non-special or first episode

          return episodes.firstWhere((e) => e.parentIndex != 0, orElse: () => episodes.first);

        }

      }

    } catch (_) {}

    return null;

  }



  Future<List<PlexMediaItem>> getContinueWatching({List<String>? libraryKeys}) async {

    if (server.isJellyfin) {

      return _jfService.getContinueWatching(libraryKeys: libraryKeys);

    }

    final List<PlexMediaItem> rawList = [];

    final url = Uri.parse('$baseUrl/hubs/continueWatching?includeStreams=1&includeGuids=1');

    try {

      final response = await _client.get(url, headers: _headers).timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {

        final data = jsonDecode(response.body) as Map<String, dynamic>;

        final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

        final hub = container['Hub'] as List<dynamic>?;

        if (hub != null && hub.isNotEmpty) {

          final metadata = hub.first['Metadata'] as List<dynamic>? ?? [];

          final items = metadata.map((m) => PlexMediaItem.fromJson(m as Map<String, dynamic>)).toList();

          for (final it in items) {

            cacheMetadata(it);

          }

          rawList.addAll(items);

        } else {

          final metadata = container['Metadata'] as List<dynamic>? ?? [];

          if (metadata.isNotEmpty) {

            final items = metadata.map((m) => PlexMediaItem.fromJson(m as Map<String, dynamic>)).toList();

            for (final it in items) {

              cacheMetadata(it);

            }

            rawList.addAll(items);

          }

        }

      }

    } catch (_) {}



    // Fallback to /library/onDeck if hubs/continueWatching returned nothing

    if (rawList.isEmpty) {

      try {

        final fallbackUrl = Uri.parse('$baseUrl/library/onDeck?includeStreams=1&includeGuids=1');

        final response = await _client.get(fallbackUrl, headers: _headers).timeout(const Duration(seconds: 8));

        if (response.statusCode == 200) {

          final data = jsonDecode(response.body) as Map<String, dynamic>;

          final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

          final metadata = container['Metadata'] as List<dynamic>? ?? [];

          final items = metadata.map((m) => PlexMediaItem.fromJson(m as Map<String, dynamic>)).toList();

          for (final it in items) {

            cacheMetadata(it);

          }

          rawList.addAll(items);

        }

      } catch (_) {}

    }



    final deduped = deduplicateContinueWatching(rawList)
        .map((it) => it.copyWith(server: server, serverId: server.clientIdentifier))
        .toList();

    final tvItems = deduped.where((it) => it.isShow || it.isEpisode).toList();
    final movieItems = deduped.where((it) => it.isMovie).toList();
    final enrichedTv = await _populateTvShowRatings(tvItems);
    final enrichedMovies = await _populateMovieRatings(movieItems);

    final Map<String, PlexMediaItem> enrichedMap = {
      for (final it in enrichedTv) it.ratingKey: it,
      for (final it in enrichedMovies) it.ratingKey: it,
    };

    return deduped.map((it) => enrichedMap[it.ratingKey] ?? it).toList();

  }



  Future<List<PlexMediaItem>> getRecentlyAdded(

    String sectionKey, {

    int limit = 30,

    String? libraryType,

  }) async {

    if (server.isJellyfin) {
      final items = await _jfService.getRecentlyAdded(sectionKey, limit: limit, libraryType: libraryType);
      final deduped = deduplicateShows(items);
      final isTvLib = libraryType == 'show' || libraryType == 'series' || libraryType == 'tvshows';
      final isMovieLib = libraryType == 'movie' || libraryType == 'movies';
      final selected = deduped.take(limit).toList();
      final enriched = isTvLib
          ? await _populateTvShowRatings(selected)
          : (isMovieLib ? await _populateMovieRatings(selected) : selected);
      return enriched
          .map((it) => it.copyWith(server: server, serverId: server.clientIdentifier, librarySectionId: it.librarySectionId ?? sectionKey))
          .toList();
    }

    // Fetch with progressive pagination until we have at least 'limit' unique items or end of section

    final List<PlexMediaItem> rawItems = [];

    int start = 0;

    const int pageSize = 100;

    const int maxFetch = 2000;



    while (rawItems.length < maxFetch) {

      final url = Uri.parse(

          '$baseUrl/library/sections/$sectionKey/recentlyAdded?X-Plex-Container-Start=$start&X-Plex-Container-Size=$pageSize&includeStreams=1&includeGuids=1');

      final response = await _client.get(url, headers: _headers).timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) break;



      final data = jsonDecode(response.body) as Map<String, dynamic>;

      final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

      final metadata = container['Metadata'] as List<dynamic>? ?? [];

      if (metadata.isEmpty) break;



      final page = metadata

          .map((m) => PlexMediaItem.fromJson(m as Map<String, dynamic>))

          .toList();

      for (final it in page) {

        cacheMetadata(it);

      }

      rawItems.addAll(page);



      final deduped = deduplicateShows(rawItems);

      if (deduped.length >= limit) {
        break;
      }

      start += metadata.length;

      final totalSize = container['totalSize'] as int?;

      // Plex often caps `recentlyAdded` pages at 50 even when a larger page

      // size is requested. Keep paging until the server's total is reached.

      if (totalSize != null && start >= totalSize) {

        break;

      }

      if (totalSize == null && metadata.length < pageSize) {

        break;

      }

    }

    final deduped = deduplicateShows(rawItems);
    final isTvLibrary = libraryType == 'show' || libraryType == 'series' || libraryType == 'tvshows';
    final isMovieLibrary = libraryType == 'movie' || libraryType == 'movies';

    Future<List<PlexMediaItem>> enrichItems(List<PlexMediaItem> items) async {
      if (isTvLibrary) return _populateTvShowRatings(items);
      if (isMovieLibrary) return _populateMovieRatings(items);
      return items;
    }

    if (deduped.length >= limit) {
      final selected = deduped.take(limit).toList();
      final enriched = await enrichItems(selected);
      return enriched
          .map((it) => it.copyWith(server: server, serverId: server.clientIdentifier, librarySectionId: it.librarySectionId ?? sectionKey))
          .toList();
    }

    if (isTvLibrary) {
      try {
        final allUrl = Uri.parse(
            '$baseUrl/library/sections/$sectionKey/all?type=2&sort=addedAt:desc&X-Plex-Container-Start=0&X-Plex-Container-Size=$limit&includeStreams=1&includeGuids=1');
        final allResponse = await _client.get(allUrl, headers: _headers);
        if (allResponse.statusCode == 200) {
          final allData = jsonDecode(allResponse.body) as Map<String, dynamic>;
          final allContainer = allData['MediaContainer'] as Map<String, dynamic>? ?? {};
          final allMetadata = allContainer['Metadata'] as List<dynamic>? ?? [];
          final merged = List<PlexMediaItem>.from(deduped);
          final existingKeys = merged.map((e) => e.ratingKey).toSet();
          for (final raw in allMetadata) {
            final show = PlexMediaItem.fromJson(raw as Map<String, dynamic>);
            cacheMetadata(show);
            if (existingKeys.add(show.ratingKey)) {
              merged.add(show.copyWith(
                title: show.title,
                grandparentTitle: show.title,
                targetType: 'show',
                targetRatingKey: show.ratingKey,
                targetSeasonKey: null,
                addedSubtitle: '',
                clearDuration: true,
              ));
            }
            if (merged.length >= limit) break;
          }
          final selected = merged.take(limit).toList();
          final enriched = await enrichItems(selected);
          return enriched
              .map((it) => it.copyWith(server: server, serverId: server.clientIdentifier, librarySectionId: it.librarySectionId ?? sectionKey))
              .toList();
        }
      } catch (_) {}
    }

    final selected = deduped.take(limit).toList();
    final enriched = await enrichItems(selected);
    return enriched
        .map((it) => it.copyWith(server: server, serverId: server.clientIdentifier, librarySectionId: it.librarySectionId ?? sectionKey))
        .toList();
  }

  Future<List<PlexMediaItem>> _populateTvShowRatings(List<PlexMediaItem> items) async {
    final results = List<PlexMediaItem>.from(items);
    await Future.wait(results.map((it) async {
      if (!it.hasImdbRating || it.ratings.isEmpty) {
        try {
          if (it.isEpisode) {
            // First try episode metadata for episode's own rating
            PlexMediaItem? detail = _detailedMetadataCache[_cacheKey(it.ratingKey)] ?? _metadataCache[_cacheKey(it.ratingKey)];
            if (detail == null || (!detail.hasImdbRating && detail.ratings.isEmpty)) {
              detail = await getItemMetadata(it.ratingKey).timeout(const Duration(milliseconds: 1500));
            }
            if (detail.hasImdbRating) {
              final idx = results.indexOf(it);
              if (idx != -1) {
                results[idx] = it.copyWith(
                  rating: detail.rating,
                  ratingImage: detail.ratingImage,
                  audienceRating: detail.audienceRating,
                  audienceRatingImage: detail.audienceRatingImage,
                  ratings: detail.ratings,
                );
              }
              return;
            }
            // If episode has no IMDb rating (e.g. newly aired episode), fallback to parent show rating
            final showKey = it.grandparentRatingKey ?? it.parentRatingKey;
            if (showKey != null && showKey.isNotEmpty) {
              PlexMediaItem? show = _detailedMetadataCache[_cacheKey(showKey)] ?? _metadataCache[_cacheKey(showKey)];
              if (show == null || !show.hasRatings) {
                show = await getItemMetadata(showKey).timeout(const Duration(milliseconds: 1500));
              }
              if (show.hasRatings) {
                final idx = results.indexOf(it);
                if (idx != -1) {
                  results[idx] = it.copyWith(
                    rating: show.rating,
                    ratingImage: show.ratingImage,
                    audienceRating: show.audienceRating,
                    audienceRatingImage: show.audienceRatingImage,
                    ratings: show.ratings,
                  );
                }
              }
            }
          } else {
            // It's a show or season
            final showKey = (it.type == 'show' || it.targetType == 'show')
                ? it.ratingKey
                : (it.grandparentRatingKey ?? it.parentRatingKey ?? it.ratingKey);
            if (showKey.isNotEmpty) {
              PlexMediaItem? show = _detailedMetadataCache[_cacheKey(showKey)] ?? _metadataCache[_cacheKey(showKey)];
              if (show == null || !show.hasRatings) {
                show = await getItemMetadata(showKey).timeout(const Duration(milliseconds: 1500));
              }
              if (show.hasRatings) {
                final idx = results.indexOf(it);
                if (idx != -1) {
                  results[idx] = it.copyWith(
                    rating: show.rating,
                    ratingImage: show.ratingImage,
                    audienceRating: show.audienceRating,
                    audienceRatingImage: show.audienceRatingImage,
                    ratings: show.ratings,
                  );
                }
              }
            }
          }
        } catch (_) {}
      }
    }));
    return results;
  }

  Future<List<PlexMediaItem>> _populateMovieRatings(List<PlexMediaItem> items) async {
    final results = List<PlexMediaItem>.from(items);
    await Future.wait(results.map((it) async {
      if (!it.hasRtRatings && it.ratingKey.isNotEmpty && it.ratings.isEmpty) {
        try {
          PlexMediaItem? detail = _detailedMetadataCache[_cacheKey(it.ratingKey)];
          detail ??= await getItemMetadata(it.ratingKey).timeout(const Duration(milliseconds: 1500));
          if (detail.hasRatings) {
            final idx = results.indexOf(it);
            if (idx != -1) {
              results[idx] = it.copyWith(
                rating: detail.rating,
                ratingImage: detail.ratingImage,
                audienceRating: detail.audienceRating,
                audienceRatingImage: detail.audienceRatingImage,
                ratings: detail.ratings,
              );
            }
          }
        } catch (_) {}
      }
    }));
    return results;
  }



  String _showKeyFor(PlexMediaItem item) {

    if (item.isEpisode) {

      return item.grandparentRatingKey ??

          (item.grandparentTitle?.isNotEmpty == true ? item.grandparentTitle! : item.ratingKey);

    }

    if (item.isSeason) {

      // Jellyfin seasons expose the series in grandparentRatingKey (from

      // SeriesName/SeriesId); Plex seasons expose the show in parentRatingKey.

      return item.grandparentRatingKey ??

          item.parentRatingKey ??

          (item.grandparentTitle?.isNotEmpty == true

              ? item.grandparentTitle!

              : (item.parentTitle?.isNotEmpty == true ? item.parentTitle! : item.ratingKey));

    }

    return item.ratingKey;

  }



  String _showTitleFor(PlexMediaItem item) {

    if (item.isEpisode) {

      return item.grandparentTitle?.isNotEmpty == true ? item.grandparentTitle! : item.title;

    }

    if (item.isSeason) {

      if (item.grandparentTitle?.isNotEmpty == true) return item.grandparentTitle!;

      if (item.parentTitle?.isNotEmpty == true) return item.parentTitle!;

    }

    return item.title;

  }



  static String _formatSeasonNumbers(List<int> numbers) {

    if (numbers.isEmpty) return '';

    final sorted = numbers.toSet().toList()..sort();

    if (sorted.length == 1) {

      return 'Season ${sorted.first}';

    }

    final List<String> parts = [];

    int rangeStart = sorted.first;

    int prev = sorted.first;



    for (int i = 1; i < sorted.length; i++) {

      final cur = sorted[i];

      if (cur == prev + 1) {

        prev = cur;

      } else {

        if (rangeStart == prev) {

          parts.add('$rangeStart');

        } else if (prev == rangeStart + 1) {

          parts.add('$rangeStart, $prev');

        } else {

          parts.add('$rangeStart-$prev');

        }

        rangeStart = cur;

        prev = cur;

      }

    }

    if (rangeStart == prev) {

      parts.add('$rangeStart');

    } else if (prev == rangeStart + 1) {

      parts.add('$rangeStart, $prev');

    } else {

      parts.add('$rangeStart-$prev');

    }



    return 'Seasons ${parts.join(', ')}';

  }



  List<PlexMediaItem> deduplicateShows(List<PlexMediaItem> items) {

    final List<PlexMediaItem> result = [];

    final Set<String> seenShowKeys = {};

    final Map<String, List<PlexMediaItem>> itemsByShow = {};



    for (final item in items) {

      final showKey = _showKeyFor(item);

      itemsByShow.putIfAbsent(showKey, () => []).add(item);

    }



    for (final item in items) {

      if (item.isEpisode || item.isSeason || item.isShow) {

        final showKey = _showKeyFor(item);



        if (!seenShowKeys.contains(showKey)) {

          seenShowKeys.add(showKey);

          final addedItems = itemsByShow[showKey] ?? [item];



          String targetType = 'show';

          String? targetRatingKey = item.grandparentRatingKey ?? item.parentRatingKey ?? item.ratingKey;

          String? targetSeasonKey;

          String addedSubtitle = '';



          final showTitle = _showTitleFor(item);

          final showPoster = item.grandparentThumb ?? item.parentThumb ?? item.thumb;



          if (addedItems.length == 1 && addedItems.first.isEpisode) {

            // Exactly 1 episode was recently added -> go directly to that episode

            final ep = addedItems.first;

            targetType = 'episode';

            targetRatingKey = ep.ratingKey;

            addedSubtitle = ep.title.isNotEmpty

                ? ep.title

                : 'Episode ${ep.index ?? 1}';



            final showItem = ep.copyWith(

              title: showTitle,

              grandparentTitle: showTitle,

              ratingKey: showKey,

              type: 'show',

              thumb: showPoster,

              grandparentThumb: showPoster,

              targetType: targetType,

              targetRatingKey: targetRatingKey,

              targetSeasonKey: targetSeasonKey,

              addedSubtitle: addedSubtitle,

              parentIndex: ep.parentIndex,

              index: ep.index,

              summary: ep.summary.isNotEmpty ? ep.summary : item.summary,

              duration: ep.duration,

              colorTrc: ep.colorTrc,

              colorPrimaries: ep.colorPrimaries,

              videoProfile: ep.videoProfile,

              doviProfile: ep.doviProfile,

              doviTitle: ep.doviTitle,

              hdrType: ep.hdrType,

              hasDynamicMetadata: ep.hasDynamicMetadata,

              videoResolution: ep.videoResolution,

              contentRating: ep.contentRating ?? item.contentRating,

              year: ep.year ?? item.year,

              aspectRatio: ep.aspectRatio,

              videoWidth: ep.videoWidth,
              videoHeight: ep.videoHeight,
              rating: ep.rating ?? _metadataCache[_cacheKey(showKey)]?.rating,
              ratingImage: ep.ratingImage ?? _metadataCache[_cacheKey(showKey)]?.ratingImage,
              audienceRating: ep.audienceRating ?? _metadataCache[_cacheKey(showKey)]?.audienceRating,
              audienceRatingImage: ep.audienceRatingImage ?? _metadataCache[_cacheKey(showKey)]?.audienceRatingImage,
              ratings: ep.ratings.isNotEmpty ? ep.ratings : (_metadataCache[_cacheKey(showKey)]?.ratings ?? const []),
            );

            cacheMetadata(ep);

            result.add(showItem);

            continue;

          } else {

            // Check distinct seasons

            final seasonSet = <String>{};

            final seasonNumbers = <int>{};

            for (final ai in addedItems) {

              final sKey = ai.isSeason ? ai.ratingKey : ai.parentRatingKey;

              if (sKey != null && sKey.isNotEmpty) {

                seasonSet.add(sKey);

              }

              final sNum = ai.parentIndex ?? (ai.isSeason ? ai.index : null);

              if (sNum != null) {

                seasonNumbers.add(sNum);

              }

            }



            if (seasonNumbers.length == 1) {

              // Exactly one season added -> go to start of that season

              targetType = 'season';

              targetSeasonKey = seasonSet.isNotEmpty ? seasonSet.first : null;

              targetRatingKey = targetSeasonKey;

              final sNum = seasonNumbers.first;

              addedSubtitle = 'Season $sNum';

            } else if (seasonNumbers.length > 1) {

              // More than one season added -> find earliest season

              int minSeason = 9999;

              String? earliestSeasonKey;

              for (final ai in addedItems) {

                final sNum = ai.parentIndex ?? ai.index ?? 9999;

                final sKey = ai.isSeason ? ai.ratingKey : ai.parentRatingKey;

                if (sNum < minSeason && sKey != null) {

                  minSeason = sNum;

                  earliestSeasonKey = sKey;

                }

              }

              targetType = 'season';

              targetSeasonKey = earliestSeasonKey;

              targetRatingKey = earliestSeasonKey;

              addedSubtitle = _formatSeasonNumbers(seasonNumbers.toList());

            } else {

              if (addedItems.length == 1) {

                addedSubtitle = addedItems.first.title;

              } else {

                addedSubtitle = '';

              }

            }

          }



          final showItem = item.copyWith(

            title: showTitle,

            grandparentTitle: showTitle,

            ratingKey: showKey,

            type: 'show',

            thumb: showPoster,

            grandparentThumb: showPoster,

            targetType: targetType,

            targetRatingKey: targetRatingKey,

            targetSeasonKey: targetSeasonKey,

            addedSubtitle: addedSubtitle,
            clearDuration: true,
            rating: item.rating ?? _metadataCache[_cacheKey(showKey)]?.rating,
            ratingImage: item.ratingImage ?? _metadataCache[_cacheKey(showKey)]?.ratingImage,
            audienceRating: item.audienceRating ?? _metadataCache[_cacheKey(showKey)]?.audienceRating,
            audienceRatingImage: item.audienceRatingImage ?? _metadataCache[_cacheKey(showKey)]?.audienceRatingImage,
            ratings: item.ratings.isNotEmpty ? item.ratings : (_metadataCache[_cacheKey(showKey)]?.ratings ?? const []),
          );

          result.add(showItem);

        }

      } else {

        // Movies

        if (!seenShowKeys.contains(item.ratingKey)) {

          seenShowKeys.add(item.ratingKey);

          result.add(item.copyWith(

            targetType: 'movie',

            targetRatingKey: item.ratingKey,

          ));

        }

      }

    }

    return result;

  }



  Future<MediaPerson> getPersonDetails(MediaPerson person) async {

    if (server.isJellyfin) {

      return _jfService.getPersonDetails(person);

    }

    if (person.id.isEmpty) return person;

    try {

      final url = Uri.parse('$baseUrl/library/people/${person.id}');

      final response = await _client.get(url, headers: _headers);

      if (response.statusCode == 200) {

        final data = jsonDecode(response.body) as Map<String, dynamic>;

        final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

        final metadata = container['Metadata'];

        final meta = metadata is List && metadata.isNotEmpty

            ? metadata.first as Map<String, dynamic>

            : (metadata is Map<String, dynamic> ? metadata : null);

        if (meta != null) {

          final metaThumb = meta['thumb']?.toString();

          return MediaPerson(

            id: person.id,

            name: meta['title']?.toString() ?? meta['tag']?.toString() ?? person.name,

            role: person.role,

            type: person.type,

            thumb: metaThumb != null && metaThumb.isNotEmpty ? metaThumb : person.thumb,

            summary: meta['summary']?.toString() ?? person.summary,

          );

        }

      }

    } catch (_) {}

    return person;

  }



  Future<List<PlexMediaItem>> getPersonMedia(MediaPerson person) async {

    if (server.isJellyfin) {

      return _jfService.getPersonMedia(person);

    }

    if (person.id.isEmpty) return [];



    Future<List<PlexMediaItem>> fetch(Uri url) async {

      try {

        final response = await _client.get(url, headers: _headers);

        if (response.statusCode != 200) return [];

        final data = jsonDecode(response.body) as Map<String, dynamic>;

        final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

        final metadata = container['Metadata'];

        final list = metadata is List ? metadata : (metadata is Map ? [metadata] : null);

        if (list == null) return [];

        return list

            .whereType<Map<String, dynamic>>()

            .map(PlexMediaItem.fromJson)

            .where((item) => item.isMovie || item.isShow || item.isEpisode)

            .toList();

      } catch (_) {

        return [];

      }

    }



    final direct = await fetch(Uri.parse('$baseUrl/library/people/${person.id}/media'));

    if (direct.isNotEmpty) return direct;



    // Some Plex versions only expose person media through search. Filter the

    // results to items that actually list this actor.

    final searchResults = await search(person.name);

    final actor = person.name.toLowerCase();

    return searchResults

        .where((item) => item.people.any((p) => p.name.toLowerCase() == actor))

        .toList();

  }



  Future<List<PlexMediaItem>> getLibraryItems(String sectionKey, {String? libraryType, bool refresh = false}) async {
    if (server.isJellyfin) {
      return _jfService.getLibraryItems(sectionKey, filter: libraryType, refresh: refresh);
    }

    final url = Uri.parse('$baseUrl/library/sections/$sectionKey/all');

    final response = await _client.get(url, headers: _headers);



    if (response.statusCode != 200) {

      throw Exception('Failed to load library items: ${response.statusCode}');

    }



    final data = jsonDecode(response.body) as Map<String, dynamic>;

    final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

    final metadata = container['Metadata'] as List<dynamic>? ?? [];



    return metadata
        .map((m) => PlexMediaItem.fromJson(m as Map<String, dynamic>).copyWith(librarySectionId: sectionKey))
        .toList();

  }



  Future<PlexMediaItem> getItemMetadata(String ratingKey, {bool refresh = false}) async {

    if (server.isJellyfin) {

      return _jfService.getItemMetadata(ratingKey);

    }

    if (refresh) {

      _metadataCache.remove(_cacheKey(ratingKey));

      _detailedMetadataCache.remove(_cacheKey(ratingKey));

    } else {

      final detailed = _detailedMetadataCache[_cacheKey(ratingKey)];

      if (detailed != null) {

        return detailed;

      }

    }

    final isDiscoverKey = int.tryParse(ratingKey) == null;

    http.Response? response;

    if (!isDiscoverKey) {

      try {

        final url = Uri.parse('$baseUrl/library/metadata/$ratingKey?includeStreams=1&includeMarkers=1');

        response = await _client.get(url, headers: _headers);

      } catch (_) {}

    }



    if (response == null || response.statusCode != 200) {

      // Discover / cloud metadata endpoint fallback

      try {

        final savedToken = await PlexAuthService().getSavedToken();

        final effectiveToken = (savedToken != null && savedToken.isNotEmpty) ? savedToken : server.accessToken;

        if (effectiveToken.isNotEmpty) {

          final cloudUrl = Uri.parse('https://metadata.provider.plex.tv/library/metadata/$ratingKey?includeStreams=1&includeExternalMedia=1&X-Plex-Token=$effectiveToken');

          final cloudRes = await _client.get(cloudUrl, headers: {

            'Accept': 'application/json',

            'X-Plex-Token': effectiveToken,

          });

          if (cloudRes.statusCode == 200) {

            response = cloudRes;

          }

        }

      } catch (_) {}

    }



    if (response == null || response.statusCode != 200) {

      final fallback = _metadataCache[_cacheKey(ratingKey)];

      if (fallback != null) return fallback;

      throw Exception('Failed to load item metadata: ${response?.statusCode}');

    }



    final data = jsonDecode(response.body) as Map<String, dynamic>;

    final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

    final metadata = (container['Metadata'] as List<dynamic>?) ??

        (container['Directory'] as List<dynamic>?) ??

        [];

    if (metadata.isEmpty) {

      final fallback = _metadataCache[_cacheKey(ratingKey)];

      if (fallback != null) return fallback;

      throw Exception('Metadata not found for $ratingKey');

    }



    final rawMap = metadata.first as Map<String, dynamic>;
    final parsed = PlexMediaItem.fromJson(rawMap);

    _metadataCache[_cacheKey(ratingKey)] = parsed;

    _detailedMetadataCache[_cacheKey(ratingKey)] = parsed;

    return parsed;

  }



  Future<List<PlexMediaItem>> getItemsMetadata(List<String> ratingKeys) async {

    if (ratingKeys.isEmpty) return [];

    if (server.isJellyfin) {

      final results = await Future.wait(

        ratingKeys.map((k) => getItemMetadata(k).then<PlexMediaItem?>((v) => v).catchError((_) => null)),

      );

      return results.whereType<PlexMediaItem>().toList();

    }

    try {

      final keys = ratingKeys.join(',');

      final url = Uri.parse('$baseUrl/library/metadata/$keys?includeStreams=1&includeMarkers=1');

      final response = await _client.get(url, headers: _headers);

      if (response.statusCode == 200) {

        final data = jsonDecode(response.body) as Map<String, dynamic>;

        final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

        final metadata = (container['Metadata'] as List<dynamic>?) ??

            (container['Video'] as List<dynamic>?) ??

            [];

        if (metadata.isNotEmpty) {

          return metadata

              .whereType<Map<String, dynamic>>()

              .map(PlexMediaItem.fromJson)

              .toList();

        }

      }

    } catch (_) {}



    // Fallback to parallel individual requests

    try {

      final results = await Future.wait(

        ratingKeys.map((k) => getItemMetadata(k).then<PlexMediaItem?>((v) => v).catchError((_) => null)),

      );

      return results.whereType<PlexMediaItem>().toList();

    } catch (_) {

      return [];

    }

  }



  Future<List<PlexMediaItem>> getShowSeasons(String showRatingKey) async {

    if (server.isJellyfin) {

      return _jfService.getShowSeasons(showRatingKey);

    }

    http.Response? response;

    final isDiscoverKey = int.tryParse(showRatingKey) == null;

    if (!isDiscoverKey) {

      try {

        final url = Uri.parse('$baseUrl/library/metadata/$showRatingKey/children');

        response = await _client.get(url, headers: _headers);

      } catch (_) {}

    }



    if (response == null || response.statusCode != 200) {

      // Fallback to metadata.provider.plex.tv for Discover / cloud watchlist items

      try {

        final savedToken = await PlexAuthService().getSavedToken();

        final effectiveToken = (savedToken != null && savedToken.isNotEmpty) ? savedToken : server.accessToken;

        if (effectiveToken.isNotEmpty) {

          final cloudUrl = Uri.parse('https://metadata.provider.plex.tv/library/metadata/$showRatingKey/children?includeExternalMedia=1&X-Plex-Token=$effectiveToken');

          final cloudRes = await _client.get(cloudUrl, headers: {

            'Accept': 'application/json',

            'X-Plex-Token': effectiveToken,

          });

          if (cloudRes.statusCode == 200) {

            response = cloudRes;

          }

        }

      } catch (_) {}

    }



    if (response == null || response.statusCode != 200) {

      return [];

    }



    final data = jsonDecode(response.body) as Map<String, dynamic>;

    final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};



    // In Plex, seasons are typically inside container['Metadata'], but can also be in container['Directory']!

    final metadataList = container['Metadata'] as List<dynamic>? ?? [];

    final dirList = container['Directory'] as List<dynamic>? ?? [];



    final List<PlexMediaItem> seasons = [];



    // 1. Process Metadata (standard seasons list)

    for (final item in metadataList) {

      final m = PlexMediaItem.fromJson(item as Map<String, dynamic>);

      if (m.type == 'season' ||

          m.title.toLowerCase().contains('season') ||

          m.title.toLowerCase().contains('specials')) {

        seasons.add(m);

      }

    }



    // 2. Process Directory (ignoring the virtual "All episodes" folder if actual seasons exist)

    for (final item in dirList) {

      final m = PlexMediaItem.fromJson(item as Map<String, dynamic>);

      if (m.title.toLowerCase() != 'all episodes' &&

          (m.type == 'season' ||

              m.title.toLowerCase().contains('season') ||

              m.title.toLowerCase().contains('specials'))) {

        if (!seasons.any((s) => s.ratingKey == m.ratingKey && m.ratingKey.isNotEmpty)) {

          seasons.add(m);

        }

      }

    }



    // Fallback if empty (e.g. miniseries or flat structure)

    if (seasons.isEmpty && metadataList.isNotEmpty) {

      seasons.addAll(metadataList.map((m) => PlexMediaItem.fromJson(m as Map<String, dynamic>)));

    }

    if (seasons.isEmpty && dirList.isNotEmpty) {

      seasons.addAll(dirList.map((d) => PlexMediaItem.fromJson(d as Map<String, dynamic>)));

    }



    return seasons;

  }



  Future<List<PlexMediaItem>> getSeasonEpisodes(

    String seasonRatingKey, {

    String? seasonKey,

    String? showRatingKey,

  }) async {

    if (server.isJellyfin) {

      return _jfService.getSeasonEpisodes(seasonRatingKey, showId: showRatingKey);

    }

    http.Response? response;

    final isLocalSeason = seasonRatingKey.isNotEmpty && int.tryParse(seasonRatingKey) != null;

    final isLocalShow = showRatingKey != null && showRatingKey.isNotEmpty && int.tryParse(showRatingKey) != null;

    final isDiscoverKey = !isLocalSeason && !isLocalShow &&

        (seasonKey == null || (!seasonKey.startsWith('/library/metadata/') && !seasonKey.startsWith('http')));



    if (!isDiscoverKey) {

      Uri? url;

      if (isLocalSeason && seasonRatingKey != '0') {

        url = Uri.parse('$baseUrl/library/metadata/$seasonRatingKey/children?includeStreams=1&includeGuids=1&includeMarkers=1');

      } else if (seasonKey != null && seasonKey.isNotEmpty && !seasonKey.startsWith('http')) {

        final baseStr = '$baseUrl$seasonKey';

        final sep = baseStr.contains('?') ? '&' : '?';

        url = Uri.parse('$baseStr${sep}includeStreams=1');

      } else if (isLocalShow) {

        url = Uri.parse('$baseUrl/library/metadata/$showRatingKey/allLeaves?includeStreams=1&includeGuids=1&includeMarkers=1');

      }



      if (url != null) {

        try {

          response = await _client.get(url, headers: _headers);

        } catch (_) {}

      }

    }



    if (response == null || response.statusCode != 200) {

      // If specific season children failed on a local server, try allLeaves directly

      if (isLocalShow) {

        try {

          final allLeavesUrl = Uri.parse('$baseUrl/library/metadata/$showRatingKey/allLeaves?includeStreams=1&includeGuids=1&includeMarkers=1');

          final allLeavesRes = await _client.get(allLeavesUrl, headers: _headers);

          if (allLeavesRes.statusCode == 200) {

            response = allLeavesRes;

          }

        } catch (_) {}

      }

    }



    if (response == null || response.statusCode != 200) {

      // Discover / cloud endpoint fallback

      try {

        final savedToken = await PlexAuthService().getSavedToken();

        final effectiveToken = (savedToken != null && savedToken.isNotEmpty) ? savedToken : server.accessToken;

        if (effectiveToken.isNotEmpty) {

          final targetKey = seasonRatingKey.isNotEmpty ? seasonRatingKey : (showRatingKey ?? '');

          if (targetKey.isNotEmpty) {

            final cloudUrl = Uri.parse('https://metadata.provider.plex.tv/library/metadata/$targetKey/children?includeStreams=1&includeExternalMedia=1&X-Plex-Token=$effectiveToken');

            final cloudRes = await _client.get(cloudUrl, headers: {

              'Accept': 'application/json',

              'X-Plex-Token': effectiveToken,

            });

            if (cloudRes.statusCode == 200) {

              response = cloudRes;

            }

          }

        }

      } catch (_) {}

    }



    if (response == null || response.statusCode != 200) {

      return [];

    }



    final data = jsonDecode(response.body) as Map<String, dynamic>;

    final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

    final metadata = (container['Metadata'] as List<dynamic>?) ??

        (container['Video'] as List<dynamic>?) ??

        [];



    return metadata
        .map((m) => PlexMediaItem.fromJson(m as Map<String, dynamic>))
        .toList();

  }



  Future<PlexMediaItem?> getPreviousEpisode(PlexMediaItem current) async {

    if (server.isJellyfin) {

      return _jfService.getPreviousEpisode(current);

    }

    if (!current.isEpisode) return null;



    try {

      // 1. Try to get previous episode in the same season

      final seasonKey = current.parentRatingKey;

      if (seasonKey != null && seasonKey.isNotEmpty) {

        final seasonEpisodes = await getSeasonEpisodes(seasonKey);

        final currentIdx = seasonEpisodes.indexWhere(

          (ep) => ep.ratingKey == current.ratingKey || (current.index != null && ep.index == current.index),

        );

        if (currentIdx > 0) {

          return seasonEpisodes[currentIdx - 1];

        }

      }



      // 2. If at the beginning of the season, check for the preceding season

      final showKey = current.grandparentRatingKey;

      if (showKey != null && showKey.isNotEmpty) {

        final seasons = await getShowSeasons(showKey);

        final currentSeasonIndex = current.parentIndex ?? 1;

        PlexMediaItem? prevSeason;

        for (final s in seasons) {

          final sIndex = s.index ?? -1;

          if (sIndex < currentSeasonIndex && sIndex >= 1) {

            if (prevSeason == null || sIndex > (prevSeason.index ?? -1)) {

              prevSeason = s;

            }

          }

        }

        if (prevSeason != null) {

          final prevSeasonEpisodes = await getSeasonEpisodes(prevSeason.ratingKey);

          if (prevSeasonEpisodes.isNotEmpty) {

            return prevSeasonEpisodes.last;

          }

        }

      }

    } catch (_) {}



    return null;

  }



  Future<PlexMediaItem?> getNextEpisode(PlexMediaItem current) async {

    if (server.isJellyfin) {

      return _jfService.getNextEpisode(current);

    }

    if (!current.isEpisode) return null;



    try {

      // 1. Try to get subsequent episode in the same season

      final seasonKey = current.parentRatingKey;

      if (seasonKey != null && seasonKey.isNotEmpty) {

        final seasonEpisodes = await getSeasonEpisodes(seasonKey);

        final currentIdx = seasonEpisodes.indexWhere(

          (ep) => ep.ratingKey == current.ratingKey || (current.index != null && ep.index == current.index),

        );

        if (currentIdx != -1 && currentIdx < seasonEpisodes.length - 1) {

          return seasonEpisodes[currentIdx + 1];

        }

      }



      // 2. If at the end of the season, check for the next season

      final showKey = current.grandparentRatingKey;

      if (showKey != null && showKey.isNotEmpty) {

        final seasons = await getShowSeasons(showKey);

        final currentSeasonIndex = current.parentIndex ?? 1;

        PlexMediaItem? nextSeason;

        for (final s in seasons) {

          final sIndex = s.index ?? -1;

          if (sIndex > currentSeasonIndex) {

            if (nextSeason == null || sIndex < (nextSeason.index ?? 9999)) {

              nextSeason = s;

            }

          }

        }

        if (nextSeason != null) {

          final nextSeasonEpisodes = await getSeasonEpisodes(nextSeason.ratingKey);

          if (nextSeasonEpisodes.isNotEmpty) {

            return nextSeasonEpisodes.first;

          }

        }

      }

    } catch (_) {}



    return null;

  }



  Future<bool> markWatched(String ratingKey) async {

    if (server.isJellyfin) {

      return _jfService.markWatched(ratingKey);

    }

    final url = Uri.parse(

        '$baseUrl/:/scrobble?key=$ratingKey&identifier=com.plexapp.plugins.library&X-Plex-Token=$token');

    try {

      final res = await _client.get(url);

      return res.statusCode == 200;

    } catch (_) {

      return false;

    }

  }



  Future<bool> markUnwatched(String ratingKey) async {

    if (server.isJellyfin) {

      return _jfService.markUnwatched(ratingKey);

    }

    final url = Uri.parse(

        '$baseUrl/:/unscrobble?key=$ratingKey&identifier=com.plexapp.plugins.library&X-Plex-Token=$token');

    try {

      final res = await _client.get(url);

      return res.statusCode == 200;

    } catch (_) {

      return false;

    }

  }



  bool _isSubtitleContent(String body) {

    if (body.isEmpty) return false;

    final lower = body.toLowerCase();

    return body.contains('-->') ||

        lower.contains('dialogue:') ||

        lower.contains('webvtt') ||

        lower.contains('[events]');

  }



  Future<String?> fetchSubtitleContent({

    required String ratingKey,

    required String subtitleStreamId,

    String? streamKey,
    String? mediaSourceId,

  }) async {

    if (server.isJellyfin) {

      return _jfService.fetchSubtitleContent(

        itemId: ratingKey,

        subtitleIndex: subtitleStreamId,

        streamKey: streamKey,
        mediaSourceId: mediaSourceId,

      );

    }

    final subHeaders = {

      'X-Plex-Token': token,

      'Accept': '*/*',

      'X-Plex-Product': PlixDeviceHelper.clientName,

      'X-Plex-Version': '1.0.0',

      'X-Plex-Client-Identifier': 'plix-flutter-client',

    };



    // 1. If streamKey is provided, try direct fetch

    if (streamKey != null && streamKey.isNotEmpty) {

      try {

        final path = streamKey.startsWith('/') ? streamKey : '/$streamKey';

        final url = Uri.parse('$baseUrl$path?X-Plex-Token=$token');

        final response = await _client.get(url, headers: subHeaders);

        if (response.statusCode == 200) {

          final body = JellyfinMediaService.decodeSubtitleBytes(response.bodyBytes);

          if (_isSubtitleContent(body)) {

            return body;

          }

        }

      } catch (_) {}

    }



    // 2. Try direct /library/streams/$subtitleStreamId

    if (subtitleStreamId.isNotEmpty && subtitleStreamId != '0') {

      try {

        final url = Uri.parse('$baseUrl/library/streams/$subtitleStreamId?X-Plex-Token=$token');

        final response = await _client.get(url, headers: subHeaders);

        if (response.statusCode == 200) {

          final body = JellyfinMediaService.decodeSubtitleBytes(response.bodyBytes);

          if (_isSubtitleContent(body)) {

            return body;

          }

        }

      } catch (_) {}

    }



    // 3. Universal subtitle extraction endpoint (extracts embedded text subtitles as WebVTT)

    try {

      final url = Uri.parse(

        '$baseUrl/video/:/transcode/universal/subtitles?'

        'path=%2Flibrary%2Fmetadata%2F$ratingKey'

        '&mediaIndex=0&partIndex=0'

        '&subtitleStreamID=$subtitleStreamId'

        '&format=vtt'

        '&directStreamSubtitles=1'

        '&X-Plex-Token=$token',

      );

      final response = await _client.get(url, headers: subHeaders);

      if (response.statusCode == 200) {

        final body = JellyfinMediaService.decodeSubtitleBytes(response.bodyBytes);

        if (_isSubtitleContent(body)) {

          return body;

        }

      }

    } catch (_) {}



    // 4. Fallback to /video/:/transcode/universal/subtitles with format=srt

    try {

      final url = Uri.parse(

        '$baseUrl/video/:/transcode/universal/subtitles?'

        'path=%2Flibrary%2Fmetadata%2F$ratingKey'

        '&mediaIndex=0&partIndex=0'

        '&subtitleStreamID=$subtitleStreamId'

        '&format=srt'

        '&X-Plex-Token=$token',

      );

      final response = await _client.get(url, headers: subHeaders);

      if (response.statusCode == 200) {

        final body = JellyfinMediaService.decodeSubtitleBytes(response.bodyBytes);

        if (_isSubtitleContent(body)) {

          return body;

        }

      }

    } catch (_) {}



    return null;

  }



  Future<bool> setSubtitleStream({required String partId, required String subtitleStreamId}) async {

    try {

      final url = Uri.parse('$baseUrl/library/parts/$partId?subtitleStreamID=$subtitleStreamId&X-Plex-Token=$token');

      final response = await _client.put(url, headers: _headers);

      return response.statusCode == 200;

    } catch (_) {

      return false;

    }

  }



  Future<bool> setAudioStream({required String partId, required String audioStreamId}) async {

    try {

      final url = Uri.parse('$baseUrl/library/parts/$partId?audioStreamID=$audioStreamId&X-Plex-Token=$token');

      final response = await _client.put(url, headers: _headers);

      return response.statusCode == 200;

    } catch (_) {

      return false;

    }

  }



  Future<List<PlexMediaItem>> search(String query, {bool includeStreams = true, int limit = 50}) async {
    if (server.isJellyfin) {
      return _jfService.search(query);
    }
    final q = query.trim();
    if (q.isEmpty) return [];

    final rawItems = <PlexMediaItem>[];
    final effectiveBase = baseUrl;
    if (effectiveBase.isEmpty) return [];

    final encoded = Uri.encodeComponent(q);
    final strippedQ = PlexMediaItem.normalizeSortTitle(q);
    final encodedStripped = Uri.encodeComponent(strippedQ);
    final tokenParam = token.isNotEmpty ? '&X-Plex-Token=${Uri.encodeComponent(token)}' : '';
    final streamsParam = includeStreams ? '&includeStreams=1' : '';

    List<dynamic> extractList(dynamic container, List<String> candidateKeys) {
      if (container is! Map) return [];
      for (final k in candidateKeys) {
        final val = container[k];
        if (val is List) return val;
        if (val is Map) return [val];
      }
      return [];
    }

    void parseAndAddItems(dynamic list) {
      if (list is! List) return;
      for (final raw in list) {
        if (raw is Map) {
          try {
            final map = Map<String, dynamic>.from(raw);
            final itemType = map['type']?.toString().toLowerCase();
            // Skip non-media entities
            if (itemType == 'person' || itemType == 'actor' || itemType == 'director' || itemType == 'genre' || itemType == 'playlist') {
              continue;
            }
            final parsed = PlexMediaItem.fromJson(map);
            if (parsed.ratingKey.isNotEmpty) {
              rawItems.add(parsed.copyWith(server: server, serverId: server.clientIdentifier));
            }
          } catch (_) {}
        }
      }
    }

    // 1. Query /hubs/search (handles case-insensitive 'Hub' / 'hub', 'Metadata' / 'Video' / 'Directory')
    try {
      final uri = Uri.parse('$effectiveBase/hubs/search?query=$encoded&limit=$limit$streamsParam$tokenParam');
      if (strippedQ != q) {
        try {
          final strippedUri = Uri.parse('$effectiveBase/hubs/search?query=$encodedStripped&limit=$limit$streamsParam$tokenParam');
          final sResp = await _client.get(strippedUri, headers: _headers).timeout(const Duration(seconds: 7));
          if (sResp.statusCode == 200) {
            final sData = json.decode(sResp.body) as Map<String, dynamic>;
            final sMc = sData['MediaContainer'] ?? sData['mediaContainer'];
            if (sMc is Map) {
              final sHubs = extractList(sMc, ['Hub', 'hub', 'hubs', 'Hubs']);
              for (final h in sHubs) {
                if (h is! Map) continue;
                final items = extractList(h, ['Metadata', 'metadata', 'Video', 'video', 'Directory', 'directory', 'Item', 'item']);
                parseAndAddItems(items);
              }
            }
          }
        } catch (_) {}
      }
      final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 7));
      if (response.statusCode == 200) {
        final data = json.decode(response.body) as Map<String, dynamic>;
        final mc = data['MediaContainer'] ?? data['mediaContainer'];
        if (mc is Map) {
          final hubs = extractList(mc, ['Hub', 'hub', 'hubs', 'Hubs']);
          for (final h in hubs) {
            if (h is! Map) continue;
            final hubType = h['type']?.toString().toLowerCase();
            if (hubType == 'actor' || hubType == 'director' || hubType == 'genre' || hubType == 'person') {
              continue;
            }
            final items = extractList(h, ['Metadata', 'metadata', 'Video', 'video', 'Directory', 'directory', 'Item', 'item']);
            parseAndAddItems(items);
          }
          final directMeta = extractList(mc, ['Metadata', 'metadata', 'SearchResults', 'searchResults', 'Video', 'video', 'Directory', 'directory']);
          parseAndAddItems(directMeta);
        }
      }
    } catch (_) {}

    // 2. Fallback to PMS global /search endpoint if empty
    if (rawItems.isEmpty) {
      try {
        final searchUri = Uri.parse('$effectiveBase/search?query=$encoded$tokenParam');
        final searchRes = await _client.get(searchUri, headers: _headers).timeout(const Duration(seconds: 7));
        if (searchRes.statusCode == 200) {
          final data = json.decode(searchRes.body) as Map<String, dynamic>;
          final mc = data['MediaContainer'] ?? data['mediaContainer'];
          if (mc is Map) {
            final items = extractList(mc, ['Metadata', 'metadata', 'SearchResults', 'searchResults', 'Video', 'video', 'Directory', 'directory']);
            parseAndAddItems(items);
          }
        }
      } catch (_) {}
    }

    // 3. Fallback to querying movie & show library sections directly if still empty
    if (rawItems.isEmpty) {
      try {
        final sectionsUri = Uri.parse('$effectiveBase/library/sections$tokenParam');
        final secRes = await _client.get(sectionsUri, headers: _headers).timeout(const Duration(seconds: 5));
        if (secRes.statusCode == 200) {
          final data = json.decode(secRes.body) as Map<String, dynamic>;
          final mc = data['MediaContainer'] ?? data['mediaContainer'];
          final directories = extractList(mc, ['Directory', 'directory', 'Metadata', 'metadata']);
          final sectionKeys = <String>[];
          for (final d in directories) {
            if (d is Map) {
              final type = d['type']?.toString().toLowerCase();
              final key = d['key']?.toString();
              if ((type == 'movie' || type == 'show') && key != null && key.isNotEmpty) {
                sectionKeys.add(key);
              }
            }
          }
          final sectionFutures = sectionKeys.map((secKey) async {
            try {
              final candidates = <String>[encoded];
              if (strippedQ != q) {
                candidates.add(encodedStripped);
              } else if (!q.toLowerCase().startsWith('the ')) {
                candidates.add(Uri.encodeComponent('The $q'));
              }
              final collected = <dynamic>[];
              for (final cand in candidates) {
                try {
                  final secSearchUri = Uri.parse('$effectiveBase/library/sections/$secKey/all?title=$cand$tokenParam');
                  final r = await _client.get(secSearchUri, headers: _headers).timeout(const Duration(seconds: 5));
                  if (r.statusCode == 200) {
                    final d = json.decode(r.body) as Map<String, dynamic>;
                    final c = d['MediaContainer'] ?? d['mediaContainer'];
                    collected.addAll(extractList(c, ['Metadata', 'metadata', 'Video', 'video']));
                  }
                } catch (_) {}
              }
              return collected;
            } catch (_) {}
            return [];
          });
          final results = await Future.wait(sectionFutures);
          for (final resList in results) {
            parseAndAddItems(resList);
          }
        }
      } catch (_) {}
    }

    if (rawItems.isEmpty) return [];

    final lowerQ = q.toLowerCase();
    final seen = <String>{};
    final filtered = <PlexMediaItem>[];

    for (final it in rawItems) {
      if (!seen.add(it.ratingKey)) continue;

      // Filter out raw season items and non-media items from search results
      if (it.type == 'season' || it.type == 'person' || it.type == 'actor' || it.type == 'genre') {
        continue;
      }

      // If item is an episode, check both episode title and show/season title
      if (it.isEpisode || it.type == 'episode') {
        final lowerStrippedQ = strippedQ.toLowerCase();
        final titleMatch = it.title.toLowerCase().contains(lowerQ) ||
                           it.sortTitle.toLowerCase().contains(lowerStrippedQ);
        final gpMatch = (it.grandparentTitle?.toLowerCase().contains(lowerQ) ?? false) ||
                        (PlexMediaItem.normalizeSortTitle(it.grandparentTitle ?? '').toLowerCase().contains(lowerStrippedQ));
        final pMatch = (it.parentTitle?.toLowerCase().contains(lowerQ) ?? false) ||
                       (PlexMediaItem.normalizeSortTitle(it.parentTitle ?? '').toLowerCase().contains(lowerStrippedQ));
        if (!titleMatch && !gpMatch && !pMatch) {
          continue;
        }
      }

      filtered.add(it);
    }

    return filtered;
  }

  Future<PlexMediaItem?> getMovieTrailer(

    String ratingKey, {

    String? guid,

    String? userToken,

  }) async {

    // 1. Try local server extras endpoint: /library/metadata/$ratingKey/extras

    try {

      final url = Uri.parse('$baseUrl/library/metadata/$ratingKey/extras');

      final response = await _client.get(url, headers: _headers);

      if (response.statusCode == 200) {

        final data = jsonDecode(response.body) as Map<String, dynamic>;

        final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

        final metadata = (container['Metadata'] as List<dynamic>?) ??

            (container['Video'] as List<dynamic>?) ??

            (container['Extra'] as List<dynamic>?) ??

            [];

        for (final m in metadata) {

          final map = m as Map<String, dynamic>;

          final extraType = map['extraType']?.toString();

          final subtype = map['subtype']?.toString().toLowerCase();

          final title = (map['title']?.toString() ?? '').toLowerCase();

          if (extraType == '1' || subtype == 'trailer' || title.contains('trailer') || title.contains('teaser')) {

            final item = PlexMediaItem.fromJson(map);

            if (item.partKey == null || item.partKey!.isEmpty) {

              try {

                final full = await getItemMetadata(item.ratingKey);

                if (full.partKey != null && full.partKey!.isNotEmpty) {

                  return full;

                }

              } catch (_) {}

            }

            return item;

          }

        }

      }

    } catch (_) {}



    // 2. Try /library/metadata/$ratingKey?includeExtras=1

    try {

      final url = Uri.parse('$baseUrl/library/metadata/$ratingKey?includeExtras=1');

      final response = await _client.get(url, headers: _headers);

      if (response.statusCode == 200) {

        final data = jsonDecode(response.body) as Map<String, dynamic>;

        final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

        final metadataList = container['Metadata'] as List<dynamic>? ?? [];

        if (metadataList.isNotEmpty) {

          final itemMap = metadataList.first as Map<String, dynamic>;

          final extrasList = (itemMap['Extras'] as Map<String, dynamic>?)?['Metadata'] as List<dynamic>? ??

              (itemMap['Extras'] as List<dynamic>?) ??

              (itemMap['Extra'] as List<dynamic>?) ??

              [];

          for (final ex in extrasList) {

            final map = ex as Map<String, dynamic>;

            final extraType = map['extraType']?.toString();

            final subtype = map['subtype']?.toString().toLowerCase();

            final title = (map['title']?.toString() ?? '').toLowerCase();

            if (extraType == '1' || subtype == 'trailer' || title.contains('trailer') || title.contains('teaser')) {

              final item = PlexMediaItem.fromJson(map);

              if (item.partKey == null || item.partKey!.isEmpty) {

                try {

                  final full = await getItemMetadata(item.ratingKey);

                  if (full.partKey != null && full.partKey!.isNotEmpty) {

                    return full;

                  }

                } catch (_) {}

              }

              return item;

            }

          }

        }

      }

    } catch (_) {}



    // 3. Fallback: Plex Discover metadata extras

    final tokenToUse = (userToken != null && userToken.isNotEmpty) ? userToken : token;

    if (tokenToUse.isNotEmpty && guid != null && guid.startsWith('plex://')) {

      try {

        final discoverKey = guid.replaceFirst('plex://', '');

        final discUrl = Uri.parse('https://discover.provider.plex.tv/library/metadata/$discoverKey?includeExtras=1');

        final discRes = await _client.get(discUrl, headers: {

          'Accept': 'application/json',

          'X-Plex-Token': tokenToUse,

        });

        if (discRes.statusCode == 200) {

          final data = jsonDecode(discRes.body) as Map<String, dynamic>;

          final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};

          final meta = container['Metadata'] as List<dynamic>? ?? [];

          if (meta.isNotEmpty) {

            final itemMap = meta.first as Map<String, dynamic>;

            final extras = (itemMap['Extras'] as Map<String, dynamic>?)?['Metadata'] as List<dynamic>? ??

                (itemMap['Extras'] as List<dynamic>?) ??

                [];

            for (final ex in extras) {

              final map = ex as Map<String, dynamic>;

              final extraType = map['extraType']?.toString();

              final subtype = map['subtype']?.toString().toLowerCase();

              final title = (map['title']?.toString() ?? '').toLowerCase();

              if (extraType == '1' || subtype == 'trailer' || title.contains('trailer') || title.contains('teaser')) {

                return PlexMediaItem.fromJson(map);

              }

            }

          }

        }

      } catch (_) {}

    }



    return null;

  }



  Future<String?> resolveDiscoverRatingKey(PlexMediaItem item, String userToken) async {

    // 0. For episodes or seasons, try to get the parent show's Discover key directly

    if (item.isEpisode || item.isSeason || item.grandparentRatingKey != null || item.parentRatingKey != null) {

      if (item.grandparentGuid != null && item.grandparentGuid!.contains('plex://show/')) {

        final seg = item.grandparentGuid!.split('?').first.split('/').last;

        if (RegExp(r'^[a-f0-9]{24}$', caseSensitive: false).hasMatch(seg)) {

          return seg;

        }

      }

      final showKey = item.grandparentRatingKey ?? item.parentRatingKey;

      if (showKey != null && showKey.isNotEmpty && !server.isJellyfin) {

        try {

          final showItem = await getItemMetadata(showKey);

          if (showItem.guid != null && showItem.guid!.contains('plex://')) {

            final seg = showItem.guid!.split('?').first.split('/').last;

            if (RegExp(r'^[a-f0-9]{24}$', caseSensitive: false).hasMatch(seg)) {

              return seg;

            }

          }

        } catch (_) {}

      }

    }



    // 1. If ratingKey is already a 24-character hex string (Discover ID), return directly

    // ONLY if item is NOT an episode or season (since Discover episodes cannot be watchlisted)

    if (!item.isEpisode && !item.isSeason && RegExp(r'^[a-f0-9]{24}$', caseSensitive: false).hasMatch(item.ratingKey)) {

      return item.ratingKey;

    }



    // 2. If guid is plex://movie/{key} or plex://show/{key} (ignore plex://episode/)

    if (item.guid != null && item.guid!.contains('plex://') && !item.guid!.contains('plex://episode/')) {

      final segment = item.guid!.split('?').first.split('/').last;

      if (RegExp(r'^[a-f0-9]{24}$', caseSensitive: false).hasMatch(segment)) {

        return segment;

      }

    }



    // 3. For episodes or seasons, target the series name

    final searchTitle = (item.isEpisode && item.grandparentTitle != null && item.grandparentTitle!.isNotEmpty)

        ? item.grandparentTitle!

        : (item.isSeason && item.parentTitle != null && item.parentTitle!.isNotEmpty)

            ? item.parentTitle!

            : item.title;



    final targetType = (item.isEpisode || item.isSeason || item.isShow) ? 'show' : (item.isMovie ? 'movie' : null);



    // 4. Search Discover by title and match year

    final tokensToTry = [

      if (userToken.isNotEmpty) userToken,

      if (token.isNotEmpty && token != userToken) token,

    ];



    for (final t in tokensToTry) {

      try {

        final q = Uri.encodeComponent(searchTitle);

        final tokenParam = Uri.encodeComponent(t);

        final typeParam = targetType == 'movie' ? '&type=1' : (targetType == 'show' ? '&type=2' : '');

        final url = Uri.parse('https://discover.provider.plex.tv/library/search?query=$q&X-Plex-Token=$tokenParam$typeParam');

        final res = await _client.get(url, headers: {

          'Accept': 'application/json',

          'X-Plex-Token': t,

        }).timeout(const Duration(seconds: 5));



        if (res.statusCode == 200) {

          final data = jsonDecode(res.body) as Map<String, dynamic>;

          final mc = data['MediaContainer'] as Map<String, dynamic>? ?? {};

          final List<dynamic> meta = [];

          if (mc['Metadata'] is List) meta.addAll(mc['Metadata'] as List);

          if (mc['SearchResults'] is List) meta.addAll(mc['SearchResults'] as List);

          if (mc['Hub'] is List) {

            for (final h in mc['Hub'] as List) {

              if (h is Map && h['Metadata'] is List) {

                meta.addAll(h['Metadata'] as List);

              }

            }

          }



          for (final m in meta) {

            if (m is! Map<String, dynamic>) continue;

            final map = m;

            if (targetType != null && map['type'] != null && map['type'].toString().toLowerCase() != targetType) {

              continue;

            }

            final mTitle = map['title']?.toString().toLowerCase().trim();

            final mYear = (map['year'] is num) ? (map['year'] as num).toInt() : int.tryParse(map['year']?.toString() ?? '');

            if (mTitle == searchTitle.toLowerCase().trim()) {

              if (item.isEpisode || item.year == null || mYear == null || item.year == mYear) {

                final key = map['ratingKey']?.toString() ?? map['id']?.toString();

                if (key != null && key.isNotEmpty) return key;

              }

            }

          }

          for (final m in meta) {

            if (m is! Map<String, dynamic>) continue;

            final map = m;

            if (targetType != null && map['type'] != null && map['type'].toString().toLowerCase() != targetType) {

              continue;

            }

            final firstKey = map['ratingKey']?.toString() ?? map['id']?.toString();

            if (firstKey != null && firstKey.isNotEmpty) return firstKey;

          }

        }

      } catch (_) {}

    }



    return null;

  }



  Future<bool> isInWatchlist({

    required PlexMediaItem item,

    required String userToken,

  }) async {

    final targetItem = (item.isEpisode || item.isSeason)

        ? PlexMediaItem(

            ratingKey: item.grandparentRatingKey ?? item.parentRatingKey ?? item.ratingKey,

            key: '/library/metadata/${item.grandparentRatingKey ?? item.parentRatingKey ?? item.ratingKey}',

            title: item.grandparentTitle ?? item.parentTitle ?? item.title,

            type: 'show',

            year: item.year,

            thumb: item.grandparentThumb ?? item.parentThumb ?? item.thumb,

          )

        : item;



    if (server.isJellyfin) {

      try {

        final watchlist = await _jfService.getWatchlist();

        final keysToCheck = {

          targetItem.ratingKey,

          if (targetItem.grandparentRatingKey != null) targetItem.grandparentRatingKey!,

          if (targetItem.parentRatingKey != null) targetItem.parentRatingKey!,

        };

        final checkTitle = targetItem.title.toLowerCase().trim();

        final showTitle = targetItem.grandparentTitle?.toLowerCase().trim();

        return watchlist.any((w) =>

            keysToCheck.contains(w.ratingKey) ||

            (checkTitle.isNotEmpty && w.title.toLowerCase().trim() == checkTitle) ||

            (showTitle != null && showTitle.isNotEmpty && w.title.toLowerCase().trim() == showTitle));

      } catch (_) {

        return false;

      }

    }

    try {

      final watchlist = await getWatchlist(userToken: userToken, clientId: '');

      final discoverKey = await resolveDiscoverRatingKey(targetItem, userToken);



      final checkTitle = targetItem.title.toLowerCase().trim();



      for (final w in watchlist) {

        if (discoverKey != null && w.ratingKey == discoverKey) return true;

        if (targetItem.guid != null && w.guid != null && targetItem.guid!.split('?').first == w.guid!.split('?').first) return true;

        if (w.title.toLowerCase().trim() == checkTitle) {

          if (targetItem.year == null || w.year == null || targetItem.year == w.year) {

            return true;

          }

        }

      }

    } catch (_) {}

    return false;

  }



  Future<List<PlexMediaItem>> getWatchlist({

    required String userToken,

    required String clientId,

  }) async {

    if (server.isJellyfin) {

      final items = await _jfService.getWatchlist();

      return items

          .map((it) => it.copyWith(server: server, serverId: server.clientIdentifier))

          .toList();

    }

    if (_cachedWatchlist != null &&

        _cachedWatchlistTime != null &&

        DateTime.now().difference(_cachedWatchlistTime!).inSeconds < 60) {

      return _cachedWatchlist!;

    }

    final tokensToTry = [

      if (userToken.isNotEmpty) userToken,

      if (token.isNotEmpty && token != userToken) token,

    ];



    for (final t in tokensToTry) {

      final tokenParam = Uri.encodeComponent(t);

      final headers = {

        'Accept': 'application/json',

        'X-Plex-Token': t,

        'X-Plex-Product': PlixDeviceHelper.clientName,

        'X-Plex-Platform': PlixDeviceHelper.clientPlatform,

        'X-Plex-Device': PlixDeviceHelper.clientDevice,

        'X-Plex-Device-Name': PlixDeviceHelper.deviceName,

        'X-Plex-Version': UpdateService.currentVersion,

        if (clientId.isNotEmpty) 'X-Plex-Client-Identifier': clientId,

      };



      final defaultUrls = [

        'https://discover.provider.plex.tv/library/sections/watchlist/all?includeCollections=1&includeExternalMedia=1&sort=watchlistedAt:desc&X-Plex-Token=$tokenParam',

        'https://discover.provider.plex.tv/library/sections/watchlist/all?includeCollections=1&includeExternalMedia=1&X-Plex-Token=$tokenParam',

        'https://discover.provider.plex.tv/library/sections/watchlist/all?X-Plex-Token=$tokenParam',

        'https://discover.provider.plex.tv/library/sections/watchlist/all?includeAdvanced=1&includeMeta=1&X-Plex-Token=$tokenParam',

        'https://metadata.provider.plex.tv/library/sections/watchlist/all?includeCollections=1&includeExternalMedia=1&X-Plex-Token=$tokenParam',

        'https://metadata.provider.plex.tv/library/sections/watchlist/all?X-Plex-Token=$tokenParam',

        '$baseUrl/library/sections/watchlist/all?X-Plex-Token=$tokenParam',

      ];

      final candidateUrls = _resolvedWatchlistEndpoint != null

          ? [_resolvedWatchlistEndpoint!.replaceFirst(RegExp(r'X-Plex-Token=[^&]+'), 'X-Plex-Token=$tokenParam')]

          : defaultUrls;



      for (final urlBase in candidateUrls) {

        try {

          const int pageSize = 100;

          int start = 0;

          int? totalSize;

          final List<PlexMediaItem> allParsed = [];



          while (true) {

            // Append pagination params; urlBase already has '?' so use '&'

            final separator = urlBase.contains('?') ? '&' : '?';

            final pagedUrl = Uri.parse(

              '$urlBase${separator}X-Plex-Container-Start=$start&X-Plex-Container-Size=$pageSize',

            );

            final response = await _client.get(pagedUrl, headers: headers).timeout(const Duration(seconds: 10));

            if (response.statusCode != 200) break;



            final data = jsonDecode(response.body) as Map<String, dynamic>;

            final container = data['MediaContainer'] as Map<String, dynamic>? ?? {};



            // Capture totalSize from first page

            totalSize ??= (container['totalSize'] as num?)?.toInt() ??

                (container['size'] as num?)?.toInt();



            final List<dynamic> rawList = [];

            if (container['Metadata'] is List) {

              rawList.addAll(container['Metadata'] as List);

            } else if (container['Metadata'] is Map) {

              rawList.add(container['Metadata']);

            }

            if (rawList.isEmpty && container['Video'] is List) {

              rawList.addAll(container['Video'] as List);

            } else if (rawList.isEmpty && container['Video'] is Map) {

              rawList.add(container['Video']);

            }

            if (rawList.isEmpty && container['Directory'] is List) {

              rawList.addAll(container['Directory'] as List);

            } else if (rawList.isEmpty && container['Directory'] is Map) {

              rawList.add(container['Directory']);

            }

            if (rawList.isEmpty && container['Hub'] is List) {

              for (final hub in container['Hub'] as List) {

                if (hub is Map && hub['Metadata'] is List) {

                  rawList.addAll(hub['Metadata'] as List);

                }

              }

            }



            for (final m in rawList) {

              try {

                if (m is Map<String, dynamic>) {

                  final map = Map<String, dynamic>.from(m);

                  final thumbStr = map['thumb']?.toString();

                  if (thumbStr != null && thumbStr.isNotEmpty && !thumbStr.startsWith('http')) {

                    map['thumb'] = 'https://discover.provider.plex.tv$thumbStr?X-Plex-Token=$tokenParam';

                  }

                  final artStr = map['art']?.toString();

                  if (artStr != null && artStr.isNotEmpty && !artStr.startsWith('http')) {

                    map['art'] = 'https://discover.provider.plex.tv$artStr?X-Plex-Token=$tokenParam';

                  }

                  final gpThumb = map['grandparentThumb']?.toString();

                  if (gpThumb != null && gpThumb.isNotEmpty && !gpThumb.startsWith('http')) {

                    map['grandparentThumb'] = 'https://discover.provider.plex.tv$gpThumb?X-Plex-Token=$tokenParam';

                  }

                  allParsed.add(PlexMediaItem.fromJson(map));

                }

              } catch (_) {}

            }



            // Stop if page was empty, or if we've reached/exceeded known total

            if (rawList.isEmpty) break;

            if (totalSize != null && allParsed.length >= totalSize) break;

            if (totalSize == null && rawList.length < pageSize) break;



            start += rawList.length;

          }



          _resolvedWatchlistEndpoint = urlBase;

          final result = allParsed

              .map((it) => it.copyWith(server: server, serverId: server.clientIdentifier))

              .toList();

          _cachedWatchlist = result;

          _cachedWatchlistTime = DateTime.now();

          if (allParsed.isNotEmpty) {

            _imageToken = t;

          }

          return result;

        } catch (_) {}

      }

    }



    return [];

  }





  Future<PlexMediaItem> resolveWatchlistItem(
    PlexMediaItem watchlistItem, {
    List<PlexServer>? servers,
    PlexServerService? serverService,
    PlexAuthService? authService,
  }) async {
    final cacheKey = watchlistItem.guid?.isNotEmpty == true
        ? watchlistItem.guid!
        : watchlistItem.ratingKey;
    await loadPersistedWatchlistCache();
    if (_resolvedWatchlistCache.containsKey(cacheKey)) {
      final cached = _resolvedWatchlistCache[cacheKey]!;
      if (cached.ratingKey != watchlistItem.ratingKey &&
          (cached.server?.activeConnectionUri?.isNotEmpty ?? false)) {
        return cached;
      }
    }

    // If it is already a local server item with a validated connection URI:
    final hasActiveServer = (watchlistItem.server?.activeConnectionUri?.isNotEmpty ?? false) ||
        (server.activeConnectionUri?.isNotEmpty ?? false);
    final isPlexLocal = int.tryParse(watchlistItem.ratingKey) != null &&
        watchlistItem.server?.isJellyfin != true &&
        hasActiveServer;
    final isJellyfinLocal = (watchlistItem.server?.isJellyfin ?? false) &&
        (watchlistItem.server?.activeConnectionUri?.isNotEmpty ?? false) &&
        (watchlistItem.partKey?.isNotEmpty ?? false);
    if (isPlexLocal || isJellyfinLocal) {
      _persistResolvedItem(cacheKey, watchlistItem);
      return watchlistItem;
    }

    final candidateServers = <PlexServer>[];
    final seenIds = <String>{};

    void addServer(PlexServer? s) {
      if (s != null && seenIds.add(s.clientIdentifier)) {
        if (s.clientIdentifier == server.clientIdentifier &&
            server.activeConnectionUri != null &&
            server.activeConnectionUri!.isNotEmpty) {
          s.activeConnectionUri = server.activeConnectionUri;
        }
        candidateServers.add(s);
      }
    }

    addServer(server);
    addServer(watchlistItem.server);
    if (servers != null) {
      for (final s in servers) {
        addServer(s);
      }
    } else if (serverService != null) {
      try {
        final cached = await serverService.getCachedPlexServers();
        for (final s in cached) {
          addServer(s);
        }
        final jf = await serverService.getSavedJellyfinServers();
        for (final s in jf) {
          addServer(s);
        }
      } catch (_) {}
    }

    String norm(String str) => str.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    String cleanGuid(String g) => g.trim().toLowerCase().split('?').first;

    final targetTitle = watchlistItem.title.trim();
    final targetNormTitle = norm(targetTitle);
    final targetYear = watchlistItem.year;
    final targetGuids = <String>{
      if (watchlistItem.guid != null && watchlistItem.guid!.isNotEmpty)
        cleanGuid(watchlistItem.guid!),
      for (final g in watchlistItem.guids)
        if (g.isNotEmpty) cleanGuid(g),
    };

    Future<PlexMediaItem?> checkServer(PlexServer srv) async {
      if (srv.activeConnectionUri == null || srv.activeConnectionUri!.isEmpty) return null;
      try {
        final srvService = PlexMediaService(server: srv);

        // Direct Plex Media Server GUID lookup (fast path ~50ms)
        if (!srv.isJellyfin && targetGuids.isNotEmpty) {
          for (final tg in targetGuids) {
            try {
              final guidUrl = Uri.parse(
                '${srv.activeConnectionUri}/library/all?guid=${Uri.encodeComponent(tg)}&X-Plex-Token=${srv.accessToken}',
              );
              final guidResp = await _client.get(guidUrl, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 3));
              if (guidResp.statusCode == 200) {
                final guidData = jsonDecode(guidResp.body) as Map<String, dynamic>;
                final mc = guidData['MediaContainer'] as Map<String, dynamic>? ?? {};
                final md = mc['Metadata'] as List<dynamic>? ?? [];
                if (md.isNotEmpty) {
                  final matchedItem = PlexMediaItem.fromJson(md.first as Map<String, dynamic>);
                  try {
                    final localFull = await srvService.getItemMetadata(matchedItem.ratingKey);
                    return localFull.copyWith(server: srv, serverId: srv.clientIdentifier);
                  } catch (_) {
                    return matchedItem.copyWith(server: srv, serverId: srv.clientIdentifier);
                  }
                }
              }
            } catch (_) {}
          }
        }

        bool isMatchCandidate(PlexMediaItem r) {
          final isSameType = (watchlistItem.isMovie && r.isMovie) ||
              (watchlistItem.isShow && r.isShow);
          if (!isSameType) return false;

          // 1. GUID Match
          final rGuids = <String>{
            if (r.guid != null && r.guid!.isNotEmpty) cleanGuid(r.guid!),
            for (final g in r.guids)
              if (g.isNotEmpty) cleanGuid(g),
          };

          if (targetGuids.isNotEmpty && rGuids.isNotEmpty) {
            if (targetGuids.any((tg) => rGuids.contains(tg))) {
              return true;
            }
          }

          // 2. Normalized Title + Year Match
          final rNormTitle = norm(r.title);
          final rYear = r.year;
          final isYearClose = targetYear == null ||
              rYear == null ||
              (targetYear - rYear).abs() <= 1;

          if (targetNormTitle == rNormTitle && isYearClose) {
            return true;
          } else if (isYearClose) {
            if (targetNormTitle.contains(rNormTitle) || rNormTitle.contains(targetNormTitle)) {
              return true;
            }
            Set<String> toTokens(String s) => s
                .toLowerCase()
                .replaceAll(RegExp(r'[^a-z0-9\s]'), '')
                .split(RegExp(r'\s+'))
                .where((w) => w.length >= 3)
                .toSet();
            final wTokens = toTokens(watchlistItem.title);
            final rTokens = toTokens(r.title);
            if (wTokens.isNotEmpty && rTokens.isNotEmpty) {
              final common = wTokens.intersection(rTokens);
              if (common.length == wTokens.length || common.length == rTokens.length) {
                return true;
              }
            }
          }
          return false;
        }

        String? suffix;
        String? prefix;
        final separators = [':', ' - ', '('];
        for (final sep in separators) {
          if (targetTitle.contains(sep)) {
            final parts = targetTitle.split(sep);
            final p = parts.first.trim();
            final s = parts.last.trim().replaceAll(')', '').trim();
            if (s.isNotEmpty && s.length >= 3 && s.toLowerCase() != targetTitle.toLowerCase()) {
              suffix = s;
            }
            if (p.isNotEmpty && p.length >= 3 && p.toLowerCase() != targetTitle.toLowerCase()) {
              prefix = p;
            }
            break;
          }
        }

        List<PlexMediaItem> searchResults = [];
        if (suffix != null || prefix != null) {
          final queries = <String>[
            targetTitle,
            if (suffix != null) suffix,
            if (prefix != null && prefix != suffix) prefix,
          ];
          final searchFutures = await Future.wait(
            queries.map((q) => srvService.search(q, includeStreams: false, limit: 15).catchError((_) => <PlexMediaItem>[])),
          );
          final seenKeys = <String>{};
          for (final list in searchFutures) {
            for (final item in list) {
              if (seenKeys.add(item.ratingKey)) {
                searchResults.add(item);
              }
            }
          }
        } else {
          searchResults = await srvService.search(targetTitle, includeStreams: false, limit: 15);
        }

        for (final r in searchResults) {
          if (isMatchCandidate(r)) {
            try {
              final localFull = await srvService.getItemMetadata(r.ratingKey);
              return localFull.copyWith(server: srv, serverId: srv.clientIdentifier);
            } catch (_) {
              return r.copyWith(server: srv, serverId: srv.clientIdentifier);
            }
          }
        }
      } catch (_) {}
      return null;
    }

    // Prioritize candidate server order: if it's a Plex cloud item, check Plex servers first
    final isPlexWatchlist = watchlistItem.server?.isJellyfin != true &&
        int.tryParse(watchlistItem.ratingKey) == null;
    if (isPlexWatchlist) {
      candidateServers.sort((a, b) {
        if (!a.isJellyfin && b.isJellyfin) return -1;
        if (a.isJellyfin && !b.isJellyfin) return 1;
        return 0;
      });
    }

    // PHASE 1: Fast path - immediately check already-connected online servers in parallel
    final verified = candidateServers
        .where((s) => s.activeConnectionUri != null && s.activeConnectionUri!.isNotEmpty)
        .toList();
    if (verified.isNotEmpty) {
      final matches = await Future.wait(verified.map((s) => checkServer(s)));
      for (final match in matches) {
        if (match != null) {
          _persistResolvedItem(cacheKey, match);
          return match;
        }
      }
    }

    // PHASE 2: Only if not found on online servers, test unverified candidate servers in parallel
    if (serverService != null) {
      final unverified = candidateServers
          .where((s) => s.activeConnectionUri == null || s.activeConnectionUri!.isEmpty)
          .toList();
      if (unverified.isNotEmpty) {
        await Future.wait(
          unverified.map((s) async {
            try {
              await serverService
                  .testAndResolveBestConnection(s, fallbackToFirstCandidate: true)
                  .timeout(const Duration(milliseconds: 1000));
            } catch (_) {}
          }),
        );

        final nowVerified = unverified
            .where((s) => s.activeConnectionUri != null && s.activeConnectionUri!.isNotEmpty)
            .toList();
        if (nowVerified.isNotEmpty) {
          final matches = await Future.wait(nowVerified.map((s) => checkServer(s)));
          for (final match in matches) {
            if (match != null) {
              _persistResolvedItem(cacheKey, match);
              return match;
            }
          }
        }
      }
    }

    return watchlistItem;
  }

  Future<bool> addToWatchlist({

    required PlexMediaItem item,

    required String userToken,

  }) async {

    final targetItem = (item.isEpisode || item.isSeason)

        ? PlexMediaItem(

            ratingKey: item.grandparentRatingKey ?? item.parentRatingKey ?? item.ratingKey,

            key: '/library/metadata/${item.grandparentRatingKey ?? item.parentRatingKey ?? item.ratingKey}',

            title: item.grandparentTitle ?? item.parentTitle ?? item.title,

            type: 'show',

            year: item.year,

            thumb: item.grandparentThumb ?? item.parentThumb ?? item.thumb,

          )

        : item;



    if (server.isJellyfin) {

      _cachedWatchlist = null;

      return _jfService.addToWatchlist(targetItem.ratingKey);

    }

    final discoverKey = await resolveDiscoverRatingKey(targetItem, userToken);

    if (discoverKey == null || discoverKey.isEmpty) return false;



    final tokensToTry = [

      if (userToken.isNotEmpty) userToken,

      if (token.isNotEmpty && token != userToken) token,

    ];



    for (final t in tokensToTry) {

      try {

        final tokenParam = Uri.encodeComponent(t);

        final url = Uri.parse('https://discover.provider.plex.tv/actions/addToWatchlist?ratingKey=$discoverKey&X-Plex-Token=$tokenParam');

        final res = await _client.put(url, headers: {

          'Accept': 'application/json',

          'X-Plex-Token': t,

        }).timeout(const Duration(seconds: 6));

        if (res.statusCode >= 200 && res.statusCode < 300) {

          return true;

        }

      } catch (_) {}

    }

    return false;

  }



  Future<bool> removeFromWatchlist({

    required PlexMediaItem item,

    required String userToken,

  }) async {

    final targetItem = (item.isEpisode || item.isSeason)

        ? PlexMediaItem(

            ratingKey: item.grandparentRatingKey ?? item.parentRatingKey ?? item.ratingKey,

            key: '/library/metadata/${item.grandparentRatingKey ?? item.parentRatingKey ?? item.ratingKey}',

            title: item.grandparentTitle ?? item.parentTitle ?? item.title,

            type: 'show',

            year: item.year,

            thumb: item.grandparentThumb ?? item.parentThumb ?? item.thumb,

          )

        : item;



    if (server.isJellyfin) {

      _cachedWatchlist = null;

      return _jfService.removeFromWatchlist(targetItem.ratingKey);

    }

    final discoverKey = await resolveDiscoverRatingKey(targetItem, userToken);

    if (discoverKey == null || discoverKey.isEmpty) return false;



    final tokensToTry = [

      if (userToken.isNotEmpty) userToken,

      if (token.isNotEmpty && token != userToken) token,

    ];



    for (final t in tokensToTry) {

      try {

        final tokenParam = Uri.encodeComponent(t);

        final url = Uri.parse('https://discover.provider.plex.tv/actions/removeFromWatchlist?ratingKey=$discoverKey&X-Plex-Token=$tokenParam');

        final res = await _client.put(url, headers: {

          'Accept': 'application/json',

          'X-Plex-Token': t,

        }).timeout(const Duration(seconds: 6));

        if (res.statusCode >= 200 && res.statusCode < 300) {

          return true;

        }

      } catch (_) {}

    }

    return false;

  }



  Future<String?> fetchThemeMusicUrl(String itemId) async {

    if (server.isJellyfin) {

      return _jfService.fetchThemeMusicUrl(itemId);

    }

    return null;

  }



  static String _toThreeLetterLang(String lang) {
    const map = {
      'en': 'eng', 'es': 'spa', 'fr': 'fra', 'de': 'deu', 'it': 'ita',
      'pt': 'por', 'nl': 'nld', 'pl': 'pol', 'ru': 'rus', 'ja': 'jpn',
      'ko': 'kor', 'zh': 'zho', 'ar': 'ara', 'hi': 'hin', 'tr': 'tur',
      'sv': 'swe', 'da': 'dan', 'no': 'nor', 'fi': 'fin', 'cs': 'ces',
      'el': 'ell', 'he': 'heb', 'hu': 'hun', 'ro': 'ron', 'th': 'tha',
      'vi': 'vie', 'id': 'ind', 'uk': 'ukr',
    };
    return map[lang.toLowerCase()] ?? lang;
  }

  Future<List<SubtitleSearchResult>> searchSubtitles({
    required String ratingKey,
    String language = 'en',
  }) async {
    if (server.isJellyfin) {
      return _jfService.searchSubtitles(itemId: ratingKey, language: language);
    }

    final List<SubtitleSearchResult> results = [];
    Future<void> doSearch(String langCode) async {
      try {
        final uri = Uri.parse('$baseUrl/library/metadata/$ratingKey/subtitles?language=$langCode&X-Plex-Token=$token');
        final response = await _client.get(uri, headers: _headers);
        if (response.statusCode == 200) {
          final body = response.body.trim();
          if (body.startsWith('{')) {
            final data = jsonDecode(body);
            final container = data['MediaContainer'] ?? {};
            final rawItems = container['Stream'] ?? container['SearchResult'] ?? container['Subtitle'] ?? [];
            final list = rawItems is List ? rawItems : (rawItems is Map ? [rawItems] : []);
            for (final item in list) {
              if (item is Map<String, dynamic>) {
                results.add(SubtitleSearchResult.fromPlexJson(item));
              }
            }
          }
        }
      } catch (_) {}
    }

    await doSearch(language);
    if (results.isEmpty && language.length == 2) {
      final lang3 = _toThreeLetterLang(language);
      if (lang3 != language) {
        await doSearch(lang3);
      }
    }
    return results;
  }



  Future<bool> downloadSubtitle({

    required String ratingKey,

    required SubtitleSearchResult subtitle,

  }) async {

    if (server.isJellyfin) {

      return _jfService.downloadSubtitle(itemId: ratingKey, subtitleId: subtitle.id);

    }



    try {

      final path = subtitle.key;

      final uri = path.startsWith('http')

          ? Uri.parse(path)

          : Uri.parse('$baseUrl${path.startsWith('/') ? path : '/$path'}');

      

      final queryParams = Map<String, String>.from(uri.queryParameters);

      if (!queryParams.containsKey('X-Plex-Token')) {

        queryParams['X-Plex-Token'] = token;

      }

      final finalUri = uri.replace(queryParameters: queryParams);

      final response = await _client.put(finalUri, headers: _headers);

      return response.statusCode == 200 || response.statusCode == 201;

    } catch (_) {

      return false;

    }

  }



  Future<String?> fetchRemoteSubtitleFile(SubtitleSearchResult subtitle, {String? ratingKey}) async {
    if (server.isJellyfin) {
      return _jfService.fetchDownloadedSubtitleContent(
        itemId: ratingKey ?? '',
        subtitle: subtitle,
      );
    }

    if (ratingKey != null && ratingKey.isNotEmpty) {
      final lang = subtitle.languageCode.toLowerCase();
      final lang3 = _toThreeLetterLang(subtitle.languageCode).toLowerCase();
      for (int attempt = 0; attempt < 4; attempt++) {
        if (attempt > 0) {
          await Future.delayed(const Duration(milliseconds: 600));
        }
        try {
          final latestItem = await getItemMetadata(ratingKey, refresh: true);
          final match = latestItem.subtitleStreams.where((s) =>
              s.languageCode.toLowerCase() == lang ||
              s.languageCode.toLowerCase() == lang3 ||
              s.language.toLowerCase() == subtitle.language.toLowerCase() ||
              (lang.length >= 2 && s.languageCode.toLowerCase().startsWith(lang.substring(0, 2)))
          ).lastOrNull;
          if (match != null && match.id.isNotEmpty) {
            final content = await fetchSubtitleContent(
              ratingKey: ratingKey,
              subtitleStreamId: match.id,
              streamKey: match.key,
              mediaSourceId: latestItem.partId,
            );
            if (content != null && content.isNotEmpty) {
              return content;
            }
          }
        } catch (_) {}
      }
    }

    try {
      final path = subtitle.key;
      final uri = path.startsWith('http')
          ? Uri.parse(path)
          : Uri.parse('$baseUrl${path.startsWith('/') ? path : '/$path'}');
      
      final queryParams = Map<String, String>.from(uri.queryParameters);
      if (!queryParams.containsKey('X-Plex-Token')) {
        queryParams['X-Plex-Token'] = token;
      }
      final finalUri = uri.replace(queryParameters: queryParams);
      final response = await _client.get(finalUri, headers: {'Accept': '*/*'});
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final body = JellyfinMediaService.decodeSubtitleBytes(response.bodyBytes);
        if (_isSubtitleContent(body)) {
          return body;
        }
      }
    } catch (_) {}
    return null;
  }

}

