import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../app_theme.dart';
import '../models/plex_media_item.dart';
import '../models/plex_server.dart';
import '../models/watch_together_models.dart';
import '../services/jellyfin_media_service.dart';
import '../services/jellyfin_syncplay_service.dart';
import '../services/plex_auth_service.dart';
import '../services/plex_media_service.dart';
import '../services/watch_together_service.dart';
import 'player_screen.dart';

class WatchTogetherLobbyScreen extends StatefulWidget {
  final PlexServer server;
  final String clientId;
  final List<PlexServer> allServers;
  final Set<String> favoritedServerIds;
  final PlexMediaItem? initialItem;

  const WatchTogetherLobbyScreen({
    super.key,
    required this.server,
    required this.clientId,
    this.allServers = const [],
    this.favoritedServerIds = const {},
    this.initialItem,
  });

  @override
  State<WatchTogetherLobbyScreen> createState() => _WatchTogetherLobbyScreenState();
}

class _WatchTogetherLobbyScreenState extends State<WatchTogetherLobbyScreen> {
  bool _isLoading = true;
  String? _statusMessage;
  List<WatchTogetherRoom> _rooms = [];
  List<JellyfinSyncPlayGroup> _jellyfinGroups = [];
  List<PlexFriend> _friends = [];
  final Set<int> _selectedFriendIds = {};
  int? _plexUserId;
  String _accountPlexToken = '';
  final FocusNode _startButtonFocusNode = FocusNode();
  bool _startButtonFocused = false;
  int _focusedFriendIndex = -1;
  final List<FocusNode> _friendFocusNodes = [];
  Timer? _roomsRefreshTimer;

  String get _fallbackPlexToken {
    for (final s in widget.allServers) {
      if (!s.isJellyfin && s.owned && s.accessToken.isNotEmpty) return s.accessToken;
    }
    if (!widget.server.isJellyfin && widget.server.accessToken.isNotEmpty) {
      return widget.server.accessToken;
    }
    for (final s in widget.allServers) {
      if (!s.isJellyfin && s.accessToken.isNotEmpty) return s.accessToken;
    }
    return '';
  }

  String get _plexToken => _accountPlexToken.isNotEmpty ? _accountPlexToken : _fallbackPlexToken;

  @override
  void initState() {
    super.initState();
    if (widget.initialItem == null) {
      WatchTogetherService.instance.acknowledgeInvites();
      _roomsRefreshTimer = Timer.periodic(const Duration(seconds: 10), (_) => _refreshRoomsQuietly());
    }
    _init();
  }

