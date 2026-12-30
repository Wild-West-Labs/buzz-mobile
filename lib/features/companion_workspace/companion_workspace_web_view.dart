import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../shared/theme/buzz_icons.dart';
import '../../shared/theme/grid.dart';
import '../../shared/theme/theme_extensions.dart';
import 'companion_workspace_config.dart';

/// Shared navigation controls exposed by the embedded web view to the
/// companion workspace top bar.
class CompanionWorkspaceWebControls extends ChangeNotifier {
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _loading = false;
  double _progress = 0;
  Uri? _currentUri;
  String? _errorMessage;

  Future<void> Function()? _goBack;
  Future<void> Function()? _goForward;
  Future<void> Function()? _reload;

  bool get canGoBack => _canGoBack;
  bool get canGoForward => _canGoForward;
  bool get loading => _loading;
  double get progress => _progress;
  Uri? get currentUri => _currentUri;
  String? get errorMessage => _errorMessage;

  void attach({
    required Future<void> Function() goBack,
    required Future<void> Function() goForward,
    required Future<void> Function() reload,
  }) {
    _goBack = goBack;
    _goForward = goForward;
    _reload = reload;
  }

  void detach() {
    _goBack = null;
    _goForward = null;
    _reload = null;
  }

  void update({
    bool? canGoBack,
    bool? canGoForward,
    bool? loading,
    double? progress,
    Uri? currentUri,
    String? errorMessage,
    bool clearError = false,
  }) {
    final nextBack = canGoBack ?? _canGoBack;
    final nextForward = canGoForward ?? _canGoForward;
    final nextLoading = loading ?? _loading;
    final nextProgress = progress ?? _progress;
    final nextUri = currentUri ?? _currentUri;
    final nextError = clearError ? null : (errorMessage ?? _errorMessage);
    if (nextBack == _canGoBack &&
        nextForward == _canGoForward &&
        nextLoading == _loading &&
        nextProgress == _progress &&
        nextUri == _currentUri &&
        nextError == _errorMessage) {
      return;
    }
    _canGoBack = nextBack;
    _canGoForward = nextForward;
    _loading = nextLoading;
    _progress = nextProgress;
    _currentUri = nextUri;
    _errorMessage = nextError;
    notifyListeners();
  }

  Future<bool> goBack() async {
    if (!_canGoBack || _goBack == null) return false;
    await _goBack!();
    return true;
  }

  Future<void> goForward() async {
    if (!_canGoForward || _goForward == null) return;
    await _goForward!();
  }

  Future<void> reload() async {
    if (_reload == null) return;
    await _reload!();
  }
}

typedef CompanionWorkspaceWebViewBuilder =
    Widget Function(
      BuildContext context,
      CompanionWorkspaceConfig config,
      CompanionWorkspaceWebControls controls,
    );

/// Builds the live web surface for a configured companion workspace.
/// Tests may override this provider to verify live-mode UX deterministically.
final companionWorkspaceWebViewBuilderProvider =
    Provider<CompanionWorkspaceWebViewBuilder>(
      (ref) =>
          (context, config, controls) =>
              CompanionWorkspaceWebView(config: config, controls: controls),
    );

/// Embedded web workspace backed by the platform WebView (`WKWebView` on iOS,
/// `android.webkit.WebView` on Android) with persistent cookies/sessions for
/// existing web sign-in and origin-bounded navigation.
class CompanionWorkspaceWebView extends HookWidget {
  const CompanionWorkspaceWebView({
    required this.config,
    required this.controls,
    super.key,
  });

  final CompanionWorkspaceConfig config;
  final CompanionWorkspaceWebControls controls;

