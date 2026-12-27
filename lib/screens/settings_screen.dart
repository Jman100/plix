import 'profiles_screen.dart';
import '../services/profile_service.dart';
import '../services/ratings_service.dart';
import '../services/download_service.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app_theme.dart';
import '../models/plex_server.dart';
import '../services/update_service.dart';
import '../widgets/plix_back_button.dart';
import '../widgets/plix_home_button.dart';
import '../widgets/plix_bottom_nav.dart';
import '../widgets/plix_button.dart';
import '../services/plix_device_helper.dart';
import '../services/native_player_service.dart';
import '../services/plex_auth_service.dart';
import '../services/plex_server_service.dart';
import 'favorite_libraries_screen.dart';
import 'server_select_screen.dart';
import '../services/seerr_service.dart';
import '../services/watch_together_service.dart';
import '../widgets/seerr_dialogs.dart';

class SettingsScreen extends StatefulWidget {
  final PlexServer? server;
  final String clientId;

  const SettingsScreen({
    super.key,
    this.server,
    required this.clientId,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final FocusNode _backButtonFocusNode = FocusNode();
  final FocusNode _homeButtonFocusNode = FocusNode();

  // Profiles settings state
  bool _alwaysAskProfile = false;
  final FocusNode _alwaysAskProfileFocusNode = FocusNode();
  final FocusNode _editProfilesFocusNode = FocusNode();

  // Playback settings state
  bool _autoplayNextEpisode = true;
  bool _autoSkipIntro = false;
  bool _playTvThemes = true;
  bool _continuePlaybackScreenOff = false;
  String _matchContentFrameRateMode = 'off'; // 'off', 'all', 'sdr_only'
  bool _showTvCastCrew = false; // Default false
  final FocusNode _tvCastCrewFocusNode = FocusNode();
  final FocusNode _skipIntroFocusNode = FocusNode();
  final FocusNode _themeFocusNode = FocusNode();
  final FocusNode _screenOffFocusNode = FocusNode();
  final FocusNode _matchFrameRateFocusNode = FocusNode();
  final FocusNode _hwdecFocusNode = FocusNode();
  final FocusNode _showRatingsFocusNode = FocusNode();
  final FocusNode _downloadDirFocusNode = FocusNode();
  String _downloadDirPath = '';
  String _hwdecMode = NativePlayerService.hwdecMode;
  int _quickRewindSeconds = 10;
  int _skipAheadSeconds = 30;

  // Update settings state
  bool _autoCheckUpdates = true;
  bool _isCheckingUpdate = false;
  final FocusNode _autoUpdateFocusNode = FocusNode();
  final FocusNode _checkUpdateBtnFocusNode = FocusNode();

  final FocusNode _autoplayFocusNode = FocusNode();
  final FocusNode _autoplayTriggerFocusNode = FocusNode();
  int _autoplayTriggerSeconds = 20;
  final FocusNode _rewindFocusNode = FocusNode();
  final FocusNode _skipFocusNode = FocusNode();
  final FocusNode _aboutServerFocusNode = FocusNode();
  final FocusNode _manageLibrariesFocusNode = FocusNode();
  final FocusNode _seerrFocusNode = FocusNode();
  final FocusNode _requestsToggleFocusNode = FocusNode();
  bool _enableMediaRequests = false;
  final FocusNode _hideWatchTogetherFocusNode = FocusNode();
  bool _hideWatchTogether = false;
  final FocusNode _syncCorrectionFocusNode = FocusNode();
  bool _syncCorrection = true;
  final FocusNode _speedToSyncFocusNode = FocusNode();
  bool _speedToSync = true;
  final FocusNode _aboutClientFocusNode = FocusNode();
  final FocusNode _aboutVersionFocusNode = FocusNode();
  final FocusNode _aboutWebsiteFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    PlixTheme.themeRevision.addListener(_onThemeChanged);
    _loadSettings();
    _loadConnectedServers();

    // Default focus to the first settings action tile on TV
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && PlixDeviceHelper.isTelevision) {
        _alwaysAskProfileFocusNode.requestFocus();
      }
    });
  }

  List<PlexServer> _allConnectedServers = [];
  bool _hasFavoritedJellyfinLibrary = false;

  Future<void> _loadConnectedServers() async {
    try {
      final authService = PlexAuthService();
      final serverService = PlexServerService(authService: authService);
      final token = await authService.getSavedToken() ?? '';
      final servers = await serverService.fetchServers(token);
      final favoriteIds = await serverService.getFavoriteLibraryIds();
      bool hasFavJf = false;
      if (favoriteIds != null && favoriteIds.isNotEmpty) {
        final favServerIds = <String>{};
        for (final fav in favoriteIds) {
          final serverId = fav.contains(':')
              ? fav.split(':').first
              : (fav.contains('_') ? fav.split('_').first : fav);
          favServerIds.add(serverId);
        }
        hasFavJf = servers.any((s) => s.isJellyfin && favServerIds.contains(s.clientIdentifier));
      }
      if (mounted) {
        setState(() {
          _allConnectedServers = servers;
          _hasFavoritedJellyfinLibrary = hasFavJf;
        });
        _loadSeerrUrls();
      }
    } catch (_) {}
  }

  Map<String, String> _serverSeerrUrls = {};

  bool get _hasAnySeerrUrl => _serverSeerrUrls.values.any((u) => u.trim().isNotEmpty);

  Future<void> _loadSeerrUrls() async {
    final urls = <String, String>{};
    final servers = _allConnectedServers.isNotEmpty
        ? _allConnectedServers
        : (widget.server != null ? [widget.server!] : <PlexServer>[]);
    for (final s in servers) {
      final u = await SeerrService().getSeerrUrl(s.clientIdentifier);
      if (u != null && u.trim().isNotEmpty) {
        urls[s.clientIdentifier] = u.trim();
      }
    }
    if (mounted) {
      final hasAny = urls.values.any((u) => u.trim().isNotEmpty);
      setState(() {
        _serverSeerrUrls = urls;
        if (!hasAny && _enableMediaRequests) {
          _enableMediaRequests = false;
        }
      });
      if (!hasAny) {
        await SeerrService().setRequestsEnabled(false);
      }
    }
  }

  String get _seerrSubtitle {
    final servers = _allConnectedServers.isNotEmpty
        ? _allConnectedServers
        : (widget.server != null ? [widget.server!] : <PlexServer>[]);
    if (servers.isEmpty) return 'No servers connected';
    if (servers.length == 1) {
      final url = _serverSeerrUrls[servers.first.clientIdentifier];
      return (url != null && url.isNotEmpty)
          ? url
          : 'Configure Seerr URL for ${servers.first.name}';
    }
    final configured = _serverSeerrUrls.values.where((u) => u.isNotEmpty).length;
    if (configured == 0) return 'Not configured';
    return '$configured of ${servers.length} configured';
  }

  Future<void> _openSeerrConfig({bool autoEnableOnSave = false}) async {
    final servers = _allConnectedServers.isNotEmpty
        ? _allConnectedServers
        : (widget.server != null ? [widget.server!] : <PlexServer>[]);
    if (servers.isEmpty) return;

    if (servers.length == 1) {
      final s = servers.first;
      final curUrl = await SeerrService().getSeerrUrl(s.clientIdentifier);
      if (!mounted) return;
      await SeerrUrlConfigDialog.show(context, server: s, initialUrl: curUrl);
      if (mounted) {
        await _loadSeerrUrls();
        if (autoEnableOnSave && _hasAnySeerrUrl && mounted) {
          setState(() => _enableMediaRequests = true);
          await SeerrService().setRequestsEnabled(true);
        }
      }
      return;
    }

    // Multiple servers: show picker
    await showDialog(
      context: context,
      barrierColor: Colors.black.withOpacity(0.85),
      builder: (ctx) {
        return Dialog(
          backgroundColor: PlixTheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withOpacity(0.12)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Configure Seerr Instance',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Select a server to set its Seerr URL:',
                    style: TextStyle(color: PlixTheme.textSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 380),
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          for (int i = 0; i < servers.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8.0),
                              child: _ServerPickerTile(
                                server: servers[i],
                                configuredUrl: _serverSeerrUrls[servers[i].clientIdentifier],
                                autofocus: i == 0,
                                onTap: () async {
                                  Navigator.of(ctx).pop();
                                  await SeerrUrlConfigDialog.show(
                                    context,
                                    server: servers[i],
                                    initialUrl: _serverSeerrUrls[servers[i].clientIdentifier],
                                  );
                                  if (mounted) {
                                    await _loadSeerrUrls();
                                    if (autoEnableOnSave && _hasAnySeerrUrl && mounted) {
                                      setState(() => _enableMediaRequests = true);
                                      await SeerrService().setRequestsEnabled(true);
                                    }
                                  }
                                },
                              ),
                            ),
                          const SizedBox(height: 12),
                          Center(
                            child: PlixButton(
                              width: 140,
                              isPrimary: false,
                              label: 'Close',
                              fontSize: 13,
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                              onPressed: () => Navigator.of(ctx).pop(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String get _connectedServerTitle {
    if (_allConnectedServers.length > 1) {
      return 'Connected Servers (${_allConnectedServers.length})';
    }
    return 'Connected Server';
  }

  String get _connectedServerSubtitle {
    if (_allConnectedServers.isEmpty) {
      return widget.server?.name ?? 'Connected';
    }
    return _allConnectedServers.map((s) {
      final type = s.isJellyfin ? 'Jellyfin' : 'Plex';
      return '${s.name} ($type)';
    }).join(', ');
  }

  String? get _connectedServerTrailing {
    if (_allConnectedServers.isEmpty) {
      return widget.server?.activeConnectionUri ??
          (widget.server?.connections.isNotEmpty == true
              ? widget.server!.connections.first.address
              : 'Connected');
    }
    final plexCount = _allConnectedServers.where((s) => !s.isJellyfin).length;
    final jfCount = _allConnectedServers.where((s) => s.isJellyfin).length;

    if (plexCount > 0 && jfCount > 0) {
      return 'Plex & Jellyfin';
    } else if (jfCount > 0) {
      return '$jfCount Jellyfin server${jfCount > 1 ? 's' : ''}';
    } else if (plexCount > 0) {
      return '$plexCount Plex server${plexCount > 1 ? 's' : ''}';
    }
    return widget.server?.activeConnectionUri;
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final autoCheck = await UpdateService.isAutoCheckEnabled();
    String dDir = '';
    if (PlixDeviceHelper.isDesktop) {
      try {
        dDir = await DownloadService.instance.getDownloadDir();
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _downloadDirPath = dDir;
        _autoCheckUpdates = autoCheck;
        final forceAlwaysAsk = ProfileService.instance.shouldForceAlwaysAsk;
        _alwaysAskProfile = forceAlwaysAsk || (prefs.getBool('plix_always_ask_profile') ?? false);
        _autoplayNextEpisode = prefs.getBool(ProfileService.key('autoplay_next_episode')) ?? prefs.getBool('autoplay_next_episode') ?? true;
        _autoplayTriggerSeconds = prefs.getInt(ProfileService.key('autoplay_trigger_seconds')) ?? prefs.getInt('autoplay_trigger_seconds') ?? 20;
        _autoSkipIntro = prefs.getBool(ProfileService.key('auto_skip_intro')) ?? prefs.getBool('auto_skip_intro') ?? false;
        _playTvThemes = prefs.getBool(ProfileService.key('play_tv_show_themes')) ?? prefs.getBool('play_tv_show_themes') ?? true;
        _continuePlaybackScreenOff = prefs.getBool(ProfileService.key('continue_playback_screen_off')) ?? prefs.getBool('continue_playback_screen_off') ?? false;
        final savedFrameRateMode = prefs.getString(ProfileService.key('match_content_frame_rate_mode')) ??
            prefs.getString('match_content_frame_rate_mode');
        if (savedFrameRateMode == 'all' || savedFrameRateMode == 'sdr_only' || savedFrameRateMode == 'off') {
          _matchContentFrameRateMode = savedFrameRateMode!;
        } else {
          final legacyMatch = prefs.getBool(ProfileService.key('match_content_frame_rate')) ??
              prefs.getBool('match_content_frame_rate') ??
              false;
          _matchContentFrameRateMode = legacyMatch ? 'all' : 'off';
        }
        _showTvCastCrew = prefs.getBool(ProfileService.key('tv_player_cast_crew')) ?? prefs.getBool('tv_player_cast_crew') ?? false;
        _hwdecMode = prefs.getString('desktop_hwdec_mode') ?? NativePlayerService.hwdecMode;
        _quickRewindSeconds = prefs.getInt(ProfileService.key('quick_rewind_seconds')) ?? prefs.getInt('quick_rewind_seconds') ?? 10;
        _skipAheadSeconds = prefs.getInt(ProfileService.key('skip_ahead_seconds')) ?? prefs.getInt('skip_ahead_seconds') ?? 30;
      });
      final reqEnabled = await SeerrService().isRequestsEnabled();
      await WatchTogetherService.instance.loadPreferences();
      if (mounted) {
        setState(() {
          _enableMediaRequests = reqEnabled;
          _hideWatchTogether = WatchTogetherService.instance.hideWatchTogetherNotifier.value;
          _syncCorrection = WatchTogetherService.instance.syncCorrectionNotifier.value;
          _speedToSync = WatchTogetherService.instance.speedToSyncNotifier.value;
        });
      }
    }
  }

  Future<void> _toggleHideWatchTogether([bool? value]) async {
    final newVal = value ?? !_hideWatchTogether;
    setState(() => _hideWatchTogether = newVal);
    await WatchTogetherService.instance.setHideWatchTogether(newVal);
  }

  Future<void> _toggleSyncCorrection([bool? value]) async {
    final newVal = value ?? !_syncCorrection;
    setState(() => _syncCorrection = newVal);
    await WatchTogetherService.instance.setSyncCorrection(newVal);
  }

  Future<void> _toggleSpeedToSync([bool? value]) async {
    final newVal = value ?? !_speedToSync;
    setState(() => _speedToSync = newVal);
    await WatchTogetherService.instance.setSpeedToSync(newVal);
  }

  Future<void> _toggleMediaRequests([bool? value]) async {
    final newVal = value ?? !_enableMediaRequests;
    if (!newVal) {
      setState(() => _enableMediaRequests = false);
      await SeerrService().setRequestsEnabled(false);
      return;
    }

    await _loadSeerrUrls();
    if (!mounted) return;

    if (!_hasAnySeerrUrl) {
      final cancelFocus = FocusNode();
      final configureFocus = FocusNode();
      final goConfigure = await showDialog<bool>(
        context: context,
        barrierColor: Colors.black.withOpacity(0.82),
        builder: (ctx) => Dialog(
          backgroundColor: PlixTheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withOpacity(0.12)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.link_off_rounded, color: PlixTheme.plexGold, size: 22),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Seerr URL Required',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'You must configure at least one Seerr URL for Media Requests. Would you like to configure one now?',
                    style: TextStyle(
                      color: PlixTheme.textSecondary,
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      PlixButton(
                        focusNode: cancelFocus,
                        isPrimary: false,
                        label: 'Cancel',
                        fontSize: 13,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        onRight: () => configureFocus.requestFocus(),
                        onPressed: () => Navigator.of(ctx).pop(false),
                      ),
                      const SizedBox(width: 10),
                      PlixButton(
                        focusNode: configureFocus,
                        isPrimary: true,
                        autofocus: true,
                        label: 'Configure Now',
                        fontSize: 13,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        onLeft: () => cancelFocus.requestFocus(),
                        onPressed: () => Navigator.of(ctx).pop(true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      cancelFocus.dispose();
      configureFocus.dispose();

      if (goConfigure == true && mounted) {
        await _openSeerrConfig(autoEnableOnSave: true);
      }
      return;
    }

    setState(() => _enableMediaRequests = true);
    await SeerrService().setRequestsEnabled(true);
  }

  Future<void> _toggleAutoUpdate() async {
    final newVal = !_autoCheckUpdates;
    setState(() => _autoCheckUpdates = newVal);
    await UpdateService.setAutoCheckEnabled(newVal);
  }

  Future<void> _togglePlayTvThemes() async {
    final newVal = !_playTvThemes;
    setState(() => _playTvThemes = newVal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(ProfileService.key('play_tv_show_themes'), newVal);
  }

  String get _hwdecLabel {
    switch (_hwdecMode) {
      case 'no':
        return 'Software (Pure CPU - Recommended)';
      case 'auto-safe':
        return 'Auto-Safe (Copy-Back GPU)';
      case 'auto':
        return 'Auto (Direct GPU)';
      default:
        return Platform.isLinux
            ? 'Software (Pure CPU - Recommended)'
            : 'Auto-Safe (Copy-Back GPU)';
    }
  }

  Future<void> _cycleHwdecMode() async {
    String next;
    if (_hwdecMode == 'no') {
      next = 'auto-safe';
    } else if (_hwdecMode == 'auto-safe') {
      next = 'auto';
    } else {
      next = 'no';
    }
    setState(() => _hwdecMode = next);
    await NativePlayerService().setHwdecMode(next);
  }

  String _shortenPath(String p) {
    if (p.isEmpty) return 'Default';
    if (p.length <= 32) return p;
    return '...${p.substring(p.length - 28)}';
  }

  Future<void> _changeDownloadDirDialog() async {
    final current = _downloadDirPath.isNotEmpty ? _downloadDirPath : await DownloadService.instance.getDownloadDir();
    final defaultDir = await DownloadService.getDefaultDownloadDir();
    final controller = TextEditingController(text: current);
    String? errorMessage;

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: PlixTheme.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: PlixTheme.cardBorder),
              ),
              title: const Text(
                'Download Location',
                style: TextStyle(color: PlixTheme.textPrimary, fontWeight: FontWeight.bold),
              ),
              content: SizedBox(
                width: 500,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Specify the folder path on your computer where downloaded movies and TV episodes will be stored:',
                      style: TextStyle(color: PlixTheme.textSecondary, fontSize: 13),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: controller,
                      style: const TextStyle(color: PlixTheme.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: Colors.black26,
                        hintText: defaultDir,
                        hintStyle: const TextStyle(color: PlixTheme.textMuted),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: PlixTheme.cardBorder),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: PlixTheme.plexGold, width: 1.5),
                        ),
                      ),
                    ),
                    if (errorMessage != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorMessage!,
                        style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.folder_open_rounded, size: 16),
                          label: const Text('Browse...'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: PlixTheme.textPrimary,
                            side: BorderSide(color: PlixTheme.cardBorder),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          ),
                          onPressed: () async {
                            try {
                              final selected = await FilePicker.getDirectoryPath(
                                initialDirectory: controller.text.isNotEmpty ? controller.text : defaultDir,
                              );
                              if (selected != null && selected.isNotEmpty) {
                                controller.text = selected;
                                setDialogState(() => errorMessage = null);
                              }
                            } catch (e) {
                              setDialogState(() => errorMessage = 'Could not open folder picker: $e');
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () {
                            controller.text = defaultDir;
                            setDialogState(() => errorMessage = null);
                          },
                          child: const Text('Reset to Default', style: TextStyle(color: PlixTheme.textMuted, fontSize: 12)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel', style: TextStyle(color: PlixTheme.textMuted)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: PlixTheme.plexGold,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () async {
                    final targetPath = controller.text.trim();
                    if (targetPath.isEmpty) {
                      setDialogState(() => errorMessage = 'Path cannot be empty.');
                      return;
                    }
                    final success = await DownloadService.instance.setCustomDownloadDir(targetPath);
                    if (!success) {
                      setDialogState(() => errorMessage = 'Write permission denied for this folder. Please choose a folder with write permissions.');
                      return;
                    }
                    if (mounted) {
                      setState(() => _downloadDirPath = targetPath);
                      _showToast('Download location updated');
                    }
                    if (dialogCtx.mounted) {
                      Navigator.of(dialogCtx).pop();
                    }
                  },
                  child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _switchServer() async {
    final authService = PlexAuthService();
    final serverService = PlexServerService(authService: authService);
    final token = await authService.getSavedToken() ?? '';
    final servers = await serverService.fetchServers(token);
    if (!mounted) return;
    NativePlayerService().stop();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ServerSelectScreen(
          servers: servers,
          authService: authService,
          serverService: serverService,
          currentServer: widget.server,
        ),
      ),
    );
  }

  void _openFavoriteLibraries() async {
    final authService = PlexAuthService();
    final serverService = PlexServerService(authService: authService);
    final token = await authService.getSavedToken() ?? '';
    final servers = await serverService.fetchServers(token);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FavoriteLibrariesScreen(
          authService: authService,
          serverService: serverService,
          servers: servers,
          primaryServer: widget.server,
          isInitialSetup: false,
        ),
      ),
    );
  }

  Future<void> _openWebsite(String url) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (Platform.isAndroid) {
        const channel = MethodChannel('com.plix.plix/updater');
        await channel.invokeMethod('openUrl', {'url': url});
      } else if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', url]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [url]);
      } else if (Platform.isMacOS) {
        await Process.run('open', [url]);
      }
      _showToast('Opening $url');
    } catch (_) {
      _showToast('URL copied to clipboard: $url');
    }
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
        width: 320,
        backgroundColor: PlixTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: PlixTheme.plexGold.withOpacity(0.5)),
        ),
      ),
    );
  }

  Future<void> _manualCheckForUpdates() async {
    if (_isCheckingUpdate) return;
    setState(() => _isCheckingUpdate = true);
    _showToast('Checking for updates...');
    final updateInfo = await UpdateService.checkForUpdate();
    if (mounted) {
      setState(() => _isCheckingUpdate = false);
      if (updateInfo != null && updateInfo.hasUpdate) {
        UpdateService.showUpdateDialog(context, updateInfo);
      } else if (updateInfo != null) {
        _showToast("You're on the latest version (v${UpdateService.currentVersion})");
      } else {
        _showToast('Unable to reach update server.');
      }
    }
  }

  Future<void> _toggleAlwaysAskProfile() async {
    if (ProfileService.instance.shouldForceAlwaysAsk) {
      _showToast('Cannot disable: All profiles are protected by PIN');
      return;
    }
    final newVal = !_alwaysAskProfile;
    setState(() => _alwaysAskProfile = newVal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('plix_always_ask_profile', newVal);
  }

  void _openProfilesScreen() {
    final authService = PlexAuthService();
    final serverService = PlexServerService(authService: authService);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfilesScreen(
          authService: authService,
          serverService: serverService,
        ),
      ),
    );
  }

  Future<void> _toggleAutoplay() async {
    final newVal = !_autoplayNextEpisode;
    setState(() => _autoplayNextEpisode = newVal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(ProfileService.key('autoplay_next_episode'), newVal);
  }

  Future<void> _cycleAutoplayTriggerSeconds() async {
    const options = [10, 15, 20, 30, 45, 60];
    final currentIdx = options.indexOf(_autoplayTriggerSeconds);
    final nextVal = currentIdx == -1 ? 20 : options[(currentIdx + 1) % options.length];
    setState(() => _autoplayTriggerSeconds = nextVal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(ProfileService.key('autoplay_trigger_seconds'), nextVal);
  }

  Future<void> _toggleAutoSkipIntro() async {
    final newVal = !_autoSkipIntro;
    setState(() => _autoSkipIntro = newVal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(ProfileService.key('auto_skip_intro'), newVal);
  }

  Future<void> _toggleContinuePlaybackScreenOff() async {
    final newVal = !_continuePlaybackScreenOff;
    setState(() => _continuePlaybackScreenOff = newVal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(ProfileService.key('continue_playback_screen_off'), newVal);
    try {
      await NativePlayerService().setScreenOffPlayback(newVal);
    } catch (_) {}
  }

  String get _matchContentFrameRateLabel {
    switch (_matchContentFrameRateMode) {
      case 'all':
        return 'Enabled';
      case 'sdr_only':
        return 'SDR Only';
      default:
        return 'Disabled';
    }
  }

  Future<void> _cycleMatchContentFrameRate() async {
    const modes = ['off', 'sdr_only', 'all'];
    final idx = modes.indexOf(_matchContentFrameRateMode);
    final nextMode = modes[(idx + 1) % modes.length];
    setState(() => _matchContentFrameRateMode = nextMode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(ProfileService.key('match_content_frame_rate_mode'), nextMode);
    await prefs.setString('match_content_frame_rate_mode', nextMode);
    final boolCompat = nextMode == 'all';
    await prefs.setBool(ProfileService.key('match_content_frame_rate'), boolCompat);
    await prefs.setBool('match_content_frame_rate', boolCompat);
    try {
      await NativePlayerService().setMatchContentFrameRate(boolCompat);
    } catch (_) {}
  }

  Future<void> _toggleShowTvCastCrew() async {
    final newVal = !_showTvCastCrew;
    setState(() => _showTvCastCrew = newVal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(ProfileService.key('tv_player_cast_crew'), newVal);
  }

  Future<void> _cycleRewind() async {
    const options = [5, 10, 15, 20, 30];
    final currentIdx = options.indexOf(_quickRewindSeconds);
    final nextVal = options[(currentIdx + 1) % options.length];
    setState(() => _quickRewindSeconds = nextVal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(ProfileService.key('quick_rewind_seconds'), nextVal);
  }

  Future<void> _cycleSkip() async {
    const options = [10, 15, 30, 45, 60];
    final currentIdx = options.indexOf(_skipAheadSeconds);
    final nextVal = options[(currentIdx + 1) % options.length];
    setState(() => _skipAheadSeconds = nextVal);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(ProfileService.key('skip_ahead_seconds'), nextVal);
  }

  @override
  void dispose() {
    PlixTheme.themeRevision.removeListener(_onThemeChanged);
    _scrollController.dispose();
    _backButtonFocusNode.dispose();
    _homeButtonFocusNode.dispose();
    _alwaysAskProfileFocusNode.dispose();
    _editProfilesFocusNode.dispose();
    _autoplayFocusNode.dispose();
    _autoplayTriggerFocusNode.dispose();
    _skipIntroFocusNode.dispose();
    _themeFocusNode.dispose();
    _screenOffFocusNode.dispose();
    _tvCastCrewFocusNode.dispose();
    _hwdecFocusNode.dispose();
    _showRatingsFocusNode.dispose();
    _downloadDirFocusNode.dispose();
    _rewindFocusNode.dispose();
    _skipFocusNode.dispose();
    _autoUpdateFocusNode.dispose();
    _checkUpdateBtnFocusNode.dispose();
    _aboutServerFocusNode.dispose();
    _manageLibrariesFocusNode.dispose();
    _seerrFocusNode.dispose();
    _requestsToggleFocusNode.dispose();
    _hideWatchTogetherFocusNode.dispose();
    _syncCorrectionFocusNode.dispose();
    _speedToSyncFocusNode.dispose();
    _matchFrameRateFocusNode.dispose();
    _aboutClientFocusNode.dispose();
    _aboutVersionFocusNode.dispose();
    _aboutWebsiteFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isCompact = PlixDeviceHelper.isCompact(context);
    final isTv = PlixDeviceHelper.isTelevision;
    final isMobile = !isTv && !Platform.isWindows;

    return Scaffold(
      backgroundColor: PlixTheme.background,
      bottomNavigationBar: (isCompact && !isTv && widget.server != null)
          ? PlixBottomNav(
              currentIndex: 4,
              server: widget.server!,
              clientId: widget.clientId,
            )
          : null,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Bar
            Padding(
              padding: EdgeInsets.symmetric(horizontal: isCompact ? 16 : 32, vertical: isCompact ? 10 : 16),
              child: Row(
                children: [
                  if (!Platform.isAndroid || PlixDeviceHelper.isTelevision || MediaQuery.of(context).orientation == Orientation.landscape) ...[
                    PlixBackButton(
                      focusNode: _backButtonFocusNode,
                      autofocus: false,
                      onRight: () => _homeButtonFocusNode.requestFocus(),
                      onDown: () => _alwaysAskProfileFocusNode.requestFocus(),
                    ),
                    const SizedBox(width: 10),
                    PlixHomeButton(
                      focusNode: _homeButtonFocusNode,
                      onLeft: () => _backButtonFocusNode.requestFocus(),
                      onDown: () => _alwaysAskProfileFocusNode.requestFocus(),
                    ),
                    const SizedBox(width: 16),
                  ],
                  Icon(
                    Icons.settings_rounded,
                    color: PlixTheme.plexGold,
                    size: 26,
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'Settings',
                    style: TextStyle(
                      color: PlixTheme.textPrimary,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: ListView(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                padding: EdgeInsets.symmetric(horizontal: isCompact ? 16 : 32, vertical: 8),
                children: [
                  // Section 1: Profiles
                  Row(
                    children: [
                      Icon(Icons.manage_accounts_rounded, color: PlixTheme.plexGold, size: 22),
                      const SizedBox(width: 10),
                      const Text(
                        'Profiles',
                        style: TextStyle(
                          color: PlixTheme.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  _SettingsActionTile(
                    focusNode: _alwaysAskProfileFocusNode,
                    onUp: () => _backButtonFocusNode.requestFocus(),
                    onDown: () => _editProfilesFocusNode.requestFocus(),
                    title: "Always ask who's watching on app open",
                    subtitle: ProfileService.instance.shouldForceAlwaysAsk
                        ? "Required when all profiles are PIN protected"
                        : "Show the profile selection screen whenever Plix starts",
                    trailing: _alwaysAskProfile ? 'Enabled' : 'Disabled',
                    isInteractive: !ProfileService.instance.shouldForceAlwaysAsk,
                    onTap: _toggleAlwaysAskProfile,
                  ),
                  const SizedBox(height: 10),
                  _SettingsActionTile(
                    focusNode: _editProfilesFocusNode,
                    onUp: () => _alwaysAskProfileFocusNode.requestFocus(),
                    onDown: () => (widget.server != null || _allConnectedServers.isNotEmpty)
                        ? _aboutServerFocusNode.requestFocus()
                        : _autoplayFocusNode.requestFocus(),
                    title: 'Edit Profiles',
                    subtitle: "Open Who's Watching to switch profiles, edit names, or customize PINs",
                    trailing: 'Manage',
                    isInteractive: true,
                    onTap: _openProfilesScreen,
                  ),

                  // Section 2: Servers & Libraries
                  if (widget.server != null || _allConnectedServers.isNotEmpty) ...[
                    const SizedBox(height: 28),
                    Divider(color: PlixTheme.cardBorder),
                    const SizedBox(height: 20),

                    Row(
                      children: [
                        Icon(Icons.dns_rounded, color: PlixTheme.plexGold, size: 22),
                        const SizedBox(width: 10),
                        const Text(
                          'Servers & Libraries',
                          style: TextStyle(
                            color: PlixTheme.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    _SettingsActionTile(
                      focusNode: _aboutServerFocusNode,
                      onUp: () => _editProfilesFocusNode.requestFocus(),
                      onDown: () => _manageLibrariesFocusNode.requestFocus(),
                      title: _connectedServerTitle,
                      subtitle: _connectedServerSubtitle,
                      trailing: _connectedServerTrailing,
                      trailingWidget: PlixButton(
                        isPrimary: false,
                        fontSize: 11.5,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        icon: const Icon(Icons.tune_rounded, size: 16),
                        label: 'Customize Servers',
                        onPressed: _switchServer,
                      ),
                      isInteractive: true,
                      onTap: _switchServer,
                      trailingBelow: isCompact,
                    ),
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _manageLibrariesFocusNode,
                      onUp: () => _aboutServerFocusNode.requestFocus(),
                      onDown: () => _seerrFocusNode.requestFocus(),
                      title: 'Favorite Libraries',
                      subtitle: 'Choose which libraries appear on Home and Navigation',
                      trailingWidget: PlixButton(
                        isPrimary: false,
                        fontSize: 11.5,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        icon: const Icon(Icons.favorite_rounded, size: 16),
                        label: 'Manage Libraries',
                        onPressed: _openFavoriteLibraries,
                      ),
                      isInteractive: true,
                      onTap: _openFavoriteLibraries,
                      trailingBelow: isCompact,
                    ),
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _seerrFocusNode,
                      onUp: () => _manageLibrariesFocusNode.requestFocus(),
                      onDown: () => _requestsToggleFocusNode.requestFocus(),
                      title: 'Seerr Integration',
                      subtitle: _seerrSubtitle,
                      trailingWidget: PlixButton(
                        isPrimary: false,
                        fontSize: 11.5,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        icon: const Icon(Icons.link_rounded, size: 16),
                        label: 'Configure',
                        onPressed: _openSeerrConfig,
                      ),
                      isInteractive: true,
                      onTap: _openSeerrConfig,
                      trailingBelow: isCompact,
                    ),
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _requestsToggleFocusNode,
                      onUp: () => _seerrFocusNode.requestFocus(),
                      onDown: () => _autoplayFocusNode.requestFocus(),
                      title: 'Media Requests',
                      subtitle: 'Browse and request movies and TV series via Seerr',
                      trailing: _enableMediaRequests ? 'Enabled' : 'Disabled',
                      isInteractive: true,
                      onTap: () => _toggleMediaRequests(!_enableMediaRequests),
                    ),
                  ],

                  const SizedBox(height: 28),
                  Divider(color: PlixTheme.cardBorder),
                  const SizedBox(height: 20),

                  // Section 3: Playback & Controls
                  Row(
                    children: [
                      Icon(Icons.play_circle_outline_rounded, color: PlixTheme.plexGold, size: 22),
                      const SizedBox(width: 10),
                      const Text(
                        'Playback & Controls',
                        style: TextStyle(
                          color: PlixTheme.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  _SettingsActionTile(
                    focusNode: _autoplayFocusNode,
                    onUp: () => (widget.server != null || _allConnectedServers.isNotEmpty)
                        ? _requestsToggleFocusNode.requestFocus()
                        : _editProfilesFocusNode.requestFocus(),
                    onDown: () => _autoplayNextEpisode
                        ? _autoplayTriggerFocusNode.requestFocus()
                        : _skipIntroFocusNode.requestFocus(),
                    title: 'Autoplay Next Episode',
                    subtitle: 'Automatically start the next episode with countdown when an episode finishes',
                    trailing: _autoplayNextEpisode ? 'Enabled' : 'Disabled',
                    isInteractive: true,
                    onTap: _toggleAutoplay,
                  ),
                  if (_autoplayNextEpisode) ...[
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _autoplayTriggerFocusNode,
                      onUp: () => _autoplayFocusNode.requestFocus(),
                      onDown: () => _skipIntroFocusNode.requestFocus(),
                      title: 'Autoplay Prompt Timing',
                      subtitle: 'How many seconds before the end of an episode the autoplay countdown appears',
                      trailing: '${_autoplayTriggerSeconds}s',
                      isInteractive: true,
                      onTap: _cycleAutoplayTriggerSeconds,
                    ),
                  ],
                  const SizedBox(height: 10),
                  _SettingsActionTile(
                    focusNode: _skipIntroFocusNode,
                    onUp: () => _autoplayNextEpisode
                        ? _autoplayTriggerFocusNode.requestFocus()
                        : _autoplayFocusNode.requestFocus(),
                    onDown: () => _rewindFocusNode.requestFocus(),
                    title: 'Auto Skip Intro',
                    subtitle: 'Automatically skip intro markers when playing TV episodes',
                    trailing: _autoSkipIntro ? 'Enabled' : 'Disabled',
                    isInteractive: true,
                    onTap: _toggleAutoSkipIntro,
                  ),
                  const SizedBox(height: 10),
                  _SettingsActionTile(
                    focusNode: _rewindFocusNode,
                    onUp: () => _skipIntroFocusNode.requestFocus(),
                    onDown: () => _skipFocusNode.requestFocus(),
                    title: 'Quick Rewind Duration',
                    subtitle: 'Seconds rewound when pressing D-pad Left or Rewind on remote',
                    trailing: '${_quickRewindSeconds}s',
                    isInteractive: true,
                    onTap: _cycleRewind,
                  ),
                  const SizedBox(height: 10),
                  _SettingsActionTile(
                    focusNode: _skipFocusNode,
                    onUp: () => _rewindFocusNode.requestFocus(),
                    onDown: () => isMobile
                        ? _screenOffFocusNode.requestFocus()
                        : (Platform.isAndroid
                            ? _matchFrameRateFocusNode.requestFocus()
                            : (PlixDeviceHelper.isDesktop
                                ? _hwdecFocusNode.requestFocus()
                                : _showRatingsFocusNode.requestFocus())),
                    title: 'Skip Ahead Duration',
                    subtitle: 'Seconds skipped forward when pressing D-pad Right or Fast Forward on remote',
                    trailing: '${_skipAheadSeconds}s',
                    isInteractive: true,
                    onTap: _cycleSkip,
                  ),
                  if (isMobile) ...[
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _screenOffFocusNode,
                      onUp: () => _skipFocusNode.requestFocus(),
                      onDown: () => Platform.isAndroid
                          ? _matchFrameRateFocusNode.requestFocus()
                          : _showRatingsFocusNode.requestFocus(),
                      title: 'Continue playback with screen off',
                      subtitle: 'Keep playing audio in the background when your screen is turned off',
                      trailing: _continuePlaybackScreenOff ? 'Enabled' : 'Disabled',
                      isInteractive: true,
                      onTap: _toggleContinuePlaybackScreenOff,
                    ),
                  ],
                  if (Platform.isAndroid) ...[
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _matchFrameRateFocusNode,
                      onUp: () => isMobile
                          ? _screenOffFocusNode.requestFocus()
                          : _skipFocusNode.requestFocus(),
                      onDown: () => _showRatingsFocusNode.requestFocus(),
                      title: 'Match Content Frame Rate',
                      subtitle: 'Switch display refresh rate to match the playing video when supported (Disabled, SDR Only, or Enabled)',
                      trailing: _matchContentFrameRateLabel,
                      isInteractive: true,
                      onTap: _cycleMatchContentFrameRate,
                    ),
                  ] else if (PlixDeviceHelper.isDesktop) ...[
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _hwdecFocusNode,
                      onUp: () => _skipFocusNode.requestFocus(),
                      onDown: () => _downloadDirFocusNode.requestFocus(),
                      title: 'Hardware Video Decoding',
                      subtitle: 'Video decoding engine (Software pure CPU recommended on Linux to match official Plex app and eliminate driver pixelation)',
                      trailing: _hwdecLabel,
                      isInteractive: true,
                      onTap: _cycleHwdecMode,
                    ),
                  ],

                  const SizedBox(height: 28),
                  Divider(color: PlixTheme.cardBorder),
                  const SizedBox(height: 20),

                  // Section 4: Appearance & Interface
                  Row(
                    children: [
                      Icon(Icons.tv_rounded, color: PlixTheme.plexGold, size: 22),
                      const SizedBox(width: 10),
                      const Text(
                        'Appearance & Interface',
                        style: TextStyle(
                          color: PlixTheme.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  ListenableBuilder(
                    listenable: RatingsService.instance,
                    builder: (context, _) {
                      return _SettingsActionTile(
                        focusNode: _showRatingsFocusNode,
                        onUp: () => Platform.isAndroid
                            ? _matchFrameRateFocusNode.requestFocus()
                            : (isMobile
                                ? _screenOffFocusNode.requestFocus()
                                : (PlixDeviceHelper.isDesktop
                                    ? _hwdecFocusNode.requestFocus()
                                    : _skipFocusNode.requestFocus())),
                        onDown: () => _themeFocusNode.requestFocus(),
                        title: 'Show Ratings',
                        subtitle: 'Display Rotten Tomatoes scores for movies and IMDb ratings for TV shows',
                        trailing: RatingsService.instance.mode.label,
                        isInteractive: true,
                        onTap: () async {
                          await RatingsService.instance.cycleMode();
                        },
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  _SettingsActionTile(
                    focusNode: _themeFocusNode,
                    onUp: () => _showRatingsFocusNode.requestFocus(),
                    onDown: () => PlixDeviceHelper.isTelevision
                        ? _tvCastCrewFocusNode.requestFocus()
                        : (PlixDeviceHelper.isDesktop
                            ? _downloadDirFocusNode.requestFocus()
                            : _hideWatchTogetherFocusNode.requestFocus()),
                    title: 'Play TV Show Themes',
                    subtitle: 'Play background theme music when viewing TV show details',
                    trailing: _playTvThemes ? 'Enabled' : 'Disabled',
                    isInteractive: true,
                    onTap: _togglePlayTvThemes,
                  ),
                  if (PlixDeviceHelper.isTelevision) ...[
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _tvCastCrewFocusNode,
                      onUp: () => _themeFocusNode.requestFocus(),
                      onDown: () => _hideWatchTogetherFocusNode.requestFocus(),
                      title: 'Cast & Crew in Player',
                      subtitle: 'Display cast & crew quick view row below playback controls on TV',
                      trailing: _showTvCastCrew ? 'Enabled' : 'Disabled',
                      isInteractive: true,
                      onTap: _toggleShowTvCastCrew,
                    ),
                  ],

                  if (PlixDeviceHelper.isDesktop) ...[
                    const SizedBox(height: 28),
                    Divider(color: PlixTheme.cardBorder),
                    const SizedBox(height: 20),

                    // Section: Downloads & Storage (Desktop)
                    Row(
                      children: [
                        Icon(Icons.folder_outlined, color: PlixTheme.plexGold, size: 22),
                        const SizedBox(width: 10),
                        const Text(
                          'Downloads & Storage',
                          style: TextStyle(
                            color: PlixTheme.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    _SettingsActionTile(
                      focusNode: _downloadDirFocusNode,
                      onUp: () => _themeFocusNode.requestFocus(),
                      onDown: () => _hideWatchTogetherFocusNode.requestFocus(),
                      title: 'Download Location',
                      subtitle: 'Choose where downloaded media is saved on this computer',
                      trailing: _shortenPath(_downloadDirPath),
                      isInteractive: true,
                      onTap: _changeDownloadDirDialog,
                    ),
                  ],

                  const SizedBox(height: 28),
                  Divider(color: PlixTheme.cardBorder),
                  const SizedBox(height: 20),

                  // Section: Watch Together
                  Row(
                    children: [
                      Icon(Icons.groups_rounded, color: PlixTheme.plexGold, size: 22),
                      const SizedBox(width: 10),
                      const Text(
                        'Watch Together',
                        style: TextStyle(
                          color: PlixTheme.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  _SettingsActionTile(
                    focusNode: _hideWatchTogetherFocusNode,
                    onUp: () => PlixDeviceHelper.isTelevision
                        ? _tvCastCrewFocusNode.requestFocus()
                        : (PlixDeviceHelper.isDesktop
                            ? _downloadDirFocusNode.requestFocus()
                            : _themeFocusNode.requestFocus()),
                    onDown: () => _hasFavoritedJellyfinLibrary
                        ? _syncCorrectionFocusNode.requestFocus()
                        : _autoUpdateFocusNode.requestFocus(),
                    title: 'Hide Watch Together',
                    subtitle: 'Hide Watch Together from the navigation sidebar',
                    trailing: _hideWatchTogether ? 'Hidden' : 'Shown',
                    isInteractive: true,
                    onTap: () => _toggleHideWatchTogether(!_hideWatchTogether),
                  ),
                  if (_hasFavoritedJellyfinLibrary) ...[
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _syncCorrectionFocusNode,
                      onUp: () => _hideWatchTogetherFocusNode.requestFocus(),
                      onDown: () => _speedToSyncFocusNode.requestFocus(),
                      title: 'Sync Correction',
                      subtitle: 'Automatically correct playback drift during Watch Together sessions',
                      trailing: _syncCorrection ? 'Enabled' : 'Disabled',
                      isInteractive: true,
                      onTap: () => _toggleSyncCorrection(!_syncCorrection),
                    ),
                    const SizedBox(height: 10),
                    _SettingsActionTile(
                      focusNode: _speedToSyncFocusNode,
                      onUp: () => _syncCorrectionFocusNode.requestFocus(),
                      onDown: () => _autoUpdateFocusNode.requestFocus(),
                      title: 'Speed to Sync',
                      subtitle: 'Briefly adjust playback speed to catch up smoothly instead of seeking',
                      trailing: _speedToSync ? 'Enabled' : 'Disabled',
                      isInteractive: true,
                      onTap: () => _toggleSpeedToSync(!_speedToSync),
                    ),
                  ],

                  const SizedBox(height: 28),
                  Divider(color: PlixTheme.cardBorder),
                  const SizedBox(height: 20),

                  // Section 5: App Updates
                  Row(
                    children: [
                      Icon(Icons.system_update_rounded, color: PlixTheme.plexGold, size: 22),
                      const SizedBox(width: 10),
                      const Text(
                        'App Updates',
                        style: TextStyle(
                          color: PlixTheme.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  _SettingsActionTile(
                    focusNode: _autoUpdateFocusNode,
                    onUp: () => _hasFavoritedJellyfinLibrary
                        ? _speedToSyncFocusNode.requestFocus()
                        : _hideWatchTogetherFocusNode.requestFocus(),
                    onDown: () => _checkUpdateBtnFocusNode.requestFocus(),
                    title: 'Automatically Check for Updates',
                    subtitle: 'Check for new versions when Plix launches or resumes from standby',
                    trailing: _autoCheckUpdates ? 'ON' : 'OFF',
                    isInteractive: true,
                    onTap: _toggleAutoUpdate,
                  ),
                  const SizedBox(height: 10),
                  _SettingsActionTile(
                    focusNode: _checkUpdateBtnFocusNode,
                    onUp: () => _autoUpdateFocusNode.requestFocus(),
                    onDown: () => _aboutVersionFocusNode.requestFocus(),
                    title: 'Check for Updates',
                    subtitle: 'Check for an updated version from update server',
                    trailing: _isCheckingUpdate ? 'Checking...' : 'Check Now',
                    isLoading: _isCheckingUpdate,
                    isInteractive: true,
                    onTap: _manualCheckForUpdates,
                  ),

                  const SizedBox(height: 28),
                  Divider(color: PlixTheme.cardBorder),
                  const SizedBox(height: 20),

                  // Section 6: About Plix
                  Row(
                    children: [
                      Icon(Icons.info_outline_rounded, color: PlixTheme.plexGold, size: 22),
                      const SizedBox(width: 10),
                      const Text(
                        'About Plix',
                        style: TextStyle(
                          color: PlixTheme.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  _SettingsActionTile(
                    focusNode: _aboutVersionFocusNode,
                    onUp: () => _checkUpdateBtnFocusNode.requestFocus(),
                    onDown: () => _aboutClientFocusNode.requestFocus(),
                    title: 'App Version',
                    subtitle: Platform.isWindows
                        ? 'Plix for Windows (MediaKit mpv)'
                        : (Platform.isLinux
                            ? 'Plix for Linux (MediaKit mpv)'
                            : (PlixDeviceHelper.isTelevision
                                ? 'Plix for Android TV (Media3 ExoPlayer)'
                                : 'Plix for Android (Media3 ExoPlayer)')),
                    trailing: 'v${UpdateService.currentVersion}',
                  ),
                  const SizedBox(height: 10),
                  _SettingsActionTile(
                    focusNode: _aboutClientFocusNode,
                    onUp: () => _aboutVersionFocusNode.requestFocus(),
                    onDown: () => _aboutWebsiteFocusNode.requestFocus(),
                    title: 'Client Identifier',
                    subtitle: widget.clientId,
                  ),
                  const SizedBox(height: 10),
                  _SettingsActionTile(
                    focusNode: _aboutWebsiteFocusNode,
                    onUp: () => _aboutClientFocusNode.requestFocus(),
                    title: 'Official Website',
                    subtitle: 'Visit plix.jman100.com for downloads & updates',
                    trailing: 'https://plix.jman100.com',
                    trailingBelow: isCompact,
                    isInteractive: true,
                    onTap: () => _openWebsite('https://plix.jman100.com'),
                  ),

                  const SizedBox(height: 48),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsActionTile extends StatefulWidget {
  final String title;
  final String subtitle;
  final String? trailing;
  final Widget? trailingWidget;
  final FocusNode? focusNode;
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final VoidCallback? onTap;
  final bool isInteractive;
  final bool isLoading;
  final bool trailingBelow;

  const _SettingsActionTile({
    required this.title,
    required this.subtitle,
    this.trailing,
    this.trailingWidget,
    this.focusNode,
    this.onUp,
    this.onDown,
    this.onTap,
    this.isInteractive = false,
    this.isLoading = false,
    this.trailingBelow = false,
  });

  @override
  State<_SettingsActionTile> createState() => _SettingsActionTileState();
}

class _SettingsActionTileState extends State<_SettingsActionTile> {
  late FocusNode _node;
  bool _isFocused = false;
  bool _isHovered = false;

  @override
  void initState() {
    super.initState();
    _node = widget.focusNode ?? FocusNode();
    _node.addListener(_handleFocus);
  }

  void _handleFocus() {
    if (mounted) {
      setState(() => _isFocused = _node.hasFocus);
      if (_node.hasFocus) {
        Scrollable.ensureVisible(
          context,
          alignment: 0.35,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOutCubic,
        );
      }
    }
  }

  @override
  void dispose() {
    if (widget.focusNode == null) _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isTv = PlixDeviceHelper.isTelevision;
    final isHighlighted = (isTv && _isFocused) || _isHovered;
    final accent = PlixTheme.plexGold;
    final isGlass = PlixTheme.isGlass;

    return Focus(
      focusNode: _node,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent || event is KeyRepeatEvent) {
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowUp && widget.onUp != null) {
            widget.onUp!();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowDown && widget.onDown != null) {
            widget.onDown!();
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              (key == LogicalKeyboardKey.select ||
                  key == LogicalKeyboardKey.enter ||
                  key == LogicalKeyboardKey.space ||
                  key == LogicalKeyboardKey.gameButtonA ||
                  key == LogicalKeyboardKey.gameButtonSelect ||
                  key == LogicalKeyboardKey.numpadEnter)) {
            if (widget.isInteractive && widget.onTap != null) {
              widget.onTap!();
              return KeyEventResult.handled;
            }
          }
        }
        return KeyEventResult.ignored;
      },
      child: InkWell(
        canRequestFocus: false,
        onTap: widget.isInteractive ? widget.onTap : null,
        onHover: (hovered) {
          if (Platform.isWindows) setState(() => _isHovered = hovered);
        },
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: PlixDeviceHelper.isTelevision ? Duration.zero : const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: isGlass
              ? PlixTheme.glassBoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  isHighlighted: isHighlighted,
                  accent: accent,
                  borderWidth: isHighlighted ? 1.8 : 1.0,
                )
              : BoxDecoration(
                  color: isHighlighted
                      ? PlixTheme.cardFocused
                      : (PlixTheme.isOLED ? const Color(0xFF000000) : PlixTheme.card),
                  borderRadius: BorderRadius.circular(10),
                  border: PlixTheme.outlineBorder(
                    isHighlighted: isHighlighted,
                    unhighlightColor: PlixTheme.cardBorder,
                    highlightWidth: 2.0,
                    unhighlightWidth: 1.2,
                  ),
                  boxShadow: (isHighlighted && !PlixTheme.isRainbowBorder)
                      ? [
                          BoxShadow(
                            color: accent.withOpacity(0.35),
                            blurRadius: 8,
                            spreadRadius: 1,
                          )
                        ]
                      : null,
                ),
          child: Stack(
            children: [
              if (isGlass) PlixTheme.buildGlassReflectionLayer(borderRadius: BorderRadius.circular(10)),
              widget.trailingBelow
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.title,
                                    style: TextStyle(
                                      color: isHighlighted ? Colors.white : PlixTheme.textPrimary,
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    widget.subtitle,
                                    style: const TextStyle(
                                      color: PlixTheme.textSecondary,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (widget.trailingWidget != null) ...[
                              const SizedBox(width: 10),
                              widget.trailingWidget!,
                            ],
                          ],
                        ),
                        if (widget.trailing != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            widget.trailing!,
                            style: TextStyle(
                              color: accent,
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.title,
                                style: TextStyle(
                                  color: isHighlighted ? Colors.white : PlixTheme.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                widget.subtitle,
                                style: const TextStyle(
                                  color: PlixTheme.textSecondary,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.trailingWidget != null) ...[
                          const SizedBox(width: 14),
                          widget.trailingWidget!,
                        ] else if (widget.isLoading) ...[
                          const SizedBox(width: 14),
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(accent),
                            ),
                          ),
                        ] else if (widget.trailing != null) ...[
                          const SizedBox(width: 14),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: isHighlighted
                                  ? (PlixTheme.isRainbow ? null : accent)
                                  : PlixTheme.surface,
                              gradient: (isHighlighted && PlixTheme.isRainbow) ? PlixTheme.rainbowButtonGradient : null,
                              borderRadius: BorderRadius.circular(6),
                              border: isHighlighted && PlixTheme.isRainbow
                                  ? PlixTheme.rainbowOutlineBorder(width: 1.2)
                                  : Border.all(
                                      color: isHighlighted ? accent : PlixTheme.cardBorder,
                                    ),
                            ),
                            child: Text(
                              widget.trailing!,
                              style: TextStyle(
                                color: isHighlighted ? (PlixTheme.isRainbow ? Colors.white : Colors.black) : Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerPickerTile extends StatefulWidget {
  final PlexServer server;
  final String? configuredUrl;
  final VoidCallback onTap;
  final bool autofocus;

  const _ServerPickerTile({
    required this.server,
    this.configuredUrl,
    required this.onTap,
    this.autofocus = false,
  });

  @override
  State<_ServerPickerTile> createState() => _ServerPickerTileState();
}

class _ServerPickerTileState extends State<_ServerPickerTile> {
  final FocusNode _fn = FocusNode();

  @override
  void dispose() {
    _fn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _fn,
      autofocus: widget.autofocus,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
             event.logicalKey == LogicalKeyboardKey.enter ||
             event.logicalKey == LogicalKeyboardKey.gameButtonA)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AnimatedBuilder(
        animation: _fn,
        builder: (context, _) {
          final isFocused = _fn.hasFocus;
          return InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: isFocused ? Colors.white.withOpacity(0.15) : Colors.white.withOpacity(0.06),
                borderRadius: BorderRadius.circular(10),
                border: isFocused && PlixTheme.isRainbow
                    ? PlixTheme.rainbowOutlineBorder(width: 2.0)
                    : Border.all(
                        color: isFocused ? PlixTheme.plexGold : Colors.white.withOpacity(0.1),
                        width: isFocused ? 1.5 : 1,
                      ),
              ),
              child: Row(
                children: [
                  Icon(
                    widget.server.isJellyfin ? Icons.movie_filter_rounded : Icons.dns_rounded,
                    color: PlixTheme.plexGold,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${widget.server.name} (${widget.server.isJellyfin ? "Jellyfin" : "Plex"})',
                          style: TextStyle(
                            color: isFocused ? Colors.white : Colors.white70,
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.configuredUrl != null && widget.configuredUrl!.isNotEmpty
                              ? widget.configuredUrl!
                              : 'Not configured',
                          style: TextStyle(
                            color: widget.configuredUrl != null && widget.configuredUrl!.isNotEmpty
                                ? Colors.greenAccent
                                : PlixTheme.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: PlixTheme.textSecondary, size: 20),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
