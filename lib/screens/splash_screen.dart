import '../services/plix_device_helper.dart';
import 'profiles_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/brand_logo.dart';
import 'package:flutter/material.dart';
import '../app_theme.dart';
import '../models/plex_server.dart';
import '../services/plex_auth_service.dart';
import '../services/plex_server_service.dart';
import 'auth_chooser_screen.dart';
import 'home_screen.dart';
import 'favorite_libraries_screen.dart';
import '../services/profile_service.dart';
import 'profile_setup_screen.dart';

class SplashScreen extends StatefulWidget {
  final PlexAuthService authService;
  final PlexServerService serverService;

  const SplashScreen({
    super.key,
    required this.authService,
    required this.serverService,
  });

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<double> _fadeAnim;
  late Animation<double> _scaleAnim;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _fadeAnim = CurvedAnimation(parent: _animController, curve: Curves.easeIn);
    _scaleAnim = Tween<double>(begin: 0.9, end: 1.0).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeOutBack),
    );

    _animController.forward();
    _checkSession();
  }

  Future<void> _checkSession() async {
    // Brief splash delay concurrently with profile/prefs init
    await Future.wait([
      Future.delayed(const Duration(milliseconds: 1000)),
      ProfileService.instance.init(),
    ]);
    if (!mounted) return;

    if (ProfileService.instance.profiles.isEmpty) {
      _navigateToProfileSetup();
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final forceAlwaysAsk = ProfileService.instance.shouldForceAlwaysAsk;
    final alwaysAskProfile = forceAlwaysAsk || (prefs.getBool('plix_always_ask_profile') ?? false);
    if (alwaysAskProfile && ProfileService.instance.profiles.isNotEmpty) {
      _navigateToProfiles();
      return;
    }
    final token = await widget.authService.getSavedToken();
    final jfServers = await widget.serverService.getSavedJellyfinServers();
    final hasSavedToken = token != null && token.isNotEmpty;
    final hasSavedJf = jfServers.isNotEmpty;
    final hasSavedActiveServer = prefs.containsKey('plix_active_server_id') || prefs.containsKey('active_server_id');
    final hasSavedFavorites = prefs.containsKey('plix_favorite_library_composite_ids') || prefs.containsKey('favorite_libraries');
    final hasSavedThemes = prefs.containsKey('plix_theme_custom_accent') || prefs.containsKey('plix_theme');
    final hasExistingInstallData = hasSavedToken ||
        hasSavedJf ||
        hasSavedActiveServer ||
        hasSavedFavorites ||
        hasSavedThemes ||
        (prefs.getKeys().isNotEmpty && !prefs.containsKey('plix_is_fresh_install'));

    if (hasExistingInstallData) {
      // Existing install or app update: ensure welcome tour is permanently disabled
      await prefs.setBool('plix_welcome_tour_shown', true);
      await prefs.remove('plix_fresh_install_pending_tour');
      await prefs.remove('plix_is_fresh_install');
    } else {
      // Brand new clean install
      await prefs.setBool('plix_is_fresh_install', true);
    }

    if (!hasSavedToken && !hasSavedJf) {
      _navigateToAuthChooser();
      return;
    }

    try {
      final isOfflineFuture = _checkIfOffline();
      final cachedPlex = (token != null && token.isNotEmpty)
          ? await widget.serverService.getCachedPlexServers()
          : <PlexServer>[];
      final cachedServers = <PlexServer>[
        ...cachedPlex,
        ...jfServers,
      ];
      final savedActiveId = await widget.serverService.getActiveServerId();
      final pinnedIds = await widget.serverService.getPinnedServerIds();
      final favoriteIds = await widget.serverService.getFavoriteLibraryIds();
      final hasFavorites = favoriteIds != null && favoriteIds.isNotEmpty;
      final bool v160FavoritesPrompted = (prefs.getBool('plix_v160_favorites_prompted') ?? false) || hasFavorites;

      PlexServer pickSelectedServer(List<PlexServer> list) {
        if (list.isEmpty) {
          return PlexServer(
            name: 'Offline Server',
            clientIdentifier: savedActiveId ?? 'offline',
            accessToken: token ?? '',
            owned: true,
            connections: [],
          );
        }
        if (savedActiveId != null) {
          return list.firstWhere(
            (s) => s.clientIdentifier == savedActiveId,
            orElse: () => list.first,
          );
        }
        if (pinnedIds.isNotEmpty) {
          return list.firstWhere(
            (s) => pinnedIds.contains(s.clientIdentifier),
            orElse: () => list.first,
          );
        }
        return list.first;
      }

      final isOffline = await isOfflineFuture;
      if (!mounted) return;

      if (isOffline) {
        _navigateToHome(pickSelectedServer(cachedServers), isOffline: true);
        return;
      }

      // Fast path: if servers are already cached and onboarding is complete,
      // jump straight to HomeScreen without blocking on plex.tv or connection probes.
      if (cachedServers.isNotEmpty && v160FavoritesPrompted) {
        final selectedServer = pickSelectedServer(cachedServers);
        await widget.serverService.setActiveServerId(selectedServer.clientIdentifier);
        if (!mounted) return;
        _navigateToHome(selectedServer, preloadedServers: cachedServers);
        return;
      }

      final servers = <PlexServer>[];
      if (token != null && token.isNotEmpty) {
        final fetched = await widget.serverService.fetchServers(token);
        servers.addAll(fetched);
      } else {
        servers.addAll(jfServers);
      }
      if (!mounted) return;

      if (servers.isEmpty) {
        _navigateToAuthChooser();
        return;
      }

      final selectedServer = pickSelectedServer(servers);
      await widget.serverService.setActiveServerId(selectedServer.clientIdentifier);
      await widget.serverService.testAndResolveBestConnection(selectedServer);

      if (!v160FavoritesPrompted) {
        await prefs.setBool('plix_v160_favorites_prompted', true);
        _navigateToFavoriteLibraries(servers, selectedServer);
      } else {
        _navigateToHome(selectedServer, preloadedServers: servers);
      }
    } catch (_) {
      if (mounted) {
        final isOffline = await _checkIfOffline();
        if (isOffline && (hasSavedToken || hasSavedJf)) {
          final offlineServer = PlexServer(
            name: 'Offline Server',
            clientIdentifier: 'offline',
            accessToken: token ?? '',
            owned: true,
            connections: [],
          );
          _navigateToHome(offlineServer, isOffline: true);
        } else {
          _navigateToAuthChooser();
        }
      }
    }
  }

  Future<bool> _checkIfOffline() => PlixDeviceHelper.isDeviceOffline();

  void _navigateToProfiles() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ProfilesScreen(
          authService: widget.authService,
          serverService: widget.serverService,
        ),
      ),
    );
  }

  void _navigateToProfileSetup() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ProfileSetupScreen(
          authService: widget.authService,
          serverService: widget.serverService,
          isInitialSetup: true,
        ),
      ),
    );
  }

  void _navigateToAuthChooser() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => AuthChooserScreen(
          authService: widget.authService,
          serverService: widget.serverService,
        ),
      ),
    );
  }

  void _navigateToFavoriteLibraries(List<PlexServer> servers, PlexServer primaryServer) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => FavoriteLibrariesScreen(
          authService: widget.authService,
          serverService: widget.serverService,
          servers: servers,
          primaryServer: primaryServer,
          isInitialSetup: true,
        ),
      ),
    );
  }

  void _navigateToHome(
    PlexServer server, {
    bool isOffline = false,
    List<PlexServer>? preloadedServers,
  }) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => HomeScreen(
          server: server,
          authService: widget.authService,
          serverService: widget.serverService,
          isOfflineInitial: isOffline,
          preloadedServers: preloadedServers,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: PlixTheme.background,
      body: Center(
        child: FadeTransition(
          opacity: _fadeAnim,
          child: ScaleTransition(
            scale: _scaleAnim,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const PlixAppLogo(
                  size: 96,
                  borderRadius: 24,
                  glow: true,
                ),
                const SizedBox(height: 18),
                const PlixWordmark(
                  fontSize: 34,
                  letterSpacing: 1.5,
                  hasShadow: true,
                ),
                const SizedBox(height: 10),
                const Text(
                  'Universal Media Client',
                  style: TextStyle(
                    color: PlixTheme.textSecondary,
                    fontSize: 13,
                    letterSpacing: 2.0,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 44),
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor: AlwaysStoppedAnimation<Color>(PlixTheme.plexGold),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
