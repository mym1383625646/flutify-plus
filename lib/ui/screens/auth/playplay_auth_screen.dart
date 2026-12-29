import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:provider/provider.dart';

import '../../../services/auth/auth_constants.dart';
import '../../../services/auth/playplay_desktop_auth_service.dart';
import '../../../services/auth/web_login_flow.dart';
import '../../../services/eme/eme_player.dart';
import '../../shell/desktop/desktop_window.dart';
import '../../shell/desktop/window_frame.dart';
import '../../widgets/flutify_progress.dart';

/// Lightweight screen that authorizes Spotify Desktop OAuth2 PKCE + DPoP
/// using the WebView's existing cookies (no opaque overlay, so if Spotify
/// shows a consent or sign-in prompt the user can see and tap it directly).
class PlayPlayAuthScreen extends StatefulWidget {
  final bool force;

  const PlayPlayAuthScreen({super.key, this.force = false});

  static Future<bool> open(BuildContext context, {bool force = false}) async {
    final result = await Navigator.of(
      context,
      rootNavigator: true,
    ).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => PlayPlayAuthScreen(force: force),
      ),
    );
    return result == true;
  }

  @override
  State<PlayPlayAuthScreen> createState() => _PlayPlayAuthScreenState();
}

class _PlayPlayAuthScreenState extends State<PlayPlayAuthScreen> {
  InAppWebViewController? _controller;
  Timer? _consentTimer;
  bool _ready = false;
  bool _started = false;
  bool _done = false;
  String? _currentUrl;
  String _userAgent = SpotifyAuthConstants.webUserAgent;

  @override
  void initState() {
    super.initState();
    _consentTimer = Timer.periodic(
      const Duration(milliseconds: 900),
      (_) => _tryAutoApprove(),
    );
    unawaited(_prepare());
  }

  @override
  void dispose() {
    _consentTimer?.cancel();
    super.dispose();
  }

  Future<void> _prepare() async {
    await EmePlayer.ensureEnvironment();
    if (!kIsWeb && Platform.isAndroid) {
      String? raw;
      try {
        raw = await InAppWebViewController.getDefaultUserAgent();
      } catch (_) {
        raw = null;
      }
      _userAgent = SpotifyAuthConstants.cleanAndroidWebViewUserAgent(raw);
    }
    if (!mounted || _done) return;
    setState(() => _ready = true);
  }

  void _finish(bool ok) {
    if (_done || !mounted) return;
    _done = true;
    Navigator.of(context, rootNavigator: true).pop(ok);
  }

  Future<void> _startAuth() async {
    if (_started || _done) return;
    _started = true;
    final auth = context.read<PlayPlayDesktopAuthService?>();
    if (auth == null) {
      _finish(false);
      return;
    }
    final ok = await auth.authorizeViaWebView(
      (url) async {
        final ctrl = _controller;
        if (ctrl != null) {
          await ctrl.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
        }
      },
      timeout: const Duration(minutes: 2),
      force: widget.force,
    );
    _finish(ok);
  }

  Future<void> _tryAutoApprove() async {
    final controller = _controller;
    if (controller == null || _done) return;
    if (!isSpotifyAccountsPageUrl(_currentUrl)) return;
    try {
      await controller.evaluateJavascript(source: kConsentAutoApproveScript);
    } catch (_) {}
  }

  void _onNav(String? url) {
    if (url == null || _done) return;
    _currentUrl = url;
    _tryAutoApprove();
  }

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final captionInset = WindowFrame.floatingButtonsWidthOf(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isZh ? 'Desktop PlayPlay 授权' : 'Authorize Desktop PlayPlay',
        ),
        flexibleSpace: DesktopWindow.enabled
            ? const WindowDragArea(child: SizedBox.expand())
            : null,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => _finish(false),
        ),
        actions: [if (captionInset > 0) SizedBox(width: captionInset)],
      ),
      body: Column(
        children: [
          const FlutifyLinearProgress(thickness: 3),
          Expanded(
            child: _ready
                ? InAppWebView(
                    webViewEnvironment: EmePlayer.cachedEnvironment,
                    initialSettings: InAppWebViewSettings(
                      disableContextMenu: true,
                      supportZoom: false,
                      thirdPartyCookiesEnabled: true,
                      userAgent: _userAgent,
                    ),
                    onWebViewCreated: (controller) {
                      _controller = controller;
                      unawaited(_startAuth());
                    },
                    onUpdateVisitedHistory: (_, url, _) =>
                        _onNav(url?.toString()),
                    onLoadStop: (_, url) => _onNav(url?.toString()),
                  )
                : const Center(child: CircularProgressIndicator()),
          ),
        ],
      ),
    );
  }
}
