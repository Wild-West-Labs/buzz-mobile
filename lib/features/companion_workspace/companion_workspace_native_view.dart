import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/theme/buzz_icons.dart';
import '../../shared/theme/grid.dart';
import '../../shared/theme/theme_extensions.dart';
import 'companion_workspace_config.dart';

/// Platform channel coordinating lifecycle and return-to-Buzz actions between
/// Flutter and an optional native companion workspace host.
abstract class CompanionWorkspaceNativeBridge {
  /// Fires when the native workspace explicitly asks to return to Buzz.
  Stream<void> get returnToBuzzRequests;

  /// Notifies the native host when the companion workspace becomes visible or
  /// goes offstage during a workspace swap.
  Future<void> setVisible(bool visible);

  /// Resets retained native companion state on sign-out or access restriction.
  Future<void> resetSession();

  void dispose();
}

/// Default MethodChannel implementation backed by the iOS/native host plugin.
class MethodChannelCompanionWorkspaceNativeBridge
    implements CompanionWorkspaceNativeBridge {
  MethodChannelCompanionWorkspaceNativeBridge({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('buzz/native_companion_workspace') {
    _channel.setMethodCallHandler(_handleCall);
  }

  final MethodChannel _channel;
  final _returnController = StreamController<void>.broadcast();
  bool _disposed = false;

  @override
  Stream<void> get returnToBuzzRequests => _returnController.stream;

  Future<void> _handleCall(MethodCall call) async {
    if (call.method == 'returnToBuzz' && !_disposed) {
      _returnController.add(null);
    }
  }

  @override
  Future<void> setVisible(bool visible) async {
    if (_disposed) return;
    try {
      await _channel.invokeMethod<void>('setVisible', visible);
    } on MissingPluginException {
      // No native workspace host registered on this platform/test environment.
    } on PlatformException catch (error) {
      debugPrint('Native companion workspace setVisible failed: $error');
    }
  }

  @override
  Future<void> resetSession() async {
    if (_disposed) return;
    try {
      await _channel.invokeMethod<void>('resetSession');
    } on MissingPluginException {
      // No native workspace host registered on this platform/test environment.
    } on PlatformException catch (error) {
      debugPrint('Native companion workspace resetSession failed: $error');
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    unawaited(_returnController.close());
  }
}

/// Active native companion workspace lifecycle bridge. Overridable in tests.
final companionWorkspaceNativeBridgeProvider =
    Provider<CompanionWorkspaceNativeBridge>((ref) {
      final bridge = MethodChannelCompanionWorkspaceNativeBridge();
      ref.onDispose(bridge.dispose);
      return bridge;
    });

/// Builder hook so widget/journey tests can supply a stub native workspace
/// surface while production builds mount the real platform view.
typedef CompanionWorkspaceNativeViewBuilder =
    Widget Function(
      BuildContext context,
      CompanionWorkspaceConfig config,
      VoidCallback onReturnToBuzz,
    );

final companionWorkspaceNativeViewBuilderProvider =
    Provider<CompanionWorkspaceNativeViewBuilder>(
      (ref) =>
          (context, config, onReturnToBuzz) => CompanionWorkspaceNativeView(
            config: config,
            onReturnToBuzz: onReturnToBuzz,
          ),
    );

/// Embeds a build-linked native companion workspace via a Flutter platform view.
class CompanionWorkspaceNativeView extends StatelessWidget {
  const CompanionWorkspaceNativeView({
    required this.config,
    required this.onReturnToBuzz,
    super.key,
  });

  final CompanionWorkspaceConfig config;
  final VoidCallback onReturnToBuzz;

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return UiKitView(
        viewType: config.nativeViewType,
        layoutDirection: Directionality.of(context),
        creationParams: <String, Object?>{'workspaceName': config.name},
        creationParamsCodec: const StandardMessageCodec(),
      );
    }

    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(Grid.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                BuzzIcons.workspace,
                size: 40,
                color: context.colors.onSurfaceVariant,
              ),
              const SizedBox(height: Grid.sm),
              Text(
                '${config.name} native host unavailable',
                style: context.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Grid.xs),
              Text(
                'This platform does not have a native companion workspace linked.',
                style: context.textTheme.bodyMedium?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Grid.md),
              FilledButton.tonalIcon(
                onPressed: onReturnToBuzz,
                icon: const Icon(BuzzIcons.chevronLeft, size: 18),
                label: const Text('Back to Buzz'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
