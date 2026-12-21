import 'package:material_ui/material_ui.dart';
import 'state/app_state.dart';
import 'ui/screens.dart';
import 'ui/relay_permission_screen.dart';
import 'ui/splash.dart';
import 'ui/terms_screen.dart';
import 'config/legal_links.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

class NearChatApp extends StatelessWidget {
  const NearChatApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (context, _) => MaterialApp(
      key: ValueKey(state.demo || state.relayAllowed),
      title: 'Bluetooth Chat',
      debugShowCheckedModeBanner: false,
      themeMode: state.darkMode ? ThemeMode.dark : ThemeMode.light,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      builder: (context, child) => LayoutBuilder(
        builder: (context, constraints) {
          final media = MediaQuery.of(context);
          final width = constraints.maxWidth > 900
              ? 720.0
              : constraints.maxWidth;
          final gutter = (constraints.maxWidth - width) / 2;
          EdgeInsets adjusted(EdgeInsets insets) => insets.copyWith(
            left: (insets.left - gutter).clamp(0.0, double.infinity),
            right: (insets.right - gutter).clamp(0.0, double.infinity),
          );
          return ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Center(
              child: SizedBox(
                width: width,
                height: constraints.maxHeight,
                child: MediaQuery(
                  data: media.copyWith(
                    size: Size(width, constraints.maxHeight),
                    padding: adjusted(media.padding),
                    viewPadding: adjusted(media.viewPadding),
                    viewInsets: adjusted(media.viewInsets),
                  ),
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            ),
          );
        },
      ),
      home: state.preferences.getInt(acceptedTermsKey) == currentTermsVersion
          ? (state.relayAllowed || state.demo
                ? EntryScreen(state: state)
                : RelayPermissionScreen(state: state))
          : TermsScreen(
              onAccept: () async {
                if (!await state.preferences.setInt(
                  acceptedTermsKey,
                  currentTermsVersion,
                )) {
                  throw StateError('Could not save acceptance');
                }
                state.notifyTermsAccepted();
              },
            ),
    ),
  );

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF246BFD),
      brightness: brightness,
    );
    return ThemeData(
      useMaterial3: true,
      fontFamily: switch (defaultTargetPlatform) {
        TargetPlatform.android => 'sans-serif',
        TargetPlatform.iOS || TargetPlatform.macOS => '.SF UI Text',
        TargetPlatform.windows => 'Segoe UI',
        _ => null,
      },
      colorScheme: scheme,
      scaffoldBackgroundColor: brightness == Brightness.light
          ? const Color(0xFFF7F9FD)
          : const Color(0xFF101522),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: skyBlue,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        iconTheme: IconThemeData(color: Colors.white),
        actionsIconTheme: IconThemeData(color: Colors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        titleTextStyle: TextStyle(
          color: Colors.white,
          fontSize: 21,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
    );
  }
}

/// Start storage work immediately, in parallel with the one-time intro.
class NearChatStartup extends StatefulWidget {
  const NearChatStartup({super.key, required this.load});
  final Future<AppState> Function() load;
  @override
  State<NearChatStartup> createState() => _NearChatStartupState();
}

class _NearChatStartupState extends State<NearChatStartup> {
  AppState? state;
  bool failed = false, introDone = false;
  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final result = await widget.load();
      if (mounted) {
        setState(() => state = result);
      } else {
        result.dispose();
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void _finish() {
    if (mounted && !introDone) setState(() => introDone = true);
  }

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Bluetooth Chat could not load local settings. Please restart the app.',
              ),
            ),
          ),
        ),
      );
    }
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (state != null && (introDone || reduced)) {
      return NearChatApp(state: state!);
    }
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Bluetooth Chat',
      home: Material(
        color: skyBlue,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _finish,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: const Duration(milliseconds: 1500),
            onEnd: _finish,
            builder: (_, progress, _) =>
                SplashScreen(progress: reduced || introDone ? 1 : progress),
          ),
        ),
      ),
    );
  }
}
