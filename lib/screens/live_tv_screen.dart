import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../app_theme.dart';
import '../models/live_tv_models.dart';
import '../models/plex_media_item.dart';
import '../models/plex_server.dart';
import '../services/jellyfin_media_service.dart';
import 'player_screen.dart';

class LiveTvScreen extends StatefulWidget {
  final List<PlexServer> jellyfinServers;
  final String clientId;

  const LiveTvScreen({
    super.key,
    required this.jellyfinServers,
    required this.clientId,
  });

  @override
  State<LiveTvScreen> createState() => _LiveTvScreenState();
}

class _LiveTvScreenState extends State<LiveTvScreen> {
  bool _isLoading = true;
  bool _isTuning = false;
  bool _supportsDvr = false;
  List<LiveTvChannel> _channels = [];
  Map<String, List<LiveTvProgram>> _programsByChannel = {};
  final Map<String, bool> _dvrByServerId = {};

  // Remembers the last column when passing over "No guide data" rows.
  // -1 = channel column, >= 0 = program column index.
  int _preferredProgramColumn = -1;
  final Map<int, FocusNode> _channelFocusNodes = {};
  final Map<int, FocusNode> _noGuideFocusNodes = {};
  final Map<int, Map<int, FocusNode>> _programFocusNodes = {};
  final ScrollController _verticalScrollController = ScrollController();

  FocusNode _getChannelNode(int row) =>
      _channelFocusNodes.putIfAbsent(row, () => FocusNode());

  FocusNode _getNoGuideNode(int row) =>
      _noGuideFocusNodes.putIfAbsent(row, () => FocusNode());

  FocusNode _getProgramNode(int row, int col) =>
      _programFocusNodes.putIfAbsent(row, () => {}).putIfAbsent(col, () => FocusNode());

  List<LiveTvProgram> _programsForRow(int row) {
    if (row < 0 || row >= _channels.length) return const [];
    final ch = _channels[row];
    return _programsByChannel[ch.id] ??
        (ch.currentProgram != null ? [ch.currentProgram!] : const <LiveTvProgram>[]);
  }

  void _moveVertical(int fromRow, int delta, {required bool fromChannelColumn}) {
    final targetRow = fromRow + delta;
    if (targetRow < 0 || targetRow >= _channels.length) return;
    if (fromChannelColumn) {
      _preferredProgramColumn = -1;
    }

    // Ensure the target row is scrolled into view before focusing (since ListView virtualizes rows).
    const double rowExtent = 59.0; // 58px row height + 1px divider
    if (_verticalScrollController.hasClients) {
      final position = _verticalScrollController.position;
      final rowTop = targetRow * rowExtent;
      final rowBottom = rowTop + rowExtent;
      final viewTop = position.pixels;
      final viewBottom = viewTop + position.viewportDimension;
      double? newOffset;
      if (rowTop < viewTop) {
        newOffset = rowTop.clamp(0.0, position.maxScrollExtent);
      } else if (rowBottom > viewBottom) {
        newOffset = (rowBottom - position.viewportDimension).clamp(0.0, position.maxScrollExtent);
      }
      if (newOffset != null && (newOffset - position.pixels).abs() > 0.5) {
        _verticalScrollController.jumpTo(newOffset);
      }
    }

    void focusTarget() {
      if (!mounted) return;
      if (fromChannelColumn) {
        _getChannelNode(targetRow).requestFocus();
        return;
      }
      final targetProgs = _programsForRow(targetRow);
      if (targetProgs.isEmpty) {
        _getNoGuideNode(targetRow).requestFocus();
        return;
      }
      final col = _preferredProgramColumn < 0
          ? 0
          : _preferredProgramColumn.clamp(0, targetProgs.length - 1);
      _getProgramNode(targetRow, col).requestFocus();
    }

    focusTarget();
    WidgetsBinding.instance.addPostFrameCallback((_) => focusTarget());
  }

