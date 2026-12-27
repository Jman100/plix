import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_theme.dart';
import '../models/plex_server.dart';
import '../services/plex_auth_service.dart';
import '../services/plex_server_service.dart';
import '../services/plix_device_helper.dart';
import '../services/profile_service.dart';
import '../services/ratings_service.dart';
import '../services/seerr_service.dart';
import '../services/watch_together_service.dart';
import '../widgets/brand_logo.dart';
import '../widgets/plix_button.dart';
import '../widgets/plix_tv_text_field.dart';
import 'home_screen.dart';
import 'server_select_screen.dart';

class SetupTutorialItem {
  final IconData icon;
  final String title;
  final String description;

  const SetupTutorialItem({
    required this.icon,
    required this.title,
    required this.description,
  });
}

/// Reusable full-screen tutorial page used during fresh-install onboarding
/// (Profile Setup intro and Favorite Libraries intro).
class SetupTutorialScreen extends StatefulWidget {
  final String? stepBadge;
  final IconData icon;
  final Color? accentColor;
  final String title;
  final String subtitle;
  final List<SetupTutorialItem> items;
  final String buttonLabel;
  final VoidCallback onContinue;

  const SetupTutorialScreen({
    super.key,
    this.stepBadge,
    required this.icon,
    this.accentColor,
    required this.title,
    required this.subtitle,
    required this.items,
    this.buttonLabel = 'Continue',
    required this.onContinue,
  });

  @override
  State<SetupTutorialScreen> createState() => _SetupTutorialScreenState();
}