  @override
  Widget build(BuildContext context) {
    final initialUri = config.initialUri;
    if (initialUri == null) {
      return const _WebFallbackSurface(
        title: 'Workspace URL is not configured',
        message:
            'Set BUZZ_COMPANION_WORKSPACE_URL to an HTTPS workspace origin or use BUZZ_COMPANION_WORKSPACE_MODE=fixture.',
      );
    }

    final hasPlatformWebView = WebViewPlatform.instance != null;
    if (!hasPlatformWebView) {
      return _WebFallbackSurface(
        title: '${config.name} web workspace',
        message:
            'Embedded web views are unavailable on this platform. Open ${initialUri.host} in the system browser instead.',
        externalUri: initialUri,
      );
    }

    final hasLoadedOnce = useState(false);
    final loadError = useState<String?>(null);

    final webController = useMemoized(() {
      final controller = WebViewController();
      unawaited(controller.setJavaScriptMode(JavaScriptMode.unrestricted));
      unawaited(
        controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              final uri = Uri.tryParse(request.url);
              if (uri == null) return NavigationDecision.prevent;
              if (config.isAllowedInAppUri(uri)) {
                return NavigationDecision.navigate;
              }
              final scheme = uri.scheme.toLowerCase();
              if (scheme == 'https' ||
                  (kDebugMode &&
                      scheme == 'http' &&
                      (uri.host == 'localhost' || uri.host == '127.0.0.1'))) {
                unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
              }
              return NavigationDecision.prevent;
            },
            onPageStarted: (url) {
              loadError.value = null;
              controls.update(
                loading: true,
                progress: 0.1,
                currentUri: Uri.tryParse(url),
                clearError: true,
              );
            },
            onProgress: (value) {
              controls.update(
                loading: value < 100,
                progress: (value.clamp(0, 100)) / 100,
              );
            },
            onPageFinished: (url) async {
              hasLoadedOnce.value = true;
              final back = await controller.canGoBack();
              final forward = await controller.canGoForward();
              controls.update(
                canGoBack: back,
                canGoForward: forward,
                loading: false,
                progress: 1,
                currentUri: Uri.tryParse(url),
              );
            },
            onWebResourceError: (error) {
              if (error.isForMainFrame != true) return;
              final message = error.description.trim().isNotEmpty
                  ? error.description.trim()
                  : 'Unable to load ${config.name}. Check your connection and try again.';
              loadError.value = message;
              controls.update(loading: false, errorMessage: message);
            },
          ),
        ),
      );
      unawaited(controller.loadRequest(initialUri));
      return controller;
    }, [initialUri, config]);

    useEffect(() {
      controls.update(currentUri: initialUri, loading: true, progress: 0.1);
      controls.attach(
        goBack: () async {
          if (await webController.canGoBack()) {
            await webController.goBack();
          }
          final back = await webController.canGoBack();
          final forward = await webController.canGoForward();
          controls.update(canGoBack: back, canGoForward: forward);
        },
        goForward: () async {
          if (await webController.canGoForward()) {
            await webController.goForward();
          }
          final back = await webController.canGoBack();
          final forward = await webController.canGoForward();
          controls.update(canGoBack: back, canGoForward: forward);
        },
        reload: () async {
          loadError.value = null;
          controls.update(loading: true, progress: 0.1, clearError: true);
          if (hasLoadedOnce.value) {
            await webController.reload();
          } else {
            await webController.loadRequest(initialUri);
          }
        },
      );
      return controls.detach;
    }, [webController, controls, initialUri]);

    final error = loadError.value;
    // Keep already-loaded content visible on transient failures; only replace
    // with the full-screen error state if nothing has loaded yet.
    if (error != null && !hasLoadedOnce.value) {
      return _WebErrorSurface(
        workspaceName: config.name,
        message: error,
        onRetry: () => unawaited(controls.reload()),
        onOpenExternal: () => unawaited(
          launchUrl(initialUri, mode: LaunchMode.externalApplication),
        ),
      );
    }

    return Column(
      children: [
        if (error != null)
          Material(
            color: context.colors.errorContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Grid.gutter,
                vertical: Grid.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      error,
                      style: context.textTheme.bodySmall?.copyWith(
                        color: context.colors.onErrorContainer,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => unawaited(controls.reload()),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        Expanded(child: WebViewWidget(controller: webController)),
      ],
    );
  }
}

class _WebErrorSurface extends StatelessWidget {
  const _WebErrorSurface({
    required this.workspaceName,
    required this.message,
    required this.onRetry,
    required this.onOpenExternal,
  });

  final String workspaceName;
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onOpenExternal;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Grid.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(BuzzIcons.wifiOff, size: 40, color: context.colors.error),
            const SizedBox(height: Grid.sm),
            Text(
              'Couldn’t load $workspaceName',
              style: context.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Grid.xs),
            Text(
              message,
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Grid.md),
            Wrap(
              spacing: Grid.xs,
              runSpacing: Grid.xs,
              alignment: WrapAlignment.center,
              children: [
                FilledButton(onPressed: onRetry, child: const Text('Retry')),
                OutlinedButton(
                  onPressed: onOpenExternal,
                  child: const Text('Open in browser'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WebFallbackSurface extends StatelessWidget {
  const _WebFallbackSurface({
    required this.title,
    required this.message,
    this.externalUri,
  });

  final String title;
  final String message;
  final Uri? externalUri;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Grid.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(BuzzIcons.workspace, size: 40, color: context.colors.primary),
            const SizedBox(height: Grid.sm),
            Text(
              title,
              style: context.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Grid.xs),
            Text(
              message,
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            if (externalUri case final uri?) ...[
              const SizedBox(height: Grid.md),
              FilledButton(
                onPressed: () => unawaited(
                  launchUrl(uri, mode: LaunchMode.externalApplication),
                ),
                child: const Text('Open in browser'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
