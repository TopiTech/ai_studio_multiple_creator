import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../utils/text_utils.dart';

/// Like [unawaited], but a failure in a fire-and-forget UI future is reported
/// through [FlutterError.reportError] instead of surfacing as an unhandled
/// async error (and is never silently swallowed).
void safeUnawaited(Future<void> future) {
  unawaited(
    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'ai_studio_multiple_creator',
            context: ErrorDescription('in a fire-and-forget UI action'),
          ),
        );
      },
    ),
  );
}

/// Computes a safe, finite `childAspectRatio` for responsive grids.
double computeResponsiveGridAspectRatio({
  required BoxConstraints constraints,
  required int itemCount,
  required int crossAxisCount,
  double spacing = 8.0,
}) {
  final safeCount = itemCount < 1 ? 1 : itemCount;
  final safeCols = crossAxisCount < 1 ? 1 : crossAxisCount;
  final rows = (safeCount / safeCols).ceil();
  final tileWidth = (constraints.maxWidth - (safeCols - 1) * spacing) / safeCols;
  final tileHeight = (constraints.maxHeight - (rows - 1) * spacing) / rows;
  final rawRatio = (tileWidth.isFinite &&
          tileHeight.isFinite &&
          tileWidth > 0 &&
          tileHeight > 0)
      ? tileWidth / tileHeight
      : 1.0;
  return rawRatio.isFinite ? rawRatio.clamp(0.45, 2.5) : 1.0;
}

/// Returns `(accent, container, onContainer)` colors for account index `0..3`.
({Color accent, Color container, Color onContainer}) accountAccentColors(
  ColorScheme scheme,
  int accountIndex,
) {
  return switch (accountIndex) {
    1 => (
      accent: scheme.tertiary,
      container: scheme.tertiaryContainer,
      onContainer: scheme.onTertiaryContainer,
    ),
    2 => (
      accent: scheme.secondary,
      container: scheme.secondaryContainer,
      onContainer: scheme.onSecondaryContainer,
    ),
    3 => (
      accent: Colors.deepOrange,
      container: Colors.deepOrange.withValues(alpha: 0.18),
      onContainer: scheme.onSurface,
    ),
    _ => (
      accent: scheme.primary,
      container: scheme.primaryContainer,
      onContainer: scheme.onPrimaryContainer,
    ),
  };
}

/// Returns a high-contrast foreground color for text/icons placed on
/// [accountAccentColors]'s `accent` background.
Color accountOnAccentColor(ColorScheme scheme, int accountIndex) {
  return switch (accountIndex) {
    1 => scheme.onTertiary,
    2 => scheme.onSecondary,
    3 => Colors.black,
    _ => scheme.onPrimary,
  };
}

/// Formats a USD cost safely, guarding non-finite, negative, and `-0.0` values.
String formatUsdCost(double usd, {int? minDecimals}) {
  if (!usd.isFinite || usd <= 0) return r'$0.00';
  final baseDecimals = usd >= 0.01 ? 2 : 3;
  final rawDecimals = (minDecimals != null && minDecimals > baseDecimals)
      ? minDecimals
      : baseDecimals;
  final decimals = rawDecimals.clamp(0, 20);
  return '\$${usd.toStringAsFixed(decimals)}';
}

/// Runs an asynchronous UI action and surfaces errors via a SnackBar.
///
/// Returns `true` if [action] completed without throwing, or `false` if an
/// exception was caught and surfaced.
Future<bool> runGuardedUiAction(
  BuildContext context,
  Future<void> Function() action, {
  required String errorPrefix,
  void Function(String message)? showSnackBar,
}) async {
  try {
    await action();
    return true;
  } catch (e) {
    if (!context.mounted) return false;
    final message = '$errorPrefix: ${sanitizeErrorForUi(e)}';
    if (showSnackBar != null) {
      showSnackBar(message);
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
    return false;
  }
}