class _SetupTutorialScreenState extends State<SetupTutorialScreen> {
  final FocusNode _continueFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    final isMobile = !PlixDeviceHelper.isTelevision && (Platform.isAndroid || Platform.isIOS);
    if (!isMobile) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _continueFocusNode.canRequestFocus) {
          _continueFocusNode.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _continueFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor ?? PlixTheme.plexGold;
    final isCompact = PlixDeviceHelper.isCompact(context);
    final isTv = PlixDeviceHelper.isTelevision;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: PlixTheme.background,
        body: Container(
          decoration: PlixTheme.backgroundDecoration,
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isCompact ? 20 : (isTv ? 56 : 36),
                  vertical: isCompact ? 16 : 16,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: isTv ? 860 : 620),
                  child: Container(
                    padding: EdgeInsets.all(isCompact ? 20 : (isTv ? 26 : 24)),
                    decoration: BoxDecoration(
                      color: PlixTheme.surface.withOpacity(0.92),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: accent.withOpacity(0.35),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.55),
                          blurRadius: 32,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: accent.withOpacity(0.16),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: accent.withOpacity(0.45),
                                  width: 1.2,
                                ),
                              ),
                              child: Icon(
                                widget.icon,
                                color: accent,
                                size: isCompact ? 26 : 32,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (widget.stepBadge != null) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: accent.withOpacity(0.14),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        widget.stepBadge!,
                                        style: TextStyle(
                                          color: accent,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                  ],
                                  Text(
                                    widget.title,
                                    style: TextStyle(
                                      color: PlixTheme.textPrimary,
                                      fontSize: isCompact ? 22 : (isTv ? 28 : 25),
                                      fontWeight: FontWeight.bold,
                                      height: 1.15,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!isCompact) ...[
                              const SizedBox(width: 12),
                              const PlixAppLogo(
                                size: 36,
                                showWordmark: false,
                                borderRadius: 9,
                                glow: false,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          widget.subtitle,
                          style: TextStyle(
                            color: PlixTheme.textSecondary,
                            fontSize: isCompact ? 13.5 : (isTv ? 15.5 : 14.5),
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 16),
                        for (int i = 0; i < widget.items.length; i++) ...[
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: isCompact ? 14 : 16,
                              vertical: isCompact ? 10 : 11,
                            ),
                            decoration: BoxDecoration(
                              color: PlixTheme.background.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: PlixTheme.cardBorder,
                                width: 1,
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(9),
                                  decoration: BoxDecoration(
                                    color: accent.withOpacity(0.14),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    widget.items[i].icon,
                                    color: accent,
                                    size: isCompact ? 18 : 21,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        widget.items[i].title,
                                        style: TextStyle(
                                          color: PlixTheme.textPrimary,
                                          fontSize: isCompact ? 14 : 15.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        widget.items[i].description,
                                        style: TextStyle(
                                          color: PlixTheme.textSecondary,
                                          fontSize: isCompact ? 12.5 : 13.5,
                                          height: 1.38,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (i < widget.items.length - 1) const SizedBox(height: 8),
                        ],
                        const SizedBox(height: 18),
                        Align(
                          alignment: Alignment.centerRight,
                          child: PlixButton(
                            focusNode: _continueFocusNode,
                            autofocus: PlixDeviceHelper.isTelevision || !(Platform.isAndroid || Platform.isIOS),
                            label: widget.buttonLabel,
                            icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                            isPrimary: true,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 14,
                            ),
                            blockUp: true,
                            blockDown: true,
                            blockLeft: true,
                            blockRight: true,
                            onPressed: widget.onContinue,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 3-step settings wizard shown right after favorite libraries are selected
/// during a fresh install:
///  Step 0: Seerr / Media Requests (optional URL + server selection)
///  Step 1: Playback Options
///  Step 2: Appearance & Interface Options
class SetupWizardScreen extends StatefulWidget {
  final PlexAuthService authService;
  final PlexServerService serverService;
  final List<PlexServer> servers;
  final PlexServer? primaryServer;

  const SetupWizardScreen({
    super.key,
    required this.authService,
    required this.serverService,
    required this.servers,
    this.primaryServer,
  });

  @override
  State<SetupWizardScreen> createState() => _SetupWizardScreenState();
}

class _SetupWizardScreenState extends State<SetupWizardScreen> {
  int _step = 0; // 0 = Seerr, 1 = Playback, 2 = Appearance

  // Step 0: Seerr
  bool _showSeerrForm = false;
  bool _isSeerrKeyboardOpen = false;
  bool _showWizardIntroSplash = true;
  late List<PlexServer> _plexServers;
  String? _selectedSeerrServerId;
  final TextEditingController _seerrUrlController = TextEditingController();
  final ScrollController _wizardScrollController = ScrollController();
  bool _isTestingSeerr = false;
  String? _seerrStatusMessage;
  bool _seerrStatusIsError = false;

  // Step 1: Playback options
  bool _autoplayNextEpisode = true;
  bool _autoSkipIntro = false;
  String _matchFrameRateMode = 'off'; // 'off', 'sdr', 'all'

  // Step 2: Appearance & interface options
  RatingsMode _ratingsMode = RatingsMode.detailsOnly;
  bool _playTvShowThemes = true;
  bool _tvPlayerCastCrew = false;
  bool _hideWatchTogether = false;

  bool _isSaving = false;

  // Focus nodes
  final FocusNode _seerrYesFocus = FocusNode();
  final FocusNode _seerrNoFocus = FocusNode();
  final FocusNode _seerrUrlFocus = FocusNode();
  final FocusNode _seerrTestSaveFocus = FocusNode();
  final FocusNode _seerrSkipFocus = FocusNode();
  final Map<String, FocusNode> _seerrServerFocusNodes = {};

  final FocusNode _autoplayFocus = FocusNode();
  final FocusNode _autoSkipFocus = FocusNode();
  final FocusNode _matchRateFocus = FocusNode();
  final FocusNode _playbackNextFocus = FocusNode();

  final FocusNode _ratingsFocus = FocusNode();
  final FocusNode _themesFocus = FocusNode();
  final FocusNode _castCrewFocus = FocusNode();
  final FocusNode _watchTogetherFocus = FocusNode();
  final FocusNode _finishFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _plexServers = widget.servers.where((s) => !s.isJellyfin).toList();
    if (_plexServers.isNotEmpty) {
      final preferred = widget.primaryServer != null && !widget.primaryServer!.isJellyfin
          ? widget.primaryServer!.clientIdentifier
          : _plexServers.first.clientIdentifier;
      _selectedSeerrServerId = preferred;
      for (final s in _plexServers) {
        _seerrServerFocusNodes[s.clientIdentifier] = FocusNode();
      }
    } else if (widget.primaryServer != null) {
      _selectedSeerrServerId = widget.primaryServer!.clientIdentifier;
    } else if (widget.servers.isNotEmpty) {
      _selectedSeerrServerId = widget.servers.first.clientIdentifier;
    }

    final isMobile = !PlixDeviceHelper.isTelevision && (Platform.isAndroid || Platform.isIOS);
    _loadInitialValues();
    Future.delayed(const Duration(milliseconds: 1000), () {
      if (!mounted) return;
      setState(() => _showWizardIntroSplash = false);
      if (!isMobile) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _seerrNoFocus.canRequestFocus) {
            _seerrNoFocus.requestFocus();
          }
        });
      }
    });
  }

  Future<void> _loadInitialValues() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final autoplay = prefs.getBool(ProfileService.key('autoplay_next_episode')) ?? true;
      final autoSkip = prefs.getBool(ProfileService.key('auto_skip_intro')) ?? false;
      final matchMode = prefs.getString(ProfileService.key('match_content_frame_rate_mode')) ??
          ((prefs.getBool(ProfileService.key('match_content_frame_rate')) ?? false) ? 'all' : 'off');
      final themes = prefs.getBool(ProfileService.key('play_tv_show_themes')) ?? true;
      final castCrew = prefs.getBool(ProfileService.key('tv_player_cast_crew')) ?? false;
      final hideWt = WatchTogetherService.instance.hideWatchTogetherNotifier.value;

      if (!mounted) return;
      setState(() {
        _autoplayNextEpisode = autoplay;
        _autoSkipIntro = autoSkip;
        _matchFrameRateMode = matchMode;
        _ratingsMode = RatingsService.instance.mode;
        _playTvShowThemes = themes;
        _tvPlayerCastCrew = castCrew;
        _hideWatchTogether = hideWt;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _seerrUrlController.dispose();
    _wizardScrollController.dispose();
    _seerrYesFocus.dispose();
    _seerrNoFocus.dispose();
    _seerrUrlFocus.dispose();
    _seerrTestSaveFocus.dispose();
    _seerrSkipFocus.dispose();
    for (final n in _seerrServerFocusNodes.values) {
      n.dispose();
    }
    _autoplayFocus.dispose();
    _autoSkipFocus.dispose();
    _matchRateFocus.dispose();
    _playbackNextFocus.dispose();
    _ratingsFocus.dispose();
    _themesFocus.dispose();
    _castCrewFocus.dispose();
    _watchTogetherFocus.dispose();
    _finishFocus.dispose();
    super.dispose();
  }

  void _goToStep(int newStep) {
    final isMobile = !PlixDeviceHelper.isTelevision && (Platform.isAndroid || Platform.isIOS);
    setState(() {
      _step = newStep;
    });
    if (isMobile) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (newStep == 1) {
        _autoplayFocus.requestFocus();
      } else if (newStep == 2) {
        _ratingsFocus.requestFocus();
      } else if (newStep == 0) {
        (_showSeerrForm ? _seerrUrlFocus : _seerrNoFocus).requestFocus();
      }
    });
  }

  Future<void> _skipSeerr() async {
    await SeerrService().setRequestsEnabled(false);
    if (!mounted) return;
    _goToStep(1);
  }

  Future<void> _testAndSaveSeerr() async {
    final rawUrl = _seerrUrlController.text.trim();
    if (rawUrl.isEmpty) {
      setState(() {
        _seerrStatusMessage = 'Please enter your Seerr URL first.';
        _seerrStatusIsError = true;
      });
      return;
    }

    final targetServerId = _selectedSeerrServerId ??
        widget.primaryServer?.clientIdentifier ??
        widget.servers.firstOrNull?.clientIdentifier;
    if (targetServerId == null) {
      setState(() {
        _seerrStatusMessage = 'No server available to attach Seerr to.';
        _seerrStatusIsError = true;
      });
      return;
    }

    setState(() {
      _isTestingSeerr = true;
      _seerrStatusMessage = 'Testing connection to Seerr...';
      _seerrStatusIsError = false;
    });

    final ok = await SeerrService().testConnection(rawUrl);
    if (!mounted) return;

    if (!ok) {
      setState(() {
        _isTestingSeerr = false;
        _seerrStatusMessage = 'Could not reach Seerr at that URL. Check the address and try again.';
        _seerrStatusIsError = true;
      });
      return;
    }

    await SeerrService().setSeerrUrl(targetServerId, rawUrl);
    await SeerrService().setRequestsEnabled(true);
    if (!mounted) return;
    setState(() {
      _isTestingSeerr = false;
      _seerrStatusMessage = 'Connected and saved!';
      _seerrStatusIsError = false;
    });
    _goToStep(1);
  }

  Future<void> _savePlaybackAndContinue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(ProfileService.key('autoplay_next_episode'), _autoplayNextEpisode);
      await prefs.setBool('autoplay_next_episode', _autoplayNextEpisode);
      await prefs.setBool(ProfileService.key('auto_skip_intro'), _autoSkipIntro);
      await prefs.setBool('auto_skip_intro', _autoSkipIntro);
      await prefs.setString(ProfileService.key('match_content_frame_rate_mode'), _matchFrameRateMode);
      await prefs.setString('match_content_frame_rate_mode', _matchFrameRateMode);
      final boolCompat = _matchFrameRateMode == 'all';
      await prefs.setBool(ProfileService.key('match_content_frame_rate'), boolCompat);
      await prefs.setBool('match_content_frame_rate', boolCompat);
    } catch (_) {}
    if (!mounted) return;
    _goToStep(2);
  }

  Future<void> _finishWizard() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(ProfileService.key('play_tv_show_themes'), _playTvShowThemes);
      await prefs.setBool(ProfileService.key('tv_player_cast_crew'), _tvPlayerCastCrew);
      await RatingsService.instance.setMode(_ratingsMode);
      await WatchTogetherService.instance.setHideWatchTogether(_hideWatchTogether);

      // Ensure the interactive home screen navigation tour runs once Home loads.
      await prefs.setBool('plix_welcome_tour_shown', false);
      await prefs.setBool('plix_fresh_install_pending_tour', true);

      PlexServer? targetServer = widget.primaryServer;
      if (targetServer == null && widget.servers.isNotEmpty) {
        final activeId = await widget.serverService.getActiveServerId();
        targetServer = widget.servers.firstWhere(
          (s) => s.clientIdentifier == activeId,
          orElse: () => widget.servers.first,
        );
      }

      if (targetServer != null) {
        await widget.serverService.setActiveServerId(targetServer.clientIdentifier);
        await widget.serverService.testAndResolveBestConnection(targetServer);
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => HomeScreen(
              server: targetServer!,
              authService: widget.authService,
              serverService: widget.serverService,
            ),
          ),
          (route) => false,
        );
        return;
      }

      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => ServerSelectScreen(
            servers: widget.servers,
            authService: widget.authService,
            serverService: widget.serverService,
          ),
        ),
        (route) => false,
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  String _matchFrameRateLabel(String mode) {
    switch (mode) {
      case 'sdr_only':
        return 'SDR Only';
      case 'all':
        return 'All Content';
      default:
        return 'Disabled';
    }
  }

  void _cycleMatchFrameRate() {
    setState(() {
      if (_matchFrameRateMode == 'off') {
        _matchFrameRateMode = 'sdr_only';
      } else if (_matchFrameRateMode == 'sdr_only') {
        _matchFrameRateMode = 'all';
      } else {
        _matchFrameRateMode = 'off';
      }
    });
  }

  String _ratingsLabel(RatingsMode mode) {
    switch (mode) {
      case RatingsMode.posters:
        return 'All Posters';
      case RatingsMode.detailsOnly:
        return 'Details Only';
      case RatingsMode.off:
        return 'Off';
    }
  }

  void _cycleRatingsMode() {
    setState(() {
      if (_ratingsMode == RatingsMode.detailsOnly) {
        _ratingsMode = RatingsMode.posters;
      } else if (_ratingsMode == RatingsMode.posters) {
        _ratingsMode = RatingsMode.off;
      } else {
        _ratingsMode = RatingsMode.detailsOnly;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_showWizardIntroSplash) {
      return Scaffold(
        backgroundColor: PlixTheme.background,
        body: Container(
          decoration: PlixTheme.backgroundDecoration,
          child: const Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                PlixAppLogo(
                  size: 64,
                  showWordmark: false,
                  borderRadius: 16,
                  glow: true,
                ),
                SizedBox(width: 18),
                PlixWordmark(fontSize: 44),
              ],
            ),
          ),
        ),
      );
    }

    final isCompact = PlixDeviceHelper.isCompact(context);
    final isTv = PlixDeviceHelper.isTelevision;
    final viewInsetsBottom = MediaQuery.of(context).viewInsets.bottom;
    final isKeyboardOpen = _isSeerrKeyboardOpen || viewInsetsBottom > 0;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: PlixTheme.background,
        resizeToAvoidBottomInset: true,
        body: Container(
          decoration: PlixTheme.backgroundDecoration,
          child: SafeArea(
            child: Align(
              alignment: isKeyboardOpen ? Alignment.topCenter : Alignment.center,
              child: SingleChildScrollView(
                controller: _wizardScrollController,
                padding: EdgeInsets.only(
                  left: isCompact ? 18 : (isTv ? 48 : 32),
                  right: isCompact ? 18 : (isTv ? 48 : 32),
                  top: isCompact ? 14 : (isKeyboardOpen ? 16 : 12),
                  bottom: isKeyboardOpen ? 24 : (isCompact ? 14 : 12),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: isTv ? 920 : 680),
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isCompact ? 18 : (isTv ? 28 : 24),
                      vertical: isCompact ? 16 : (isTv ? 20 : 20),
                    ),
                    decoration: BoxDecoration(
                      color: PlixTheme.surface.withOpacity(0.92),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: PlixTheme.cardBorder, width: 1.4),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.55),
                          blurRadius: 32,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildStepHeader(isCompact),
                        const SizedBox(height: 14),
                        if (_step == 0) _buildSeerrStep(isCompact, isTv),
                        if (_step == 1) _buildPlaybackStep(isCompact, isTv),
                        if (_step == 2) _buildAppearanceStep(isCompact, isTv),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepHeader(bool isCompact) {
    const labels = ['Requests', 'Playback', 'Appearance'];
    return Row(
      children: [
        const PlixAppLogo(size: 32, showWordmark: false, borderRadius: 8, glow: false),
        const SizedBox(width: 12),
        Text(
          'Setup Preferences',
          style: TextStyle(
            color: PlixTheme.textPrimary,
            fontSize: isCompact ? 16 : 19,
            fontWeight: FontWeight.bold,
          ),
        ),
        const Spacer(),
        if (isCompact)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: PlixTheme.plexGold.withOpacity(0.2),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: PlixTheme.plexGold),
            ),
            child: Text(
              '${_step + 1}. ${labels[_step]}',
              style: TextStyle(
                color: PlixTheme.plexGold,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
            ),
          )
        else
          Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(labels.length, (idx) {
              final isActive = idx == _step;
              final isDone = idx < _step;
              return Padding(
                padding: EdgeInsets.only(left: idx == 0 ? 0 : 8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                  decoration: BoxDecoration(
                    color: isActive
                        ? PlixTheme.plexGold.withOpacity(0.2)
                        : (isDone ? Colors.green.withOpacity(0.16) : PlixTheme.background.withOpacity(0.6)),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isActive
                          ? PlixTheme.plexGold
                          : (isDone ? Colors.greenAccent.withOpacity(0.6) : PlixTheme.cardBorder),
                    ),
                  ),
                  child: Text(
                    '${idx + 1}. ${labels[idx]}',
                    style: TextStyle(
                      color: isActive
                          ? PlixTheme.plexGold
                          : (isDone ? Colors.greenAccent : PlixTheme.textSecondary),
                      fontSize: 12,
                      fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                    ),
                  ),
                ),
              );
            }),
          ),
      ],
    );
  }

  Widget _buildSeerrStep(bool isCompact, bool isTv) {
    final isKeyboardOpen = _isSeerrKeyboardOpen || MediaQuery.of(context).viewInsets.bottom > 0;
    final hideExtraForKeyboard = isKeyboardOpen && _showSeerrForm;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!hideExtraForKeyboard) ...[
          Text(
            'Enable Media Requests with Seerr?',
            style: TextStyle(
              color: PlixTheme.textPrimary,
              fontSize: isCompact ? 20 : 25,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Connect your Seerr (or Overseerr / Jellyseerr) server so you can discover and request movies or TV shows right inside Plix. You can also set this up later in Settings.',
            style: TextStyle(
              color: PlixTheme.textSecondary,
              fontSize: isCompact ? 13 : 14.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
        ],
        if (!_showSeerrForm) ...[
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              PlixButton(
                focusNode: _seerrNoFocus,
                autofocus: PlixDeviceHelper.isTelevision || !(Platform.isAndroid || Platform.isIOS),
                label: 'No, skip for now',
                isPrimary: false,
                padding: EdgeInsets.symmetric(horizontal: isCompact ? 18 : 22, vertical: 13),
                onRight: () => _seerrYesFocus.requestFocus(),
                onPressed: _skipSeerr,
              ),
              PlixButton(
                focusNode: _seerrYesFocus,
                label: 'Yes, enable Requests',
                icon: const Icon(Icons.add_to_queue_rounded, size: 18),
                isPrimary: false,
                padding: EdgeInsets.symmetric(horizontal: isCompact ? 18 : 22, vertical: 13),
                onLeft: () => _seerrNoFocus.requestFocus(),
                onPressed: () {
                  final isMobile = !PlixDeviceHelper.isTelevision && (Platform.isAndroid || Platform.isIOS);
                  setState(() {
                    _showSeerrForm = true;
                    _seerrStatusMessage = null;
                  });
                  if (!isMobile) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) {
                        if (_plexServers.length > 1) {
                          _seerrServerFocusNodes[_selectedSeerrServerId]?.requestFocus();
                        } else {
                          _seerrUrlFocus.requestFocus();
                        }
                      }
                    });
                  }
                },
              ),
            ],
          ),
        ] else ...[
          if (_plexServers.length > 1 && !hideExtraForKeyboard) ...[
            Text(
              'Which Plex server is this Seerr connection for?',
              style: TextStyle(
                color: PlixTheme.textPrimary,
                fontSize: isCompact ? 13.5 : 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            FocusTraversalGroup(
              policy: ReadingOrderTraversalPolicy(),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _plexServers.map((s) {
                  final selected = _selectedSeerrServerId == s.clientIdentifier;
                  return PlixButton(
                    focusNode: _seerrServerFocusNodes[s.clientIdentifier],
                    label: s.name,
                    icon: Icon(
                      selected ? Icons.check_circle_rounded : Icons.dns_rounded,
                      size: 16,
                    ),
                    isPrimary: selected,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    onPressed: () {
                      setState(() => _selectedSeerrServerId = s.clientIdentifier);
                    },
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 18),
          ],
          Text(
            'Seerr Server URL',
            style: TextStyle(
              color: PlixTheme.textPrimary,
              fontSize: isCompact ? 13.5 : 14.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: _seerrUrlFocus,
            builder: (context, _) {
              final isFocused = _seerrUrlFocus.hasFocus;
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: PlixTheme.background,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isFocused ? PlixTheme.plexGold : PlixTheme.cardBorder,
                    width: isFocused ? 1.8 : 1.0,
                  ),
                  boxShadow: isFocused
                      ? [
                          BoxShadow(
                            color: PlixTheme.plexGold.withOpacity(0.28),
                            blurRadius: 8,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.link_rounded,
                      color: isFocused ? PlixTheme.plexGold : PlixTheme.textSecondary,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 28,
                        child: PlixTvTextField(
                          controller: _seerrUrlController,
                          focusNode: _seerrUrlFocus,
                          isUrl: true,
                          imeAction: 'done',
                          keyboardType: TextInputType.url,
                          hintText: 'https://seerr.example.com',
                          style: const TextStyle(
                            color: PlixTheme.textPrimary,
                            fontSize: 15,
                          ),
                          hintStyle: TextStyle(
                            color: PlixTheme.textSecondary.withOpacity(0.6),
                            fontSize: 15,
                          ),
                          onUp: _plexServers.length > 1
                              ? () => _seerrServerFocusNodes[_selectedSeerrServerId]?.requestFocus()
                              : null,
                          onDown: () => _seerrTestSaveFocus.requestFocus(),
                          onKeyboardStateChanged: (open) {
                            if (mounted && _isSeerrKeyboardOpen != open) {
                              setState(() => _isSeerrKeyboardOpen = open);
                            }
                          },
                          onSubmitted: (_) => _testAndSaveSeerr(),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          if (_seerrStatusMessage != null) ...[
            const SizedBox(height: 10),
            Text(
              _seerrStatusMessage!,
              style: TextStyle(
                color: _seerrStatusIsError ? Colors.redAccent : Colors.greenAccent,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          const SizedBox(height: 20),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.end,
            children: [
              PlixButton(
                focusNode: _seerrSkipFocus,
                label: 'Skip Instead',
                isPrimary: false,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                onUp: () => _seerrUrlFocus.requestFocus(),
                onRight: () => _seerrTestSaveFocus.requestFocus(),
                onPressed: _skipSeerr,
              ),
              PlixButton(
                focusNode: _seerrTestSaveFocus,
                label: _isTestingSeerr ? 'Testing...' : 'Test & Save',
                icon: _isTestingSeerr
                    ? null
                    : const Icon(Icons.check_rounded, size: 18),
                isPrimary: false,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                onUp: () => _seerrUrlFocus.requestFocus(),
                onLeft: () => _seerrSkipFocus.requestFocus(),
                onPressed: _isTestingSeerr ? () {} : _testAndSaveSeerr,
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildPlaybackStep(bool isCompact, bool isTv) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Playback Preferences',
          style: TextStyle(
            color: PlixTheme.textPrimary,
            fontSize: isCompact ? 20 : 25,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Choose how video playback behaves. Press Select/Enter on any row to toggle or cycle its value.',
          style: TextStyle(
            color: PlixTheme.textSecondary,
            fontSize: isCompact ? 13 : 14,
          ),
        ),
        const SizedBox(height: 18),
        _WizardOptionRow(
          key: const ValueKey('wizard_autoplay'),
          focusNode: _autoplayFocus,
          icon: Icons.skip_next_rounded,
          title: 'Autoplay Next Episode',
          description: 'Automatically begins the next episode when the current episode finishes.',
          valueLabel: _autoplayNextEpisode ? 'Enabled' : 'Disabled',
          isActiveValue: _autoplayNextEpisode,
          onDown: () => _autoSkipFocus.requestFocus(),
          onTap: () => setState(() => _autoplayNextEpisode = !_autoplayNextEpisode),
        ),
        const SizedBox(height: 10),
        _WizardOptionRow(
          key: const ValueKey('wizard_autoskip'),
          focusNode: _autoSkipFocus,
          icon: Icons.fast_forward_rounded,
          title: 'Auto Skip Intro',
          description: 'Automatically skips opening credits when your server provides intro markers.',
          valueLabel: _autoSkipIntro ? 'Enabled' : 'Disabled',
          isActiveValue: _autoSkipIntro,
          onUp: () => _autoplayFocus.requestFocus(),
          onDown: () => _matchRateFocus.requestFocus(),
          onTap: () => setState(() => _autoSkipIntro = !_autoSkipIntro),
        ),
        const SizedBox(height: 10),
        _WizardOptionRow(
          key: const ValueKey('wizard_matchrate'),
          focusNode: _matchRateFocus,
          icon: Icons.speed_rounded,
          title: 'Match Content Frame Rate',
          description: 'Matches your display refresh rate to the video (Disabled, SDR Only, or All Content) for smoother motion.',
          valueLabel: _matchFrameRateLabel(_matchFrameRateMode),
          isActiveValue: _matchFrameRateMode != 'off',
          onUp: () => _autoSkipFocus.requestFocus(),
          onDown: () => _playbackNextFocus.requestFocus(),
          onTap: _cycleMatchFrameRate,
        ),
        const SizedBox(height: 22),
        Align(
          alignment: Alignment.centerRight,
          child: PlixButton(
            focusNode: _playbackNextFocus,
            label: 'Save & Next',
            icon: const Icon(Icons.arrow_forward_rounded, size: 18),
            isPrimary: false,
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
            onUp: () => _matchRateFocus.requestFocus(),
            onPressed: _savePlaybackAndContinue,
          ),
        ),
      ],
    );
  }

  Widget _buildAppearanceStep(bool isCompact, bool isTv) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Appearance & Interface',
          style: TextStyle(
            color: PlixTheme.textPrimary,
            fontSize: isCompact ? 19 : 22,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Personalize what Plix shows while browsing and watching. You can change any of these later in Settings.',
          style: TextStyle(
            color: PlixTheme.textSecondary,
            fontSize: isCompact ? 12.5 : 13,
          ),
        ),
        const SizedBox(height: 12),
        _WizardOptionRow(
          key: const ValueKey('wizard_ratings'),
          focusNode: _ratingsFocus,
          icon: Icons.star_rounded,
          title: 'Content Ratings',
          description: 'Show critic and audience ratings on All Posters, on Details Only, or turn them Off.',
          valueLabel: _ratingsLabel(_ratingsMode),
          isActiveValue: _ratingsMode != RatingsMode.off,
          onDown: () => _themesFocus.requestFocus(),
          onTap: _cycleRatingsMode,
        ),
        const SizedBox(height: 7),
        _WizardOptionRow(
          key: const ValueKey('wizard_themes'),
          focusNode: _themesFocus,
          icon: Icons.music_note_rounded,
          title: 'Play TV Show Themes',
          description: 'Plays a show\'s background theme music when browsing its details page.',
          valueLabel: _playTvShowThemes ? 'Enabled' : 'Disabled',
          isActiveValue: _playTvShowThemes,
          onUp: () => _ratingsFocus.requestFocus(),
          onDown: () => _castCrewFocus.requestFocus(),
          onTap: () => setState(() => _playTvShowThemes = !_playTvShowThemes),
        ),
        const SizedBox(height: 7),
        _WizardOptionRow(
          key: const ValueKey('wizard_castcrew'),
          focusNode: _castCrewFocus,
          icon: Icons.groups_rounded,
          title: 'Cast & Crew on Player Overlay',
          description: 'Displays cast and crew members on the video player overlay when paused or viewing controls.',
          valueLabel: _tvPlayerCastCrew ? 'Enabled' : 'Disabled',
          isActiveValue: _tvPlayerCastCrew,
          onUp: () => _themesFocus.requestFocus(),
          onDown: () => _watchTogetherFocus.requestFocus(),
          onTap: () => setState(() => _tvPlayerCastCrew = !_tvPlayerCastCrew),
        ),
        const SizedBox(height: 7),
        _WizardOptionRow(
          key: const ValueKey('wizard_watchtogether'),
          focusNode: _watchTogetherFocus,
          icon: Icons.group_rounded,
          title: 'Watch Together in Sidebar',
          description: 'Shows or hides the Watch Together shortcut in the left navigation sidebar.',
          valueLabel: _hideWatchTogether ? 'Hidden' : 'Shown',
          isActiveValue: !_hideWatchTogether,
          onUp: () => _castCrewFocus.requestFocus(),
          onDown: () => _finishFocus.requestFocus(),
          onTap: () => setState(() => _hideWatchTogether = !_hideWatchTogether),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: PlixButton(
            focusNode: _finishFocus,
            label: _isSaving ? 'Finishing...' : 'Finish & Go Home',
            icon: const Icon(Icons.check_rounded, size: 18),
            isPrimary: false,
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 11),
            onUp: () => _watchTogetherFocus.requestFocus(),
            onPressed: _isSaving ? () {} : _finishWizard,
          ),
        ),
      ],
    );
  }
}

class _WizardOptionRow extends StatefulWidget {
  final FocusNode focusNode;
  final IconData icon;
  final String title;
  final String description;
  final String valueLabel;
  final bool isActiveValue;
  final VoidCallback onTap;
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  const _WizardOptionRow({
    super.key,
    required this.focusNode,
    required this.icon,
    required this.title,
    required this.description,
    required this.valueLabel,
    required this.isActiveValue,
    required this.onTap,
    this.onUp,
    this.onDown,
  });

  @override
  State<_WizardOptionRow> createState() => _WizardOptionRowState();
}

class _WizardOptionRowState extends State<_WizardOptionRow> {
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _isFocused = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant _WizardOptionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      widget.focusNode.addListener(_onFocusChange);
      _isFocused = widget.focusNode.hasFocus;
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    super.dispose();
  }

  void _onFocusChange() {
    if (mounted) setState(() => _isFocused = widget.focusNode.hasFocus);
  }

  @override
  Widget build(BuildContext context) {
    final accent = PlixTheme.plexGold;
    final isMobile = !PlixDeviceHelper.isTelevision && (Platform.isAndroid || Platform.isIOS);
    final showFocus = _isFocused && !isMobile;
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowUp && widget.onUp != null) {
            widget.onUp!();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowDown && widget.onDown != null) {
            widget.onDown!();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              key == LogicalKeyboardKey.space ||
              key == LogicalKeyboardKey.gameButtonA ||
              key == LogicalKeyboardKey.arrowRight ||
              key == LogicalKeyboardKey.arrowLeft) {
            widget.onTap();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          decoration: BoxDecoration(
            color: showFocus
                ? accent.withOpacity(0.14)
                : PlixTheme.background.withOpacity(0.65),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: showFocus ? accent : PlixTheme.cardBorder,
              width: showFocus ? 1.8 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: showFocus
                      ? accent.withOpacity(0.24)
                      : Colors.white.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  widget.icon,
                  color: showFocus ? accent : PlixTheme.textSecondary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(
                        color: PlixTheme.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.description,
                      style: const TextStyle(
                        color: PlixTheme.textSecondary,
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: widget.isActiveValue
                      ? accent.withOpacity(0.2)
                      : Colors.white.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: widget.isActiveValue
                        ? accent.withOpacity(0.7)
                        : PlixTheme.cardBorder,
                  ),
                ),
                child: Text(
                  widget.valueLabel,
                  style: TextStyle(
                    color: widget.isActiveValue ? accent : PlixTheme.textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
