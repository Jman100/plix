import 'package:plix/screens/splash_screen.dart';
import 'package:plix/screens/favorite_libraries_screen.dart';
import 'package:plix/widgets/plix_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:plix/models/plex_server.dart';
import 'package:plix/screens/auth_chooser_screen.dart';
import 'package:plix/screens/home_screen.dart';
import 'package:plix/screens/jellyfin_connect_screen.dart';
import 'package:plix/services/plex_auth_service.dart';
import 'package:plix/services/plex_server_service.dart';
import 'package:plix/widgets/brand_logo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PlexAuthService authService;
  late PlexServerService serverService;

  final testServer = PlexServer(
    name: 'Test Server',
    clientIdentifier: 'test_srv',
    accessToken: 'tok_test',
    owned: true,
    connections: [],
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    authService = PlexAuthService();
    serverService = PlexServerService(authService: authService);
  });

  group('AuthChooserScreen Brand & Logo Styling', () {
    testWidgets('uses official PlixAppLogo and PlixWordmark', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AuthChooserScreen(
            authService: authService,
            serverService: serverService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PlixAppLogo), findsOneWidget);
      expect(find.byType(PlixWordmark), findsOneWidget);
    });

    testWidgets('uses PlexLogo and JellyfinLogo with official Jellyfin purple', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: AuthChooserScreen(
            authService: authService,
            serverService: serverService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PlexLogo), findsOneWidget);
      expect(find.byType(JellyfinLogo), findsOneWidget);

      final jfLogo = tester.widget<JellyfinLogo>(find.byType(JellyfinLogo));
      expect(jfLogo.color, equals(const Color(0xFF8E51DC)));
    });
  });

  group('JellyfinConnectScreen Focus Behavior', () {
    testWidgets('cursor defaults to Continue to Quick Connect button', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: JellyfinConnectScreen(
            authService: authService,
            serverService: serverService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Continue to Quick Connect button exists and is in the active focus tree
      final continueTextFinder = find.text('Continue to Quick Connect');
      expect(continueTextFinder, findsOneWidget);

      // Verify the Focus wrapper around Continue to Quick Connect has autofocus enabled
      final focusWidgets = tester.widgetList<Focus>(find.byType(Focus));
      final continueFocusWidget = focusWidgets.firstWhere(
        (f) => f.autofocus == true && f.debugLabel != 'Navigator',
      );
      expect(continueFocusWidget.autofocus, isTrue);
    });
  });

  group('Welcome Tour Splash Screen on HomeScreen', () {
    testWidgets('shows on fresh install first time login and locks focus', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('plix_fresh_install_pending_tour', true);
      await serverService.saveFavoriteLibraryIds(['test_srv_lib1']);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            server: testServer,
            authService: authService,
            serverService: serverService,
          ),
        ),
      );

      // Pump post-frame callback and sidebar expand animation
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Interactive sidebar navigation tour should appear on first step: Your Profile
      expect(find.text('Your Profile'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);

      // Verify focus lock properties on Next button
      final plixBtn = tester.widget<PlixButton>(find.byType(PlixButton).last);
      expect(plixBtn.blockUp, isTrue);
      expect(plixBtn.blockDown, isTrue);
      expect(plixBtn.blockLeft, isTrue);
      expect(plixBtn.blockRight, isTrue);

      // Check SharedPreferences flag was set to true and pending removed
      expect(prefs.getBool('plix_welcome_tour_shown'), isTrue);
      expect(prefs.containsKey('plix_fresh_install_pending_tour'), isFalse);

      // Advance through all steps: Profile -> Reorder Libraries -> Search -> Watchlist
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Reorder Libraries'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('3/4'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('4/4'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // Tour overlay dismissed
      expect(find.text('Your Profile'), findsNothing);
      expect(find.text('Done'), findsNothing);
    });

    testWidgets('never shows for existing users or updates without fresh install flag', (tester) async {
      // An existing user or app update will NOT have plix_fresh_install_pending_tour
      await serverService.saveFavoriteLibraryIds(['test_srv_lib1']);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            server: testServer,
            authService: authService,
            serverService: serverService,
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();

      expect(find.text('Atmosphere Themes & Styles'), findsNothing);
      expect(find.text('Get Started'), findsNothing);
    });

    testWidgets('does not show if already shown previously', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('plix_welcome_tour_shown', true);
      await prefs.setBool('plix_fresh_install_pending_tour', true);
      await serverService.saveFavoriteLibraryIds(['test_srv_lib1']);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            server: testServer,
            authService: authService,
            serverService: serverService,
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();

      expect(find.text('Atmosphere Themes & Styles'), findsNothing);
      expect(find.text('Get Started'), findsNothing);
    });
  });

  group('SplashScreen v1.6.0 Update Migration', () {
    testWidgets('updating users without v1.6.0 favorites prompted are shown favorite libraries screen', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final prefs = await SharedPreferences.getInstance();
      // Prior version install: token and active server exist, but v160 not prompted
      await prefs.setString('auth_token', 'saved_token_123');
      await prefs.setString('active_server_id', 'test_srv');
      await serverService.saveJellyfinServer(testServer);

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            authService: authService,
            serverService: serverService,
          ),
        ),
      );

      // Splash delay
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();

      // Should first show the Favorite Libraries tutorial, then FavoriteLibrariesScreen
      expect(find.text('Pick Your Favorite Libraries'), findsOneWidget);
      expect(prefs.getBool('plix_v160_favorites_prompted'), isTrue);

      await tester.tap(find.text('Choose Libraries'));
      await tester.pumpAndSettle();
      expect(find.byType(FavoriteLibrariesScreen), findsOneWidget);
    });

    testWidgets('users with v1.6.0 favorites already prompted bypass to HomeScreen', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', 'saved_token_123');
      await prefs.setString('active_server_id', 'test_srv');
      await prefs.setBool('plix_v160_favorites_prompted', true);
      await serverService.saveFavoriteLibraryIds(['test_srv_lib1']);
      await serverService.saveJellyfinServer(testServer);

      await tester.pumpWidget(
        MaterialApp(
          home: SplashScreen(
            authService: authService,
            serverService: serverService,
          ),
        ),
      );

      // Splash delay
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();

      // Should be navigated directly to HomeScreen, not FavoriteLibrariesScreen
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(FavoriteLibrariesScreen), findsNothing);
    });
  });
}