  @override
  void dispose() {
    _roomsRefreshTimer?.cancel();
    _startButtonFocusNode.dispose();
    for (final n in _friendFocusNodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _syncFriendFocusNodes(int count) {
    while (_friendFocusNodes.length < count) {
      _friendFocusNodes.add(FocusNode());
    }
    while (_friendFocusNodes.length > count) {
      _friendFocusNodes.removeLast().dispose();
    }
  }

  List<PlexServer> get _effectiveServers =>
      widget.allServers.isNotEmpty ? widget.allServers : [widget.server];

  List<PlexServer> get _favoritedPlexServers => _effectiveServers
      .where((s) =>
          !s.isJellyfin &&
          (widget.favoritedServerIds.isEmpty ||
              widget.favoritedServerIds.contains(s.clientIdentifier)))
      .toList();

  List<PlexServer> get _favoritedJellyfinServers => _effectiveServers
      .where((s) =>
          s.isJellyfin &&
          (widget.favoritedServerIds.isEmpty ||
              widget.favoritedServerIds.contains(s.clientIdentifier)))
      .toList();

  Future<void> _init() async {
    setState(() => _isLoading = true);
    final savedToken = await PlexAuthService().getSavedToken();
    if (savedToken != null && savedToken.isNotEmpty) {
      _accountPlexToken = savedToken;
    }
    final token = _plexToken;

    if (widget.initialItem != null) {
      if (token.isEmpty) {
        setState(() {
          _isLoading = false;
          _statusMessage = 'Sign in with Plex to use Watch Together.';
        });
        return;
      }
      await _fetchUserId(token);
      _friends = await WatchTogetherService.instance.getFriends(
        plexToken: token,
        clientId: widget.clientId,
      );
      _syncFriendFocusNodes(_friends.length);
    } else {
      WatchTogetherService.instance.acknowledgeInvites();
      if (token.isNotEmpty && _favoritedPlexServers.isNotEmpty) {
        await _fetchUserId(token);
        final allPlex = await WatchTogetherService.instance.getRooms(
          plexToken: token,
          clientId: widget.clientId,
        );
        final favPlexIds = _favoritedPlexServers.map((s) => s.clientIdentifier).toSet();
        _rooms = widget.favoritedServerIds.isEmpty
            ? allPlex
            : allPlex
                .where((r) => r.serverMachineId == null || favPlexIds.contains(r.serverMachineId))
                .toList();
      } else {
        _rooms = [];
      }
      final jfGroups = <JellyfinSyncPlayGroup>[];
      for (final jf in _favoritedJellyfinServers) {
        final groups = await JellyfinSyncPlayService.instance.listGroups(
          server: jf,
          clientId: widget.clientId,
        );
        jfGroups.addAll(groups);
      }
      _jellyfinGroups = jfGroups;
    }
    if (!mounted) return;
    setState(() => _isLoading = false);
  }

  Future<void> _refreshRoomsQuietly() async {
    if (!mounted || widget.initialItem != null || _isLoading) return;
    final token = _plexToken;
    List<WatchTogetherRoom> latestPlex = [];
    if (token.isNotEmpty && _favoritedPlexServers.isNotEmpty) {
      final allPlex = await WatchTogetherService.instance.getRooms(
        plexToken: token,
        clientId: widget.clientId,
      );
      final favPlexIds = _favoritedPlexServers.map((s) => s.clientIdentifier).toSet();
      latestPlex = widget.favoritedServerIds.isEmpty
          ? allPlex
          : allPlex
              .where((r) => r.serverMachineId == null || favPlexIds.contains(r.serverMachineId))
              .toList();
    }
    final latestJf = <JellyfinSyncPlayGroup>[];
    for (final jf in _favoritedJellyfinServers) {
      final groups = await JellyfinSyncPlayService.instance.listGroups(
        server: jf,
        clientId: widget.clientId,
      );
      latestJf.addAll(groups);
    }
    if (!mounted) return;
    setState(() {
      _rooms = latestPlex;
      _jellyfinGroups = latestJf;
    });
  }

  Future<void> _fetchUserId(String token) async {
    try {
      final resp = await http
          .get(Uri.parse('https://plex.tv/api/v2/user?X-Plex-Token=${Uri.encodeComponent(token)}'), headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        _plexUserId = (data['id'] as num?)?.toInt();
      }
    } catch (_) {}
  }

  Future<void> _createAndStart() async {
    final item = widget.initialItem;
    if (item == null) return;
    setState(() {
      _isLoading = true;
      _statusMessage = 'Creating Watch Together room...';
    });
    final sourceUri =
        'server://${widget.server.clientIdentifier}/com.plexapp.plugins.library/library/metadata/${item.ratingKey}';
    final room = await WatchTogetherService.instance.createRoom(
      plexToken: _plexToken,
      clientId: widget.clientId,
      sourceUri: sourceUri,
      title: item.displayTitle,
      userIds: _selectedFriendIds.isEmpty ? null : _selectedFriendIds.toList(),
    );
    if (!mounted) return;
    if (room == null) {
      setState(() {
        _isLoading = false;
        _statusMessage = 'Failed to create Watch Together room.';
      });
      return;
    }
    _launchPlayer(room, item, widget.server);
  }

  Future<void> _joinRoom(WatchTogetherRoom room) async {
    setState(() {
      _isLoading = true;
      _statusMessage = 'Joining ${room.title}...';
    });
    final machineId = room.serverMachineId;
    final rk = room.ratingKey;
    final targetServer = widget.allServers.firstWhere(
      (s) => s.clientIdentifier == machineId,
      orElse: () => widget.server,
    );
    PlexMediaItem? item;
    if (rk != null) {
      item = await PlexMediaService(server: targetServer).getItemMetadata(rk);
    }
    if (!mounted) return;
    if (item == null) {
      setState(() {
        _isLoading = false;
        _statusMessage = 'Could not load media for this Watch Together room.';
      });
      return;
    }
    _launchPlayer(room, item, targetServer);
  }

  Future<void> _joinJellyfinGroup(JellyfinSyncPlayGroup group) async {
    setState(() {
      _isLoading = true;
      _statusMessage = 'Joining ${group.groupName}...';
    });
    final session = JellyfinSyncPlaySession(
      server: group.server,
      clientId: widget.clientId,
      groupId: group.groupId,
    );
    JellyfinSyncPlayQueueInfo? queueInfo;
    final queueCompleter = Completer<JellyfinSyncPlayQueueInfo?>();
    final sub = session.onQueueUpdated.listen((q) {
      if (!queueCompleter.isCompleted && q.itemId != null && q.itemId!.isNotEmpty) {
        queueCompleter.complete(q);
      }
    });
    try {
      await session.connect();
      final joined = await JellyfinSyncPlayService.instance.joinGroup(
        server: group.server,
        clientId: widget.clientId,
        groupId: group.groupId,
      );
      if (!joined) {
        await sub.cancel();
        session.dispose();
        if (mounted) {
          setState(() {
            _isLoading = false;
            _statusMessage = 'Could not join ${group.groupName}.';
          });
        }
        return;
      }
      queueInfo = await queueCompleter.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () => null,
      );
    } catch (_) {}
    await sub.cancel();

    PlexMediaItem? item;
    if (queueInfo?.itemId != null && queueInfo!.itemId!.isNotEmpty) {
      item = await JellyfinMediaService(server: group.server).getItemMetadata(queueInfo.itemId!);
    }
    if (!mounted) {
      session.dispose();
      return;
    }
    if (item == null) {
      session.dispose();
      setState(() {
        _isLoading = false;
        _statusMessage = 'Could not load media for ${group.groupName}.';
      });
      return;
    }
    setState(() => _isLoading = false);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          item: item!,
          server: group.server,
          clientId: widget.clientId,
          jellyfinSyncPlayGroup: group,
          jellyfinSyncPlaySession: session,
          jellyfinSyncPlayInitialPositionMs: queueInfo?.startPositionMs ?? 0,
        ),
      ),
    );
  }

  Future<void> _closeRoom(WatchTogetherRoom room) async {
    setState(() {
      _isLoading = true;
      _statusMessage = 'Closing ${room.title}...';
    });
    final ok = await WatchTogetherService.instance.deleteRoom(
      plexToken: _plexToken,
      clientId: widget.clientId,
      roomId: room.id,
    );
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      if (ok) {
        WatchTogetherService.instance.removeRoomLocally(room.id);
        _rooms = _rooms.where((r) => r.id != room.id).toList();
        _statusMessage = null;
      } else {
        _statusMessage = 'Failed to close ${room.title}.';
      }
    });
  }

  void _launchPlayer(WatchTogetherRoom room, PlexMediaItem item, PlexServer server) {
    setState(() => _isLoading = false);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          item: item,
          server: server,
          clientId: widget.clientId,
          watchTogetherRoom: room,
          watchTogetherUserId: _plexUserId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isCreating = widget.initialItem != null;
    return Scaffold(
      backgroundColor: PlixTheme.background,
      appBar: AppBar(
        backgroundColor: PlixTheme.surface,
        foregroundColor: PlixTheme.textPrimary,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isCreating ? 'Watch Together: ${widget.initialItem!.displayTitle}' : 'Watch Together Rooms',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (isCreating)
              Text(
                'Invite Friends (Optional)',
                style: TextStyle(
                  color: PlixTheme.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.normal,
                ),
              ),
          ],
        ),
      ),
      body: _isLoading
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: PlixTheme.plexGold),
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 12),
                    Text(_statusMessage!, style: TextStyle(color: PlixTheme.textSecondary)),
                  ],
                ],
              ),
            )
          : isCreating
              ? _buildCreateView()
              : _buildJoinView(),
    );
  }

  Widget _buildCreateView() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _friends.isEmpty
                ? Center(
                    child: Text('No Plex friends found. You can still start a room.', style: TextStyle(color: PlixTheme.textSecondary)),
                  )
                : ListView.separated(
                    itemCount: _friends.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      final f = _friends[idx];
                      final selected = _selectedFriendIds.contains(f.id);
                      final isFocused = _focusedFriendIndex == idx;
                      return Focus(
                        focusNode: _friendFocusNodes[idx],
                        autofocus: idx == 0,
                        onFocusChange: (hasFocus) {
                          if (!mounted) return;
                          setState(() {
                            if (hasFocus) {
                              _focusedFriendIndex = idx;
                            } else if (_focusedFriendIndex == idx) {
                              _focusedFriendIndex = -1;
                            }
                          });
                        },
                        onKeyEvent: (node, event) {
                          if (event is KeyDownEvent &&
                              event.logicalKey == LogicalKeyboardKey.arrowRight) {
                            _startButtonFocusNode.requestFocus();
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          decoration: BoxDecoration(
                            color: isFocused
                                ? PlixTheme.plexGold.withOpacity(0.16)
                                : PlixTheme.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isFocused ? PlixTheme.plexGold : Colors.white10,
                              width: isFocused ? 2 : 1,
                            ),
                          ),
                          child: CheckboxListTile(
                            value: selected,
                            activeColor: PlixTheme.plexGold,
                            checkColor: Colors.black,
                            tileColor: Colors.transparent,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            title: Text(
                              f.title,
                              style: TextStyle(
                                color: isFocused ? PlixTheme.plexGold : PlixTheme.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: f.username.isNotEmpty
                                ? Text(f.username, style: TextStyle(color: PlixTheme.textMuted))
                                : null,
                            onChanged: (v) {
                              setState(() {
                                if (v == true) {
                                  _selectedFriendIds.add(f.id);
                                } else {
                                  _selectedFriendIds.remove(f.id);
                                }
                              });
                            },
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 16),
          Focus(
            focusNode: _startButtonFocusNode,
            autofocus: _friends.isEmpty,
            onFocusChange: (hasFocus) {
              if (mounted && _startButtonFocused != hasFocus) {
                setState(() => _startButtonFocused = hasFocus);
              }
            },
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent) {
                if ((event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                        event.logicalKey == LogicalKeyboardKey.arrowUp) &&
                    _friends.isNotEmpty) {
                  _friendFocusNodes.first.requestFocus();
                  return KeyEventResult.handled;
                }
                if (event.logicalKey == LogicalKeyboardKey.select ||
                    event.logicalKey == LogicalKeyboardKey.enter) {
                  _createAndStart();
                  return KeyEventResult.handled;
                }
              }
              return KeyEventResult.ignored;
            },
            child: GestureDetector(
              onTap: _createAndStart,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: double.infinity,
                height: 48,
                decoration: BoxDecoration(
                  color: _startButtonFocused ? PlixTheme.plexGold : PlixTheme.card,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: _startButtonFocused ? PlixTheme.plexGold : Colors.white24,
                    width: _startButtonFocused ? 2 : 1,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.groups_rounded,
                      color: _startButtonFocused ? Colors.black : PlixTheme.textPrimary,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Start Watch Together',
                      style: TextStyle(
                        color: _startButtonFocused ? Colors.black : PlixTheme.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildJoinView() {
    final hasPlex = _favoritedPlexServers.isNotEmpty;
    final hasJellyfin = _favoritedJellyfinServers.isNotEmpty;
    final showBothHeaders = hasPlex && hasJellyfin;

    if (_rooms.isEmpty && _jellyfinGroups.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.groups_rounded, color: PlixTheme.textMuted, size: 52),
            const SizedBox(height: 12),
            Text(
              _statusMessage ?? 'No active Watch Together rooms.',
              style: TextStyle(color: PlixTheme.textSecondary, fontSize: 16),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              autofocus: true,
              onPressed: _init,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Refresh'),
            ),
          ],
        ),
      );
    }

    bool autofocusAssigned = false;
    bool takeAutofocus() {
      if (autofocusAssigned) return false;
      autofocusAssigned = true;
      return true;
    }

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (showBothHeaders) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Plex Lobbies',
              style: TextStyle(
                color: PlixTheme.plexGold,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          if (_rooms.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: Text(
                'No active Plex lobbies.',
                style: TextStyle(color: PlixTheme.textSecondary),
              ),
            ),
        ],
        for (int i = 0; i < _rooms.length; i++) ...[
          Builder(builder: (context) {
            final r = _rooms[i];
            final isCreator = _plexUserId != null && r.createdBy == _plexUserId;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ListTile(
                tileColor: PlixTheme.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: Icon(Icons.groups_rounded, color: PlixTheme.plexGold, size: 32),
                title: Text(r.title, style: TextStyle(color: PlixTheme.textPrimary, fontWeight: FontWeight.bold)),
                subtitle: Text('${r.users.length} participant(s)', style: TextStyle(color: PlixTheme.textSecondary)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isCreator) ...[
                      _RoomActionButton(
                        label: 'Close',
                        focusedColor: Colors.redAccent,
                        focusedTextColor: Colors.white,
                        focusedBorderColor: Colors.white,
                        unfocusedTextColor: Colors.redAccent,
                        unfocusedBorderColor: Colors.redAccent.withOpacity(0.5),
                        onPressed: () => _closeRoom(r),
                      ),
                      const SizedBox(width: 10),
                    ],
                    _RoomActionButton(
                      label: 'Join',
                      autofocus: takeAutofocus(),
                      focusedColor: PlixTheme.plexGold,
                      focusedTextColor: Colors.black,
                      focusedBorderColor: PlixTheme.plexGold,
                      unfocusedTextColor: PlixTheme.textPrimary,
                      unfocusedBorderColor: Colors.white24,
                      onPressed: () => _joinRoom(r),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
        if (showBothHeaders) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Jellyfin Lobbies',
              style: TextStyle(
                color: PlixTheme.plexGold,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          if (_jellyfinGroups.isEmpty)
            Text(
              'No active Jellyfin lobbies.',
              style: TextStyle(color: PlixTheme.textSecondary),
            ),
        ],
        for (int i = 0; i < _jellyfinGroups.length; i++) ...[
          Builder(builder: (context) {
            final g = _jellyfinGroups[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ListTile(
                tileColor: PlixTheme.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: Icon(Icons.groups_rounded, color: PlixTheme.plexGold, size: 32),
                title: Text(g.groupName, style: TextStyle(color: PlixTheme.textPrimary, fontWeight: FontWeight.bold)),
                subtitle: Text(
                  '${g.server.name} · ${g.participants.length} participant(s) · ${g.state}',
                  style: TextStyle(color: PlixTheme.textSecondary),
                ),
                trailing: _RoomActionButton(
                  label: 'Join',
                  autofocus: takeAutofocus(),
                  focusedColor: PlixTheme.plexGold,
                  focusedTextColor: Colors.black,
                  focusedBorderColor: PlixTheme.plexGold,
                  unfocusedTextColor: PlixTheme.textPrimary,
                  unfocusedBorderColor: Colors.white24,
                  onPressed: () => _joinJellyfinGroup(g),
                ),
              ),
            );
          }),
        ],
      ],
    );
  }
}

class _RoomActionButton extends StatefulWidget {
  final String label;
  final bool autofocus;
  final Color focusedColor;
  final Color focusedTextColor;
  final Color focusedBorderColor;
  final Color unfocusedTextColor;
  final Color unfocusedBorderColor;
  final VoidCallback onPressed;

  const _RoomActionButton({
    required this.label,
    this.autofocus = false,
    required this.focusedColor,
    required this.focusedTextColor,
    required this.focusedBorderColor,
    required this.unfocusedTextColor,
    required this.unfocusedBorderColor,
    required this.onPressed,
  });

  @override
  State<_RoomActionButton> createState() => _RoomActionButtonState();
}

class _RoomActionButtonState extends State<_RoomActionButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (hasFocus) {
        if (mounted && _focused != hasFocus) {
          setState(() => _focused = hasFocus);
        }
      },
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          decoration: BoxDecoration(
            color: _focused ? widget.focusedColor : PlixTheme.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _focused ? widget.focusedBorderColor : widget.unfocusedBorderColor,
              width: _focused ? 2 : 1,
            ),
            boxShadow: _focused
                ? [
                    BoxShadow(
                      color: widget.focusedColor.withOpacity(0.45),
                      blurRadius: 10,
                    ),
                  ]
                : null,
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              color: _focused ? widget.focusedTextColor : widget.unfocusedTextColor,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }
}