  @override
  void dispose() {
    _verticalScrollController.dispose();
    for (final n in _channelFocusNodes.values) {
      n.dispose();
    }
    for (final n in _noGuideFocusNodes.values) {
      n.dispose();
    }
    for (final rowMap in _programFocusNodes.values) {
      for (final n in rowMap.values) {
        n.dispose();
      }
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadGuide();
  }

  Future<void> _loadGuide() async {
    setState(() => _isLoading = true);
    final allChannels = <LiveTvChannel>[];
    final progMap = <String, List<LiveTvProgram>>{};
    bool anyDvr = false;

    for (final srv in widget.jellyfinServers) {
      final jf = JellyfinMediaService(server: srv);
      final hasLive = await jf.hasLiveTvAccess();
      if (!hasLive) continue;
      final dvr = await jf.hasDvrSupport();
      _dvrByServerId[srv.clientIdentifier] = dvr;
      if (dvr) anyDvr = true;

      final channels = await jf.getLiveTvChannels();
      final programs = await jf.getLiveTvPrograms();
      allChannels.addAll(channels);
      for (final p in programs) {
        progMap.putIfAbsent(p.channelId, () => []).add(p);
      }
    }

    if (!mounted) return;
    setState(() {
      _channels = allChannels;
      _programsByChannel = progMap;
      _supportsDvr = anyDvr;
      _isLoading = false;
    });
  }

  Future<void> _playChannel(LiveTvChannel channel) async {
    if (_isTuning) return;
    setState(() => _isTuning = true);
    final progs = _programsByChannel[channel.id];
    LiveTvProgram? activeProg = channel.currentProgram;
    if (progs != null && progs.isNotEmpty) {
      activeProg = progs.firstWhere(
        (p) => p.isLiveNow,
        orElse: () => channel.currentProgram ?? progs.first,
      );
    }
    final enrichedChannel = LiveTvChannel(
      id: channel.id,
      name: channel.name,
      number: channel.number,
      imageUrl: channel.imageUrl,
      server: channel.server,
      currentProgram: activeProg,
    );

    final jf = JellyfinMediaService(server: channel.server);
    final info = await jf.getLiveTvStreamInfo(channel.id);
    final streamUrl = info.url ?? jf.buildLiveTvStreamUrl(channel.id);
    if (!mounted) return;
    setState(() => _isTuning = false);
    final dvr = _dvrByServerId[channel.server.clientIdentifier] ?? _supportsDvr;
    final item = PlexMediaItem(
      ratingKey: channel.id,
      key: '/Items/${channel.id}',
      title: activeProg?.name ?? channel.name,
      type: 'movie',
      summary: activeProg?.overview ?? '',
      server: channel.server,
      serverId: channel.server.clientIdentifier,
      partKey: '/Videos/${channel.id}/live.m3u8',
    );

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          item: item,
          server: channel.server,
          clientId: widget.clientId,
          isLiveTv: true,
          liveTvChannel: enrichedChannel,
          liveTvStreamUrl: streamUrl,
          liveTvStreamId: info.liveStreamId,
          liveTvSupportsDvr: dvr,
        ),
      ),
    );
  }

  Future<void> _promptScheduleRecording(LiveTvChannel channel, LiveTvProgram program) async {
    final dvr = _dvrByServerId[channel.server.clientIdentifier] ?? _supportsDvr;
    if (!dvr) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PlixTheme.surface,
        title: Text(
          'Schedule Recording?',
          style: TextStyle(color: PlixTheme.textPrimary, fontWeight: FontWeight.bold),
        ),
        content: Text(
          '${program.name}\n${_formatTimeRange(program.startDate, program.endDate)}',
          style: TextStyle(color: PlixTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: PlixTheme.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: PlixTheme.plexGold,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Record', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final ok = await JellyfinMediaService(server: channel.server).scheduleRecording(program.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ok ? 'Recording scheduled: ${program.name}' : 'Failed to schedule recording'),
            backgroundColor: ok ? PlixTheme.plexGold : Colors.redAccent,
          ),
        );
      }
    }
  }

  String _formatTimeRange(DateTime? start, DateTime? end) {
    if (start == null || end == null) return 'Live';
    String fmt(DateTime dt) {
      final local = dt.toLocal();
      final h = local.hour % 12 == 0 ? 12 : local.hour % 12;
      final m = local.minute.toString().padLeft(2, '0');
      final ampm = local.hour >= 12 ? 'PM' : 'AM';
      return '$h:$m $ampm';
    }
    return '${fmt(start)} - ${fmt(end)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: PlixTheme.background,
      appBar: AppBar(
        backgroundColor: PlixTheme.surface,
        foregroundColor: PlixTheme.textPrimary,
        title: const Text('Live TV Guide', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh Guide',
            onPressed: _loadGuide,
          ),
        ],
      ),
      body: Stack(
        children: [
          _isLoading
              ? Center(child: CircularProgressIndicator(color: PlixTheme.plexGold))
              : _channels.isEmpty
                  ? Center(
                      child: Text(
                        'No Live TV channels available.',
                        style: TextStyle(color: PlixTheme.textSecondary, fontSize: 16),
                      ),
                    )
                  : Container(
                      decoration: BoxDecoration(
                        color: PlixTheme.surface,
                        border: Border(
                          top: BorderSide(color: PlixTheme.cardBorder),
                          bottom: BorderSide(color: PlixTheme.cardBorder),
                        ),
                      ),
                      child: ListView.separated(
                        controller: _verticalScrollController,
                        padding: EdgeInsets.zero,
                        itemCount: _channels.length,
                        separatorBuilder: (_, __) => Divider(height: 1, thickness: 1, color: PlixTheme.cardBorder),
                        itemBuilder: (context, index) {
                          final ch = _channels[index];
                          final programs = _programsForRow(index);
                          return _ChannelGuideRow(
                            channel: ch,
                            programs: programs,
                            autofocusChannel: index == 0,
                            channelFocusNode: _getChannelNode(index),
                            noGuideFocusNode: _getNoGuideNode(index),
                            getProgramFocusNode: (col) => _getProgramNode(index, col),
                            onChannelFocused: () => _preferredProgramColumn = -1,
                            onProgramFocused: (col) => _preferredProgramColumn = col,
                            onMoveUpChannel: () => _moveVertical(index, -1, fromChannelColumn: true),
                            onMoveDownChannel: () => _moveVertical(index, 1, fromChannelColumn: true),
                            onMoveUpProgram: () => _moveVertical(index, -1, fromChannelColumn: false),
                            onMoveDownProgram: () => _moveVertical(index, 1, fromChannelColumn: false),
                            formatTimeRange: _formatTimeRange,
                            onPlayChannel: () => _playChannel(ch),
                            onSelectFutureProgram: (p) => _promptScheduleRecording(ch, p),
                          );
                        },
                      ),
                    ),
          if (_isTuning)
            Container(
              color: Colors.black.withOpacity(0.6),
              child: Center(
                child: CircularProgressIndicator(color: PlixTheme.plexGold),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChannelGuideRow extends StatelessWidget {
  final LiveTvChannel channel;
  final List<LiveTvProgram> programs;
  final bool autofocusChannel;
  final FocusNode channelFocusNode;
  final FocusNode noGuideFocusNode;
  final FocusNode Function(int col) getProgramFocusNode;
  final VoidCallback onChannelFocused;
  final ValueChanged<int> onProgramFocused;
  final VoidCallback onMoveUpChannel;
  final VoidCallback onMoveDownChannel;
  final VoidCallback onMoveUpProgram;
  final VoidCallback onMoveDownProgram;
  final String Function(DateTime?, DateTime?) formatTimeRange;
  final VoidCallback onPlayChannel;
  final ValueChanged<LiveTvProgram> onSelectFutureProgram;

  const _ChannelGuideRow({
    required this.channel,
    required this.programs,
    this.autofocusChannel = false,
    required this.channelFocusNode,
    required this.noGuideFocusNode,
    required this.getProgramFocusNode,
    required this.onChannelFocused,
    required this.onProgramFocused,
    required this.onMoveUpChannel,
    required this.onMoveDownChannel,
    required this.onMoveUpProgram,
    required this.onMoveDownProgram,
    required this.formatTimeRange,
    required this.onPlayChannel,
    required this.onSelectFutureProgram,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 58,
      child: Row(
        children: [
          _FocusableTile(
            width: 175,
            autofocus: autofocusChannel,
            focusNode: channelFocusNode,
            onFocused: onChannelFocused,
            onUp: onMoveUpChannel,
            onDown: onMoveDownChannel,
            onTap: onPlayChannel,
            child: Row(
              children: [
                if (channel.imageUrl.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Image.network(
                      channel.imageUrl,
                      width: 34,
                      height: 34,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Icon(Icons.live_tv_rounded, color: PlixTheme.plexGold, size: 26),
                    ),
                  )
                else
                  Icon(Icons.live_tv_rounded, color: PlixTheme.plexGold, size: 26),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (channel.number.isNotEmpty)
                        Text(
                          channel.number,
                          style: TextStyle(color: PlixTheme.plexGold, fontSize: 10.5, fontWeight: FontWeight.bold, height: 1.1),
                        ),
                      Text(
                        channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: PlixTheme.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.15),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          VerticalDivider(width: 1, thickness: 1, color: PlixTheme.cardBorder),
          Expanded(
            child: programs.isEmpty
                ? _FocusableTile(
                    width: double.infinity,
                    focusNode: noGuideFocusNode,
                    onUp: onMoveUpProgram,
                    onDown: onMoveDownProgram,
                    onTap: onPlayChannel,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('No guide data', style: TextStyle(color: PlixTheme.textMuted, fontSize: 12)),
                    ),
                  )
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: programs.length,
                    separatorBuilder: (_, __) => VerticalDivider(width: 1, thickness: 1, color: PlixTheme.cardBorder),
                    itemBuilder: (context, idx) {
                      final prog = programs[idx];
                      final isLive = prog.isLiveNow;
                      return _FocusableTile(
                        width: 220,
                        isHighlightedBg: isLive,
                        focusNode: getProgramFocusNode(idx),
                        onFocused: () => onProgramFocused(idx),
                        onUp: onMoveUpProgram,
                        onDown: onMoveDownProgram,
                        onTap: () {
                          if (isLive) {
                            onPlayChannel();
                          } else {
                            onSelectFutureProgram(prog);
                          }
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              prog.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: PlixTheme.textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              formatTimeRange(prog.startDate, prog.endDate),
                              style: TextStyle(color: PlixTheme.textMuted, fontSize: 10.5),
                            ),
                            if (isLive) ...[
                              const SizedBox(height: 4),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                  value: prog.progressFraction,
                                  minHeight: 2.5,
                                  backgroundColor: Colors.white24,
                                  valueColor: AlwaysStoppedAnimation<Color>(PlixTheme.plexGold),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _FocusableTile extends StatefulWidget {
  final double width;
  final bool isHighlightedBg;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback? onFocused;
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final VoidCallback onTap;
  final Widget child;

  const _FocusableTile({
    required this.width,
    this.isHighlightedBg = false,
    this.autofocus = false,
    this.focusNode,
    this.onFocused,
    this.onUp,
    this.onDown,
    required this.onTap,
    required this.child,
  });

  @override
  State<_FocusableTile> createState() => _FocusableTileState();
}

class _FocusableTileState extends State<_FocusableTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) {
          widget.onFocused?.call();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            Scrollable.ensureVisible(
              context,
              alignment: 0.5,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOutCubic,
            );
          });
        }
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          if (event.logicalKey == LogicalKeyboardKey.arrowUp && widget.onUp != null) {
            widget.onUp!();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown && widget.onDown != null) {
            widget.onDown!();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.select ||
              event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.space) {
            widget.onTap();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: widget.width,
          height: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: _focused
                ? PlixTheme.plexGold.withOpacity(0.22)
                : (widget.isHighlightedBg ? PlixTheme.surfaceLight : Colors.transparent),
            border: _focused
                ? Border.all(color: PlixTheme.plexGold, width: 2)
                : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
